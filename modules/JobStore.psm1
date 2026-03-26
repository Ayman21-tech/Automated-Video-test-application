Set-StrictMode -Version Latest

function New-BuildVideoJobRecord {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$InputData,
        [string]$JobId = (New-JobIdentifier -Topic $InputData.Topic)
    )

    $jobDir = Join-Path $Config.JobsRoot $JobId
    Ensure-Directory -Path $jobDir | Out-Null

    $record = [ordered]@{
        jobId          = $JobId
        status         = "queued"
        currentStep    = "queued"
        progress       = 0
        command        = $InputData.Command
        topic          = $InputData.Topic
        stylePreset    = $InputData.StylePreset
        sceneCount     = $InputData.SceneCount
        voiceId        = $InputData.VoiceId
        createdAt      = (Get-Date).ToUniversalTime().ToString("o")
        updatedAt      = (Get-Date).ToUniversalTime().ToString("o")
        artifacts      = [ordered]@{
            directory           = $jobDir
            planFile            = $null
            narrationFile       = $null
            sceneImages         = [object[]]@()
            sceneVideos         = [object[]]@()
            subtitlesFile       = $null
            backgroundMusicFile = $null
            metadataFile        = $null
            finalVideoFile      = $null
            logFile             = (Join-Path $jobDir "job.log")
        }
        metadata       = [ordered]@{}
        providers      = [ordered]@{}
        skippedScenes  = [object[]]@()
        errors         = [object[]]@()
    }

    Save-BuildVideoJobRecord -JobRecord $record
    return $record
}

function Get-BuildVideoJobPath {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    return (Join-Path (Join-Path $Config.JobsRoot $JobId) "job.json")
}

function Save-BuildVideoJobRecord {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$JobRecord
    )

    $jobJsonPath = Join-Path $JobRecord.artifacts.directory "job.json"
    $JobRecord.updatedAt = (Get-Date).ToUniversalTime().ToString("o")
    Write-JsonFile -Path $jobJsonPath -Data $JobRecord
}

function Get-BuildVideoJobRecord {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId
    )

    $path = Get-BuildVideoJobPath -Config $Config -JobId $JobId
    return Read-JsonFile -Path $path
}

function Update-BuildVideoJobRecord {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId,
        [Parameter(Mandatory = $true)]
        [hashtable]$Patch
    )

    $record = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
    if (-not $record) {
        throw "Job not found: $JobId"
    }

    foreach ($key in $Patch.Keys) {
        $record[$key] = $Patch[$key]
    }

    Save-BuildVideoJobRecord -JobRecord $record
    return $record
}

function Add-BuildVideoJobError {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    $record = Get-BuildVideoJobRecord -Config $Config -JobId $JobId
    if (-not $record) {
        return
    }

    $errors = [object[]]@()
    if ($record.errors) {
        $errors += @($record.errors)
    }
    $errors += [ordered]@{
        timestamp = (Get-Date).ToUniversalTime().ToString("o")
        message   = $Message
    }

    $record.errors = $errors
    Save-BuildVideoJobRecord -JobRecord $record
}

Export-ModuleMember -Function New-BuildVideoJobRecord, Get-BuildVideoJobPath, Save-BuildVideoJobRecord, Get-BuildVideoJobRecord, Update-BuildVideoJobRecord, Add-BuildVideoJobError
