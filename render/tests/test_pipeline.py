import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np

from autoframe_render.camera import Events, build_plan
from autoframe_render.pipeline import (QUEUE_BUDGET, build_decode_cmd,
                                       build_encode_cmd, worker_limits)
from autoframe_render.render import main


class CommandBuilderTests(unittest.TestCase):

    def command(self, encoder="libx264", fps=60.0):
        return build_encode_cmd("video.mp4", "out.mp4", 1920, 1080, fps, 1500, encoder)

    def test_x264_has_no_hevc_tag(self):
        self.assertNotIn("-tag:v", self.command())

    def test_hevc_tag_before_movflags(self):
        cmd = self.command("libx265")
        idx = cmd.index("-tag:v")
        self.assertEqual(cmd[idx + 1], "hvc1")
        self.assertLess(idx, cmd.index("-movflags"))

    def test_duration_not_shortest(self):
        cmd = self.command()
        self.assertNotIn("-shortest", cmd)
        self.assertEqual(cmd[cmd.index("-t") + 1], "25.000000")

    def test_optional_source_audio(self):
        cmd = self.command()
        self.assertIn("1:a:0?", cmd)
        self.assertEqual(cmd[cmd.index("-c:a") + 1], "aac")

    def test_rgb_encode_sets_explicit_bt709_matrix_range_and_srgb_transfer(self):
        cmd = self.command()
        vf = cmd[cmd.index("-vf") + 1]
        self.assertIn("scale=out_color_matrix=bt709:out_range=tv", vf)
        self.assertIn("color_primaries=bt709", vf)
        self.assertIn("color_trc=iec61966-2-1", vf)
        self.assertIn("colorspace=bt709:range=tv", vf)

    def test_fractional_fps(self):
        decode = build_decode_cmd("video.mp4", 29.97)
        self.assertIn("fps=29.97", decode)
        encode = self.command(fps=29.97)
        self.assertEqual(encode[encode.index("-r") + 1], "29.97")
        self.assertAlmostEqual(float(encode[encode.index("-t") + 1]), 1500 / 29.97, places=5)

    def test_decoder_selects_video(self):
        cmd = build_decode_cmd("video.mov", 60)
        self.assertIn("0:v:0", cmd)
        self.assertEqual(cmd[-1], "pipe:1")

    def test_validation(self):
        with self.assertRaises(ValueError):
            build_encode_cmd("v.mp4", "o.mp4", 1920, 1080, 60.0, 0)
        with self.assertRaises(ValueError):
            build_encode_cmd("v.mp4", "o.mp4", 1919, 1080, 60.0, 10)
        with self.assertRaises(ValueError):
            build_encode_cmd("v.mp4", "o.mp4", 1920, 1080, 60.0, 10, encoder="libvpx")
        with self.assertRaises(ValueError):
            build_decode_cmd("v.mp4", 0)


class WorkerBudgetTests(unittest.TestCase):

    def test_retina_keeps_existing_parallelism(self):
        size = 2940 * 1912 * 3
        self.assertEqual(worker_limits(size, 8), (8, 9))

    def test_6k_is_bounded(self):
        size = 6016 * 3384 * 3
        workers, slots = worker_limits(size, 12)
        self.assertLessEqual(slots * size, QUEUE_BUDGET)
        self.assertLessEqual(workers, slots)
        self.assertEqual(slots, 4)

    def test_single_core(self):
        self.assertEqual(worker_limits(1024, 1), (1, 2))

    def test_missing_cpu_count(self):
        self.assertEqual(worker_limits(1024, None), (1, 2))

    def test_oversized_frame(self):
        self.assertEqual(worker_limits(QUEUE_BUDGET + 1, 8), (1, 1))

    def test_invalid_frame_size(self):
        with self.assertRaises(ValueError):
            worker_limits(0, 8)


class CameraEdgeTests(unittest.TestCase):

    def events(self, duration, clicks):
        t = np.array([0.0, duration])
        return Events(1920, 1080, duration, t,
                      np.array([960.0, 960.0]), np.array([540.0, 540.0]), clicks)

    def test_click_at_zero(self):
        ev = self.events(5.0, [(0.0, 960.0, 540.0)])
        plan = build_plan(ev, 1920, 1080)
        self.assertTrue(plan.zooms)
        self.assertEqual(plan.zooms[0].t_in, 0.0)
        self.assertEqual(plan.zooms[0].kind, "click")

    def test_click_after_duration(self):
        ev = self.events(5.0, [(5.2, 960.0, 540.0)])
        self.assertEqual(build_plan(ev, 1920, 1080).zooms, [])

    def test_short_recording(self):
        ev = self.events(0.25, [(0.1, 960.0, 540.0)])
        self.assertEqual(build_plan(ev, 1920, 1080).zooms, [])

    def test_zoom_cannot_exceed_duration(self):
        ev = self.events(5.0, [(4.9, 960.0, 540.0)])
        plan = build_plan(ev, 1920, 1080)
        for zoom in plan.zooms:
            self.assertLessEqual(zoom.t_out, ev.duration)

    def test_dwell_exit_linger_includes_full_220ms(self):
        times = np.arange(0.0, 5.0, 1 / 30)
        xs = np.where(times < 2.0, 960.0, 1800.0)
        ys = np.full_like(times, 540.0)
        ev = Events(1920, 1080, 5.0, times, xs, ys, [])
        plan = build_plan(ev, 1920, 1080)
        zoom = next(z for z in plan.zooms if z.kind == "dwell")
        self.assertGreaterEqual(zoom.t_out, 2.20 - 0.04)


class OutputEdgeTests(unittest.TestCase):

    def test_odd_source_and_nested_camera_dump(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "video.mp4").write_bytes(b"fixture")
            (root / "meta.json").write_text(json.dumps({
                "version": 1, "duration": 1.0,
                "display": {"pixelWidth": 321, "pixelHeight": 181},
            }))
            dump = root / "nested" / "camera" / "plan.json"

            # Stop after the camera JSON is written; the dummy video is not
            # media — this test does not pretend to decode it.
            with patch("autoframe_render.render.subprocess.Popen",
                       side_effect=OSError("intentional test stop")):
                result = main([str(root), "--aspect", "source", "--fps", "29.97",
                               "--dump-camera", str(dump), "--quiet"])

            self.assertEqual(result, 1)
            self.assertTrue(dump.exists())
            data = json.loads(dump.read_text())
            self.assertEqual(data["output"]["width"], 320)
            self.assertEqual(data["output"]["height"], 180)
            self.assertEqual(data["output"]["fps"], 29.97)


if __name__ == "__main__":
    unittest.main()
