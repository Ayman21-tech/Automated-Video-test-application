Set-StrictMode -Version Latest

function Convert-WaveToMp3IfPossible {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$WavePath
    )

    if (-not (Test-ExternalCommand -Command $Config.FfmpegPath)) {
        return $WavePath
    }

    $mp3Path = [System.IO.Path]::ChangeExtension($WavePath, ".mp3")
    Invoke-CommandCapture -FilePath $Config.FfmpegPath -Arguments @(
        "-y",
        "-i", $WavePath,
        "-codec:a", "libmp3lame",
        "-q:a", "4",
        $mp3Path
    ) | Out-Null
    return $mp3Path
}

function New-SilentWaveFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds
    )

    $sampleRate = 24000
    $bitsPerSample = 16
    $channels = 1
    $blockAlign = ($bitsPerSample / 8) * $channels
    $byteRate = $sampleRate * $blockAlign
    $sampleCount = [int]([Math]::Ceiling($DurationSeconds * $sampleRate))
    $dataSize = $sampleCount * $blockAlign

    $writer = New-Object System.IO.BinaryWriter([System.IO.File]::Open($OutputPath, [System.IO.FileMode]::Create))
    try {
        $writer.Write([System.Text.Encoding]::ASCII.GetBytes("RIFF"))
        $writer.Write([int](36 + $dataSize))
        $writer.Write([System.Text.Encoding]::ASCII.GetBytes("WAVE"))
        $writer.Write([System.Text.Encoding]::ASCII.GetBytes("fmt "))
        $writer.Write([int]16)
        $writer.Write([Int16]1)
        $writer.Write([Int16]$channels)
        $writer.Write([int]$sampleRate)
        $writer.Write([int]$byteRate)
        $writer.Write([Int16]$blockAlign)
        $writer.Write([Int16]$bitsPerSample)
        $writer.Write([System.Text.Encoding]::ASCII.GetBytes("data"))
        $writer.Write([int]$dataSize)

        for ($index = 0; $index -lt $sampleCount; $index += 1) {
            $writer.Write([Int16]0)
        }
    }
    finally {
        $writer.Dispose()
    }
}

function New-LocalNarration {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory
    )

    $wavePath = Join-Path $OutputDirectory "voice.wav"
    $estimatedDuration = Get-EstimatedSpeechDurationSeconds -Text $ScriptText
    New-SilentWaveFile -OutputPath $wavePath -DurationSeconds $estimatedDuration

    $finalAudioPath = Convert-WaveToMp3IfPossible -Config $Config -WavePath $wavePath
    $duration = Get-MediaDurationSeconds -Config $Config -Path $finalAudioPath
    if (-not $duration) {
        $duration = $estimatedDuration
    }
    return [ordered]@{
        provider       = "local-placeholder-audio"
        audioPath      = $finalAudioPath
        duration       = $duration
        alignmentWords = @()
    }
}

function Convert-ElevenLabsAlignmentToWords {
    param(
        [Parameter(Mandatory = $true)]
        $Alignment
    )

    $characters = @($Alignment.characters)
    $starts = @($Alignment.character_start_times_seconds)
    $ends = @($Alignment.character_end_times_seconds)
    $buffer = ""
    $wordStart = $null
    $words = @()

    for ($index = 0; $index -lt $characters.Count; $index += 1) {
        $char = [string]$characters[$index]
        $start = [double]$starts[$index]
        $end = [double]$ends[$index]
        if ($char -match "\s") {
            if ($buffer) {
                $words += [ordered]@{
                    text   = $buffer
                    start  = $wordStart
                    finish = $end
                }
                $buffer = ""
                $wordStart = $null
            }
            continue
        }

        if (-not $buffer) {
            $wordStart = $start
        }

        $buffer += $char
        if ($char -match "[\.,!\?:;]") {
            $words += [ordered]@{
                text   = $buffer
                start  = $wordStart
                finish = $end
            }
            $buffer = ""
            $wordStart = $null
        }
    }

    if ($buffer) {
        $words += [ordered]@{
            text   = $buffer
            start  = $wordStart
            finish = [double]$ends[$ends.Count - 1]
        }
    }

    return $words
}

function New-ElevenLabsNarration {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory,
        [string]$VoiceId
    )

    $voice = if ($VoiceId) { $VoiceId } elseif ($Config.ElevenLabsVoiceId) { $Config.ElevenLabsVoiceId } else { "JBFqnCBsd6RMkjVDRZzb" }
    $uri = "https://api.elevenlabs.io/v1/text-to-speech/$voice/with-timestamps"
    $body = [ordered]@{
        text           = $ScriptText
        model_id       = $Config.ElevenLabsModelId
        output_format  = "mp3_44100_128"
        voice_settings = [ordered]@{
            stability         = 0.32
            similarity_boost  = 0.75
            style             = 0.45
            use_speaker_boost = $true
        }
    }

    $headers = @{
        "xi-api-key" = $Config.ElevenLabsApiKey
    }

    $response = Invoke-WithRetry -Label "elevenlabs-tts" -RetryCount $Config.MaxRetries -Operation {
        Invoke-JsonApi -Method "Post" -Uri $uri -Body $body -Headers $headers -TimeoutSeconds 180
    }

    $audioPath = Join-Path $OutputDirectory "voice.mp3"
    [System.IO.File]::WriteAllBytes($audioPath, [Convert]::FromBase64String($response.audio_base64))
    $alignmentWords = @()
    if ($response.alignment) {
        $alignmentWords = Convert-ElevenLabsAlignmentToWords -Alignment $response.alignment
    }

    $duration = Get-MediaDurationSeconds -Config $Config -Path $audioPath
    if (-not $duration -and $alignmentWords.Count -gt 0) {
        $duration = [double]$alignmentWords[$alignmentWords.Count - 1].finish
    }

    return [ordered]@{
        provider       = "elevenlabs"
        audioPath      = $audioPath
        duration       = $duration
        alignmentWords = $alignmentWords
    }
}

function New-VoiceNarration {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory,
        [string]$VoiceId
    )

    $cacheKey = Get-StringHash -Value ("voice|" + $VoiceId + "|" + $ScriptText)
    $cacheDir = Ensure-Directory -Path (Join-Path $Config.CacheRoot "voice")
    $cachedMp3 = Join-Path $cacheDir "$cacheKey.mp3"
    $cachedWav = Join-Path $cacheDir "$cacheKey.wav"

    if (Test-Path -LiteralPath $cachedMp3) {
        $targetPath = Join-Path $OutputDirectory "voice.mp3"
        Copy-Item -LiteralPath $cachedMp3 -Destination $targetPath -Force
        return [ordered]@{
            provider       = "cache"
            audioPath      = $targetPath
            duration       = (Get-MediaDurationSeconds -Config $Config -Path $targetPath)
            alignmentWords = @()
        }
    }

    if (Test-Path -LiteralPath $cachedWav) {
        $targetPath = Join-Path $OutputDirectory "voice.wav"
        Copy-Item -LiteralPath $cachedWav -Destination $targetPath -Force
        return [ordered]@{
            provider       = "cache"
            audioPath      = $targetPath
            duration       = (Get-MediaDurationSeconds -Config $Config -Path $targetPath)
            alignmentWords = @()
        }
    }

    $result = if ($Config.ElevenLabsApiKey) {
        try {
            New-ElevenLabsNarration -Config $Config -ScriptText $ScriptText -OutputDirectory $OutputDirectory -VoiceId $VoiceId
        }
        catch {
            New-LocalNarration -Config $Config -ScriptText $ScriptText -OutputDirectory $OutputDirectory
        }
    }
    else {
        New-LocalNarration -Config $Config -ScriptText $ScriptText -OutputDirectory $OutputDirectory
    }

    $cacheExtension = [System.IO.Path]::GetExtension($result.audioPath)
    $cacheDestination = Join-Path $cacheDir "$cacheKey$cacheExtension"
    Copy-Item -LiteralPath $result.audioPath -Destination $cacheDestination -Force
    return $result
}

Export-ModuleMember -Function New-VoiceNarration
