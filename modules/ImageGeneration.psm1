Set-StrictMode -Version Latest

function Save-LocalScenePoster {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$Scene,
        [Parameter(Mandatory = $true)]
        [string]$Topic,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath
    )

    Add-Type -AssemblyName System.Drawing
    $width = $Config.DefaultWidth
    $height = $Config.DefaultHeight
    $bitmap = New-Object System.Drawing.Bitmap $width, $height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

        $rect = New-Object System.Drawing.Rectangle 0, 0, $width, $height
        $seed = [Math]::Abs(($Topic + "|" + $Scene.scene_id).GetHashCode())
        $colorA = [System.Drawing.Color]::FromArgb(255, 20 + ($seed % 60), 24 + (($seed / 7) % 80), 35 + (($seed / 13) % 90))
        $colorB = [System.Drawing.Color]::FromArgb(255, 140 + (($seed / 5) % 90), 40 + (($seed / 11) % 60), 30 + (($seed / 17) % 70))
        $gradient = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, $colorA, $colorB, 55
        $graphics.FillRectangle($gradient, $rect)

        $overlayBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(48, 255, 255, 255))
        $graphics.FillEllipse($overlayBrush, -120, 150, 560, 560)
        $graphics.FillEllipse($overlayBrush, 520, 980, 520, 520)

        $panelBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(118, 10, 10, 14))
        $graphics.FillRectangle($panelBrush, 72, 1200, 936, 520)

        $titleFont = New-Object System.Drawing.Font("Segoe UI Semibold", 44, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $bodyFont = New-Object System.Drawing.Font("Segoe UI", 24, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        $sceneFont = New-Object System.Drawing.Font("Segoe UI", 20, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $whiteBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
        $accentBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 255, 205, 86))

        $graphics.DrawString($Topic, $titleFont, $whiteBrush, (New-Object System.Drawing.RectangleF 80, 150, 900, 320))
        $graphics.DrawString("SCENE $($Scene.scene_id)", $sceneFont, $accentBrush, (New-Object System.Drawing.PointF 90, 1240))
        $graphics.DrawString([string]$Scene.text, $bodyFont, $whiteBrush, (New-Object System.Drawing.RectangleF 90, 1290, 880, 360))
        $graphics.DrawString([string]$Scene.image_prompt, $sceneFont, $accentBrush, (New-Object System.Drawing.RectangleF 90, 1650, 880, 180))

        Ensure-Directory -Path (Split-Path -Parent $OutputPath) | Out-Null
        $bitmap.Save($OutputPath, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }

    return $OutputPath
}

function Save-LeonardoSceneImage {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$Scene,
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,
        [Parameter(Mandatory = $true)]
        [string]$StylePreset
    )

    $headers = @{ Authorization = "Bearer $($Config.LeonardoApiKey)" }
    $prompt = "$($Scene.image_prompt). Preserve a consistent visual identity across scenes. Style preset: $StylePreset."
    $createBody = [ordered]@{
        height      = 1472
        width       = 832
        modelId     = $Config.LeonardoModelId
        num_images  = 1
        prompt      = $prompt
        presetStyle = "CINEMATIC"
    }

    $createResponse = Invoke-WithRetry -Label "leonardo-image-create" -RetryCount $Config.MaxRetries -Operation {
        Invoke-JsonApi -Method "Post" -Uri "https://cloud.leonardo.ai/api/rest/v1/generations" -Headers $headers -Body $createBody -TimeoutSeconds 180
    }

    $generationId = $createResponse.sdGenerationJob.generationId
    if (-not $generationId) {
        throw "Leonardo did not return a generationId."
    }

    $imageUrl = $null
    for ($attempt = 0; $attempt -lt 30; $attempt += 1) {
        Add-Seconds -Seconds 4
        $statusResponse = Invoke-JsonApi -Method "Get" -Uri "https://cloud.leonardo.ai/api/rest/v1/generations/$generationId" -Headers $headers -TimeoutSeconds 120
        $generation = $statusResponse.generations_by_pk
        if ($generation.generated_images) {
            $imageUrl = $generation.generated_images[0].url
            break
        }
    }

    if (-not $imageUrl) {
        throw "Leonardo image generation timed out."
    }

    Invoke-BinaryDownload -Uri $imageUrl -OutFile $OutputPath | Out-Null
    return $OutputPath
}

function New-SceneImages {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$Plan,
        [Parameter(Mandatory = $true)]
        [string]$Topic,
        [Parameter(Mandatory = $true)]
        [string]$OutputDirectory,
        [Parameter(Mandatory = $true)]
        [string]$StylePreset
    )

    $results = @()
    $cacheDir = Ensure-Directory -Path (Join-Path $Config.CacheRoot "images")
    foreach ($scene in $Plan.scenes) {
        $sceneMap = ConvertTo-HashtableRecursive -InputObject $scene
        $targetPath = Join-Path $OutputDirectory ("scene_{0}.png" -f $sceneMap.scene_id)
        $cacheKey = Get-StringHash -Value ("image|" + $StylePreset + "|" + $sceneMap.image_prompt)
        $cachedPath = Join-Path $cacheDir "$cacheKey.png"

        if (Test-Path -LiteralPath $cachedPath) {
            Copy-Item -LiteralPath $cachedPath -Destination $targetPath -Force
            $results += [ordered]@{
                scene_id = $sceneMap.scene_id
                path     = $targetPath
                provider = "cache"
            }
            continue
        }

        $provider = "local-poster"
        $imagePath = Invoke-WithRetry -Label "scene-image-$($sceneMap.scene_id)" -RetryCount $Config.MaxRetries -Operation {
            if ($Config.LeonardoApiKey) {
                try {
                    $provider = "leonardo"
                    return Save-LeonardoSceneImage -Config $Config -Scene $sceneMap -OutputPath $targetPath -StylePreset $StylePreset
                }
                catch {
                    $provider = "local-poster"
                    return Save-LocalScenePoster -Config $Config -Scene $sceneMap -Topic $Topic -OutputPath $targetPath
                }
            }

            return Save-LocalScenePoster -Config $Config -Scene $sceneMap -Topic $Topic -OutputPath $targetPath
        }

        Copy-Item -LiteralPath $imagePath -Destination $cachedPath -Force
        $results += [ordered]@{
            scene_id = $sceneMap.scene_id
            path     = $imagePath
            provider = $provider
        }
    }

    return $results
}

Export-ModuleMember -Function New-SceneImages
