"""Tests for the pure parts of glasses_capture.py and eval_frames.py (no network, no model)."""
import csv
import struct
import tempfile
import unittest
from datetime import datetime
from pathlib import Path

import eval_frames as ev
import glasses_capture as gc


def status(temp, level, n=10):
    return (bytes([gc.T_STATUS, 80, 0x38]) + struct.pack("b", -60) + struct.pack("<HH", 3900, 0)
            + struct.pack("b", temp) + bytes([level]))[:n]


class CaptureTest(unittest.TestCase):
    def test_status_temperature(self):
        self.assertEqual(gc.parse_status_temp(status(47, 1)), (47.0, 1))
        self.assertEqual(gc.parse_status_temp(status(-128, 0)), (None, 0))

    def test_status_without_extension_is_unknown(self):
        self.assertEqual(gc.parse_status_temp(status(47, 1, n=8)), (None, None))

    def test_should_save_interval(self):
        self.assertTrue(gc.should_save(5.0, None, 1.0))
        self.assertFalse(gc.should_save(5.5, 5.0, 1.0))
        self.assertTrue(gc.should_save(6.0, 5.0, 1.0))

    def test_stop_reason(self):
        self.assertIsNone(gc.stop_reason(55.0, 60.0, 10, 240))
        self.assertIn("die", gc.stop_reason(60.0, 60.0, 10, 240))
        self.assertEqual(gc.stop_reason(None, 60.0, 240, 240), "duration")
        self.assertIn("die", gc.stop_reason(61.0, 60.0, 300, 240))  # heat wins over the clock

    def test_slug_blocks_path_tricks(self):
        self.assertEqual(gc.slug("Merdiven önü / 2"), "Merdiven-n-2")
        self.assertNotIn("..", gc.slug("../x"))
        with self.assertRaises(ValueError):
            gc.slug("  /// ")

    def test_manifest_roundtrip(self):
        frame = {"seq": 7, "w": 640, "h": 480, "jpeg": b"\xff\xd8abc\xff\xd9"}
        ts = datetime(2026, 12, 9, 21, 30, 5, 123000)
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "manifest.csv"
            gc.append_manifest(path, gc.manifest_row(ts, gc.frame_name(ts), frame, 48.0, 0, 12))
            gc.append_manifest(path, gc.manifest_row(ts, "b.jpg", frame, None, None, None))
            with open(path, encoding="utf-8") as f:
                rows = list(csv.DictReader(f))
        self.assertEqual(list(rows[0]), gc.MANIFEST_FIELDS)  # header written once
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["timestamp"], "2026-12-09T21:30:05.123")
        self.assertEqual(rows[0]["file"], "frame_20261209-213005-123.jpg")
        self.assertEqual((rows[0]["die_c"], rows[0]["jpeg_quality"], rows[0]["jpeg_bytes"]), ("48", "12", "7"))
        self.assertEqual((rows[1]["die_c"], rows[1]["thermal_level"]), ("", ""))


class EvalTest(unittest.TestCase):
    def test_other_classes_are_ignored(self):
        rows = ev.detection_rows("a.jpg", [0, 80, 83, 84], [0.9, 0.5, 0.3, 0.8], [[1, 2, 3, 4]] * 4)
        self.assertEqual([r["class"] for r in rows], ["stairs_up", "pole"])

    def test_summary(self):
        rows = []
        rows += ev.detection_rows("a.jpg", [80, 80], [0.4, 0.6], [[0, 0, 1, 1]] * 2)  # best 0.6 for a.jpg
        rows += ev.detection_rows("b.jpg", [80, 82], [0.2, 0.7], [[0, 0, 1, 1]] * 2)
        s = ev.summarize(rows, 4)
        self.assertEqual(s["stairs_up"], {"frames": 2, "of": 4, "median": 0.4, "max": 0.6})
        self.assertEqual(s["curb"]["frames"], 1)
        self.assertIsNone(s["stairs_down"]["median"])
        self.assertIn("0 / 4", ev.format_summary(s))

    def test_empty(self):
        s = ev.summarize([], 3)
        self.assertTrue(all(v["frames"] == 0 and v["max"] is None for v in s.values()))


if __name__ == "__main__":
    unittest.main()
