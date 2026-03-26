# Automated Video Test Application

PowerShell-first prototype for `/build_video "TOPIC"` short-form video automation.

## What it does

- Accepts `/build_video "topic"` input from CLI or browser UI
- Generates a JSON video plan with Gemini or a local fallback
- Produces narration with ElevenLabs or an offline placeholder audio track
- Generates scene images with Leonardo or a local poster renderer
- Converts scene images into motion clips with Runway or local FFmpeg animation
- Composes a vertical video with subtitles, background music, and metadata
- Persists every job under `storage/jobs/<jobId>`

## Repo layout

- `build_video.ps1`
  Direct pipeline runner
- `server.ps1`
  Local API server and browser UI host
- `modules/`
  Modular services for planning, voice, images, motion, subtitles, composition, metadata, and job storage
- `ui/index.html`
  Command console that accepts `/build_video "topic"`
- `storage/jobs/`
  Generated job artifacts

## Environment

Copy `.env.example` to `.env.local` and fill in any providers you want to enable:

```powershell
Copy-Item .env.example .env.local
```

Optional provider keys:

- `GEMINI_API_KEY`
- `ELEVENLABS_API_KEY`
- `LEONARDO_API_KEY`
- `RUNWAY_API_KEY`

Tooling:

- `ffmpeg` and `ffprobe` on `PATH` or configured via `FFMPEG_PATH` / `FFPROBE_PATH`

## Run the browser UI

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\server.ps1
```

Open:

- `http://localhost:8080`

API endpoints:

- `GET /api/health`
- `POST /api/build-video`
- `GET /api/jobs/{jobId}`
- `GET /api/jobs/{jobId}/artifacts/{fileName}`

Example API body:

```json
{
  "command": "/build_video \"Why octopuses feel almost alien\"",
  "stylePreset": "cinematic",
  "sceneCount": 6
}
```

## Run from CLI

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build_video.ps1 -Command '/build_video "Why octopuses feel almost alien"'
```

Dry run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\build_video.ps1 -Topic "Why octopuses feel almost alien" -DryRun -AsJson
```

## Notes

- Final `final_video.mp4` creation requires `ffmpeg`.
- Without external API keys, the prototype falls back to local planning, placeholder narration audio, and locally rendered posters.
- If a scene render fails, the pipeline logs the error, skips the scene, and keeps going unless every scene fails.
