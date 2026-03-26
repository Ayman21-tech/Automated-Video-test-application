Set-StrictMode -Version Latest

function Get-SceneDurationMap {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Plan,
        [double]$NarrationDuration = 0
    )

    $wordCounts = @{}
    $totalWords = 0
    foreach ($scene in $Plan.scenes) {
        $sceneMap = ConvertTo-HashtableRecursive -InputObject $scene
        $count = ([regex]::Matches([string]$sceneMap.text, "\b[\w'-]+\b")).Count
        $count = [Math]::Max(3, $count)
        $wordCounts[$sceneMap.scene_id] = $count
        $totalWords += $count
    }

    if ($NarrationDuration -le 0) {
        $NarrationDuration = Get-EstimatedSpeechDurationSeconds -Text $Plan.script
    }

    $durations = @{}
    foreach ($sceneId in $wordCounts.Keys) {
        $ratio = $wordCounts[$sceneId] / [double]$totalWords
        $durations[$sceneId] = [Math]::Max(2.5, [Math]::Round($NarrationDuration * $ratio, 2))
    }

    return $durations
}

function New-SubtitleChunksFromAlignment {
    param(
        [Parameter(Mandatory = $true)]
        [array]$AlignmentWords
    )

    $chunks = @()
    $buffer = @()
    foreach ($word in $AlignmentWords) {
        $buffer += ,$word
        $needsBreak = $buffer.Count -ge 4 -or ($word.text -match "[\.,!\?]$")
        if ($needsBreak) {
            $chunks += [ordered]@{
                start  = [double]$buffer[0].start
                finish = [double]$buffer[$buffer.Count - 1].finish
                text   = ($buffer | ForEach-Object { $_.text }) -join " "
            }
            $buffer = @()
        }
    }

    if ($buffer.Count -gt 0) {
        $chunks += [ordered]@{
            start  = [double]$buffer[0].start
            finish = [double]$buffer[$buffer.Count - 1].finish
            text   = ($buffer | ForEach-Object { $_.text }) -join " "
        }
    }

    return $chunks
}

function New-SubtitleChunksFromScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds
    )

    $words = [regex]::Matches($ScriptText, "[\w'-]+[,\.\!\?]?") | ForEach-Object { $_.Value }
    if (-not $words -or $words.Count -eq 0) {
        return @()
    }

    $chunkSize = 4
    $chunkCount = [Math]::Ceiling($words.Count / $chunkSize)
    $sliceDuration = $DurationSeconds / [Math]::Max(1, $chunkCount)
    $chunks = @()
    for ($index = 0; $index -lt $words.Count; $index += $chunkSize) {
        $upperBound = [Math]::Min($index + $chunkSize - 1, $words.Count - 1)
        $segment = $words[$index..$upperBound]
        $start = ($index / $chunkSize) * $sliceDuration
        $finish = $start + $sliceDuration
        $chunks += [ordered]@{
            start  = [double]$start
            finish = [double]$finish
            text   = ($segment -join " ")
        }
    }

    return $chunks
}

function New-SubtitleFile {
    param(
        [Parameter(Mandatory = $true)]
        [array]$AlignmentWords,
        [Parameter(Mandatory = $true)]
        [string]$ScriptText,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    $chunks = if ($AlignmentWords -and $AlignmentWords.Count -gt 0) {
        New-SubtitleChunksFromAlignment -AlignmentWords $AlignmentWords
    }
    else {
        New-SubtitleChunksFromScript -ScriptText $ScriptText -DurationSeconds $DurationSeconds
    }

    $lines = @()
    for ($index = 0; $index -lt $chunks.Count; $index += 1) {
        $chunk = $chunks[$index]
        $lines += [string]($index + 1)
        $lines += "$(Format-SrtTimestamp -Seconds $chunk.start) --> $(Format-SrtTimestamp -Seconds $chunk.finish)"
        $lines += $chunk.text.ToUpperInvariant()
        $lines += ""
    }

    [System.IO.File]::WriteAllLines($OutputPath, $lines, [System.Text.Encoding]::UTF8)
    return $OutputPath
}

Export-ModuleMember -Function Get-SceneDurationMap, New-SubtitleFile
