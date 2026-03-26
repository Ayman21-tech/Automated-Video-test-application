Set-StrictMode -Version Latest

function Ensure-Directory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }

    return $Path
}

function ConvertTo-HashtableRecursive {
    param(
        [Parameter(ValueFromPipeline = $true)]
        $InputObject
    )

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        $map = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $map[$key] = ConvertTo-HashtableRecursive -InputObject $InputObject[$key]
        }
        return $map
    }

    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $items = @()
        foreach ($item in $InputObject) {
            $items += ,(ConvertTo-HashtableRecursive -InputObject $item)
        }
        return $items
    }

    if ($InputObject -is [psobject]) {
        $map = [ordered]@{}
        foreach ($property in $InputObject.PSObject.Properties) {
            $map[$property.Name] = ConvertTo-HashtableRecursive -InputObject $property.Value
        }
        return $map
    }

    return $InputObject
}

function Write-JsonFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        $Data
    )

    Ensure-Directory -Path (Split-Path -Parent $Path) | Out-Null
    $json = $Data | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($Path, $json, [System.Text.Encoding]::UTF8)
}

function Read-JsonFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        $Default = $null
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return $Default
    }

    $content = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($content)) {
        return $Default
    }

    $parsed = $content | ConvertFrom-Json
    return ConvertTo-HashtableRecursive -InputObject $parsed
}

function Get-StringHash {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Value)
        $hashBytes = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hashBytes)).Replace("-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Get-SafeSlug {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Value
    )

    $slug = ($Value.ToLowerInvariant() -replace "[^a-z0-9]+", "-").Trim("-")
    if ([string]::IsNullOrWhiteSpace($slug)) {
        return "topic"
    }

    return $slug.Substring(0, [Math]::Min(60, $slug.Length))
}

function New-JobIdentifier {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Topic
    )

    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddHHmmss")
    $suffix = (Get-StringHash -Value $Topic).Substring(0, 8)
    return "$stamp-$suffix"
}

function Add-Seconds {
    param(
        [Parameter(Mandatory = $true)]
        [double]$Seconds
    )

    Start-Sleep -Milliseconds ([Math]::Round($Seconds * 1000))
}

function Invoke-WithRetry {
    param(
        [Parameter(Mandatory = $true)]
        [scriptblock]$Operation,
        [string]$Label = "operation",
        [int]$RetryCount = 2,
        [double]$DelaySeconds = 2
    )

    $attempt = 0
    while ($true) {
        try {
            return & $Operation
        }
        catch {
            if ($attempt -ge $RetryCount) {
                throw
            }

            $attempt += 1
            Add-Seconds -Seconds ($DelaySeconds * $attempt)
        }
    }
}

function Write-LogLine {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Level,
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [hashtable]$Meta = @{}
    )

    Ensure-Directory -Path (Split-Path -Parent $Path) | Out-Null
    $record = [ordered]@{
        timestamp = (Get-Date).ToUniversalTime().ToString("o")
        level     = $Level
        message   = $Message
        meta      = $Meta
    }

    Add-Content -LiteralPath $Path -Value (($record | ConvertTo-Json -Depth 8) + [Environment]::NewLine)
}

function Invoke-CommandCapture {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$WorkingDirectory = (Get-Location).Path,
        [switch]$IgnoreExitCode
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    foreach ($argument in $Arguments) {
        [void]$psi.ArgumentList.Add($argument)
    }
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    [void]$process.Start()
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    if (-not $IgnoreExitCode -and $process.ExitCode -ne 0) {
        throw "Command failed: $FilePath $($Arguments -join ' ')`n$stderr"
    }

    return [ordered]@{
        ExitCode = $process.ExitCode
        StdOut   = $stdout
        StdErr   = $stderr
    }
}

function Invoke-JsonApi {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Method,
        [Parameter(Mandatory = $true)]
        [string]$Uri,
        $Body = $null,
        [hashtable]$Headers = @{},
        [int]$TimeoutSeconds = 180
    )

    $params = @{
        Method      = $Method
        Uri         = $Uri
        Headers     = $Headers
        TimeoutSec  = $TimeoutSeconds
        ErrorAction = "Stop"
    }

    if ($null -ne $Body) {
        $params.ContentType = "application/json"
        $params.Body = ($Body | ConvertTo-Json -Depth 25 -Compress)
    }

    return Invoke-RestMethod @params
}

function Invoke-BinaryDownload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Uri,
        [Parameter(Mandatory = $true)]
        [string]$OutFile,
        [hashtable]$Headers = @{},
        [int]$TimeoutSeconds = 300
    )

    Ensure-Directory -Path (Split-Path -Parent $OutFile) | Out-Null
    Invoke-WebRequest -Uri $Uri -Headers $Headers -OutFile $OutFile -TimeoutSec $TimeoutSeconds -ErrorAction Stop | Out-Null
    return $OutFile
}

function Test-ExternalCommand {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Command
    )

    try {
        $null = Get-Command -Name $Command -ErrorAction Stop
        return $true
    }
    catch {
        return $false
    }
}

function Get-MediaDurationSeconds {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }

    if (-not (Test-ExternalCommand -Command $Config.FfprobePath)) {
        return $null
    }

    $result = Invoke-CommandCapture -FilePath $Config.FfprobePath -Arguments @(
        "-v", "error",
        "-show_entries", "format=duration",
        "-of", "default=noprint_wrappers=1:nokey=1",
        $Path
    ) -IgnoreExitCode

    $value = $result.StdOut.Trim()
    if ([string]::IsNullOrWhiteSpace($value)) {
        return $null
    }

    return [double]$value
}

function Get-EstimatedSpeechDurationSeconds {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $wordCount = ([regex]::Matches($Text, "\b[\w'-]+\b")).Count
    if ($wordCount -le 0) {
        return 3
    }

    return [Math]::Max(6, [Math]::Round(($wordCount / 2.7), 2))
}

function Format-SrtTimestamp {
    param(
        [Parameter(Mandatory = $true)]
        [double]$Seconds
    )

    $safeSeconds = [Math]::Max(0, $Seconds)
    $time = [TimeSpan]::FromSeconds($safeSeconds)
    return "{0:00}:{1:00}:{2:00},{3:000}" -f $time.Hours, $time.Minutes, $time.Seconds, $time.Milliseconds
}

function Convert-FileToDataUri {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$MimeType
    )

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $encoded = [Convert]::ToBase64String($bytes)
    return "data:$MimeType;base64,$encoded"
}

function Convert-PathForFfmpegFilter {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $normalized = $Path.Replace("\", "/")
    $normalized = $normalized.Replace(":", "\:")
    return $normalized.Replace("'", "\'")
}

Export-ModuleMember -Function Ensure-Directory, ConvertTo-HashtableRecursive, Write-JsonFile, Read-JsonFile, Get-StringHash, Get-SafeSlug, New-JobIdentifier, Add-Seconds, Invoke-WithRetry, Write-LogLine, Invoke-CommandCapture, Invoke-JsonApi, Invoke-BinaryDownload, Test-ExternalCommand, Get-MediaDurationSeconds, Get-EstimatedSpeechDurationSeconds, Format-SrtTimestamp, Convert-FileToDataUri, Convert-PathForFfmpegFilter
