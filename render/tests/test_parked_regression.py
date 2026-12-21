import unittest

import numpy as np

from autoframe_render.camera import Events, build_plan


class ParkedCursorRegressionTests(unittest.TestCase):

    def make_parked(self, clicks=None):
        # Individual offsets stay inside the nominal dwell radius, but opposite
        # offsets are farther apart than that radius — which used to split a
        # parked cursor into multiple dwell candidates.
        t = np.arange(751, dtype=float) / 30.0
        x = 960.0 + np.where(np.floor(t).astype(int) % 2 == 0, -18.0, 18.0)
        y = np.full_like(t, 540.0)
        return Events(1920, 1080, 25.0, t, x, y, clicks or [])

    def test_parked_jitter_does_not_zoom(self):
        ev = self.make_parked()
        plan = build_plan(ev, 1920, 1080)
        self.assertEqual(plan.zooms, [])

    def test_parked_cursor_still_allows_clicks(self):
        ev = self.make_parked([(12.0, 960.0, 540.0)])
        plan = build_plan(ev, 1920, 1080)
        clicks = [z for z in plan.zooms if z.kind == "click"]
        self.assertTrue(clicks)
        self.assertTrue(any(z.t_in <= 12.0 <= z.t_out for z in clicks))

    def test_parked_retina_cursor(self):
        t = np.arange(751, dtype=float) / 30.0
        x = 1397.0 + np.where(np.floor(t).astype(int) % 2 == 0, -25.0, 25.0)
        y = np.full_like(t, 1004.0)
        ev = Events(2940, 1912, 25.0, t, x, y, [])
        self.assertEqual(build_plan(ev, 1920, 1080).zooms, [])


if __name__ == "__main__":
    unittest.main()
