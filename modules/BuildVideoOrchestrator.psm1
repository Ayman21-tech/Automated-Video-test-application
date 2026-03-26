Set-StrictMode -Version Latest

function Set-JobProgress {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId,
        [Parameter(Mandatory = $true)]
        [string]$Status,
        [Parameter(Mandatory = $true)]
        [string]$CurrentStep,
        [Parameter(Mandatory = $true)]
        [int]$Progress
    )

    Update-BuildVideoJobRecord -Config $Config -JobId $JobId -Patch @{
        status      = $Status
        currentStep = $CurrentStep
        progress    = $Progress
    } | Out-Null
}

function Invoke-BuildVideoPipeline {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$InputData,
        [Parameter(Mandatory = $true)]
        [string]$JobId,
        [switch]$DryRun
    )

    $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
    if (-not $job) {
        throw "Job not found: $JobId"
    }

    $jobDir = $job.artifacts.directory
    $logPath = $job.artifacts.logFile
    Write-LogLine -Path $logPath -Level "info" -Message "Build started" -Meta @{ jobId = $JobId; topic = $InputData.Topic }
    Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "planning" -Progress 10

    try {
        $brain = Invoke-GeminiVideoPlan -Config $Config -InputData $InputData
        $plan = $brain.plan
        $planPath = Join-Path $jobDir "plan.json"
        Write-JsonFile -Path $planPath -Data $plan

        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.artifacts.planFile = $planPath
        $job.providers.brain = $brain.provider
        Save-BuildVideoJobRecord -JobRecord $job

        if ($DryRun) {
            $metadata = New-VideoMetadata -Plan $plan -Topic $InputData.Topic
            $metadataPath = Join-Path $jobDir "metadata.json"
            Write-JsonFile -Path $metadataPath -Data $metadata
            $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
            $job.metadata = $metadata
            $job.artifacts.metadataFile = $metadataPath
            $job.status = "completed"
            $job.currentStep = "dry-run-finished"
            $job.progress = 100
            Save-BuildVideoJobRecord -JobRecord $job
            return $job
        }

        Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "voice-generation" -Progress 25
        $voiceResult = New-VoiceNarration -Config $Config -ScriptText $plan.script -OutputDirectory $jobDir -VoiceId $InputData.VoiceId
        $narrationDuration = if ($voiceResult.duration) { [double]$voiceResult.duration } else { Get-EstimatedSpeechDurationSeconds -Text $plan.script }
        $sceneDurations = Get-SceneDurationMap -Plan $plan -NarrationDuration $narrationDuration

        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.artifacts.narrationFile = $voiceResult.audioPath
        $job.providers.voice = $voiceResult.provider
        Save-BuildVideoJobRecord -JobRecord $job

        Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "image-generation" -Progress 40
        $sceneImages = New-SceneImages -Config $Config -Plan $plan -Topic $InputData.Topic -OutputDirectory $jobDir -StylePreset $InputData.StylePreset
        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.artifacts.sceneImages = $sceneImages
        $job.providers.images = (($sceneImages | ForEach-Object { $_.provider } | Select-Object -Unique) -join ",")
        Save-BuildVideoJobRecord -JobRecord $job

        Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "motion-generation" -Progress 60
        $sceneVideos = @()
        $skippedScenes = @()
        foreach ($scene in $plan.scenes) {
            $sceneMap = ConvertTo-HashtableRecursive -InputObject $scene
            $sceneImage = @($sceneImages | Where-Object { $_.scene_id -eq $sceneMap.scene_id })
            try {
                $videoRecord = New-SceneVideos -Config $Config -ImageResults $sceneImage -Plan @{ scenes = @($sceneMap) } -SceneDurations $sceneDurations -OutputDirectory $jobDir
                if ($videoRecord.Count -gt 0) {
                    $sceneVideos += $videoRecord
                }
            }
            catch {
                $skippedScenes += [ordered]@{
                    scene_id = $sceneMap.scene_id
                    reason   = $_.Exception.Message
                }
                Add-BuildVideoJobError -Config $Config -JobId $JobId -Message "Scene $($sceneMap.scene_id) skipped: $($_.Exception.Message)"
            }
        }

        if ($sceneVideos.Count -eq 0) {
            throw "All scene video renders failed."
        }

        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.artifacts.sceneVideos = $sceneVideos
        $job.providers.motion = (($sceneVideos | ForEach-Object { $_.provider } | Select-Object -Unique) -join ",")
        $job.skippedScenes = $skippedScenes
        Save-BuildVideoJobRecord -JobRecord $job

        Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "subtitles" -Progress 75
        $subtitlePath = Join-Path $jobDir "subtitles.srt"
        New-SubtitleFile -AlignmentWords $voiceResult.alignmentWords -ScriptText $plan.script -DurationSeconds $narrationDuration -OutputPath $subtitlePath | Out-Null

        Set-JobProgress -Config $Config -JobId $JobId -Status "running" -CurrentStep "composition" -Progress 88
        $musicPath = New-BackgroundMusicTrack -Config $Config -DurationSeconds $narrationDuration -OutputPath (Join-Path $jobDir "background_music.m4a")
        $finalVideoPath = New-FinalVideo -Config $Config -SceneVideos $sceneVideos -NarrationPath $voiceResult.audioPath -SubtitlePath $subtitlePath -BackgroundMusicPath $musicPath -OutputDirectory $jobDir
        $metadata = New-VideoMetadata -Plan $plan -Topic $InputData.Topic
        $metadataPath = Join-Path $jobDir "metadata.json"
        Write-JsonFile -Path $metadataPath -Data $metadata

        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.metadata = $metadata
        $job.artifacts.subtitlesFile = $subtitlePath
        $job.artifacts.backgroundMusicFile = $musicPath
        $job.artifacts.metadataFile = $metadataPath
        $job.artifacts.finalVideoFile = $finalVideoPath
        $job.status = "completed"
        $job.currentStep = "completed"
        $job.progress = 100
        Save-BuildVideoJobRecord -JobRecord $job
        Write-LogLine -Path $logPath -Level "info" -Message "Build finished" -Meta @{ jobId = $JobId; finalVideo = $finalVideoPath }
        return $job
    }
    catch {
        Add-BuildVideoJobError -Config $Config -JobId $JobId -Message $_.Exception.Message
        $job = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
        $job.status = "failed"
        $job.currentStep = "failed"
        Save-BuildVideoJobRecord -JobRecord $job
        Write-LogLine -Path $logPath -Level "error" -Message "Build failed" -Meta @{ jobId = $JobId; error = $_.Exception.Message }
        throw
    }
}

Export-ModuleMember -Function Invoke-BuildVideoPipeline
