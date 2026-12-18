#!/usr/bin/env python3
"""Synthetic 'app screen' demo recording for docs + renderer tuning.

Draws a fake design-tool window frame by frame with Pillow, animates a few
things (chart bars growing, a checkbox toggling on click, a tooltip on the
bar chart), writes video.mp4 + events.jsonl + meta.json into OUT, so the
renderer has a realistic recording with dwells and clicks to zoom into.

    python3 render/tools/make_demo.py /tmp/af-demo
    cd render && python3 -m autoframe_render /tmp/af-demo -o /tmp/af-demo/out.mp4
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H, FPS, DUR = 1280, 720, 60, 7.0

# palette
BG = (244, 241, 234)
INK = (28, 32, 48)
MUTED = (112, 118, 134)
SIDEBAR = (27, 30, 38)
TOPBAR = (23, 26, 33)
CARD = (255, 255, 255)
ACCENT = (105, 108, 246)
ACCENT_SOFT = (232, 232, 254)
GREEN = (46, 184, 114)

# geometry
SB_W, TB_H = 232, 48
MAIN_X = SB_W

TASKS = ["Pick a release name", "Record the demo", "Write the changelog"]
TASK_Y0, TASK_H, TASK_GAP = 280, 58, 14
CHECK_X = 272 + 32
BAR_VALUES = [42, 58, 51, 74, 66, 96, 148]
BAR_LABELS = ["M", "T", "W", "T", "F", "S", "S"]

CLICK_CHECK = (3.2, CHECK_X, TASK_Y0 + (TASK_H + TASK_GAP) + TASK_H / 2)
CHART_X, CHART_Y, CHART_W, CHART_H = 690, 164, 540, 250
BAR_BASE_Y = CHART_Y + CHART_H - 42
BAR_MAX_H = 100
LAST_BAR_X = CHART_X + 60 + 6 * 66 + 22
CLICK_BAR = (5.0, LAST_BAR_X, BAR_BASE_Y - BAR_MAX_H * 0.75)


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    for path, index in (("/System/Library/Fonts/SFNS.ttf", 0),
                        ("/System/Library/Fonts/HelveticaNeue.ttc", 1 if bold else 0),
                        ("/System/Library/Fonts/Helvetica.ttc", 1 if bold else 0)):
        try:
            return ImageFont.truetype(path, size, index=index)
        except OSError:
            continue
    return ImageFont.load_default()


F_H1 = font(30)
F_H2 = font(17)
F_BODY = font(15)
F_SMALL = font(13)
F_TINY = font(11)
F_BIG = font(30)


def rr(d: ImageDraw.ImageDraw, box, radius=12, fill=None, outline=None, width=1):
    d.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def draw_static() -> Image.Image:
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)

    # ---- top bar ---------------------------------------------------------- #
    d.rectangle([0, 0, W, TB_H], fill=TOPBAR)
    for i, col in enumerate([(255, 95, 87), (254, 188, 46), (40, 200, 64)]):
        d.ellipse([20 + i * 20, TB_H // 2 - 6, 32 + i * 20, TB_H // 2 + 6], fill=col)
    title = "Launch checklist — Canvas"
    tw = d.textlength(title, font=F_SMALL)
    d.text(((W - tw) / 2, TB_H / 2 - 8), title, font=F_SMALL, fill=(160, 168, 184))
    for i, w in enumerate([58, 42, 74]):
        x = W - 210 + [0, 70, 124][i]
        rr(d, [x, TB_H // 2 - 11, x + w, TB_H // 2 + 11], 11, fill=(44, 49, 60))
    d.ellipse([W - 38, TB_H // 2 - 12, W - 14, TB_H // 2 + 12], fill=ACCENT)

    # ---- sidebar ---------------------------------------------------------- #
    d.rectangle([0, TB_H, SB_W, H], fill=SIDEBAR)
    d.text((24, TB_H + 26), "WORKSPACE", font=F_TINY, fill=(92, 101, 119))
    items = ["Overview", "Launch checklist", "Design review", "Assets", "Analytics", "Settings"]
    for i, name in enumerate(items):
        y = TB_H + 48 + i * 50
        active = i == 1
        if active:
            rr(d, [12, y, SB_W - 12, y + 40], 10, fill=(43, 49, 64))
            rr(d, [12, y + 8, 15, y + 32], 2, fill=ACCENT)
        icon_col = ACCENT if active else (70, 78, 94)
        rr(d, [28, y + 12, 44, y + 28], 4, fill=icon_col)
        d.text((56, y + 11), name, font=F_BODY, fill=(236, 238, 244) if active else (150, 158, 174))
    # “new page” footer button
    rr(d, [16, H - 58, SB_W - 16, H - 18], 10, outline=(56, 62, 78), width=1)
    d.text((84, H - 48), "+  New page", font=F_SMALL, fill=(150, 158, 174))

    # ---- heading ---------------------------------------------------------- #
    d.text((272, 78), "Launch checklist", font=F_H1, fill=INK)
    d.text((272, 122), "Updated 2 min ago  ·  8 tasks  ·  5 done", font=F_SMALL, fill=MUTED)

    # ---- progress card ---------------------------------------------------- #
    rr(d, [272, 160, 652, 252], 16, fill=CARD)
    d.text((296, 176), "Progress", font=F_SMALL, fill=MUTED)
    d.text((296, 196), "62%", font=F_BIG, fill=INK)
    rr(d, [400, 212, 628, 222], 5, fill=(232, 232, 240))
    rr(d, [400, 212, 400 + int(228 * 0.62), 222], 5, fill=ACCENT)

    # ---- lower-right: team card ------------------------------------------- #
    rr(d, [CHART_X, 432, CHART_X + CHART_W, 642], 16, fill=CARD)
    d.text((CHART_X + 24, 448), "Team", font=F_H2, fill=INK)
    team = [("Maya Chen", "Owner", ACCENT), ("Jon Park", "Reviewer", GREEN), ("Ari Singh", "Design", (240, 150, 60))]
    for i, (name, role, col) in enumerate(team):
        y = 486 + i * 50
        d.ellipse([CHART_X + 24, y, CHART_X + 60, y + 36], fill=col)
        d.text((CHART_X + 76, y + 2), name, font=F_BODY, fill=INK)
        d.text((CHART_X + 76, y + 20), role, font=F_TINY, fill=MUTED)
        px = CHART_X + CHART_W - 110
        rr(d, [px, y + 8, px + 84, y + 28], 10, fill=(240, 240, 246))
        d.text((px + 14, y + 11), "Active now", font=F_TINY, fill=MUTED)

    # ---- chart card shell ------------------------------------------------- #
    rr(d, [CHART_X, CHART_Y, CHART_X + CHART_W, CHART_Y + CHART_H], 16, fill=CARD)
    d.text((CHART_X + 24, CHART_Y + 18), "Signups this week", font=F_H2, fill=INK)
    d.text((CHART_X + CHART_W - 96, CHART_Y + 22), "+18% vs last", font=F_SMALL, fill=GREEN)
    d.line([CHART_X + 24, BAR_BASE_Y + 1, CHART_X + CHART_W - 24, BAR_BASE_Y + 1], fill=(234, 234, 240), width=1)
    for i, label in enumerate(BAR_LABELS):
        x = CHART_X + 60 + i * 66
        d.text((x + 22 - d.textlength(label, font=F_TINY) / 2, BAR_BASE_Y + 10), label, font=F_TINY, fill=MUTED)
    return img


STATIC: Image.Image | None = None


def draw_dynamic(img: Image.Image, t: float) -> None:
    d = ImageDraw.Draw(img)
    # ---- task rows -------------------------------------------------------- #
    for i, text in enumerate(TASKS):
        y = TASK_Y0 + i * (TASK_H + TASK_GAP)
        rr(d, [272, y, 652, y + TASK_H], 12, fill=CARD)
        cx, cy = CHECK_X, y + TASK_H // 2
        done = i == 0 or (i == 1 and t >= CLICK_CHECK[0])
        active = i == 1 and t < CLICK_CHECK[0]
        if done:
            d.ellipse([cx - 11, cy - 11, cx + 11, cy + 11], fill=ACCENT)
            d.line([cx - 5, cy, cx - 1, cy + 4, cx + 6, cy - 4], fill=(255, 255, 255), width=2, joint="curve")
        elif active:
            d.ellipse([cx - 11, cy - 11, cx + 11, cy + 11], fill=ACCENT_SOFT, outline=ACCENT, width=2)
        else:
            d.ellipse([cx - 11, cy - 11, cx + 11, cy + 11], outline=(198, 200, 212), width=2)
        col = MUTED if done else INK
        d.text((272 + 62, y + 18), text, font=F_BODY, fill=col)
        if done:
            tw = d.textlength(text, font=F_BODY)
            d.line([272 + 62, y + 27, 272 + 62 + tw, y + 27], fill=(190, 194, 206), width=1)
        tag = "Done" if done else ("Now" if active else "Next")
        tcol = GREEN if done else (ACCENT if active else MUTED)
        bg = (232, 246, 238) if done else (ACCENT_SOFT if active else (240, 240, 246))
        px = 652 - 76
        rr(d, [px, y + 17, px + 56, y + 41], 12, fill=bg)
        d.text((px + 28 - d.textlength(tag, font=F_TINY) / 2, y + 23), tag, font=F_TINY, fill=tcol)

    # ---- chart bars (grow in during the first 2.2 s) --------------------- #
    grow = min(1.0, max(0.0, (t - 0.25) / 1.5))
    for i, value in enumerate(BAR_VALUES):
        v = value * min(1.0, max(0.0, grow * 1.6 - i * 0.08))
        bh = int(BAR_MAX_H * v / max(BAR_VALUES))
        x = CHART_X + 60 + i * 66
        col = ACCENT if i < 6 else (70, 72, 200)
        if bh > 0:
            rr(d, [x, BAR_BASE_Y - bh, x + 44, BAR_BASE_Y], 8, fill=col)
        if i == 6 and t >= CLICK_BAR[0]:
            tip = f"Sun  ·  {value}"
            tw = d.textlength(tip, font=F_SMALL)
            bx = min(x + 22 - tw / 2 - 10, W - tw - 34)
            rr(d, [bx, BAR_BASE_Y - bh - 40, bx + tw + 20, BAR_BASE_Y - bh - 12], 8, fill=INK)
            d.text((bx + 10, BAR_BASE_Y - bh - 36), tip, font=F_SMALL, fill=(255, 255, 255))


def cursor_at(t: float) -> tuple[float, float]:
    # waypoints: start -> sidebar item -> task checkbox -> chart bar -> rest
    sidebar = (128.0, TB_H + 48 + 50 + 20.0)
    check = (CLICK_CHECK[1] + 16.0, CLICK_CHECK[2] + 6.0)
    bar = (CLICK_BAR[1] + 8.0, CLICK_BAR[2])
    knots_t = [0.0, 0.85, 2.0, 2.75, 4.0, 4.75, 6.2, DUR]
    knots = [(1090.0, 600.0), sidebar, sidebar, check, check, bar, bar, bar]
    for i in range(len(knots_t) - 1):
        if knots_t[i] <= t <= knots_t[i + 1]:
            u = (t - knots_t[i]) / (knots_t[i + 1] - knots_t[i])
            u = u * u * (3 - 2 * u)  # ease in/out like a tracked-cursor smoothed move
            x0, y0 = knots[i]
            x1, y1 = knots[i + 1]
            return x0 + (x1 - x0) * u, y0 + (y1 - y0) * u
    return knots[-1]


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__.strip())
        return 2
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    global STATIC
    STATIC = draw_static()

    video = out / "video.mp4"
    enc = subprocess.Popen([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "pipe:0",
        "-c:v", "libx264", "-preset", "medium", "-crf", "16", "-pix_fmt", "yuv420p",
        "-movflags", "+faststart", str(video),
    ], stdin=subprocess.PIPE)
    assert enc.stdin is not None

    n = int(round(DUR * FPS))
    for i in range(n):
        t = i / FPS
        img = STATIC.copy()
        draw_dynamic(img, t)
        enc.stdin.write(img.tobytes())
    enc.stdin.close()
    if enc.wait() != 0:
        print("ffmpeg failed writing the demo video", file=sys.stderr)
        return 1

    lines = []
    for i in range(n):
        t = i / FPS
        x, y = cursor_at(t)
        lines.append(f'{{"t":{t:.4f},"type":"move","x":{x:.1f},"y":{y:.1f}}}')
    for ct, cx, cy in (CLICK_CHECK, CLICK_BAR):
        lines.append(f'{{"t":{ct:.4f},"type":"click","x":{cx:.1f},"y":{cy:.1f}}}')
    (out / "events.jsonl").write_text("\n".join(lines) + "\n")

    meta = {
        "version": 1, "fps": FPS, "codec": "h264",
        "display": {"frameX": 0, "frameY": 0, "pointWidth": W, "pointHeight": H,
                    "pixelWidth": W, "pixelHeight": H, "scale": 1.0},
        "startedAt": "2026-01-01T00:00:00Z", "videoFile": video.name,
        "eventsFile": "events.jsonl", "duration": DUR,
        "frameCount": n, "droppedFrames": 0, "videoStartOffset": 0.0, "clicksCaptured": True,
    }
    (out / "meta.json").write_text(json.dumps(meta, indent=2))
    print(f"demo recording written to {out}")
    print(f"render: cd render && python3 -m autoframe_render {out} -o {out}/out.mp4")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
