"""Pixel-level regression tests for the compositor (click rings, determinism)."""

import unittest

import numpy as np
from PIL import Image

from autoframe_render.camera import Events, build_plan, camera_track
from autoframe_render.compose import Compositor, Style

W, H, FPS = 1280, 720, 30.0
CLICK_T, CLICK_X, CLICK_Y = 1.0, 640.0, 360.0


def _events(click: bool) -> Events:
    times = np.arange(0.0, 3.0, 1.0 / 60.0)
    xs = np.full_like(times, CLICK_X)
    ys = np.full_like(times, CLICK_Y)
    clicks = [(CLICK_T, CLICK_X, CLICK_Y)] if click else []
    return Events(W, H, 3.0, times, xs, ys, clicks)


def _frame(click: bool) -> tuple[np.ndarray, np.ndarray]:
    ev = _events(click)
    style = Style(out_w=W, out_h=H, background=None, padding=0.0, radius=0.0)
    plan = build_plan(ev, W, H, max_zoom=1.0)
    track = camera_track(plan, ev.duration, FPS)
    comp = Compositor(ev, plan, track, style)
    frame = Image.new("RGB", (W, H), (90, 110, 130))
    return np.asarray(comp.render(frame, 32)), np.asarray(comp.render(frame, 32))


class ClickRingTests(unittest.TestCase):
    def test_ring_is_drawn_near_the_click_and_nowhere_else(self):
        with_click, again = _frame(True)
        without_click, _ = _frame(False)

        # Rendering is deterministic.
        np.testing.assert_array_equal(with_click, again)

        # The ring changes pixels ...
        changed = np.any(with_click != without_click, axis=-1)
        self.assertTrue(changed.any(), "click ring did not change any pixel")

        # ... only around the click point (mapped 1:1 here: zoom is off).
        ys, xs = np.nonzero(changed)
        self.assertLessEqual(float(np.abs(xs - CLICK_X).max()), 40.0)
        self.assertLessEqual(float(np.abs(ys - CLICK_Y).max()), 40.0)

        # Unrelated parts of the canvas are untouched.
        for (x, y) in [(0, 0), (W - 1, 0), (0, H - 1), (W - 1, H - 1), (100, 600)]:
            self.assertTrue(np.array_equal(with_click[y, x], without_click[y, x]))

    def test_ring_expires_after_its_lifetime(self):
        ev = _events(True)
        style = Style(out_w=W, out_h=H, background=None, padding=0.0, radius=0.0)
        plan = build_plan(ev, W, H, max_zoom=1.0)
        track = camera_track(plan, ev.duration, FPS)
        comp = Compositor(ev, plan, track, style)
        ev_plain = _events(False)
        comp_plain = Compositor(ev_plain, plan, track, style)
        frame = Image.new("RGB", (W, H), (90, 110, 130))

        late = 60  # t = 2.0 s -> 1.0 s after the click, past the 0.45 s ring life
        a = np.asarray(comp.render(frame, late))
        b = np.asarray(comp_plain.render(frame, late))
        np.testing.assert_array_equal(a, b)


if __name__ == "__main__":
    unittest.main()
