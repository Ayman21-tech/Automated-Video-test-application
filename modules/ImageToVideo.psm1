Set-StrictMode -Version Latest

function New-LocalMotionClip {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$ImagePath,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    if (-not (Test-ExternalCommand -Command $Config.FfmpegPath)) {
        throw "FFmpeg is required for local motion clip rendering."
    }

    $fadeOutStart = [Math]::Max(0, $DurationSeconds - 0.3)
    $filter = "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,zoompan=z='min(zoom+0.0009,1.08)':d=1:x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':s=1080x1920:fps=30,fade=t=in:st=0:d=0.2,fade=t=out:st=$fadeOutStart:d=0.3"
    Invoke-CommandCapture -FilePath $Config.FfmpegPath -Arguments @(
        "-y",
        "-loop", "1",
        "-i", $ImagePath,
        "-vf", $filter,
        "-t", ([string]([Math]::Round($DurationSeconds, 2))),
        "-r", "30",
        "-pix_fmt", "yuv420p",
        "-c:v", "libx264",
        $OutputPath
    ) | Out-Null

    return $OutputPath
}

function New-RunwayMotionClip {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$ImagePath,
        [Parameter(Mandatory = $true)]
        [string]$Prompt,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    $headers = @{
        Authorization     = "Bearer $($Config.RunwayApiKey)"
        "X-Runway-Version" = $Config.RunwayApiVersion
    }

    $body = [ordered]@{
        model       = $Config.RunwayModel
        promptText  = $Prompt
        promptImage = (Convert-FileToDataUri -Path $ImagePath -MimeType "image/png")
        duration    = [Math]::Min(10, [Math]::Max(5, [Math]::Round($DurationSeconds)))
        ratio       = "720:1280"
    }

    $createResponse = Invoke-WithRetry -Label "runway-image-to-video" -RetryCount $Config.MaxRetries -Operation {
        Invoke-JsonApi -Method "Post" -Uri "https://api.dev.runwayml.com/v1/image_to_video" -Headers $headers -Body $body -TimeoutSeconds 180
    }

    $taskId = $createResponse.id
    if (-not $taskId) {
        throw "Runway did not return a task id."
    }

    $task = $null
    $deadline = (Get-Date).AddSeconds($Config.RunwayPollTimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Add-Seconds -Seconds 5
        $task = Invoke-JsonApi -Method "Get" -Uri "https://api.dev.runwayml.com/v1/tasks/$taskId" -Headers $headers -TimeoutSeconds 120
        if ($task.status -eq "SUCCEEDED") {
            break
        }
        if ($task.status -eq "FAILED") {
            throw "Runway task failed: $($task.failure)"
        }
    }

    if (-not $task -or $task.status -ne "SUCCEEDED") {
        throw "Runway image-to-video timed out."
    }

    $outputUrl = $null
    if ($task.output) {
        if ($task.output -is [System.Collections.IEnumerable] -and -not ($task.output -is [string])) {
            $outputUrl = $task.output[0]
        }
        else {
            $outputUrl = $task.output
        }
    }

    if (-not $outputUrl) {
        throw "Runway returned no output URL."
    }

    Invoke-BinaryDownload -Uri $outputUrl -OutFile $OutputPath | Out-Null
    return $OutputPath
}

function New-SceneVideos {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [array]$ImageResults,
        [Parameter(Mandatory = $true)]
        [hashtable]$Plan,
        [Parameter(Mandatory = $true)]
        [hashtable]$SceneDurations,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory
    )

    $results = @()
    $cacheDir = Ensure-Directory -Path (Join-Path $Config.CacheRoot "videos")
    foreach ($scene in $Plan.scenes) {
        $sceneMap = ConvertTo-HashtableRecursive -InputObject $scene
        $imageRecord = $ImageResults | Where-Object { $_.scene_id -eq $sceneMap.scene_id } | Select-Object -First 1
        if (-not $imageRecord) {
            continue
        }

        $duration = [double]$SceneDurations[$sceneMap.scene_id]
        $targetPath = Join-Path $OutputDirectory ("scene_{0}.mp4" -f $sceneMap.scene_id)
        $cacheKey = Get-StringHash -Value ("video|" + $sceneMap.video_prompt + "|" + $duration)
        $cachedPath = Join-Path $cacheDir "$cacheKey.mp4"

        if (Test-Path -LiteralPath $cachedPath) {
            Copy-Item -LiteralPath $cachedPath -Destination $targetPath -Force
            $results += [ordered]@{
                scene_id = $sceneMap.scene_id
                path     = $targetPath
                provider = "cache"
            }
            continue
        }

        $provider = "local-ffmpeg"
        try {
            if ($Config.RunwayApiKey) {
                $provider = "runway"
                $clipPath = Invoke-WithRetry -Label "scene-video-$($sceneMap.scene_id)" -RetryCount $Config.MaxRetries -Operation {
                    New-RunwayMotionClip -Config $Config -ImagePath $imageRecord.path -Prompt $sceneMap.video_prompt -DurationSeconds $duration -OutputPath $targetPath
                }
            }
            else {
                $clipPath = Invoke-WithRetry -Label "scene-video-$($sceneMap.scene_id)" -RetryCount $Config.MaxRetries -Operation {
                    New-LocalMotionClip -Config $Config -ImagePath $imageRecord.path -DurationSeconds $duration -OutputPath $targetPath
                }
            }
        }
        catch {
            if ($provider -eq "runway") {
                $provider = "local-ffmpeg"
                $clipPath = New-LocalMotionClip -Config $Config -ImagePath $imageRecord.path -DurationSeconds $duration -OutputPath $targetPath
            }
            else {
                throw
            }
        }

        Copy-Item -LiteralPath $clipPath -Destination $cachedPath -Force
        $results += [ordered]@{
            scene_id = $sceneMap.scene_id
            path     = $clipPath
            provider = $provider
        }
    }

    return $results
}

Export-ModuleMember -Function New-SceneVideos
