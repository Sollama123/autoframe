"""Turn cursor + click telemetry into a smooth auto-zoom camera path.

All points are in source-video pixels (the display's pixel grid), which is what
events.jsonl stores. The camera works on a "base" rect: the source frame
center-cropped to the output aspect. That keeps 4:5 and 9:16 exports inside the
frame without any special cases.

The pipeline is deterministic: events -> plan (zoom intervals) -> camera track
(spring-smoothed center + zoom per output frame).
"""
from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np


@dataclass
class Events:
    width: int
    height: int
    duration: float
    move_t: np.ndarray
    move_x: np.ndarray
    move_y: np.ndarray
    clicks: list[tuple[float, float, float]] = field(default_factory=list)

    def cursor_at(self, t: float) -> tuple[float, float]:
        x = float(np.interp(t, self.move_t, self.move_x))
        y = float(np.interp(t, self.move_t, self.move_y))
        return x, y


@dataclass
class Rect:
    x: float
    y: float
    w: float
    h: float


@dataclass
class Zoom:
    t_in: float      # camera starts easing toward this target
    t_out: float     # camera starts easing back out
    cx: float
    cy: float
    zoom: float
    kind: str = "dwell"  # "dwell" | "click"


@dataclass
class CameraPlan:
    base: Rect          # zoom-1 crop size (centred) — crop dims at zoom z are base.w/z x base.h/z
    zooms: list[Zoom]
    max_zoom: float
    frame_w: float = 0.0  # source frame size; 0 -> derive from base (centred)
    frame_h: float = 0.0


@dataclass
class CameraTrack:
    t: np.ndarray
    x: np.ndarray
    y: np.ndarray
    z: np.ndarray

    def __len__(self) -> int:
        return len(self.z)


@dataclass
class _Candidate:
    t0: float
    t1: float
    cx: float
    cy: float
    spread: float
    kind: str


# --------------------------------------------------------------------------- #
# Loading
# --------------------------------------------------------------------------- #

def load_recording(rec_dir: str | Path) -> tuple[Events, dict]:
    """Read meta.json + events.jsonl from a recording folder."""
    rec_dir = Path(rec_dir)
    meta_path = rec_dir / "meta.json"
    if not meta_path.exists():
        raise FileNotFoundError(f"{rec_dir} has no meta.json — is it an AutoFrame recording folder?")
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    if not isinstance(meta, dict):
        raise ValueError("meta.json must contain an object")
    disp = meta.get("display")
    if not isinstance(disp, dict):
        raise ValueError("meta.json is missing the display object")
    width = disp.get("pixelWidth")
    height = disp.get("pixelHeight")
    if type(width) is not int or type(height) is not int or min(width, height) <= 0:
        raise ValueError("meta.json is missing display.pixelWidth / pixelHeight")

    try:
        offset = float(meta.get("videoStartOffset") or 0.0)
        duration = float(meta.get("duration") or 0.0)
    except (ValueError, TypeError, OverflowError) as exc:
        raise ValueError("meta.json has invalid video timing") from exc
    if not math.isfinite(offset) or not math.isfinite(duration):
        raise ValueError("meta.json has invalid video timing")
    for key in ("videoFile", "eventsFile"):
        if key in meta and (not isinstance(meta[key], str) or not meta[key] or "\0" in meta[key]):
            raise ValueError(f"meta.json has an invalid {key}")

    move_t: list[float] = []
    move_x: list[float] = []
    move_y: list[float] = []
    clicks: list[tuple[float, float, float]] = []
    max_t = 0.0

    events_path = rec_dir / meta.get("eventsFile", "events.jsonl")
    if events_path.exists():
        with events_path.open(encoding="utf-8", errors="replace") as event_file:
            for line in event_file:
                try:
                    e = json.loads(line)
                    if not isinstance(e, dict) or e.get("type") not in ("move", "click", "rclick"):
                        continue
                    t = float(e["t"]) - offset
                    x = float(e["x"])
                    y = float(e["y"])
                except (ValueError, KeyError, TypeError, OverflowError):
                    continue
                if not all(map(math.isfinite, (t, x, y))):
                    continue
                x = min(max(x, 0.0), float(width))
                y = min(max(y, 0.0), float(height))
                if e["type"] == "move":
                    move_t.append(t)
                    move_x.append(x)
                    move_y.append(y)
                else:
                    clicks.append((t, x, y))
                max_t = max(max_t, t)

    if duration <= 0:
        duration = max(max_t, 0.5) + 0.25

    # Sort by time (the event tap and the cursor timer run on different threads).
    order = np.argsort(np.asarray(move_t, dtype=float), kind="stable")
    mt = np.asarray(move_t, dtype=float)[order] if move_t else np.array([0.0])
    mx = np.asarray(move_x, dtype=float)[order] if move_t else np.array([width / 2.0])
    my = np.asarray(move_y, dtype=float)[order] if move_t else np.array([height / 2.0])

    # Drop duplicate timestamps; np.interp needs strictly increasing xp.
    keep = np.concatenate(([True], np.diff(mt) > 1e-6)) if len(mt) > 1 else np.array([True])
    mt, mx, my = mt[keep], mx[keep], my[keep]

    clicks = sorted(c for c in clicks if -0.5 <= c[0] <= duration + 0.5)
    events = Events(width=width, height=height, duration=duration,
                    move_t=mt, move_x=mx, move_y=my, clicks=clicks)
    return events, meta


# --------------------------------------------------------------------------- #
# Planning
# --------------------------------------------------------------------------- #

def base_rect(width: int, height: int, aspect: float) -> Rect:
    """Largest rect with `aspect` centred in the source frame."""
    if width / height > aspect:
        h = float(height)
        w = h * aspect
    else:
        w = float(width)
        h = w / aspect
    return Rect((width - w) / 2.0, (height - h) / 2.0, w, h)


def _sample_path(ev: Events, rate: float = 30.0) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = max(2, int(math.ceil(ev.duration * rate)) + 1)
    ts = np.linspace(0.0, ev.duration, n)
    xs = np.interp(ts, ev.move_t, ev.move_x)
    ys = np.interp(ts, ev.move_t, ev.move_y)
    return ts, xs, ys


def _find_dwells(ts: np.ndarray, xs: np.ndarray, ys: np.ndarray,
                 radius: float, min_dwell: float) -> list[tuple[float, float, float, float]]:
    """Windows where the cursor stays within `radius` of where the window started."""
    out: list[tuple[float, float, float, float]] = []
    n = len(ts)
    i = 0
    while i < n:
        ax, ay = xs[i], ys[i]
        sx = sy = 0.0
        count = 0
        j = i
        while j < n and math.hypot(xs[j] - ax, ys[j] - ay) <= radius:
            sx += xs[j]
            sy += ys[j]
            count += 1
            j += 1
        span = ts[j - 1] - ts[i] if j > i else 0.0
        if span >= min_dwell and count >= 3:
            out.append((float(ts[i]), float(ts[j - 1]), float(sx / count), float(sy / count)))
            i = j
        else:
            i += 1
    return out


def _find_click_clusters(clicks: list[tuple[float, float, float]],
                         max_gap: float = 1.1, max_dist: float = 260.0) -> list[list[tuple[float, float, float]]]:
    clusters: list[list[tuple[float, float, float]]] = []
    cur: list[tuple[float, float, float]] = []
    for c in sorted(clicks):
        if not cur:
            cur = [c]
            continue
        last = cur[-1]
        cx = sum(p[1] for p in cur) / len(cur)
        cy = sum(p[2] for p in cur) / len(cur)
        if c[0] - last[0] <= max_gap and math.hypot(c[1] - cx, c[2] - cy) <= max_dist:
            cur.append(c)
        else:
            clusters.append(cur)
            cur = [c]
    if cur:
        clusters.append(cur)
    return clusters


def _is_parked_path(xs: np.ndarray, ys: np.ndarray, radius: float) -> bool:
    """Detect bounded pointer jitter around one stationary location.

    Measures against the midpoint of the movement bounds, not the first
    sample (which may sit at an extreme of the jitter): a cursor that
    oscillates between two points less than 2*radius apart is parked.
    """
    if len(xs) == 0:
        return True
    cx = (float(xs.min()) + float(xs.max())) / 2.0
    cy = (float(ys.min()) + float(ys.max())) / 2.0
    return bool(np.all(np.hypot(xs - cx, ys - cy) <= radius + 1e-6))


def build_plan(ev: Events, out_w: int, out_h: int, max_zoom: float = 2.0,
               min_dwell: float = 0.45, click_linger: float = 0.55,
               dwell_linger: float = 0.25) -> CameraPlan:
    """Decide where the camera should zoom in, and how far."""
    aspect = out_w / out_h if out_h else 16 / 9
    base = base_rect(ev.width, ev.height, aspect)
    if max_zoom <= 1.05 or ev.duration <= 0.3:
        return CameraPlan(base, [], max_zoom, float(ev.width), float(ev.height))

    ts, xs, ys = _sample_path(ev)
    min_dim = min(base.w, base.h)
    dwell_radius = 0.022 * min_dim
    click_radius = 0.22 * min_dim

    candidates: list[_Candidate] = []
    # A stationary pointer can oscillate between two positions that are each
    # within the dwell radius of the true centre but further than one radius
    # apart — which used to split it into a chain of dwells that later merged
    # into a recording-length zoom. Classify the whole path instead.
    parked = _is_parked_path(xs, ys, dwell_radius)
    dwells = [] if parked else _find_dwells(ts, xs, ys, dwell_radius, min_dwell)
    for (t0, t1, cx, cy) in dwells:
        # A cursor parked for most of the recording isn't a moment worth zooming.
        if (t1 - t0) > 0.70 * ev.duration:
            continue
        candidates.append(_Candidate(t0, t1, cx, cy, dwell_radius, "dwell"))

    valid_clicks = [c for c in ev.clicks if 0.0 <= c[0] < ev.duration]
    for cluster in _find_click_clusters(valid_clicks, max_dist=click_radius):
        cx = sum(p[1] for p in cluster) / len(cluster)
        cy = sum(p[2] for p in cluster) / len(cluster)
        spread = max(math.hypot(p[1] - cx, p[2] - cy) for p in cluster)
        candidates.append(_Candidate(cluster[0][0], cluster[-1][0], cx, cy, spread, "click"))

    # Merge candidates that overlap in time and space (a dwell around a click is one zoom).
    candidates.sort(key=lambda c: c.t0)
    merged: list[_Candidate] = []
    merge_gap = 0.55
    merge_dist = 0.18 * min_dim
    for c in candidates:
        if merged:
            m = merged[-1]
            if (c.t0 - m.t1 <= merge_gap and (c.t0 - m.t0) < 4.0
                    and math.hypot(c.cx - m.cx, c.cy - m.cy) <= merge_dist):
                w1 = max(m.t1 - m.t0, 0.05)
                w2 = max(c.t1 - c.t0, 0.05)
                nx = (m.cx * w1 + c.cx * w2) / (w1 + w2)
                ny = (m.cy * w1 + c.cy * w2) / (w1 + w2)
                spread = max(m.spread, c.spread, math.hypot(nx - m.cx, ny - m.cy))
                kind = "click" if "click" in (m.kind, c.kind) else "dwell"
                merged[-1] = _Candidate(min(m.t0, c.t0), max(m.t1, c.t1), nx, ny, spread, kind)
                continue
        merged.append(c)

    margin = 0.05 * min_dim
    zooms: list[Zoom] = []
    for c in merged:
        # Dwells at the very start/end aren't worth a zoom; a real click is,
        # even at t=0, because the user deliberately interacted there.
        if c.kind == "dwell" and (c.t1 <= 0.1 or c.t0 >= ev.duration - 0.25):
            continue
        # Keep the whole activity + margin inside the crop.
        fit = min_dim / max(2.0 * (c.spread + margin), 1.0)
        z = min(max_zoom, max(1.25, fit))
        # The crop is a sliding window of the source frame, so vertical/square
        # exports follow the activity instead of staying nailed to screen centre.
        half_w, half_h = base.w / (2.0 * z), base.h / (2.0 * z)
        cx = min(max(c.cx, half_w), ev.width - half_w)
        cy = min(max(c.cy, half_h), ev.height - half_h)

        t_in = max(0.0, c.t0 - 0.30)
        hold_end = c.t1 + (click_linger if c.kind == "click" else dwell_linger)
        t_out = hold_end

        # Hold the zoom until the cursor has been outside the crop for 0.22 s,
        # capped at 5 s of hold so a parked cursor can't make one endless zoom.
        crop_left, crop_top = cx - half_w, cy - half_h
        crop_right, crop_bottom = cx + half_w, cy + half_h
        cap = min(ev.duration, hold_end + 5.0)
        start_idx = int(np.searchsorted(ts, hold_end))
        end_idx = int(np.searchsorted(ts, cap, side="right"))
        outside_since: float | None = None
        left = False
        for idx in range(start_idx, end_idx):
            t = float(ts[idx])
            inside_crop = (crop_left <= xs[idx] <= crop_right
                           and crop_top <= ys[idx] <= crop_bottom)
            if not inside_crop:
                if outside_since is None:
                    outside_since = t
                if t - outside_since >= 0.22:
                    t_out = max(hold_end, outside_since + 0.22)
                    left = True
                    break
            else:
                outside_since = None
        if not left:
            t_out = cap
        t_out = min(t_out, ev.duration)

        if zooms and t_in < zooms[-1].t_out + 0.45:
            prev = zooms[-1]
            same_place = (math.hypot(prev.cx - cx, prev.cy - cy) < 0.25 * min_dim
                          and abs(prev.zoom - z) < 0.6)
            if same_place:
                prev.t_out = min(ev.duration, max(prev.t_out, t_out))
                if c.kind == "click":
                    prev.kind = "click"
                continue
            t_in = prev.t_out + 0.45
            if t_in >= ev.duration - 0.3:
                continue
            t_out = min(ev.duration, max(t_out, t_in + 0.35))

        if t_out <= t_in + 0.05:
            continue
        zooms.append(Zoom(t_in=t_in, t_out=t_out, cx=cx, cy=cy, zoom=z, kind=c.kind))

    return CameraPlan(base, zooms, max_zoom, float(ev.width), float(ev.height))


# --------------------------------------------------------------------------- #
# Camera track
# --------------------------------------------------------------------------- #

def camera_track(plan: CameraPlan, duration: float, out_fps: float,
                 omega: float = 11.0, zeta: float = 1.0,
                 substep: float = 1.0 / 240.0) -> CameraTrack:
    """Integrate a critically damped spring toward the plan, one sample per frame.

    omega=11 rad/s settles in ~0.5 s and is ~85% there by the time the zoom pre-roll ends; zeta=1 gives no overshoot. The spring is
    what makes the camera glide instead of cutting to the zoom.
    """
    n_frames = max(1, int(round(duration * out_fps)))
    base = plan.base
    cx0, cy0 = base.x + base.w / 2.0, base.y + base.h / 2.0
    zooms = sorted(plan.zooms, key=lambda zm: zm.t_in)

    def target(t: float) -> tuple[float, float, float]:
        for zm in zooms:
            if zm.t_in <= t <= zm.t_out:
                return zm.cx, zm.cy, zm.zoom
        return cx0, cy0, 1.0

    steps_per_frame = max(1, int(round((1.0 / out_fps) / substep)))
    h = (1.0 / out_fps) / steps_per_frame
    total_steps = n_frames * steps_per_frame

    x, y, z = cx0, cy0, 1.0
    vx = vy = vz = 0.0
    xs = np.empty(total_steps)
    ys = np.empty(total_steps)
    zs = np.empty(total_steps)
    k = omega * omega
    d = 2.0 * zeta * omega

    for i in range(total_steps):
        tx, ty, tz = target(i * h)
        vx += ((tx - x) * k - vx * d) * h
        vy += ((ty - y) * k - vy * d) * h
        vz += ((tz - z) * k - vz * d) * h
        x += vx * h
        y += vy * h
        z += vz * h
        xs[i] = x
        ys[i] = y
        zs[i] = z

    idx = np.arange(n_frames) * steps_per_frame
    fx = xs[idx]
    fy = ys[idx]
    fz = np.maximum(zs[idx], 1.0)

    # Never let the crop leave the source frame (spring start/stop can't show edges).
    fw = plan.frame_w or (base.x * 2.0 + base.w)
    fh = plan.frame_h or (base.y * 2.0 + base.h)
    half_w = base.w / (2.0 * fz)
    half_h = base.h / (2.0 * fz)
    fx = np.clip(fx, half_w, fw - half_w)
    fy = np.clip(fy, half_h, fh - half_h)

    times = np.arange(n_frames) / out_fps
    return CameraTrack(t=times, x=fx, y=fy, z=fz)


# --------------------------------------------------------------------------- #
# Debug helpers
# --------------------------------------------------------------------------- #

def plan_as_dict(plan: CameraPlan) -> dict:
    return {
        "base": {"x": plan.base.x, "y": plan.base.y, "w": plan.base.w, "h": plan.base.h},
        "max_zoom": plan.max_zoom,
        "zooms": [
            {"t_in": round(z.t_in, 3), "t_out": round(z.t_out, 3),
             "cx": round(z.cx, 1), "cy": round(z.cy, 1),
             "zoom": round(z.zoom, 3), "kind": z.kind}
            for z in plan.zooms
        ],
    }


def describe_plan(plan: CameraPlan) -> list[str]:
    lines = [f"zoom-1 crop {plan.base.w:.0f}x{plan.base.h:.0f} (centred) in {plan.frame_w:.0f}x{plan.frame_h:.0f}, max zoom {plan.max_zoom:g}x"]
    if not plan.zooms:
        lines.append("no zooms planned (no dwells or clicks worth zooming)")
    for z in plan.zooms:
        lines.append(f"  zoom {z.zoom:.2f}x  {z.t_in:6.2f}s -> {z.t_out:6.2f}s  at ({z.cx:.0f}, {z.cy:.0f})  [{z.kind}]")
    return lines
