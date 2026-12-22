"""Regression tests for recording timing, camera limits and CLI validation."""

import json
import tempfile
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import patch

import numpy as np

from autoframe_render.camera import Events, build_plan, load_recording
from autoframe_render.render import main


class RecordingTimingTests(unittest.TestCase):
    def test_bad_telemetry_rows_do_not_hide_valid_events(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "meta.json").write_text(json.dumps({
                "duration": 2.0, "display": {"pixelWidth": 320, "pixelHeight": 180},
            }))
            (root / "events.jsonl").write_text(
                'null\n{"type":"move","t":"bad","x":1,"y":1}\n'
                '{"type":"click","t":1,"x":1,"y":NaN}\n'
                '{"type":"move","t":0.5,"x":10,"y":20}\n'
                '{"type":"rclick","t":1,"x":50,"y":60}\n{"type":'
            )
            recording, _ = load_recording(root)
            self.assertEqual(recording.cursor_at(0.5), (10.0, 20.0))
            self.assertEqual(recording.clicks, [(1.0, 50.0, 60.0)])

    def test_video_start_offset_is_subtracted(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            meta = {
                "version": 1,
                "duration": 4.0,
                "videoStartOffset": 0.25,
                "display": {"pixelWidth": 1920, "pixelHeight": 1080},
                "eventsFile": "events.jsonl",
            }

            events = [
                {"t": 0.25, "type": "move", "x": 100, "y": 200},
                {"t": 1.25, "type": "move", "x": 400, "y": 500},
                {"t": 1.75, "type": "click", "x": 400, "y": 500},
            ]

            (root / "meta.json").write_text(json.dumps(meta))
            (root / "events.jsonl").write_text(
                "\n".join(json.dumps(event) for event in events)
            )

            recording, metadata = load_recording(root)

            self.assertEqual(metadata["version"], 1)
            np.testing.assert_allclose(recording.move_t, [0.0, 1.0])
            self.assertAlmostEqual(recording.clicks[0][0], 1.5)
            self.assertEqual(recording.cursor_at(1.0), (400.0, 500.0))

    def test_right_click_is_a_renderable_interaction(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "meta.json").write_text(json.dumps({
                "version": 1, "duration": 2.0,
                "display": {"pixelWidth": 1280, "pixelHeight": 720},
            }))
            (root / "events.jsonl").write_text(
                '{"t":1.0,"type":"rclick","x":800,"y":400}\n'
            )
            recording, _ = load_recording(root)
            self.assertEqual(recording.clicks, [(1.0, 800.0, 400.0)])

    def test_missing_offset_remains_compatible(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            meta = {
                "version": 1,
                "duration": 2.0,
                "display": {"pixelWidth": 1280, "pixelHeight": 720},
            }

            (root / "meta.json").write_text(json.dumps(meta))
            (root / "events.jsonl").write_text(
                '{"t":0.5,"type":"move","x":300,"y":200}\n'
            )

            recording, _ = load_recording(root)

            self.assertAlmostEqual(recording.move_t[0], 0.5)
            self.assertEqual(recording.cursor_at(0.5), (300.0, 200.0))

    def test_out_of_order_events_are_sorted(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)

            (root / "meta.json").write_text(json.dumps({
                "version": 1,
                "duration": 3.0,
                "display": {"pixelWidth": 1280, "pixelHeight": 720},
            }))

            (root / "events.jsonl").write_text(
                '{"t":2,"type":"move","x":500,"y":300}\n'
                '{"t":1,"type":"move","x":100,"y":100}\n'
                '{"t":1,"type":"move","x":110,"y":110}\n'
            )

            recording, _ = load_recording(root)

            self.assertTrue(np.all(np.diff(recording.move_t) > 0))
            self.assertEqual(len(recording.move_t), 2)


class ZoomLimitTests(unittest.TestCase):
    def test_low_maximum_zoom_is_respected(self):
        times = np.arange(0, 6, 1 / 60)

        events = Events(
            1920,
            1080,
            6.0,
            times,
            np.full_like(times, 960.0),
            np.full_like(times, 540.0),
            [(2.0, 960.0, 540.0)],
        )

        for limit in (1.06, 1.10, 1.15, 1.20, 1.25, 2.0):
            with self.subTest(limit=limit):
                plan = build_plan(events, 1920, 1080, max_zoom=limit)
                self.assertTrue(plan.zooms)

                for zoom in plan.zooms:
                    self.assertLessEqual(zoom.zoom, limit)


class RendererValidationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.source = self.root / "video.mp4"
        self.source.write_bytes(b"source")
        (self.root / "meta.json").write_text(json.dumps({
            "version": 1, "duration": 0.5,
            "display": {"pixelWidth": 320, "pixelHeight": 180},
        }))

    def test_camera_dump_cannot_overwrite_hard_link_to_source(self):
        dump = self.root / "camera.json"
        dump.hardlink_to(self.source)
        with redirect_stderr(StringIO()):
            result = main([str(self.root), "--dump-camera", str(dump)])
        self.assertEqual(result, 2)
        self.assertEqual(self.source.read_bytes(), b"source")

    def test_failed_render_leaves_previous_export_intact(self):
        output = self.root / "out.mp4"
        output.write_bytes(b"previous export")

        def partial_encode(args, video, destination, compositor):
            destination.write_bytes(b"incomplete export")
            return 1

        with patch("autoframe_render.render._encode", side_effect=partial_encode):
            result = main([str(self.root), "--aspect", "source", "--quiet"])
        self.assertEqual(result, 1)
        self.assertEqual(output.read_bytes(), b"previous export")
        self.assertEqual(list(self.root.glob(".autoframe-*")), [])

    def test_invalid_metadata_returns_an_error_without_a_traceback(self):
        (self.root / "meta.json").write_text('{"display": null}')
        stderr = StringIO()
        with redirect_stderr(stderr):
            result = main([str(self.root)])
        self.assertEqual(result, 2)
        self.assertIn("meta.json is missing the display object", stderr.getvalue())

    def test_invalid_numeric_options_are_rejected(self):
        cases = [
            ("--fps", "0"),
            ("--fps", "-10"),
            ("--fps", "nan"),
            ("--zoom", "0.5"),
            ("--zoom", "inf"),
            ("--padding", "-0.1"),
            ("--padding", "0.5"),
            ("--radius", "-1"),
            ("--background", "unknown"),
        ]

        with tempfile.TemporaryDirectory() as directory:
            for option, value in cases:
                with self.subTest(option=option, value=value):
                    errors = StringIO()

                    with redirect_stderr(errors):
                        result = main([directory, option, value])

                    self.assertEqual(result, 2)
                    self.assertNotIn("meta.json", errors.getvalue())

    def test_cannot_overwrite_source_video(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            video = root / "video.mp4"
            video.write_bytes(b"original source")

            (root / "meta.json").write_text(json.dumps({
                "version": 1,
                "duration": 0.5,
                "display": {"pixelWidth": 320, "pixelHeight": 180},
            }))

            with redirect_stderr(StringIO()):
                result = main([
                    directory,
                    "--aspect", "source",
                    "-o", str(video),
                ])

            self.assertEqual(result, 2)
            self.assertEqual(video.read_bytes(), b"original source")


if __name__ == "__main__":
    unittest.main()
