"""Pure-python checks for the auto-zoom camera math (no video or screen needed)."""
import math
import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from autoframe_render.camera import Events, base_rect, build_plan, camera_track


def make_events(duration=6.0, width=1920, height=1080, clicks=None):
    rate = 60.0
    t = np.arange(0.0, duration, 1.0 / rate)
    knots_t = [0.0, 1.0, 1.05, 3.0, 3.1, 5.9, 6.0]
    knots_x = [800, 800, 1400, 1400, 1400, 300, 300]
    knots_y = [540, 540, 600, 600, 600, 300, 300]
    x = np.interp(t, knots_t, knots_x)
    y = np.interp(t, knots_t, knots_y)
    return Events(width=width, height=height, duration=duration,
                  move_t=t, move_x=x, move_y=y, clicks=clicks or [])


def crop_inside(limit, center, zoom, zoom1_size):
    half = zoom1_size / (2.0 * zoom)
    return center - half >= -1e-6 and center + half <= limit + 1e-6


class CameraPlanTests(unittest.TestCase):
    def test_base_rect_matches_aspect_and_is_centred(self):
        for aspect in (16 / 9, 4 / 5, 9 / 16, 1.0):
            r = base_rect(3024, 1964, aspect)
            self.assertAlmostEqual(r.w / r.h, aspect, places=4)
            self.assertAlmostEqual(r.x + r.w / 2, 3024 / 2, places=3)
            self.assertAlmostEqual(r.y + r.h / 2, 1964 / 2, places=3)
            self.assertGreaterEqual(r.x, -1e-9)
            self.assertGreaterEqual(r.y, -1e-9)
            self.assertLessEqual(r.x + r.w, 3024 + 1e-6)
            self.assertLessEqual(r.y + r.h, 1964 + 1e-6)

    def test_dwell_produces_clamped_zoom(self):
        ev = make_events()
        plan = build_plan(ev, 1920, 1080, max_zoom=2.0)
        self.assertTrue(plan.zooms, "expected a zoom from the dwell at (1400, 600)")
        covering = [z for z in plan.zooms if z.t_in <= 2.0 <= z.t_out]
        self.assertTrue(covering, "expected a zoom covering t=2.0")
        z = covering[0]
        self.assertGreaterEqual(z.zoom, 1.25)
        self.assertLessEqual(z.zoom, 2.0 + 1e-9)
        self.assertTrue(crop_inside(ev.width, z.cx, z.zoom, plan.base.w))
        self.assertTrue(crop_inside(ev.height, z.cy, z.zoom, plan.base.h))
        for a, b in zip(plan.zooms, plan.zooms[1:]):
            self.assertGreaterEqual(b.t_in, a.t_out + 0.45 - 1e-6, "zooms must not overlap")

    def test_parked_cursor_is_not_one_endless_zoom(self):
        rate = 60.0
        t = np.arange(0, 6.0, 1 / rate)
        ev = Events(1920, 1080, 6.0, t, np.full_like(t, 960.0), np.full_like(t, 540.0), [])
        plan = build_plan(ev, 1920, 1080, 2.0)
        self.assertEqual(plan.zooms, [])

    def test_clicks_zoom_around_the_cluster(self):
        ev = make_events(clicks=[(2.0, 1400.0, 600.0), (2.4, 1420.0, 610.0)])
        plan = build_plan(ev, 1920, 1080, max_zoom=2.0)
        clicks = [z for z in plan.zooms if z.kind == "click"]
        self.assertTrue(clicks)
        z = clicks[0]
        self.assertTrue(z.t_in <= 2.0 <= z.t_out)
        # 0.55s click linger
        self.assertGreaterEqual(z.t_out, 2.4 + 0.55 - 0.01)

    def test_vertical_crop_follows_activity_off_centre(self):
        ev = make_events()
        plan = build_plan(ev, 1080, 1920, max_zoom=2.0)
        self.assertAlmostEqual(plan.base.w, 1080 * 9 / 16, places=2)
        covering = [z for z in plan.zooms if z.t_in <= 2.0 <= z.t_out]
        self.assertEqual(len(covering), 1)
        z = covering[0]
        self.assertAlmostEqual(z.cx, 1400.0, delta=40.0)
        self.assertTrue(crop_inside(ev.width, z.cx, z.zoom, plan.base.w))
        self.assertTrue(crop_inside(ev.height, z.cy, z.zoom, plan.base.h))

    def test_zero_zoom_means_no_zooms(self):
        ev = make_events()
        plan = build_plan(ev, 1920, 1080, max_zoom=1.0)
        self.assertEqual(plan.zooms, [])


class CameraTrackTests(unittest.TestCase):
    def setUp(self):
        self.ev = make_events()
        self.plan = build_plan(self.ev, 1920, 1080, max_zoom=2.0)
        self.track = camera_track(self.plan, self.ev.duration, 60.0)

    def test_frame_count_and_shapes(self):
        self.assertEqual(len(self.track), int(round(self.ev.duration * 60)))
        for arr in (self.track.t, self.track.x, self.track.y, self.track.z):
            self.assertEqual(len(arr), len(self.track))

    def test_zoom_in_dwell_and_back_out(self):
        mid = np.where((self.track.t > 1.6) & (self.track.t < 2.8))[0]
        self.assertGreater(float(self.track.z[mid].max()), 1.3)
        self.assertLessEqual(float(self.track.z.max()), self.plan.max_zoom + 1e-6)
        self.assertAlmostEqual(float(self.track.z[0]), 1.0, places=2)
        self.assertAlmostEqual(float(self.track.z[-1]), 1.0, places=2)

    def test_smoothness_and_clamping(self):
        dz = np.abs(np.diff(self.track.z))
        self.assertLess(float(dz.max()), 0.08, "zoom should ease, not jump")
        b = self.plan.base
        half_w = b.w / (2.0 * self.track.z)
        half_h = b.h / (2.0 * self.track.z)
        self.assertTrue(np.all(self.track.x - half_w >= -1e-6))
        self.assertTrue(np.all(self.track.x + half_w <= self.ev.width + 1e-6))
        self.assertTrue(np.all(self.track.y - half_h >= -1e-6))
        self.assertTrue(np.all(self.track.y + half_h <= self.ev.height + 1e-6))
        self.assertTrue(np.all(self.track.z >= 1.0 - 1e-9))


if __name__ == "__main__":
    unittest.main()
