Set-StrictMode -Version Latest

function Import-EnvironmentFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    Get-Content -LiteralPath $Path | ForEach-Object {
        $line = $_.Trim()
        if (-not $line -or $line.StartsWith("#")) {
            return
        }

        $parts = $line -split "=", 2
        if ($parts.Count -ne 2) {
            return
        }

        $key = $parts[0].Trim()
        $value = $parts[1].Trim().Trim("'`"")
        if (-not [string]::IsNullOrWhiteSpace($key) -and -not (Test-Path -Path "Env:$key")) {
            Set-Item -Path "Env:$key" -Value $value
        }
    }
}

function Get-VideoAutomationConfig {
    param(
        [string]$RootPath = (Split-Path -Parent $PSScriptRoot)
    )

    Import-EnvironmentFile -Path (Join-Path $RootPath ".env")
    Import-EnvironmentFile -Path (Join-Path $RootPath ".env.local")

    $storageRoot = Join-Path $RootPath "storage"
    $serverPort = if ($env:SERVER_PORT) { [int]$env:SERVER_PORT } else { 8080 }
    $config = [ordered]@{
        RootPath                  = $RootPath
        ModulesPath               = Join-Path $RootPath "modules"
        UiPath                    = Join-Path $RootPath "ui"
        JobsRoot                  = Join-Path $storageRoot "jobs"
        CacheRoot                 = Join-Path $storageRoot "cache"
        LogsRoot                  = Join-Path $storageRoot "logs"
        ServerPort                = $serverPort
        PublicBaseUrl             = if ($env:PUBLIC_BASE_URL) { $env:PUBLIC_BASE_URL } else { "http://localhost:$serverPort" }
        GeminiApiKey              = $env:GEMINI_API_KEY
        GeminiModel               = if ($env:GEMINI_MODEL) { $env:GEMINI_MODEL } else { "gemini-2.5-flash" }
        ElevenLabsApiKey          = $env:ELEVENLABS_API_KEY
        ElevenLabsVoiceId         = $env:ELEVENLABS_VOICE_ID
        ElevenLabsModelId         = if ($env:ELEVENLABS_MODEL_ID) { $env:ELEVENLABS_MODEL_ID } else { "eleven_multilingual_v2" }
        LeonardoApiKey            = $env:LEONARDO_API_KEY
        LeonardoModelId           = if ($env:LEONARDO_MODEL_ID) { $env:LEONARDO_MODEL_ID } else { "aa77f04e-3eec-4034-9c07-d0f619684628" }
        RunwayApiKey              = $env:RUNWAY_API_KEY
        RunwayModel               = if ($env:RUNWAY_MODEL) { $env:RUNWAY_MODEL } else { "gen4_turbo" }
        RunwayApiVersion          = if ($env:RUNWAY_API_VERSION) { $env:RUNWAY_API_VERSION } else { "2024-11-06" }
        FfmpegPath                = if ($env:FFMPEG_PATH) { $env:FFMPEG_PATH } else { "ffmpeg" }
        FfprobePath               = if ($env:FFPROBE_PATH) { $env:FFPROBE_PATH } else { "ffprobe" }
        MaxRetries                = if ($env:MAX_RETRIES) { [int]$env:MAX_RETRIES } else { 2 }
        SceneParallelism          = if ($env:SCENE_PARALLELISM) { [int]$env:SCENE_PARALLELISM } else { 3 }
        DefaultSceneCount         = if ($env:DEFAULT_SCENE_COUNT) { [int]$env:DEFAULT_SCENE_COUNT } else { 6 }
        DefaultStylePreset        = if ($env:DEFAULT_STYLE_PRESET) { $env:DEFAULT_STYLE_PRESET } else { "cinematic" }
        RunwayPollTimeoutSeconds  = if ($env:RUNWAY_POLL_TIMEOUT_SECONDS) { [int]$env:RUNWAY_POLL_TIMEOUT_SECONDS } else { 600 }
        DefaultWidth              = 1080
        DefaultHeight             = 1920
    }

    return $config
}

Export-ModuleMember -Function Import-EnvironmentFile, Get-VideoAutomationConfig
