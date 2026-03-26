Set-StrictMode -Version Latest

function Get-StylePromptFlavor {
    param(
        [Parameter(Mandatory = $true)]
        [string]$StylePreset
    )

    switch ($StylePreset) {
        "dark" { return "dark high-contrast lighting, moody shadows, tension-building composition" }
        "educational" { return "clean educational visuals, crisp lighting, intelligent composition, modern infographic energy" }
        "horror" { return "ominous cinematic atmosphere, eerie framing, unsettling detail, dramatic shadows" }
        default { return "cinematic vertical frame, premium lighting, highly detailed, viral short-form energy" }
    }
}

function Get-LocalVideoPlan {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Topic,
        [Parameter(Mandatory = $true)]
        [string]$StylePreset,
        [Parameter(Mandatory = $true)]
        [int]$SceneCount
    )

    $styleFlavor = Get-StylePromptFlavor -StylePreset $StylePreset
    $sceneTemplates = @(
        "Everyone thinks they understand {0}, but the first detail changes everything.",
        "Here is the part about {0} that most people miss on the first pass.",
        "Once you zoom out, {0} stops feeling random and starts looking inevitable.",
        "That shift matters because it quietly changes how people react, build, or decide.",
        "The wild part is that one overlooked factor keeps making {0} even more powerful.",
        "So if you want the real takeaway, watch for the moment where {0} flips from obvious to surprising.",
        "That is why {0} keeps pulling attention even when people think the story is finished.",
        "And that final twist is exactly what makes {0} so hard to ignore."
    )

    $scenes = @()
    for ($index = 0; $index -lt $SceneCount; $index += 1) {
        $template = $sceneTemplates[$index]
        if (-not $template) {
            $template = $sceneTemplates[$sceneTemplates.Count - 1]
        }

        $text = [string]::Format($template, $Topic)
        $scenes += [ordered]@{
            scene_id     = $index + 1
            text         = $text
            image_prompt = "$styleFlavor, focused on $Topic, scene $($index + 1), cinematic storytelling, consistent visual identity, ultra detailed"
            video_prompt = "Subtle camera push, layered parallax, kinetic movement tied to: $text, vertical short-form pacing"
        }
    }

    return [ordered]@{
        title  = "The Real Story Behind $Topic"
        script = ($scenes | ForEach-Object { $_.text }) -join " "
        scenes = $scenes
    }
}

function Normalize-GeneratedPlan {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Plan,
        [Parameter(Mandatory = $true)]
        [int]$SceneCount
    )

    if (-not $Plan.title -or -not $Plan.script -or -not $Plan.scenes) {
        throw "Generated plan is missing required fields."
    }

    $scenes = @()
    foreach ($scene in $Plan.scenes) {
        $sceneMap = ConvertTo-HashtableRecursive -InputObject $scene
        if (-not $sceneMap.text -or -not $sceneMap.image_prompt -or -not $sceneMap.video_prompt) {
            continue
        }

        $scenes += [ordered]@{
            scene_id     = if ($sceneMap.scene_id) { [int]$sceneMap.scene_id } else { $scenes.Count + 1 }
            text         = [string]$sceneMap.text
            image_prompt = [string]$sceneMap.image_prompt
            video_prompt = [string]$sceneMap.video_prompt
        }
    }

    if ($scenes.Count -lt 5) {
        throw "Generated plan did not include enough valid scenes."
    }

    if ($scenes.Count -gt $SceneCount) {
        $scenes = @($scenes | Select-Object -First $SceneCount)
    }

    return [ordered]@{
        title  = [string]$Plan.title
        script = [string]$Plan.script
        scenes = $scenes
    }
}

function Invoke-GeminiVideoPlan {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Config,
        [Parameter(Mandatory = $true)]
        [hashtable]$InputData
    )

    if ([string]::IsNullOrWhiteSpace($Config.GeminiApiKey)) {
        return [ordered]@{
            provider = "local-template"
            plan     = Get-LocalVideoPlan -Topic $InputData.Topic -StylePreset $InputData.StylePreset -SceneCount $InputData.SceneCount
        }
    }

    $responseSchema = [ordered]@{
        type       = "OBJECT"
        required   = @("title", "script", "scenes")
        properties = [ordered]@{
            title  = @{ type = "STRING" }
            script = @{ type = "STRING" }
            scenes = @{
                type     = "ARRAY"
                minItems = 5
                maxItems = 10
                items    = @{
                    type       = "OBJECT"
                    required   = @("scene_id", "text", "image_prompt", "video_prompt")
                    properties = @{
                        scene_id     = @{ type = "INTEGER" }
                        text         = @{ type = "STRING" }
                        image_prompt = @{ type = "STRING" }
                        video_prompt = @{ type = "STRING" }
                    }
                }
            }
        }
    }

    $prompt = @"
You are building a short-form vertical video plan.
Topic: "$($InputData.Topic)"
Style preset: "$($InputData.StylePreset)"
Target scene count: $($InputData.SceneCount)

Rules:
- Create a 30-60 second short.
- The first scene must contain a hook that lands within 2 seconds.
- Maintain fast pacing, curiosity, and tight wording.
- Produce between 5 and 10 scenes.
- Every scene must have:
  - narration text
  - a cinematic image prompt
  - a motion-focused video prompt
- Keep the image prompts visually consistent across scenes.
- Return JSON only.
"@

    $body = [ordered]@{
        contents = @(
            @{
                role  = "user"
                parts = @(
                    @{
                        text = $prompt
                    }
                )
            }
        )
        generationConfig = [ordered]@{
            temperature      = 0.9
            responseMimeType = "application/json"
            responseSchema   = $responseSchema
        }
    }

    $uri = "https://generativelanguage.googleapis.com/v1beta/models/$($Config.GeminiModel):generateContent?key=$($Config.GeminiApiKey)"
    $response = Invoke-WithRetry -Label "gemini-plan" -RetryCount $Config.MaxRetries -Operation {
        Invoke-JsonApi -Method "Post" -Uri $uri -Body $body -TimeoutSeconds 120
    }

    $textPayload = $response.candidates[0].content.parts[0].text
    if ([string]::IsNullOrWhiteSpace($textPayload)) {
        throw "Gemini returned an empty payload."
    }

    $plan = ConvertTo-HashtableRecursive -InputObject ($textPayload | ConvertFrom-Json)
    return [ordered]@{
        provider = "gemini"
        plan     = Normalize-GeneratedPlan -Plan $plan -SceneCount $InputData.SceneCount
    }
}

Export-ModuleMember -Function Invoke-GeminiVideoPlan
