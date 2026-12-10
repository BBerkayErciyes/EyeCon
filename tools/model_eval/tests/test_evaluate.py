"""Unit tests for tools/model_eval (no model is run; ultralytics is not imported).

    .venv\\Scripts\\python -m unittest discover -s tools/model_eval/tests -v
"""

import contextlib
import io
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.dirname(HERE)
REPO = os.path.normpath(os.path.join(TOOL, "..", ".."))
sys.path.insert(0, TOOL)

import coco_classes  # noqa: E402
import evaluate as ev  # noqa: E402

POLICY_PATH = os.path.join(REPO, "mobile_app", "assets", "config", "detection_policy.json")
GUIDE_PATH = os.path.join(REPO, "docs", "photo_labeling_guide.md")


def write_csv(text):
    handle = tempfile.NamedTemporaryFile("w", suffix=".csv", delete=False, encoding="utf-8", newline="")
    handle.write(text)
    handle.close()
    return handle.name


def policy(**overrides):
    values = dict(
        model_confidence=0.20,
        medium_confidence=0.40,
        high_confidence=0.60,
        generic_min_confidence=0.45,
        class_high={"person": 0.55},
        obstacle_classes=frozenset({"person", "chair", "dining table"}),
        ignored_classes=frozenset({"clock"}),
        profiles={},
    )
    values.update(overrides)
    return ev.Policy(**values)


class ClassListTest(unittest.TestCase):
    def test_80_coco_and_89_eyecon_unique_names_with_turkish(self):
        self.assertEqual(len(coco_classes.COCO_NAMES), 80)
        self.assertEqual(len(coco_classes.EYECON_NAMES), 89)
        self.assertEqual(len(set(coco_classes.EYECON_NAMES)), 89)
        # The EyeCon list is the COCO list plus 9 classes at indices 80..88.
        self.assertEqual(coco_classes.EYECON_NAMES[:80], coco_classes.COCO_NAMES)
        self.assertEqual(coco_classes.EYECON_NAMES[80], "stairs_up")
        self.assertEqual(coco_classes.EYECON_NAMES[88], "trash_bin")
        self.assertEqual(coco_classes.CLASS_NAMES, coco_classes.EYECON_NAMES)
        self.assertTrue(all(coco_classes.TURKISH[n] for n in coco_classes.CLASS_NAMES))

    def test_turkish_hints(self):
        self.assertEqual(coco_classes.TURKISH_TO_ENGLISH["sandalye"], "chair")
        self.assertEqual(coco_classes.TURKISH_TO_ENGLISH["masa"], "dining table")
        self.assertEqual(coco_classes.TURKISH_TO_ENGLISH["bardak"], "cup")
        self.assertEqual(coco_classes.TURKISH_TO_ENGLISH["saat"], "clock")
        # A note in parentheses is not a name: "saat (duvar/masa)" must not map "masa" to clock.
        self.assertNotIn("duvar", coco_classes.TURKISH_TO_ENGLISH)

    @unittest.skipUnless(os.path.exists(GUIDE_PATH), "docs/photo_labeling_guide.md not added yet")
    def test_guide_lists_every_class_and_its_turkish_name(self):
        with open(GUIDE_PATH, encoding="utf-8") as f:
            guide = f.read()
        for name, turkish in coco_classes.ALL_CLASSES:
            self.assertIn(f"`{name}`", guide, name)
            self.assertIn(turkish, guide, name)

    @unittest.skipUnless(os.path.exists(GUIDE_PATH), "docs/photo_labeling_guide.md not added yet")
    def test_guide_csv_example_is_valid(self):
        with open(GUIDE_PATH, encoding="utf-8") as f:
            guide = f.read()
        example = guide.split("```csv\n", 1)[1].split("```", 1)[0]
        labels = ev.read_labels(write_csv(example))
        self.assertEqual(labels["koridor_02.jpg"].objects, frozenset())
        self.assertEqual(labels["masa_01.jpg"].objects, {"dining table", "chair", "laptop"})

    def test_model_names_check(self):
        for known in (coco_classes.COCO_NAMES, coco_classes.EYECON_NAMES):
            ev.check_model_names(dict(enumerate(known)), "m.tflite")  # no error
            ev.check_model_names(list(known), "m.tflite")
        with self.assertRaises(SystemExit):
            ev.check_model_names({0: "person", 1: "chair"}, "m.tflite")
        # 89 names in the wrong order, or 80 + one unknown name, are rejected.
        with self.assertRaises(SystemExit):
            ev.check_model_names(list(reversed(coco_classes.EYECON_NAMES)), "m.tflite")
        with self.assertRaises(SystemExit):
            ev.check_model_names(coco_classes.COCO_NAMES + ["unicorn"], "m.tflite")


class ParseObjectsTest(unittest.TestCase):
    def test_valid_names_are_normalised(self):
        found, problems = ev.parse_objects(" Chair ;dining   table; person")
        self.assertEqual(found, {"chair", "dining table", "person"})
        self.assertEqual(problems, [])

    def test_empty_means_no_objects(self):
        for text in ("", "  ", ";", None):
            found, problems = ev.parse_objects(text)
            self.assertEqual(found, frozenset())
            self.assertEqual(problems, [])

    def test_turkish_name_suggests_english(self):
        _, problems = ev.parse_objects("sandalye")
        self.assertEqual(len(problems), 1)
        self.assertIn('Did you mean "chair"?', problems[0])

    def test_typo_suggests_closest(self):
        _, problems = ev.parse_objects("chiar;dinning table")
        self.assertIn('"chair"', problems[0])
        self.assertIn('"dining table"', problems[1])

    def test_no_suggestion_points_to_guide(self):
        _, problems = ev.parse_objects("xyzzy")
        self.assertIn("photo_labeling_guide.md", problems[0])

    def test_obstacle_values(self):
        self.assertEqual(ev.parse_obstacle("yes"), (True, None))
        self.assertEqual(ev.parse_obstacle(" NO "), (False, None))
        value, problem = ev.parse_obstacle("evet")
        self.assertIsNone(value)
        self.assertIn('Use "yes"', problem)
        self.assertIn("yes or no", ev.parse_obstacle("maybe")[1])


class ReadLabelsTest(unittest.TestCase):
    def test_good_file_with_comments_bom_and_empty_objects(self):
        path = write_csv(
            "﻿# comment before the header\n"
            "filename,objects,obstacle\n"
            "# comment row\n"
            "room_1.jpg,chair;dining table,yes\n"
            "\n"
            "wall_1.jpg,,no\n"
        )
        labels = ev.read_labels(path)
        self.assertEqual(set(labels), {"room_1.jpg", "wall_1.jpg"})
        self.assertEqual(labels["room_1.jpg"].objects, {"chair", "dining table"})
        self.assertTrue(labels["room_1.jpg"].obstacle)
        self.assertEqual(labels["wall_1.jpg"].objects, frozenset())
        self.assertFalse(labels["wall_1.jpg"].obstacle)

    def test_columns_in_any_order(self):
        path = write_csv("obstacle,filename,objects\nno,a.jpg,person\n")
        self.assertEqual(ev.read_labels(path)["a.jpg"].objects, {"person"})

    def test_all_problems_reported_with_line_numbers(self):
        path = write_csv(
            "filename,objects,obstacle\n"
            "a.jpg,sandalye,yes\n"
            "a.jpg,chair,no\n"
            ",chair,no\n"
            "b.jpg,chair,evet\n"
        )
        with self.assertRaises(ev.LabelError) as caught:
            ev.read_labels(path)
        problems = caught.exception.problems
        self.assertEqual(len(problems), 4)
        self.assertIn('line 2 ("a.jpg"): unknown class "sandalye". Did you mean "chair"?', problems[0])
        self.assertIn('line 3: "a.jpg" is listed twice', problems[1])
        self.assertIn("line 4: filename is empty", problems[2])
        self.assertIn('line 5 ("b.jpg"): obstacle must be yes or no', problems[3])

    def test_wrong_header(self):
        path = write_csv("image,classes_present\na.jpg,chair\n")
        with self.assertRaises(ev.LabelError) as caught:
            ev.read_labels(path)
        self.assertIn("filename,objects,obstacle", caught.exception.problems[0])

    def test_empty_file_and_header_only(self):
        for text in ("", "# only a comment\n", "filename,objects,obstacle\n"):
            with self.assertRaises(ev.LabelError):
                ev.read_labels(write_csv(text))

    def test_sample_labels_are_valid(self):
        labels = ev.read_labels(os.path.join(TOOL, "sample", "labels.csv"))
        self.assertEqual(labels["bus_640x480.jpg"].objects, {"bus", "person"})
        self.assertEqual(labels["blank_640x480.jpg"].objects, frozenset())

    def test_match_images(self):
        folder = tempfile.mkdtemp()
        for f in ("a.jpg", "c.PNG", "notes.txt"):
            open(os.path.join(folder, f), "w").close()
        labels = {"a.jpg": ev.Label(frozenset(), False), "b.jpg": ev.Label(frozenset(), False)}
        files, missing, unlabelled = ev.match_images(labels, folder)
        self.assertEqual(files, ["a.jpg"])
        self.assertEqual(missing, ["b.jpg"])
        self.assertEqual(unlabelled, ["c.PNG"])


class MetricsTest(unittest.TestCase):
    def test_counts(self):
        c = ev.Counts(tp=3, fp=1, fn=2)
        self.assertEqual(c.support, 5)
        self.assertAlmostEqual(c.precision, 0.75)
        self.assertAlmostEqual(c.recall, 0.6)
        self.assertAlmostEqual(c.f1, 2 * 0.75 * 0.6 / 1.35)

    def test_undefined_values_are_none_not_zero(self):
        self.assertIsNone(ev.Counts(tp=0, fp=0, fn=2).precision)
        self.assertIsNone(ev.Counts(tp=0, fp=2, fn=0).recall)
        self.assertIsNone(ev.Counts().f1)
        self.assertEqual(ev.Counts(tp=0, fp=1, fn=1).f1, 0.0)

    def test_evaluate_counts_per_class_micro_macro_and_obstacle(self):
        labels = {
            "1.jpg": ev.Label(frozenset({"chair", "person"}), True),
            "2.jpg": ev.Label(frozenset(), False),
            "3.jpg": ev.Label(frozenset({"chair"}), True),
        }
        detections = {
            "1.jpg": [("chair", 0.9), ("chair", 0.3), ("person", 0.3)],
            "2.jpg": [("dining table", 0.5)],
            "3.jpg": [],
        }
        result = ev.evaluate(labels, detections, 0.4, policy())

        self.assertEqual(result.per_class["chair"], ev.Counts(tp=1, fp=0, fn=1))
        self.assertEqual(result.per_class["person"], ev.Counts(tp=0, fp=0, fn=1))
        self.assertEqual(result.per_class["dining table"], ev.Counts(tp=0, fp=1, fn=0))
        self.assertEqual(result.micro, ev.Counts(tp=1, fp=1, fn=2))
        # macro over classes in the labels: chair F1 2/3, person F1 0 (precision undefined).
        self.assertAlmostEqual(result.macro_f1, (2 / 3 + 0.0) / 2)
        # obstacle: 1 yes/yes, 2 no/yes (table), 3 yes/no.
        self.assertEqual(result.obstacle_confusion, {"tp": 1, "fp": 1, "fn": 1, "tn": 0})
        self.assertAlmostEqual(result.obstacle_accuracy, 1 / 3)
        self.assertEqual(result.photos[0]["fn"], ["person"])

    def test_photo_without_detections_or_labels(self):
        result = ev.evaluate({"x.jpg": ev.Label(frozenset(), False)}, {}, 0.25, policy())
        self.assertEqual(result.micro, ev.Counts())
        self.assertIsNone(result.macro_f1)
        self.assertEqual(result.obstacle_accuracy, 1.0)

    def test_app_rule_uses_allow_list_and_per_class_thresholds(self):
        p = policy()
        best = {"person": 0.56, "chair": 0.59, "clock": 0.99, "bottle": 0.95}
        self.assertEqual(ev.found_classes(best, ev.APP_THRESHOLD, p), {"person"})
        self.assertEqual(ev.found_classes({"chair": 0.6}, ev.APP_THRESHOLD, p), {"chair"})

    def test_obstacle_prediction(self):
        p = policy()
        self.assertTrue(ev.predict_obstacle({"chair": 0.5}, 0.5, p))
        self.assertFalse(ev.predict_obstacle({"chair": 0.49}, 0.5, p))
        # Ignored classes never count; other classes need genericMinConfidence.
        self.assertFalse(ev.predict_obstacle({"clock": 0.99}, 0.2, p))
        self.assertFalse(ev.predict_obstacle({"bottle": 0.44}, 0.2, p))
        self.assertTrue(ev.predict_obstacle({"bottle": 0.45}, 0.2, p))
        # App rule: named obstacle classes count from mediumConfidence.
        self.assertTrue(ev.predict_obstacle({"chair": 0.40}, ev.APP_THRESHOLD, p))
        self.assertFalse(ev.predict_obstacle({"chair": 0.39}, ev.APP_THRESHOLD, p))


class PolicyTest(unittest.TestCase):
    def test_loads_the_app_policy(self):
        p = ev.Policy.load(POLICY_PATH)
        self.assertEqual(set(p.profiles), {"fast", "balanced", "accurate", "eyecon89"})
        self.assertTrue(p.profiles["balanced"][1].endswith(".tflite"))
        self.assertIn("chair", p.obstacle_classes)
        # Every class the policy names exists in the model's label list.
        known = set(coco_classes.CLASS_NAMES)
        self.assertLessEqual(p.obstacle_classes | p.ignored_classes | set(p.class_high), known)

    def test_sweep_merges_policy_thresholds(self):
        p = policy()
        self.assertEqual(p.sweep((0.25, 0.4, 0.5)), [0.2, 0.25, 0.4, 0.45, 0.5, 0.6])

    def test_profiles_add_unused_variant_files(self):
        root = tempfile.mkdtemp()
        variants = os.path.join(root, "assets", "models", "variants")
        os.makedirs(variants)
        for f in ("yolo26n_int8.tflite", "yolo26s_int8.tflite", ".gitkeep"):
            open(os.path.join(variants, f), "w").close()
        p = policy(profiles={"fast": ("Fast", "assets/models/variants/yolo26n_int8.tflite")})
        names = [name for name, _, _ in ev.model_profiles(p, root)]
        self.assertEqual(names, ["fast", "s_int8"])


class CliTest(unittest.TestCase):
    def run_main(self, args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = ev.main(args)
        return code, out.getvalue(), err.getvalue()

    def test_bad_labels_exit_2_with_hint(self):
        path = write_csv("filename,objects,obstacle\na.jpg,sandalye,yes\n")
        code, _, err = self.run_main(["--labels", path, "--check-only"])
        self.assertEqual(code, 2)
        self.assertIn('Did you mean "chair"?', err)

    def test_check_only_reports_missing_images(self):
        folder = tempfile.mkdtemp()
        path = os.path.join(folder, "labels.csv")
        with open(path, "w", encoding="utf-8") as f:
            f.write("filename,objects,obstacle\na.jpg,chair,yes\n")
        code, out, err = self.run_main(["--labels", path, "--check-only"])
        self.assertEqual(code, 1)
        self.assertIn("labels.csv OK: 1 photo(s)", out)
        self.assertIn("labelled but no image file: a.jpg", err)

    def test_check_only_ok(self):
        code, out, _ = self.run_main(
            [
                "--labels",
                os.path.join(TOOL, "sample", "labels.csv"),
                "--images",
                os.path.join(REPO, "mobile_app", "assets", "benchmark"),
                "--check-only",
            ]
        )
        self.assertEqual(code, 0)
        self.assertIn("2 photo(s)", out)
        self.assertNotIn("ultralytics", sys.modules, "check-only must not load the model runtime")


class SummaryTest(unittest.TestCase):
    def test_summary_mentions_limits_and_best_threshold(self):
        labels = {"1.jpg": ev.Label(frozenset({"chair"}), True)}
        p = policy()
        results = {("fast", t): ev.evaluate(labels, {"1.jpg": [("chair", 0.5)]}, t, p) for t in (0.4, 0.6)}
        text = ev.summary_markdown(results, labels, [], ["x.jpg"], [("fast", "Fast", "m")], [0.4, 0.6], p)
        self.assertIn("| 0.40 | 1.00 | 1.00 | 1.00 |", text)
        # At 0.60 nothing is found: precision undefined (empty cell), recall 0.
        self.assertIn("| 0.60 |  | 0.00 |", text)
        self.assertIn("Best micro F1: 1.00 at threshold 0.40", text)
        self.assertIn("phone latency", text)
        self.assertIn("- x.jpg", text)
        self.assertIn("not meaningful yet", text)


if __name__ == "__main__":
    unittest.main()
