# Changelog

## 0.3.0 — Unreleased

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
  in the v0.3 engineering brief; no capture behaviour changed.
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

### Packaging and CI

- Version 0.3.0 in the app bundle, `autoframe_render.__version__` and `pyproject.toml`.
- CI: new HEVC/hvc1 + AAC smoke render on the audio-bearing `make_fixture.py` recording.
- CI: `swift test --package-path capture` in the capture job.

### Verification pending

Hardware codec matrix, menu-bar interaction, audio content, real click alignment,
render throughput on real footage, bundle launch and final CI results must be recorded
before this version is released.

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
