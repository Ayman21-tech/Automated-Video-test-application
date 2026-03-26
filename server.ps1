Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "modules\ImportModules.ps1")

function Get-StatusDescription {
    param([int]$StatusCode)

    switch ($StatusCode) {
        200 { return "OK" }
        202 { return "Accepted" }
        400 { return "Bad Request" }
        404 { return "Not Found" }
        405 { return "Method Not Allowed" }
        500 { return "Internal Server Error" }
        default { return "OK" }
    }
}

function Send-HttpResponse {
    param(
        [Parameter(Mandatory = $true)]
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$StatusCode = 200,
        [string]$ContentType = "text/plain; charset=utf-8",
        [byte[]]$BodyBytes = [byte[]]@(),
        [hashtable]$Headers = @{}
    )

    $writer = New-Object System.IO.StreamWriter($Stream, [System.Text.Encoding]::ASCII, 1024, $true)
    try {
        $writer.NewLine = "`r`n"
        $writer.WriteLine("HTTP/1.1 $StatusCode $(Get-StatusDescription -StatusCode $StatusCode)")
        $writer.WriteLine("Content-Type: $ContentType")
        $writer.WriteLine("Content-Length: $($BodyBytes.Length)")
        foreach ($headerName in $Headers.Keys) {
            $writer.WriteLine("${headerName}: $($Headers[$headerName])")
        }
        $writer.WriteLine("Connection: close")
        $writer.WriteLine()
        $writer.Flush()
        if ($BodyBytes.Length -gt 0) {
            $Stream.Write($BodyBytes, 0, $BodyBytes.Length)
            $Stream.Flush()
        }
    }
    finally {
        $writer.Dispose()
    }
}

function Send-JsonResponse {
    param(
        [Parameter(Mandatory = $true)]
        [System.Net.Sockets.NetworkStream]$Stream,
        [Parameter(Mandatory = $true)]
        $Payload,
        [int]$StatusCode = 200
    )

    $json = $Payload | ConvertTo-Json -Depth 20
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -ContentType "application/json; charset=utf-8" -BodyBytes $bytes
}

function Send-TextResponse {
    param(
        [Parameter(Mandatory = $true)]
        [System.Net.Sockets.NetworkStream]$Stream,
        [Parameter(Mandatory = $true)]
        [string]$Body,
        [string]$ContentType = "text/plain; charset=utf-8",
        [int]$StatusCode = 200
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -ContentType $ContentType -BodyBytes $bytes
}

function Read-HttpRequest {
    param(
        [Parameter(Mandatory = $true)]
        [System.Net.Sockets.NetworkStream]$Stream
    )

    $reader = New-Object System.IO.StreamReader($Stream, [System.Text.Encoding]::UTF8, $false, 8192, $true)
    try {
        $requestLine = $reader.ReadLine()
        if ([string]::IsNullOrWhiteSpace($requestLine)) {
            return $null
        }

        $lineParts = $requestLine.Split(" ")
        $method = $lineParts[0]
        $target = $lineParts[1]
        $headers = @{}

        while ($true) {
            $line = $reader.ReadLine()
            if ($line -eq $null -or $line -eq "") {
                break
            }

            $separatorIndex = $line.IndexOf(":")
            if ($separatorIndex -gt 0) {
                $name = $line.Substring(0, $separatorIndex).Trim()
                $value = $line.Substring($separatorIndex + 1).Trim()
                $headers[$name] = $value
            }
        }

        $body = ""
        if ($headers.ContainsKey("Content-Length")) {
            $length = [int]$headers["Content-Length"]
            if ($length -gt 0) {
                $buffer = New-Object char[] $length
                $null = $reader.ReadBlock($buffer, 0, $length)
                $body = -join $buffer
            }
        }

        $uri = [System.Uri]::new("http://localhost$target")
        return [ordered]@{
            Method = $method
            Target = $target
            Path   = $uri.AbsolutePath.Trim("/")
            Query  = $uri.Query
            Body   = $body
            Headers = $headers
        }
    }
    finally {
        $reader.Dispose()
    }
}

function Convert-ArtifactPathToUrl {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$JobId,
        [string]$ArtifactPath
    )

    if ([string]::IsNullOrWhiteSpace($ArtifactPath)) {
        return $null
    }

    $fileName = [System.IO.Path]::GetFileName($ArtifactPath)
    return "$($Config.PublicBaseUrl)/api/jobs/$JobId/artifacts/$fileName"
}

function Get-PublicJobView {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$Job
    )

    $artifacts = $Job.artifacts
    return [ordered]@{
        jobId         = $Job.jobId
        status        = $Job.status
        currentStep   = $Job.currentStep
        progress      = $Job.progress
        topic         = $Job.topic
        stylePreset   = $Job.stylePreset
        metadata      = $Job.metadata
        skippedScenes = @($Job.skippedScenes)
        errors        = @($Job.errors)
        providers     = $Job.providers
        artifactUrls  = [ordered]@{
            plan            = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.planFile
            narration       = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.narrationFile
            subtitles       = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.subtitlesFile
            backgroundMusic = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.backgroundMusicFile
            metadata        = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.metadataFile
            finalVideo      = Convert-ArtifactPathToUrl -Config $Config -JobId $Job.jobId -ArtifactPath $artifacts.finalVideoFile
        }
        rawArtifacts   = [ordered]@{
            directory           = $artifacts.directory
            planFile            = $artifacts.planFile
            narrationFile       = $artifacts.narrationFile
            sceneImages         = @($artifacts.sceneImages)
            sceneVideos         = @($artifacts.sceneVideos)
            subtitlesFile       = $artifacts.subtitlesFile
            backgroundMusicFile = $artifacts.backgroundMusicFile
            metadataFile        = $artifacts.metadataFile
            finalVideoFile      = $artifacts.finalVideoFile
            logFile             = $artifacts.logFile
        }
    }
}

function Get-ContentTypeForFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    switch ([System.IO.Path]::GetExtension($Path).ToLowerInvariant()) {
        ".json" { return "application/json; charset=utf-8" }
        ".png"  { return "image/png" }
        ".mp4"  { return "video/mp4" }
        ".m4a"  { return "audio/mp4" }
        ".mp3"  { return "audio/mpeg" }
        ".wav"  { return "audio/wav" }
        ".srt"  { return "application/x-subrip; charset=utf-8" }
        default { return "application/octet-stream" }
    }
}

$config = Get-VideoAutomationConfig -RootPath $PSScriptRoot
$listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, $config.ServerPort)
$listener.Start()

Write-Host "Video automation server listening on http://localhost:$($config.ServerPort)"

try {
    while ($true) {
        $client = $listener.AcceptTcpClient()
        try {
            $stream = $client.GetStream()
            $request = Read-HttpRequest -Stream $stream
            if (-not $request) {
                continue
            }

            if ($request.Method -eq "GET" -and [string]::IsNullOrWhiteSpace($request.Path)) {
                $indexPath = Join-Path $config.UiPath "index.html"
                Send-TextResponse -Stream $stream -Body (Get-Content -LiteralPath $indexPath -Raw) -ContentType "text/html; charset=utf-8"
                continue
            }

            if ($request.Method -eq "GET" -and $request.Path -eq "api/health") {
                Send-JsonResponse -Stream $stream -Payload @{
                    status  = "ok"
                    service = "build-video"
                    time    = (Get-Date).ToUniversalTime().ToString("o")
                }
                continue
            }

            if ($request.Method -eq "POST" -and $request.Path -eq "api/build-video") {
                $body = if ($request.Body) { ConvertTo-HashtableRecursive -InputObject ($request.Body | ConvertFrom-Json) } else { @{} }
                $command = if ($body.Contains("command")) { $body["command"] } else { $null }
                $topic = if ($body.Contains("topic")) { $body["topic"] } else { $null }
                $stylePreset = if ($body.Contains("stylePreset")) { $body["stylePreset"] } else { $null }
                $sceneCount = if ($body.Contains("sceneCount")) { [int]$body["sceneCount"] } else { 0 }
                $voiceId = if ($body.Contains("voiceId")) { $body["voiceId"] } else { $null }
                $inputData = Resolve-BuildVideoInput -Command $command -Topic $topic -StylePreset $stylePreset -SceneCount $sceneCount -VoiceId $voiceId -Config $config
                $job = New-BuildVideoJobRecord -Config $config -InputData $inputData

                $rootPath = $PSScriptRoot
                Start-Job -ArgumentList $rootPath, $inputData.Topic, $inputData.StylePreset, $inputData.SceneCount, $inputData.VoiceId, $job.jobId -ScriptBlock {
                    param($jobRoot, $topic, $stylePreset, $sceneCount, $voiceId, $jobId)
                    Set-StrictMode -Version Latest
                    $ErrorActionPreference = "Stop"
                    Set-Location $jobRoot
                    . (Join-Path $jobRoot "modules\ImportModules.ps1")
                    $jobConfig = Get-VideoAutomationConfig -RootPath $jobRoot
                    $jobInput = Resolve-BuildVideoInput -Topic $topic -StylePreset $stylePreset -SceneCount $sceneCount -VoiceId $voiceId -Config $jobConfig
                    Invoke-BuildVideoPipeline -Config $jobConfig -InputData $jobInput -JobId $jobId | Out-Null
                } | Out-Null

                Send-JsonResponse -Stream $stream -StatusCode 202 -Payload @{
                    jobId   = $job.jobId
                    status  = "queued"
                    pollUrl = "$($config.PublicBaseUrl)/api/jobs/$($job.jobId)"
                }
                continue
            }

            if ($request.Method -eq "GET" -and $request.Path -match "^api/jobs/([^/]+)$") {
                $jobId = $Matches[1]
                $job = Get-BuildVideoJobRecord -Config $config -JobId $jobId
                if (-not $job) {
                    Send-JsonResponse -Stream $stream -StatusCode 404 -Payload @{ error = "Job not found." }
                    continue
                }

                Send-JsonResponse -Stream $stream -Payload (Get-PublicJobView -Config $config -Job $job)
                continue
            }

            if ($request.Method -eq "GET" -and $request.Path -match "^api/jobs/([^/]+)/artifacts/([^/]+)$") {
                $jobId = $Matches[1]
                $fileName = $Matches[2]
                $jobDir = Join-Path $config.JobsRoot $jobId
                $targetPath = Join-Path $jobDir $fileName
                if (-not (Test-Path -LiteralPath $targetPath)) {
                    Send-JsonResponse -Stream $stream -StatusCode 404 -Payload @{ error = "Artifact not found." }
                    continue
                }

                $bytes = [System.IO.File]::ReadAllBytes($targetPath)
                Send-HttpResponse -Stream $stream -StatusCode 200 -ContentType (Get-ContentTypeForFile -Path $targetPath) -BodyBytes $bytes -Headers @{
                    "Content-Disposition" = "inline; filename=$fileName"
                }
                continue
            }

            Send-JsonResponse -Stream $stream -StatusCode 404 -Payload @{ error = "Not found." }
        }
        catch {
            if ($stream) {
                Send-JsonResponse -Stream $stream -StatusCode 500 -Payload @{ error = $_.Exception.Message }
            }
        }
        finally {
            if ($stream) {
                $stream.Dispose()
            }
            $client.Close()
        }
    }
}
finally {
    $listener.Stop()
}
