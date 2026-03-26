Set-StrictMode -Version Latest

function New-BackgroundMusicTrack {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [double]$DurationSeconds,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    if (-not (Test-ExternalCommand -Command $Config.FfmpegPath)) {
        return $null
    }

    $duration = [Math]::Max(8, [Math]::Round($DurationSeconds, 2))
    $fadeOutStart = [Math]::Max(0, $duration - 0.8)
    Invoke-CommandCapture -FilePath $Config.FfmpegPath -Arguments @(
        "-y",
        "-f", "lavfi",
        "-i", "sine=frequency=220:duration=$duration",
        "-f", "lavfi",
        "-i", "sine=frequency=330:duration=$duration",
        "-filter_complex", "[0:a]volume=0.03[a0];[1:a]volume=0.02[a1];[a0][a1]amix=inputs=2:duration=longest,afade=t=in:st=0:d=0.5,afade=t=out:st=$fadeOutStart:d=0.8",
        "-c:a", "aac",
        $OutputPath
    ) | Out-Null

    return $OutputPath
}

function New-FinalVideo {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [array]$SceneVideos,
        [Parameter(Mandatory = $true)]
        [string]$NarrationPath,
        [Parameter(Mandatory = $true)]
        [string]$SubtitlePath,
        [string]$BackgroundMusicPath,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory
    )

    if (-not (Test-ExternalCommand -Command $Config.FfmpegPath)) {
        throw "FFmpeg is required to compose the final video."
    }

    $concatListPath = Join-Path $OutputDirectory "concat.txt"
    $concatLines = @()
    foreach ($sceneVideo in $SceneVideos) {
        $scenePath = $sceneVideo.path.Replace("'", "''")
        $concatLines += "file '$scenePath'"
    }
    [System.IO.File]::WriteAllLines($concatListPath, $concatLines, [System.Text.Encoding]::UTF8)

    $mergedVideoPath = Join-Path $OutputDirectory "merged_visuals.mp4"
    Invoke-CommandCapture -FilePath $Config.FfmpegPath -Arguments @(
        "-y",
        "-f", "concat",
        "-safe", "0",
        "-i", $concatListPath,
        "-c", "copy",
        $mergedVideoPath
    ) | Out-Null

    $finalPath = Join-Path $OutputDirectory "final_video.mp4"
    $subtitleFilterPath = Convert-PathForFfmpegFilter -Path $SubtitlePath
    $subtitleFilter = "subtitles='$subtitleFilterPath':force_style='Alignment=5,FontName=Arial,FontSize=20,Bold=1,PrimaryColour=&H00FFFFFF,OutlineColour=&H00000000,Outline=3,Shadow=0,MarginV=160'"

    $arguments = @(
        "-y",
        "-i", $mergedVideoPath,
        "-i", $NarrationPath
    )

    if ($BackgroundMusicPath) {
        $arguments += @("-i", $BackgroundMusicPath)
        $arguments += @("-filter_complex", "[2:a]volume=0.16[bg];[1:a][bg]amix=inputs=2:duration=longest[aout]")
        $audioMap = @("-map", "0:v:0", "-map", "[aout]")
    }
    else {
        $audioMap = @("-map", "0:v:0", "-map", "1:a:0")
    }

    $arguments += $audioMap
    $arguments += @(
        "-vf", $subtitleFilter,
        "-c:v", "libx264",
        "-c:a", "aac",
        "-shortest",
        "-movflags", "+faststart",
        $finalPath
    )

    Invoke-CommandCapture -FilePath $Config.FfmpegPath -Arguments $arguments | Out-Null
    return $finalPath
}

Export-ModuleMember -Function New-BackgroundMusicTrack, New-FinalVideo
