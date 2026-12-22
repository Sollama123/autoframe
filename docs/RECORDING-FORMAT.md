# Recording format

Each recording is a folder under `~/Movies/AutoFrame/`:

```
rec-YYYYMMDD-HHmmss/
  video.mp4            HEVC / H.264 (video.mov for ProRes 422)
  events.jsonl         cursor + click + scroll telemetry, one JSON object per line
  meta.json            geometry, fps, timing, counters
  out.mp4              created by the renderer
```

## meta.json

```json
{
  "version": 1,
  "fps": 120,
  "codec": "hevc",
  "display": {
    "frameX": 0, "frameY": 0,
    "pointWidth": 1728, "pointHeight": 1117,
    "pixelWidth": 3456, "pixelHeight": 2234,
    "scale": 2.0
  },
  "startedAt": "2026-12-18T09:12:00Z",
  "videoFile": "video.mp4",
  "eventsFile": "events.jsonl",
  "duration": 18.42,
  "frameCount": 2210,
  "droppedFrames": 0,
  "videoStartOffset": 0.08,
  "clicksCaptured": true
}
```

- `display.frame*` are global display coordinates in **points** (top-left origin).
- `display.pixel*` are the video's pixel dimensions (what the camera math uses).
- `fps` is the requested capture frame-rate ceiling (30/60/120). ScreenCaptureKit delivers
  frames when the screen updates, so the video is variable-frame-rate and its average
  frame rate can be lower than `fps`; the renderer resamples to a constant output fps.
- On normal stop, the recorder repeats the last image at the stop boundary and closes the
  writer session there, preserving the final static-screen interval. `frameCount` includes
  that repeated tail frame when one is needed; `duration` includes the held interval.
- `videoStartOffset` = first frame PTS minus the wall clock that event timestamps
  start from. Subtracting it makes `t=0` the first decoded frame. Written at stop.
- `clicksCaptured: false` means Accessibility wasn't granted, so there are no
  click/scroll events (dwell-based zooms still work).

## events.jsonl

```json
{"t":0.8123,"type":"move","x":1420.0,"y":731.5}
{"t":0.8302,"type":"click","x":1421.0,"y":732.0}
{"t":0.9120,"type":"rclick","x":1421.0,"y":732.0}
{"t":1.1044,"type":"scroll","x":1421.0,"y":732.0}
```

- `t` seconds from recording start (before `videoStartOffset` correction).
- `x`, `y` in video pixel coordinates, already clamped to the frame.
- `click` and `rclick` are left- and right-button presses; the renderer treats both as interactions.
- `move` is sampled at ~60 Hz while the cursor moves (plus a 0.25 s heartbeat).
- No keystrokes, key codes or text are ever recorded.

## Capture-rate policy

The capture file preserves the variable timing of complete display updates rather
than inserting duplicate frames during recording. The renderer resamples the video
to the requested constant output frame rate. `frameCount` counts successfully
written video frames; unchanged display intervals are not counted as dropped frames.

A stationary pointer with bounded jitter does not create dwell zooms. This is
renderer behaviour and does not change the recording format.

## Why the capture has no system cursor

The stream is recorded with `showsCursor = false`. The renderer draws its own
cursor from `events.jsonl`, which is what allows it to scale with the zoom,
smooth between samples and draw click rings.
