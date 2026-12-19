"""CLI: render an AutoFrame recording folder into an auto-zoomed MP4.

    python3 -m autoframe_render ~/Movies/AutoFrame/rec-20261218-0930 -o out.mp4

Decoding and encoding go through ffmpeg pipes; every composited frame is
handed over as raw RGB. Offline and deterministic: same input -> same output.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import subprocess
import sys
import tempfile
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image

from .camera import build_plan, camera_track, describe_plan, load_recording, plan_as_dict
from .compose import GRADIENTS, Compositor, Style

PRESETS: dict[str, tuple[int, int] | None] = {
    "16:9": (1920, 1080),
    "4:5": (1080, 1350),
    "9:16": (1080, 1920),
    "1:1": (1080, 1080),
    "source": None,
}


def _parse_args(argv: list[str] | None) -> argparse.Namespace:
    ap = argparse.ArgumentParser(
        prog="autoframe-render",
        description="Render an AutoFrame recording with automatic zooms, a smooth cursor and a studio backdrop.",
    )
    ap.add_argument("recording", help="recording folder (meta.json + video + events.jsonl)")
    ap.add_argument("-o", "--output", default=None, help="output mp4 (default: <recording>/out.mp4)")
    ap.add_argument("--aspect", default="16:9", choices=sorted(PRESETS))
    ap.add_argument("--fps", type=float, default=60.0, help="output frame rate (default 60)")
    ap.add_argument("--zoom", type=float, default=2.0, help="maximum zoom factor; 1.0 disables zooms")
    ap.add_argument("--background", default="aurora",
                    help="backdrop preset (%s) or 'none' for full-bleed" % ", ".join(sorted(GRADIENTS)))
    ap.add_argument("--padding", type=float, default=0.045, help="backdrop padding, fraction of the short side")
    ap.add_argument("--radius", type=float, default=0.024, help="corner radius, fraction of the short side")
    ap.add_argument("--crf", type=int, default=17, help="x264/x265 quality (lower = better)")
    ap.add_argument("--preset", default="veryfast", help="x264/x265 speed preset")
    ap.add_argument("--encoder", default="libx264", choices=["libx264", "libx265"])
    ap.add_argument("--dump-camera", default=None, help="write the camera plan + samples to this JSON file")
    ap.add_argument("--quiet", action="store_true")
    return ap.parse_args(argv)


def _render_bytes(compositor: Compositor, frame: Image.Image, index: int) -> bytes:
    """Compose one frame and hand back raw RGB. Runs on worker threads."""
    return compositor.render(frame, index).tobytes()


def main(argv: list[str] | None = None) -> int:
    args = _parse_args(argv)

    if not math.isfinite(args.fps) or args.fps <= 0:
        print("error: --fps must be a positive finite number", file=sys.stderr)
        return 2

    if not math.isfinite(args.zoom) or args.zoom < 1.0:
        print("error: --zoom must be at least 1.0", file=sys.stderr)
        return 2

    if not math.isfinite(args.padding) or not 0 <= args.padding < 0.5:
        print("error: --padding must be between 0 and 0.5 (exclusive upper bound)", file=sys.stderr)
        return 2

    if not math.isfinite(args.radius) or args.radius < 0:
        print("error: --radius must be a non-negative finite number", file=sys.stderr)
        return 2

    if args.background.lower() != "none" and args.background not in GRADIENTS:
        print("error: unknown background preset", file=sys.stderr)
        return 2

    rec_dir = Path(args.recording).expanduser()
    if not rec_dir.is_dir():
        print(f"error: {rec_dir} is not a folder", file=sys.stderr)
        return 2

    try:
        events, meta = load_recording(rec_dir)
    except (FileNotFoundError, ValueError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 2

    video = rec_dir / meta.get("videoFile", "video.mp4")
    if not video.exists():
        # Fall back to whichever video file is in the folder.
        candidates = [p for p in rec_dir.iterdir() if p.suffix.lower() in (".mp4", ".mov") and p.name != "out.mp4"]
        if not candidates:
            print(f"error: no video file found in {rec_dir}", file=sys.stderr)
            return 2
        video = candidates[0]

    preset = PRESETS[args.aspect]
    if preset is None:
        out_w, out_h = events.width, events.height
    else:
        out_w, out_h = preset
    # Even dimensions are required by yuv420p.
    out_w, out_h = max(2, out_w & ~1), max(2, out_h & ~1)

    background = None if args.background.lower() == "none" else args.background
    style = Style(out_w=out_w, out_h=out_h, background=background,
                  padding=args.padding, radius=args.radius)

    plan = build_plan(events, out_w, out_h, max_zoom=args.zoom)
    fps = max(1.0, float(args.fps))
    track = camera_track(plan, events.duration, fps)
    compositor = Compositor(events, plan, track, style)

    output = Path(args.output).expanduser() if args.output else rec_dir / "out.mp4"
    protected = {
        video.resolve(),
        (rec_dir / "meta.json").resolve(),
        (rec_dir / meta.get("eventsFile", "events.jsonl")).resolve(),
    }

    if output.resolve() in protected:
        print("error: output cannot overwrite recording source files", file=sys.stderr)
        return 2

    if args.dump_camera:
        dump_path = Path(args.dump_camera).expanduser()
        if dump_path.resolve() in protected or dump_path.resolve() == output.resolve():
            print("error: camera dump cannot overwrite source files or output video", file=sys.stderr)
            return 2
        dump_path.parent.mkdir(parents=True, exist_ok=True)

    output.parent.mkdir(parents=True, exist_ok=True)

    if args.dump_camera:
        step = max(1, int(round(fps / 10.0)))
        payload = {
            "source": {"width": events.width, "height": events.height, "duration": events.duration},
            "output": {"width": out_w, "height": out_h, "fps": fps, "frames": len(track)},
            "plan": plan_as_dict(plan),
            "samples": [
                {"t": round(float(track.t[i]), 3), "x": round(float(track.x[i]), 2),
                 "y": round(float(track.y[i]), 2), "z": round(float(track.z[i]), 4)}
                for i in range(0, len(track), step)
            ],
        }
        dump_path.write_text(json.dumps(payload, indent=2), encoding="utf-8")

    if not args.quiet:
        print(f"AutoFrame render: {video.name}  {events.width}x{events.height}  {events.duration:.2f}s  ->  {out_w}x{out_h} @ {fps:g} fps")
        for line in describe_plan(plan):
            print("  " + line)
        print(f"  {len(track)} frames, backdrop: {background or 'none'}, output: {output}")

    # ---- decoder: source video -> raw RGB frames at output fps ----------- #
    decode_cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin",
        "-i", str(video),
        "-vf", f"fps={fps:g}",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ]

    frame_bytes = events.width * events.height * 3
    n_frames = len(track)

    # ---- encoder: raw RGB frames + source audio -> mp4 ------------------- #
    encode_cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{out_w}x{out_h}", "-r", f"{fps:g}", "-i", "pipe:0",
        "-i", str(video),
        "-map", "0:v:0", "-map", "1:a:0?",
        "-c:v", args.encoder, "-preset", args.preset, "-crf", str(args.crf), "-pix_fmt", "yuv420p",
        "-movflags", "+faststart",
        "-c:a", "aac", "-b:a", "192k",
        # Cut to the video's own length. (-shortest ends the mux as soon as the
        # audio input runs out, which can stop ffmpeg while frames are still
        # being written to stdin -> "encoder exited early".)
        "-t", f"{n_frames / fps:.6f}", str(output),
    ]
    if args.encoder == "libx265":
        encode_cmd[encode_cmd.index("-movflags"):encode_cmd.index("-movflags")] = ["-tag:v", "hvc1"]

    rendered = 0
    started = time.perf_counter()

    decode_errors = tempfile.TemporaryFile()
    encode_errors = tempfile.TemporaryFile()

    try:
        decoder = subprocess.Popen(
            decode_cmd,
            stdout=subprocess.PIPE,
            stderr=decode_errors,
            bufsize=frame_bytes,
        )
        try:
            encoder = subprocess.Popen(
                encode_cmd,
                stdin=subprocess.PIPE,
                stderr=encode_errors,
                bufsize=out_w * out_h * 3,
            )
        except OSError:
            decoder.kill()
            decoder.wait()
            raise
    except OSError as exc:
        decode_errors.close()
        encode_errors.close()
        print(f"error: could not start ffmpeg: {exc}", file=sys.stderr)
        return 1

    assert decoder.stdout is not None and encoder.stdin is not None
    early_eof = False
    partial_frame = False

    # Compose frames on a small thread pool (Pillow releases the GIL for
    # resize/paste), and write them to ffmpeg strictly in order. Frames are
    # pure functions of (source frame, index), so the output is bit-identical
    # to the single-threaded path.
    workers = max(1, min(8, os.cpu_count() or 1))
    in_flight = workers + 1
    report_every = max(1, int(round(fps)))

    def write_next() -> None:
        nonlocal rendered
        encoder.stdin.write(pending.popleft().result())
        rendered += 1
        if not args.quiet and rendered % report_every == 0:
            el = max(time.perf_counter() - started, 1e-6)
            print(f"  frame {rendered}/{n_frames}  ({rendered / el:.1f} fps render, {el:.0f}s elapsed)", flush=True)

    error: str | None = None
    pending: deque = deque()
    executor = ThreadPoolExecutor(max_workers=workers)
    try:
        for i in range(n_frames):
            buf = decoder.stdout.read(frame_bytes)
            if len(buf) < frame_bytes:
                early_eof = True
                partial_frame = bool(buf)
                break
            frame = Image.frombytes("RGB", (events.width, events.height), buf)
            pending.append(executor.submit(_render_bytes, compositor, frame, i))
            if len(pending) >= in_flight:
                write_next()
        while pending:
            write_next()
    except BrokenPipeError:
        error = "encoder exited early"
    finally:
        pending.clear()
        executor.shutdown(wait=True, cancel_futures=True)
        try:
            encoder.stdin.close()
        except BrokenPipeError:
            pass
        if not early_eof and decoder.poll() is None:
            decoder.kill()

        dec_rc = decoder.wait()
        decoder.stdout.close()
        enc_rc = encoder.wait()

        decode_errors.seek(0)
        encode_errors.seek(0)

        dec_err = decode_errors.read().decode("utf-8", "replace")
        enc_err = encode_errors.read().decode("utf-8", "replace")

        decode_errors.close()
        encode_errors.close()

    if early_eof and (dec_rc != 0 or partial_frame or rendered < n_frames - 1):
        print(
            f"error: source video ended unexpectedly: decoded {rendered}/{n_frames} frames",
            file=sys.stderr,
        )
        if dec_err.strip():
            print(dec_err.strip(), file=sys.stderr)
        return 1

    if rendered == 0:
        print("error: no frames were decoded from the source video", file=sys.stderr)
        return 1
    if enc_rc != 0 or error:
        print(f"error: ffmpeg encode failed ({error or f'exit {enc_rc}'})", file=sys.stderr)
        if enc_err.strip():
            print(enc_err.strip(), file=sys.stderr)
        return 1

    el = max(time.perf_counter() - started, 1e-6)
    if not args.quiet:
        print(f"Done: {rendered} frames in {el:.1f}s ({rendered / el:.1f} fps) -> {output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
