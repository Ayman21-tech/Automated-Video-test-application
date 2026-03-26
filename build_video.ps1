param(
    [string]$Command,
    [string]$Topic,
    [string]$StylePreset,
    [int]$SceneCount,
    [string]$VoiceId,
    [string]$JobId,
    [switch]$DryRun,
    [switch]$AsJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "modules\ImportModules.ps1")

$config = Get-VideoAutomationConfig -RootPath $PSScriptRoot
$inputData = Resolve-BuildVideoInput -Command $Command -Topic $Topic -StylePreset $StylePreset -SceneCount $SceneCount -VoiceId $VoiceId -Config $config

if ([string]::IsNullOrWhiteSpace($JobId)) {
    $jobRecord = New-BuildVideoJobRecord -Config $config -InputData $inputData
    $JobId = $jobRecord.jobId
}
elseif (-not (Get-BuildVideoJobRecord -Config $config -JobId $JobId)) {
    $jobRecord = New-BuildVideoJobRecord -Config $config -InputData $inputData -JobId $JobId
}

try {
    $result = Invoke-BuildVideoPipeline -Config $config -InputData $inputData -JobId $JobId -DryRun:$DryRun
    if ($AsJson) {
        $result | ConvertTo-Json -Depth 20
    }
    else {
        $result
    }
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
