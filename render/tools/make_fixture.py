#!/usr/bin/env python3
"""Generate a synthetic AutoFrame recording (lavfi test video + fake events)
so the renderer can be tuned without recording your screen.

    python3 render/tools/make_fixture.py /tmp/af-demo
    python3 -m autoframe_render /tmp/af-demo -o /tmp/af-demo/out.mp4
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__.strip())
        return 2
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    w, h, dur, fps = 1280, 720, 4.0, 60
    video = out / "video.mp4"
    subprocess.run([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", f"testsrc2=size={w}x{h}:rate={fps}:duration={dur}",
        "-f", "lavfi", "-i", f"sine=frequency=330:duration={dur}",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", str(video),
    ], check=True)

    def cursor(t: float) -> tuple[float, float]:
        # move -> dwell at (900, 400) from 1.0..2.4 -> move away -> dwell at (360, 520)
        if t < 1.0:
            u = t / 1.0
            return 220 + (900 - 220) * u, 180 + (400 - 180) * u
        if t < 2.4:
            return 900.0, 400.0
        if t < 3.3:
            u = (t - 2.4) / 0.9
            return 900 + (360 - 900) * u, 400 + (520 - 400) * u
        return 360.0, 520.0

    lines = []
    t = 0.0
    while t < dur:
        x, y = cursor(t)
        lines.append(json.dumps({"t": round(t, 4), "type": "move", "x": round(x, 1), "y": round(y, 1)}))
        t += 1.0 / fps
    for ct, cx, cy in ((1.25, 900, 400), (1.8, 902, 398), (3.5, 360, 520)):
        lines.append(json.dumps({"t": ct, "type": "click", "x": cx, "y": cy}))
    (out / "events.jsonl").write_text("\n".join(lines) + "\n")

    meta = {
        "version": 1, "fps": fps, "codec": "h264",
        "display": {"frameX": 0, "frameY": 0, "pointWidth": w, "pointHeight": h,
                    "pixelWidth": w, "pixelHeight": h, "scale": 1.0},
        "startedAt": "2026-01-01T00:00:00Z", "videoFile": video.name,
        "eventsFile": "events.jsonl", "duration": dur,
        "frameCount": int(dur * fps), "droppedFrames": 0,
        "videoStartOffset": 0.0, "clicksCaptured": True,
    }
    (out / "meta.json").write_text(json.dumps(meta, indent=2))
    print(f"fixture recording written to {out}")
    print(f"render: python3 -m autoframe_render {out} -o {out}/out.mp4")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
