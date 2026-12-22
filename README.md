<div align="center">

# AutoFrame

**Record once. It comes out looking edited.**

A free, local, open-source macOS screen recorder that captures high-frame-rate footage *plus* cursor telemetry — then renders it with a camera that automatically zooms into what you're doing.

[![CI](https://github.com/Sollama123/autoframe/actions/workflows/ci.yml/badge.svg)](https://github.com/Sollama123/autoframe/actions/workflows/ci.yml)
[![Website](https://img.shields.io/badge/website-sollama123.github.io%2Fautoframe-8f90ff.svg)](https://sollama123.github.io/autoframe/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-black.svg)](#quick-start)
[![Python](https://img.shields.io/badge/python-3.10%2B-3776ab.svg)](#render-with-auto-zoom)
[![Status](https://img.shields.io/badge/status-v1.0.0%20stable-brightgreen.svg)](#status--roadmap)

![AutoFrame auto-zoom demo](docs/hero.gif)

<sub>Synthetic demo screen rendered by AutoFrame (`render/tools/make_demo.py`) — auto-zoom, spring-smoothed camera, scaled cursor, click rings and backdrop are all produced by the renderer from `events.jsonl`.</sub>

</div>

---

## Why

Screen Studio-style auto-zoom recordings normally mean a monthly subscription and a cloud account, and you only get the finished video — not the footage or the data behind it.

AutoFrame is the open version of that idea:

- **Free, MIT-licensed, no account, no telemetry, no network.** Two parts: a Swift menu-bar capture app and a Python renderer.
- **Records *raw* footage + telemetry**, not a pre-baked edit. You keep the high-fps source, the cursor path, and the zoom plan (`--dump-camera`).
- **Editable by re-running.** Auto-zoom is a deterministic function of the recording and a few flags — tweak a constant or a flag and re-render. Or drop the JSON into your own pipeline.
- **Yours to fork.** A compact Swift and Python codebase with tests and fixture generators. No Electron, no framework.

## What it does

| | |
|---|---|
| 🎥 **High-frame-rate capture** | ScreenCaptureKit at up to 30 / 60 / 120 fps, HEVC · H.264 · ProRes 422, system audio, main display, captured at the panel's full backing-store resolution (e.g. 2940×1912 on a 1470×956 pt Retina display). Frames arrive as the screen updates, so the source is variable-frame-rate — details under [Status & roadmap](#status--roadmap). |
| 🖱️ **Cursor telemetry** | Pointer sampled at ~60 Hz + clicks and scrolls via a listen-only `CGEventTap` → `events.jsonl`. No keystrokes, no key codes, no text. The system cursor is hidden in the video and the renderer draws its own. |
| 🎯 **Automatic camera** | Finds dwells (cursor parked ≥ 0.45 s) and click clusters, zooms 1.25–2×, and glides there with a critically damped spring (ω = 11 rad/s, ζ = 1, 0.30 s pre-roll). The crop is a sliding window always clamped inside the frame — vertical and square exports *follow the activity*, no black bars. |
| ✨ **Studio finish** | Rounded corners, soft shadow, gradient backdrop (5 presets + full-bleed), scaled cursor sprite with white outline and shadow, expanding click rings. |
| 📐 **Any aspect** | Render the same recording as `16:9`, `4:5`, `9:16`, `1:1` or `source`, at any fps. |
| 🧪 **Tested offline** | 52 tests that need no screen: pure-math camera tests, synthetic fixture generators, capture tests that write synthesized frames + audio through the real recorder (H.264 / HEVC / ProRes), and popover tests that render the panel offscreen (light + dark, idle + recording). |

## Comparison

|  | AutoFrame | Screen Studio |
|---|---|---|
| Price | Free (MIT) | Subscription |
| Source code | Open, forkable | Closed |
| Runs locally / offline | Always | Yes (cloud only for sharing) |
| Raw footage + cursor telemetry you can reuse | ✅ `video.mp4` + `events.jsonl` + `meta.json` | Finished export only |
| Scriptable / headless render | ✅ one CLI command | App UI only |
| Frame-rate settings up to 120 fps, HEVC / H.264 / ProRes | ✅ (H.264 at 60 fps verified on real hardware; other modes covered by offline tests) | ✅ |
| Timeline editor, mic/face cam, captions, motion blur | ❌ roadmap | ✅ |

AutoFrame is not trying to clone the whole editor — it's the capture + auto-zoom + studio-frame core, open and scriptable.

## Try it in 30 seconds (no screen recording needed)

Requires Python 3.10+, `numpy`, `pillow`, and `ffmpeg` on your PATH.

```bash
git clone https://github.com/Sollama123/autoframe.git && cd autoframe/render
pip install numpy pillow                       # if you don't have them

python tools/make_demo.py /tmp/af-demo        # synthetic 7 s "app screen" recording
python -m autoframe_render /tmp/af-demo -o /tmp/af-demo/out.mp4
open /tmp/af-demo/out.mp4
```

You should get a 1080p60 auto-zoomed render of the mock app screen above, with three zooms planned around the cursor's dwells and clicks.

## Quick start

Requirements: macOS 13+, Swift 5.9+ (Command Line Tools are enough), Python 3.10+ with `numpy` and `pillow`, and `ffmpeg` on your PATH.

### 1. Build the capture app

```bash
./scripts/bundle-app.sh
open dist/AutoFrame.app
```

A `record.circle` icon appears in the menu bar. Click it to open the recording panel (right-click for a tiny menu with *Quit*). On first launch macOS will ask for:

- **Screen Recording** — needed to capture.
- **Accessibility** — adds click/scroll telemetry and the global ⌘⇧R hotkey. Dwell-based zooms still work without it; the panel links straight to both settings panes when a permission is missing.

> The app is ad-hoc signed, not notarized. If macOS blocks the first open, right-click → Open, or `xattr -dr com.apple.quarantine dist/AutoFrame.app`.

### 2. Record

Open the panel from the menu-bar icon. Pick frame rate (30 / 60 / 120 fps) and codec (HEVC / H.264 / ProRes 422), then press **Start Recording** — or hit **⌘⇧R** from any app. Stop with the button or **⌘⇧R** again; Finder reveals the recording folder. The panel also shows live permission status, your three most recent recordings (click one to reveal it in Finder) and a shortcut to the recordings folder. Frame rate and codec are locked while recording. The panel is styled after the website (`site/styles.css`): near-black with indigo / violet glows and a faint dot grid in dark mode, warm paper in light mode, the site's logo mark and gradient pill buttons.

```
~/Movies/AutoFrame/rec-YYYYMMDD-HHmmss/
  video.mp4      HEVC / H.264   (video.mov for ProRes)
  events.jsonl   cursor + click telemetry
  meta.json      display geometry, fps, duration, frame count, drops
```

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
# vertical for Shorts / Reels / TikTok
python3 -m autoframe_render <recording> --aspect 9:16 -o vertical.mp4
# different backdrop, tighter zoom, and inspect the camera plan
python3 -m autoframe_render <recording> --background dusk --zoom 1.8 --dump-camera camera.json
# no auto-zoom, just re-frame with the backdrop
python3 -m autoframe_render <recording> --zoom 1.0 --aspect 4:5
```

### Renderer flags

| Flag | Default | What it does |
|---|---|---|
| `--aspect` | `16:9` | `16:9`, `4:5`, `9:16`, `1:1`, `source` |
| `--fps` | `60` | Output frame rate |
| `--zoom` | `2.0` | Maximum zoom factor (`1.0` disables zooms) |
| `--background` | `aurora` | `aurora`, `dusk`, `ocean`, `slate`, `paper`, `none` (full-bleed) |
| `--padding` | `0.045` | Backdrop padding, fraction of the short side |
| `--radius` | `0.024` | Corner radius, fraction of the short side |
| `--crf` / `--preset` | `17` / `veryfast` | x264 / x265 quality & speed |
| `--encoder` | `libx264` | `libx264` or `libx265` (HEVC, tagged `hvc1`) |
| `--dump-camera` | — | Write the zoom plan + camera samples as JSON |
| `--quiet` | off | No per-second progress output |

## How it works

```
ScreenCaptureKit ──► video.mp4 ──────────────────────────────────────────────┐
        │                                                                    ▼
        ├──► events.jsonl (cursor + clicks) ──► camera plan ──► spring ──► compose ──► ffmpeg ──► out.mp4
        └──► meta.json (geometry, fps, timing) ──┘
```

1. **Capture** — `ScreenCaptureKit` streams the main display at native pixel size with `showsCursor = false` and audio on. `AVAssetWriter` writes frames as they arrive; `events.jsonl` gets cursor samples (60 Hz timer) and clicks/scrolls (a listen-only `CGEventTap`). `meta.json` stores the wall-clock offset between the first video frame and the event clock.
2. **Plan** (`render/autoframe_render/camera.py`) — samples the cursor at 30 Hz, finds dwells and clicks, merges candidates that are close in time and space, and picks a zoom per moment: big enough to keep the activity plus margin inside the crop, capped by `--zoom`. Every crop is clamped inside the source frame.
3. **Camera track** — a critically damped spring (ω = 11 rad/s, ζ = 1) eases the camera toward each target: ~0.5 s to settle, no overshoot, 0.3 s pre-roll before the moment starts. One sample per output frame.
4. **Compose** (`compose.py`) — each frame is one subpixel LANCZOS crop-and-scale (`Image.resize(box=...)`), pasted onto a pre-rendered backdrop (gradient + shadow + rounded mask), then click rings and the cursor sprite are drawn on top in source coordinates mapped through the current camera. The cursor grows up to 1.6× with the zoom.
5. **Encode** — composited RGB frames are piped to ffmpeg (`libx264`, CRF 17, `+faststart`), with source audio, when present, re-encoded to AAC.

Same recording + flags → same output, every time.

## Repo layout

```
capture/                   Swift package: menu-bar app + headless CLI
  Sources/AutoFrame/
    CaptureEngine.swift        ScreenCaptureKit stream (main display, audio, no cursor)
    Recorder.swift             AVAssetWriter (HEVC / H.264 / ProRes, AAC audio, drop counting)
    EventLogger.swift          cursor samples + click/scroll event tap
    RecordingController.swift  folders, permissions, meta.json, start/stop
    RecordingModel.swift       popover state + actions, recent-recording summaries (pure helpers)
    PopoverView.swift          SwiftUI panel: record button, fps/codec pickers, permissions, recents
    AppDelegate.swift          status item + NSPopover hosting + right-click menu + ⌘⇧R
    main.swift                 entry point, --headless capture mode
  Tests/AutoFrameTests/        offline tests: recorder round-trip (synthesized frames + audio),
                               event mapping, popover model helpers + offscreen layout/snapshots
render/                    Python auto-zoom renderer
  autoframe_render/
    camera.py                  events -> zoom plan -> spring camera track
    compose.py                 backdrop, cursor sprite, click rings, per-frame compositor
    render.py                  CLI: ffmpeg pipes, flags
  tests/test_camera.py         pure-math checks for the camera
  tools/make_demo.py           synthetic "app screen" demo (used for docs/hero.gif)
  tools/make_fixture.py        minimal lavfi fixture
scripts/bundle-app.sh      builds + ad-hoc signs dist/AutoFrame.app
docs/RECORDING-FORMAT.md   recording folder + telemetry format
site/                      static marketing site (GitHub Pages, hand-written HTML/CSS/JS, no build step)
  check.py                 static checks: local assets, anchors, sprite ids, no third-party loads
.github/workflows/ci.yml   renderer tests + smoke renders, site check, Swift build + capture tests
```

## Status & roadmap

**AutoFrame 1.0.0 — stable (2026-12-22).** The whole local pipeline — menu-bar app or headless CLI → recording folder → auto-zoom render → mp4 — is released under MIT. During v0.2 it was run on real capture on one Mac (Apple M5, macOS 27, built-in 2940×1912 Retina display): record → `events.jsonl` / `meta.json` → default-flags render → finished mp4. The 1.0.0 changes are backed by the offline suite (52 tests); what still has not been exercised on real hardware is listed below rather than glossed over.

Historical v0.2 measurements on that machine — H.264, 60 fps setting, default render flags (1080p60 output):

- **Capture** — 2940×1912 (backing-store pixels), AAC 48 kHz stereo audio, cursor samples and clicks logged; a 25 s recording produced 697 frames (mean 27.8 fps) with 0 reported drops. ScreenCaptureKit is change-driven, so the video is variable-frame-rate: ~40–60 fps while a window was animating, ~20–28 fps on a mostly-still screen (the `fps` setting is a ceiling). The renderer resamples to a constant output fps (`-vf fps=60`), so renders are still 60 fps.
- **Render** — **100 fps** on that 25 s recording (1502 frames in 15.0 s, one dwell zoom at 2×); **77–81 fps** on a 5 s probe that was **25 fps** single-threaded before the change (target was ≥ 30). Repeated runs produced identical files.

Not yet exercised on real hardware: 120 fps, HEVC, ProRes, external displays, recording from the menu-bar UI, audio content, notarized distribution.

- [x] Validate real-screen capture end-to-end on a Retina display (permissions, audio, telemetry, render)
- [x] **Menu-bar popover panel** — one-click record, frame-rate / codec pickers, permission status, recent recordings (1.0.0)
- [ ] Real-hardware checks: 120 fps, HEVC / ProRes and an external 5K display
- [ ] Real-hardware checks: menu-bar recording flow, system-audio content, click alignment
- [x] **Threaded CPU compositor** — 77–81 fps at 1080p60 on Apple M5 (was ~25 fps single-threaded)
- [ ] GPU / Metal compositor (only if the CPU path stops being enough)
- [ ] Window capture, multi-display, area selection
- [ ] Silence-cut / dead-air trimming from the audio track
- [ ] Auto-captions (whisper) drawn with the same camera + cursor pipeline
- [ ] Timeline / trim editor and a shareable camera-plan format
- [ ] Signed & notarized `.app` builds via CI

## Capture and rendering behavior

- Capture is intentionally variable-frame-rate. ScreenCaptureKit delivers complete frames when the display changes; the requested capture fps is a ceiling, not a guaranteed average.
- Duplicating unchanged frames during capture would add writer work without adding visual information, so constant-rate conversion happens during rendering (`-vf fps=<out fps>`).
- Bounded stationary cursor jitter does not trigger dwell zooms; real clicks remain eligible for zoom planning (even at t = 0).
- The renderer limits its source-frame queue to a 256 MiB RGB-equivalent budget (at least one frame slot). That is not a cap on total process memory — Pillow, FFmpeg and output buffers use additional RAM.
- Recording format version 1 is unchanged.

## Known limitations

1.0.0 has been run end-to-end on real hardware for H.264 at 60 fps on a built-in Retina display (the v0.2 measurements above). Not yet exercised on real hardware: 120 fps, HEVC, ProRes, external displays, recording from the menu-bar UI, system-audio content, click alignment and render throughput on the final code — those paths are covered by offline tests (synthesized frames written through the real recorder, camera and pipeline unit tests, offscreen popover layout) rather than by a real capture.

The app is ad-hoc signed, not notarized. Public distribution requires Developer ID signing, hardened runtime configuration, notarization and ticket stapling.

## PDFs

Release assets for 1.0.0, generated from this tree:

- [AutoFrame 1.0.0 — Product & engineering overview](https://github.com/Sollama123/autoframe/releases/download/v1.0.0/autoframe-1.0.0-overview.pdf) — vision, what ships in 1.0.0, architecture, bug fixes, tests, known limitations and roadmap.
- [AutoFrame 1.0.0 — Complete source code](https://github.com/Sollama123/autoframe/releases/download/v1.0.0/autoframe-1.0.0-source-code.pdf) — every source file in one print-ready PDF.

## Contributing

Issues and PRs are welcome — this is a small codebase, so changes are easy to reason about.

- Renderer changes: run `python -m unittest discover -s tests` from `render/` and re-run `tools/make_demo.py` → render to check the look.
- Capture changes: `swift build --package-path capture` must stay clean (warnings are fine), and `swift test --package-path capture` exercises the recorder, recording format and event mapping offline — no screen capture or permissions needed.
- Site changes: `python3 site/check.py` (also run in CI), and preview locally with `python3 -m http.server 8765 --directory site`. Keep it static and dependency-free — no CDNs, no third-party fonts or trackers.
- Keep it dependency-light: stdlib + numpy/Pillow on the Python side, no third-party Swift packages.

## License

[MIT](LICENSE). Do what you want with it.
