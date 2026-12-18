# AutoFrame

**Record once. It comes out looking edited.** A free, local, no-account screen recorder for macOS that captures high-frame-rate raw footage *plus* cursor telemetry, then renders it with a camera that automatically zooms into what you're doing — smooth cursor, click pulses, studio backdrop, vertical exports.

The open-source answer to paying a monthly subscription for a screen recorder that adds automatic zooms.

> **Status: v0.1 prototype.** The capture app builds clean; the renderer is verified on synthetic fixtures (`render/tools/make_fixture.py`) but hasn't been run end-to-end on a real screen recording yet.

## What it does

- **High-frame-rate capture** — ScreenCaptureKit at a 30 / 60 / 120 fps minimum frame interval (the actual rate is capped by your display's refresh rate), with HEVC, H.264 or ProRes 422 output and system audio.
- **Cursor telemetry** — records pointer position at ~60 Hz plus clicks/scrolls to `events.jsonl`. No keystrokes, no key codes, no text. Captured with the system cursor hidden, so the renderer draws its own.
- **Automatic camera** — finds dwells (cursor stays put ≥ 0.45 s) and click clusters, zooms 1.25–2×, and moves there with a critically damped spring so it glides instead of cutting. Crop is always clamped inside the frame — no edges, no black bars.
- **Studio finish** — rounded corners, soft shadow, gradient backdrop, scaled cursor with white outline and shadow, expanding click rings.
- **Any aspect** — render the same recording as 16:9, 4:5, 9:16, 1:1, or source resolution.
- **Private and local** — no account, no network, no telemetry. Two files: the capture app (Swift) and the renderer (Python + ffmpeg).

## Quick start

Requirements: macOS 13+, Swift 5.9+ (Command Line Tools are enough), Python 3.10+ with `numpy` and `pillow`, and `ffmpeg` on your PATH.

### 1. Build the capture app

```bash
./scripts/bundle-app.sh
open dist/AutoFrame.app
```

A `record.circle` icon appears in the menu bar. On first launch macOS will ask for:

- **Screen Recording** (needed to capture)
- **Accessibility** (needed for click/scroll telemetry and the ⌘⇧R hotkey; dwell-based zooms work without it)

Both live under System Settings → Privacy & Security. The menu has shortcuts to both panes.

### 2. Record

Pick frame rate (30 / 60 / 120 fps) and codec (HEVC / H.264 / ProRes 422) from the menu, then hit **⌘⇧R** or click *Start Recording*. Recording saves to `~/Movies/AutoFrame/rec-YYYYMMDD-HHmmss/` with:

```
video.mp4      (or video.mov for ProRes)
events.jsonl   cursor + click telemetry
meta.json      display geometry, fps, duration, frame count, drops
```

Stop with ⌘⇧R again — Finder opens the recording folder.

Headless capture, same engine, no UI:

```bash
capture/.build/release/AutoFrame --seconds 8 --fps 120 --codec hevc --out ~/Movies/AutoFrame
```

### 3. Render with auto-zoom

```bash
cd render
python3 -m autoframe_render ~/Movies/AutoFrame/rec-20261218-093012 -o ~/Desktop/demo.mp4
```

```bash
# vertical for Shorts/Reels/TikTok
python3 -m autoframe_render <recording> --aspect 9:16 -o vertical.mp4
# different backdrop / tighter zoom / inspect the camera plan
python3 -m autoframe_render <recording> --background dusk --zoom 1.8 --dump-camera camera.json
```

Useful flags: `--aspect 16:9|4:5|9:16|1:1|source`, `--fps 60`, `--zoom 2.0` (1.0 disables zooms), `--background aurora|dusk|ocean|slate|paper|none`, `--padding 0.045`, `--radius 0.024`, `--crf 17`, `--encoder libx264|libx265`. `python3 -m autoframe_render --help` lists everything.

### Try the renderer without recording anything

```bash
python3 render/tools/make_fixture.py /tmp/af-demo
cd render && python3 -m autoframe_render /tmp/af-demo -o /tmp/af-demo/out.mp4
```

## How the auto-zoom works

1. **Capture** — `ScreenCaptureKit` streams the main display at native pixel size, no system cursor, audio on. `AVAssetWriter` writes frames as they arrive; `events.jsonl` gets cursor samples (60 Hz timer) and clicks/scrolls (a listen-only `CGEventTap`). `meta.json` stores the wall-clock offset between the first video frame and the event clock.
2. **Plan** (`render/autoframe_render/camera.py`) — samples the cursor at 30 Hz, finds dwells and clicks, merges candidates that are close in time and space, and picks a zoom per moment: large enough to keep the activity plus margin inside the crop, capped by `--zoom`. Every crop is clamped inside the base rect.
3. **Camera track** — a critically damped spring (ω = 11 rad/s, ζ = 1) eases the camera toward each target: ~0.5 s to settle, no overshoot, pre-roll 0.3 s before the moment starts. One sample per output frame.
4. **Compose** (`compose.py`) — each frame is one subpixel LANCZOS crop-and-scale (`Image.resize(box=...)`), pasted onto a pre-rendered backdrop (gradient + shadow + rounded mask), then the cursor sprite and click rings are drawn on top in source coordinates mapped through the current camera.
5. **Encode** — composited RGB frames are piped to ffmpeg (`libx264` default, CRF 17, `+faststart`), with the original audio muxed back in.

Everything after capture is deterministic: same recording + flags → same output. Tweak `camera.py` constants and re-render in seconds.

## Repo layout

```
capture/                 Swift package (menu bar app + headless CLI)
  Sources/AutoFrame/
    CaptureEngine.swift      ScreenCaptureKit stream (main display, audio, no cursor)
    Recorder.swift           AVAssetWriter (HEVC / H.264 / ProRes, AAC audio, drop counting)
    EventLogger.swift        cursor samples + click/scroll event tap
    RecordingController.swift folders, permissions, meta.json, start/stop
    AppDelegate.swift        menu bar UI + ⌘⇧R + live timer
    main.swift               entry point, --headless capture mode
render/                  Python auto-zoom renderer
  autoframe_render/camera.py     events -> zoom plan -> spring camera track
  autoframe_render/compose.py    backdrop, cursor sprite, click rings, per-frame compositor
  autoframe_render/render.py     CLI: ffmpeg pipes, flags
  tests/test_camera.py           pure-math checks for the camera
  tools/make_fixture.py          synthetic recording generator (lavfi)
scripts/bundle-app.sh    builds + ad-hoc signs dist/AutoFrame.app
docs/RECORDING-FORMAT.md recording folder + telemetry format
```

## Known limits / roadmap

- Python CPU renderer does ~8–15 fps at 1080p; use `--fps 30` for quick previews. A Metal/GPU compositor is the next big step.
- Main display only, display capture only (window capture, multi-display not yet).
- No timeline UI, trimming, silence-cut or captions yet — the plan is whisper-based dead-air cuts and auto-captions reusing the same telemetry pipeline. For now the camera plan is JSON (`--dump-camera`).
- The app is ad-hoc signed, not notarized. First open may need right-click → Open, or `xattr -dr com.apple.quarantine dist/AutoFrame.app`.
- HEVC at 120 fps on a 5K display is a lot of data — watch `droppedFrames` in `meta.json`; drop to 60 fps / H.264 if it's non-zero.
