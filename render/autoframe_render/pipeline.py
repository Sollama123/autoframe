"""Pure FFmpeg command builders and frame-queue sizing.

Kept free of side effects so the renderer's process plumbing can be unit-tested.
"""
from __future__ import annotations

import math
from pathlib import Path

# Budget for queued source RGB frames (workers + 1 frames at most).
QUEUE_BUDGET = 256 * 1024 * 1024


def _fps_text(fps: float) -> str:
    if not math.isfinite(fps) or fps <= 0:
        raise ValueError("fps must be positive and finite")
    return str(float(fps))


def build_decode_cmd(video: str | Path, fps: float, n_frames: int | None = None) -> list[str]:
    """ffmpeg: decode `video` and resample to a constant `fps` raw RGB stream."""
    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-xerror",
        "-i", str(video),
        "-map", "0:v:0",
        "-vf", f"fps={_fps_text(fps)}",
    ]
    if n_frames is not None:
        cmd.extend(["-frames:v", str(n_frames)])
    return cmd + ["-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]


def build_encode_cmd(video: str | Path, output: str | Path,
                     out_w: int, out_h: int, fps: float, n_frames: int,
                     encoder: str = "libx264", preset: str = "veryfast",
                     crf: int = 17) -> list[str]:
    """ffmpeg: encode raw RGB frames from stdin + the source's audio to `output`."""
    if encoder not in {"libx264", "libx265"}:
        raise ValueError("unsupported encoder")
    if out_w < 2 or out_h < 2 or out_w % 2 or out_h % 2:
        raise ValueError("output dimensions must be positive and even")
    if n_frames < 1:
        raise ValueError("at least one output frame is required")

    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb24",
        "-s", f"{out_w}x{out_h}", "-r", _fps_text(fps), "-i", "pipe:0",
        "-i", str(video),
        "-map", "0:v:0", "-map", "1:a:0?",
        "-c:v", encoder, "-preset", preset, "-crf", str(crf),
        "-vf", ("scale=out_color_matrix=bt709:out_range=tv,"
                "setparams=color_primaries=bt709:color_trc=iec61966-2-1:"
                "colorspace=bt709:range=tv"),
        "-pix_fmt", "yuv420p",
    ]
    if encoder == "libx265":
        cmd.extend(["-tag:v", "hvc1"])
    cmd.extend([
        "-movflags", "+faststart",
        "-c:a", "aac", "-b:a", "192k",
        # Cut to the video's own length. (-shortest ends the mux as soon as the
        # audio input runs out, which can stop ffmpeg while frames are still
        # being written to stdin -> "encoder exited early".)
        "-t", f"{n_frames / fps:.6f}",
        str(output),
    ])
    return cmd


def worker_limits(frame_bytes: int, cpu_count: int | None,
                  budget_bytes: int = QUEUE_BUDGET) -> tuple[int, int]:
    """Pick (workers, frames in flight) so queued RGB frames stay inside the budget."""
    if frame_bytes <= 0 or budget_bytes <= 0:
        raise ValueError("frame size and budget must be positive")

    workers = max(1, min(8, cpu_count or 1))
    slots = max(1, budget_bytes // frame_bytes)
    in_flight = min(workers + 1, slots)
    workers = min(workers, in_flight)
    return workers, in_flight
