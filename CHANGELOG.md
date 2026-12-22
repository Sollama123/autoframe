# Changelog

## 1.0.1 — 2026-12-22

- Fix renderer RGB-to-YUV color conversion and tag BT.709/sRGB output explicitly.
- Keep zooms through the documented outside-crop grace interval; clip cursor and click
  overlays to the rounded video card; recognize right-clicks as interactions.
- Preserve existing exports if FFmpeg fails and protect recording files from
  accidental overwrite. Skip damaged telemetry rows while retaining valid events.
- Preserve the final static capture interval by appending a held tail frame on normal stop.
- Queue transiently backpressured audio buffers, choose sRGB capture/writer color handling,
  and fail clearly for H.264 dimensions above the hardware limit.
- Validate headless arguments and finalize partial recordings before reporting an
  unexpected capture stop.
- Correct the HEVC UI description: capture is 8-bit and does not promise a 10-bit source.

## 1.0.0 — 2026-12-22

First stable release. AutoFrame is out of alpha/beta: the Swift menu-bar capture app and
headless CLI, the Python auto-zoom renderer, recording format v1 and the static website
ship together under MIT. Everything below since 0.2.0 is part of 1.0.0.

### Renderer

- Suppress false dwell zooms caused by bounded stationary pointer jitter
  (`camera._is_parked_path` classifies the whole path against the midpoint of its
  movement bounds before dwell detection).
- Preserve click zooms at the beginning of a recording; exclude clicks outside the
  recording duration from planning; keep zoom intervals inside the duration.
- Keep `kind = "click"` when a same-place merge extends a zoom that contains a click.
- Extract FFmpeg command construction into pure functions (`pipeline.py`:
  `build_decode_cmd`, `build_encode_cmd`) with tests for the HEVC `hvc1` tag,
  `-t` duration, optional source audio and fractional fps.
- Limit the source-frame queue with a 256 MiB RGB-equivalent budget
  (`pipeline.worker_limits`); Retina-sized sources keep the previous parallelism.
- Tests: 17 existing + 3 parked-cursor regression + 18 pipeline/edge-case = 38.

### Capture

- Clearer Screen Recording permission message with numbered recovery steps
  (`RecordingController.start`). Confidence in the capture layer is otherwise captured
  in the 1.0.0 overview PDF; no capture behaviour changed.
- Ignore key-repeat events for the ⌘⇧R hotkey (`AppDelegate.installHotKey`): holding
  the shortcut no longer starts and immediately stops a recording.
- Offline tests for the capture package (`capture/Tests/AutoFrameTests`, `swift test`):
  synthesized video frames + PCM audio are written through the real `Recorder` for
  H.264, HEVC and ProRes (skipped when VideoToolbox has no encoder for that codec) and
  read back with AVFoundation; plus recording-format v1 meta.json keys, codec/file
  mapping, bitrate scaling, drop/duplicate accounting, empty-session failure and
  display-point → pixel mapping. No screen capture, permissions or display needed.
  Their output files were also rendered by the Python renderer (HEVC, H.264 and ProRes
  422 `.mov`, 16:9 and 9:16, AAC preserved).

### App UI

- The menu-bar menu is replaced by a SwiftUI popover panel (`PopoverView`, hosted in
  `NSPopover` from `AppDelegate`; state in `RecordingModel`). Click the status item to
  open it, right-click for a small menu with *Quit*. Still system SwiftUI/AppKit only —
  no third-party packages — and it follows light/dark mode.
  - Header with app mark and a *Ready* badge, or a pulsing red `REC m:ss` badge while
    recording; the status item also tints red and shows the elapsed time.
  - Large *Start Recording* / *Stop Recording* button (gradient, press feedback, spinner
    while busy) with an inline timer chip; the ⌘⇧R key hint stays visible.
  - Segmented pickers for frame rate (30 / 60 / 120 fps) and codec (HEVC / H.264 /
    ProRes) with a one-line codec note; both are dimmed and locked while recording.
  - Permissions section: Screen Recording and Accessibility each show granted (green)
    or missing (amber) with an *Open Settings ›* row that jumps to the right pane.
    State refreshes when the popover opens and when the app becomes active again.
  - Recent recordings (up to three, newest first): folder name, duration · frames ·
    codec from `meta.json` (tolerant of an in-progress or missing file); click reveals
    it in Finder. Footer buttons for the recordings folder and Quit (quits gracefully,
    finalizing an active recording first).
  - Capture parameters are captured at start, so picking a different fps/codec in the
    panel can never desync an active recording; no changes to the recording format v1
    or the CLI flags.
- The panel is styled after the AutoFrame website (`site/styles.css`): colours are the
  site's tokens in both themes — near-black `#06060a` with indigo / violet / sky glows
  and the faint dot grid from the hero, or the warm-paper light theme (`#faf9f6`); the
  app mark redraws `site/favicon.svg` (indigo→violet tile, viewfinder brackets, centre
  dot); labels are mono uppercase like the site's eyebrow/kicker text; selected
  fps/codec segments use the site's accent-tinted ring chip; the record button is the
  site's `.btn-primary` pill (indigo → violet → fuchsia, glow, press scale); footer
  buttons are ghost pills; the recording state uses rose (`#fb7185 → #e11d48`, light:
  `#e11d48 → #be123c`). Codec notes were shortened to fit one line
  (`"Small files, 10-bit friendly — video.mp4"`, …).
- Popover tests (`capture/Tests/AutoFrameTests/PopoverTests.swift`, offline): elapsed
  formatting, codec names/file notes, newest-first recent list + tolerant `meta.json`
  summaries, `NSHostingController.sizeThatFits` width/height bounds for idle and
  recording-with-recents states, and optional PNG snapshots rendered with SwiftUI
  `ImageRenderer` when `AF_SNAPSHOT_DIR` is set (light/dark × idle/recording).
- Swift tests now 7 capture-writer + 7 popover = 14; 52 including the 38 renderer tests.
- Not yet exercised with a real click on screen: opening the popover, permission rows,
  recent-row reveal and the live recording flow.

### Packaging and CI

- Version 1.0.0 in the app bundle, `autoframe_render.__version__` and `pyproject.toml`.
- CI: new HEVC/hvc1 + AAC smoke render on the audio-bearing `make_fixture.py` recording.
- CI: `swift test --package-path capture` in the capture job.

### Known limitations at release

Automated offline coverage is the 52-test suite (38 renderer, 7 capture-writer, 7
popover) run in CI. Not exercised on real hardware in 1.0.0 — and listed in the README
rather than glossed over — are: 120 fps, HEVC and ProRes captures, external displays,
recording from the menu-bar panel on screen, system-audio content, real click alignment
and render throughput on real footage (100.4 fps was measured on v0.2). The app is
ad-hoc signed, not notarized.

## 0.2.0 — 2026-12-19

First version where the whole pipeline was run on real capture on a Mac (Apple M5,
macOS 27, built-in 2940×1912 Retina display).

### Capture

- **Fixed:** on Retina displays capture came out at 1× logical size (1470×956) because it
  used `CGDisplayPixelsWide/High`, which are points on a scaled mode. The stream now uses the
  display mode's backing-store size (2940×1912) and `meta.json` records the real
  `display.pixelWidth/pixelHeight` and `scale` (2.0).
- **Reliability:** recorder, telemetry and metadata errors are propagated instead of being
  swallowed — the headless CLI exits non-zero and the menu bar shows an alert when a recording
  cannot be finalised. Invalid, non-numeric, duplicate or out-of-order video PTS are dropped and
  counted; audio buffers before session start are skipped; the event tap is re-enabled when
  macOS disables it; `events.jsonl` write errors fail the recording; `meta.json` write failures
  throw; recording folders are never reused; missing Screen Recording permission fails with an
  instruction message; finishing prints `frameCount / dropped / audioBuffers`.
- **Verified on real hardware** (5 s probe + 25 s recording, 60 fps setting, H.264): 2940×1912
  video, AAC 48 kHz stereo audio, ~60 Hz cursor samples, clicks captured (`clicksCaptured: true`),
  0 reported drops. The 25 s recording wrote 697 frames (mean 27.8 fps, VFR) and 153 telemetry
  events; it contained no clicks, so its zoom plan came from a dwell.
- **Known:** ScreenCaptureKit delivers frames when the screen changes, so recordings are
  variable-frame-rate — measured ~40–60 fps while an ffplay window animated and ~20 fps on a
  still screen (the `fps` setting is a ceiling). The renderer resamples with `-vf fps=<out fps>`.

### Renderer

- **Speed:** frames are composed on a thread pool (up to 8 workers; Pillow releases the GIL in
  resize/paste) and written to ffmpeg in order. Default-flags 1080p60 render of a 2940×1912
  recording on Apple M5: **100.4 fps** on a 25 s real recording (1502 frames in 15.0 s, one
  dwell zoom; output 1920×1080 @ 60 fps, 25.03 s, AAC audio stream present), and **25.0 fps → 77–81 fps**
  on a 5 s probe before/after the change (target ≥ 30). Two runs are byte-identical (same md5).
- **Fixed:** the encode step could fail at the end with `encoder exited early` because
  `-shortest` ended ffmpeg as soon as the audio input ran out. The output is now cut with
  `-t <video duration>`.
- **Fixed:** `--zoom` values below 1.25 were silently raised to 1.25.
- **Fixed:** click rings draw into a bounded transparent overlay around the rings instead of
  allocating a full-canvas RGBA layer every frame.
- **CLI:** validates `--fps / --zoom / --padding / --radius / --background`; refuses an `-o` or
  `--dump-camera` that would overwrite the source video, `meta.json` or `events.jsonl`; reports
  ffmpeg launch/decode/encode errors with stderr; errors when the source video ends short of
  the planned frame count; output timing uses `perf_counter`.
- **Tests:** 9 camera + 6 reliability + 2 compositor pixel tests = 17
  (`python -m unittest discover -s tests -v`).
- Version 0.2.0 in the app bundle, `autoframe_render.__version__` and `pyproject.toml`;
  `bundle-app.sh` lints the plist and verifies the ad-hoc signature, failing if either fails.

### Not verified yet

120 fps, HEVC and ProRes captures; external/5K displays; recording from the menu-bar UI
(⌘⇧R); audio content (only that the AAC track exists and has the right duration);
signed/notarized public distribution.

## 0.1.0

Initial alpha: ScreenCaptureKit menu-bar capture app + headless CLI, `events.jsonl` /
`meta.json` telemetry, Python auto-zoom renderer (spring camera, backdrops, cursor, click
rings), 9 camera unit tests, synthetic demo generator, CI.
