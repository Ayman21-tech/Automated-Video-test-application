Set-StrictMode -Version Latest

function Resolve-BuildVideoInput {
    param(
        [string]$Command,
        [string]$Topic,
        [string]$StylePreset,
        [int]$SceneCount,
        [string]$VoiceId,
        [hashtable]$Config
    )

    $resolvedCommand = $Command
    $resolvedTopic = $Topic

    if (-not [string]::IsNullOrWhiteSpace($Command)) {
        $trimmed = $Command.Trim()
        if ($trimmed -notmatch '^/build_video\b') {
            throw "Command must start with /build_video"
        }

        $payload = $trimmed -replace '^/build_video\s*', ''
        if ($payload -match '^"(.+)"$') {
            $resolvedTopic = $Matches[1]
        }
        elseif ($payload -match "^'(.+)'$") {
            $resolvedTopic = $Matches[1]
        }
        else {
            $resolvedTopic = $payload
        }
    }

    if ([string]::IsNullOrWhiteSpace($resolvedTopic)) {
        throw "A topic is required."
    }

    $cleanTopic = ($resolvedTopic -replace '\s+', ' ').Trim()
    if ($cleanTopic.Length -gt 180) {
        throw "Topic must be 180 characters or fewer."
    }

    $allowedPresets = @("cinematic", "dark", "educational", "horror")
    $normalizedPreset = if ([string]::IsNullOrWhiteSpace($StylePreset)) { $Config.DefaultStylePreset } else { $StylePreset.Trim().ToLowerInvariant() }
    if ($allowedPresets -notcontains $normalizedPreset) {
        throw "Style preset must be one of: $($allowedPresets -join ', ')"
    }

    $normalizedSceneCount = if ($SceneCount -gt 0) { $SceneCount } else { $Config.DefaultSceneCount }
    if ($normalizedSceneCount -lt 5 -or $normalizedSceneCount -gt 10) {
        throw "SceneCount must be between 5 and 10."
    }

    return [ordered]@{
        Command     = if ($resolvedCommand) { $resolvedCommand } else { "/build_video `"$cleanTopic`"" }
        Topic       = $cleanTopic
        StylePreset = $normalizedPreset
        SceneCount  = $normalizedSceneCount
        VoiceId     = if ($VoiceId) { $VoiceId } else { $Config.ElevenLabsVoiceId }
    }
}

Export-ModuleMember -Function Resolve-BuildVideoInput
