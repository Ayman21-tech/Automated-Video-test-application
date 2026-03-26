Set-StrictMode -Version Latest

function New-VideoMetadata {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Plan,
        [Parameter(Mandatory = $true)]
        [string]$Topic
    )

    $topicWords = ($Topic -replace "[^A-Za-z0-9\s]", "").Split(" ", [System.StringSplitOptions]::RemoveEmptyEntries)
    $topicTags = $topicWords | Select-Object -First 3 | ForEach-Object { "#" + $_.ToLowerInvariant() }
    $hashtags = @("#shorts", "#tiktok", "#viralvideo") + $topicTags
    $hashtags = $hashtags | Select-Object -Unique

    return [ordered]@{
        title       = $Plan.title
        description = "A fast-paced short about $Topic.`n`n$($Plan.script)"
        hashtags    = $hashtags
    }
}

Export-ModuleMember -Function New-VideoMetadata
