"""Per-frame compositor: camera crop, background, rounded corners, cursor, click rings."""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from .camera import CameraPlan, CameraTrack, Events

# (top, mid, glow) gradient stops.
GRADIENTS: dict[str, tuple[tuple[int, int, int], ...]] = {
    "aurora": ((14, 22, 48), (72, 34, 110), (18, 86, 108)),
    "dusk": ((32, 18, 40), (128, 48, 74), (226, 122, 84)),
    "ocean": ((6, 26, 48), (10, 74, 110), (36, 150, 150)),
    "slate": ((24, 26, 30), (44, 48, 56), (72, 78, 90)),
    "paper": ((238, 234, 226), (214, 208, 198), (188, 180, 168)),
}

# Classic pointer, normalized to a ~0.70 x 1.0 box (x right, y down).
_ARROW = [(0.0, 0.0), (0.0, 0.86), (0.235, 0.66), (0.40, 1.0),
          (0.565, 0.925), (0.405, 0.60), (0.70, 0.60)]


@dataclass
class Style:
    out_w: int
    out_h: int
    background: str | None = "aurora"   # None -> full-bleed, no backdrop
    padding: float = 0.045              # fraction of min(out_w, out_h)
    radius: float = 0.024               # fraction of min(out_w, out_h)


def make_background(w: int, h: int, preset: str = "aurora") -> Image.Image:
    c0, c1, c2 = GRADIENTS.get(preset, GRADIENTS["aurora"])
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / max(w - 1, 1)
    v = yy / max(h - 1, 1)
    diag = np.clip(u * 0.55 + v * 0.45, 0.0, 1.0)
    r = np.sqrt((u - 0.5) ** 2 + (v - 0.42) ** 2) / 0.75
    glow = np.clip(1.0 - r, 0.0, 1.0) ** 2
    a = np.array(c0, dtype=np.float32)
    b = np.array(c1, dtype=np.float32)
    c = np.array(c2, dtype=np.float32)
    img = a + (b - a) * diag[..., None]
    img = img + (c - img) * (glow * 0.55)[..., None]
    # Light dithering stops 8-bit gradient banding after encoding.
    rng = np.random.default_rng(7)
    img = img + rng.uniform(-0.6, 0.6, size=img.shape).astype(np.float32)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")


@lru_cache(maxsize=64)
def cursor_sprite(height: int) -> Image.Image:
    """Arrow cursor with a white outline and soft drop shadow, RGBA.

    The hotspot (arrow tip) is at (margin, margin) inside the returned image.
    """
    h = max(8, int(height))
    margin = int(round(h * 0.35))
    box_w = int(round(h * 0.70))
    w = box_w + 2 * margin
    ht = h + 2 * margin
    pts = [(margin + x * box_w, margin + y * h) for (x, y) in _ARROW]
    outline = max(2, int(round(h * 0.13)))

    # shadow
    shadow = Image.new("RGBA", (w, ht), (0, 0, 0, 0))
    ds = ImageDraw.Draw(shadow)
    ds.polygon(pts, fill=(0, 0, 0, 120))
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(1.0, h * 0.11)))
    sprite = Image.new("RGBA", (w, ht), (0, 0, 0, 0))
    sprite.alpha_composite(shadow, (0, max(1, int(round(h * 0.06)))))

    # white stroke underneath, black fill on top
    layer = Image.new("RGBA", (w, ht), (0, 0, 0, 0))
    dl = ImageDraw.Draw(layer)
    dl.line(pts + [pts[0]], fill=(255, 255, 255, 255), width=outline, joint="curve")
    dl.polygon(pts, fill=(255, 255, 255, 255))
    sprite.alpha_composite(layer)
    fill = Image.new("RGBA", (w, ht), (0, 0, 0, 0))
    df = ImageDraw.Draw(fill)
    df.polygon(pts, fill=(16, 16, 18, 255))
    sprite.alpha_composite(fill)
    return sprite


class Compositor:
    """Renders one output frame at a time from a decoded source frame."""

    def __init__(self, events: Events, plan: CameraPlan, track: CameraTrack, style: Style):
        self.events = events
        self.plan = plan
        self.track = track
        self.style = style
        self.W, self.H = style.out_w, style.out_h
        self.base = plan.base
        self.click_events = sorted((c for c in events.clicks if c[0] >= -0.2), key=lambda c: c[0])

        if style.background is None:
            self.cx0, self.cy0, self.cw, self.ch = 0, 0, self.W, self.H
            self.radius = 0
            self.mask: Image.Image | None = None
            self.bg = Image.new("RGB", (self.W, self.H), (0, 0, 0))
        else:
            pad = int(round(style.padding * min(self.W, self.H)))
            self.cw = self.W - 2 * pad
            self.ch = int(round(self.cw * self.H / self.W))
            self.cx0 = pad
            self.cy0 = (self.H - self.ch) // 2
            self.radius = int(round(style.radius * min(self.W, self.H)))
            self.mask = self._rounded_mask(self.cw, self.ch, self.radius)
            self.bg = self._build_bg(style.background)

    # ---- static backdrop ------------------------------------------------- #

    @staticmethod
    def _rounded_mask(w: int, h: int, r: int) -> Image.Image:
        m = Image.new("L", (w, h), 0)
        d = ImageDraw.Draw(m)
        d.rounded_rectangle([0, 0, w - 1, h - 1], radius=max(0, r), fill=255)
        return m

    def _build_bg(self, preset: str) -> Image.Image:
        grad = make_background(self.W, self.H, preset)
        rgba = grad.convert("RGBA")
        w, h, r = self.cw, self.ch, self.radius

        blur = max(4.0, 0.035 * self.W)
        offset_y = int(round(0.018 * self.H))
        pad_shadow = int(blur * 3)
        sh = Image.new("RGBA", (w + 2 * pad_shadow, h + 2 * pad_shadow), (0, 0, 0, 0))
        d = ImageDraw.Draw(sh)
        d.rounded_rectangle([pad_shadow, pad_shadow, pad_shadow + w - 1, pad_shadow + h - 1],
                            radius=r, fill=(0, 0, 0, 150))
        sh = sh.filter(ImageFilter.GaussianBlur(blur))
        rgba.alpha_composite(sh, (self.cx0 - pad_shadow, self.cy0 - pad_shadow + offset_y))

        # Subtle 1px rim so dark content doesn't melt into dark wallpapers.
        rim = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        dr = ImageDraw.Draw(rim)
        dr.rounded_rectangle([0, 0, w - 1, h - 1], radius=r,
                             outline=(255, 255, 255, 36), width=max(1, self.W // 900))
        rgba.alpha_composite(rim, (self.cx0, self.cy0))
        return rgba.convert("RGB")

    # ---- mapping helpers ------------------------------------------------- #

    def _to_canvas(self, px: float, py: float, left: float, top: float,
                   cw_src: float, ch_src: float) -> tuple[float, float]:
        u = (px - left) / cw_src
        v = (py - top) / ch_src
        return self.cx0 + u * self.cw, self.cy0 + v * self.ch

    # ---- per-frame ------------------------------------------------------- #

    def render(self, frame: Image.Image, index: int) -> Image.Image:
        i = min(index, len(self.track) - 1)
        t = float(self.track.t[i])
        z = float(self.track.z[i])
        cx = float(self.track.x[i])
        cy = float(self.track.y[i])

        cw_src = self.base.w / z
        ch_src = self.base.h / z
        left = cx - cw_src / 2.0
        top = cy - ch_src / 2.0

        # Subpixel crop + scale in one pass. resize(box=...) takes a float box,
        # so the camera doesn't snap to whole pixels, and LANCZOS antialiases
        # the downscale for free. ~3x faster than Image.transform here.
        box = (left, top, left + cw_src, top + ch_src)
        cropped = frame.resize((self.cw, self.ch), resample=Image.Resampling.LANCZOS, box=box)

        if self.style.background is None:
            out = cropped
        else:
            out = self.bg.copy()
            out.paste(cropped, (self.cx0, self.cy0), self.mask)

        out = self._draw_rings(out, t, z, left, top, cw_src, ch_src)
        out = self._draw_cursor(out, t, z, left, top, cw_src, ch_src)
        return out

    def _draw_rings(self, out: Image.Image, t: float, z: float,
                    left: float, top: float, cw_src: float, ch_src: float) -> Image.Image:
        life = 0.45
        overlay: Image.Image | None = None
        draw: ImageDraw.ImageDraw | None = None
        for (ct, px, py) in self.click_events:
            age = t - ct
            if age < 0.0 or age > life:
                continue
            p = age / life
            X, Y = self._to_canvas(px, py, left, top, cw_src, ch_src)
            base_r = 0.018 * self.H * (1.0 + 0.20 * (z - 1.0))
            ease = 1.0 - (1.0 - p) ** 2
            r = base_r * (0.55 + 1.65 * ease)
            alpha = int(200 * (1.0 - p) ** 1.6)
            if alpha <= 3:
                continue
            if overlay is None:
                overlay = Image.new("RGBA", (self.W, self.H), (0, 0, 0, 0))
                draw = ImageDraw.Draw(overlay)
            w = max(2, int(round(self.H * 0.0045)))
            # Dark halo underneath so the ring stays visible on light UIs.
            draw.ellipse([X - r, Y - r, X + r, Y + r], outline=(0, 0, 0, int(alpha * 0.32)), width=w + 2)
            draw.ellipse([X - r, Y - r, X + r, Y + r], outline=(255, 255, 255, alpha), width=w)
        if overlay is not None:
            out.paste(overlay, (0, 0), overlay)
        return out

    def _draw_cursor(self, out: Image.Image, t: float, z: float,
                     left: float, top: float, cw_src: float, ch_src: float) -> Image.Image:
        px, py = self.events.cursor_at(t)
        X, Y = self._to_canvas(px, py, left, top, cw_src, ch_src)
        if X < -80 or Y < -80 or X > self.W + 80 or Y > self.H + 80:
            return out
        grow = min(1.0 + 0.22 * (z - 1.0), 1.6)
        h = max(8, int(round(0.040 * self.H * grow)))
        sprite = cursor_sprite(h)
        margin = int(round(h * 0.35))
        out.paste(sprite, (int(round(X)) - margin, int(round(Y)) - margin), sprite)
        return out
