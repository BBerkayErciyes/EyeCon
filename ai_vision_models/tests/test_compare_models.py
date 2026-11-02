"""compare_models.py: güven ölçeği önerisi testleri (model çalıştırmadan).

    cd ai_vision_models
    python -m unittest discover -s tests -v
"""
import importlib.util
import os
import unittest

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "scripts", "compare_models.py")
spec = importlib.util.spec_from_file_location("compare_models_under_test", SCRIPT)
cm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cm)


def run(detections):
    return {"detections": detections, "path": "x", "size_mb": 1.0, "median_ms": 1.0}


class SuggestScalesTests(unittest.TestCase):
    def photos(self, factor, n=12, cls="chair"):
        reference = {f"{i}.jpg": {cls: 0.80} for i in range(n)}
        variant = {f"{i}.jpg": {cls: round(0.80 * factor, 4)} for i in range(n)}

        return reference, variant

    def test_scale_is_the_inverse_of_the_median_ratio(self):
        ref, int8 = self.photos(0.87)
        suggestions = cm.suggest_scales({"n_fp32": run(ref), "n_int8c": run(int8)})

        self.assertEqual(list(suggestions), ["variants/yolo26n_int8"])
        self.assertEqual(suggestions["variants/yolo26n_int8"]["scale"], 1.15)
        self.assertEqual(suggestions["variants/yolo26n_int8"]["ratio"], 0.87)
        self.assertEqual(suggestions["variants/yolo26n_int8"]["pairs"], 12)
        self.assertTrue(suggestions["variants/yolo26n_int8"]["enough"])

    def test_default_model_and_same_named_variant_get_separate_entries(self):
        ref, calibrated = self.photos(0.87)
        _, default = self.photos(0.78)
        suggestions = cm.suggest_scales({
            "n_fp32": run(ref), "n_int8": run(default), "n_int8c": run(calibrated),
        })

        self.assertEqual(suggestions["yolo26n_int8"]["scale"], 1.28)
        self.assertEqual(suggestions["variants/yolo26n_int8"]["scale"], 1.15)

    def test_w8a32_without_compression_gets_scale_one(self):
        ref, w8 = self.photos(1.0)
        suggestions = cm.suggest_scales({"s_fp32": run(ref), "s_w8a32": run(w8)})

        self.assertEqual(suggestions["variants/yolo26s_w8a32"]["scale"], 1.0)

    def test_uses_the_pt_reference_when_there_is_no_float32_tflite(self):
        ref, int8 = self.photos(0.93)
        suggestions = cm.suggest_scales({"s_pt": run(ref), "s_int8": run(int8)})

        self.assertEqual(suggestions["variants/yolo26s_int8"]["scale"], 1.08)
        self.assertEqual(suggestions["variants/yolo26s_int8"]["reference"], "s_pt")

    def test_sizes_are_never_mixed(self):
        ref_n, _ = self.photos(1.0)
        _, int8_s = self.photos(0.5)

        self.assertEqual(cm.suggest_scales({"n_fp32": run(ref_n), "s_int8": run(int8_s)}), {})

    def test_low_confidence_pairs_and_missing_classes_are_ignored(self):
        reference = {"a.jpg": {"chair": 0.25, "person": 0.9}, "b.jpg": {"chair": 0.9}}
        variant = {"a.jpg": {"chair": 0.2, "person": 0.45}, "b.jpg": {"couch": 0.9}}
        suggestions = cm.suggest_scales({"n_fp32": run(reference), "n_int8": run(variant)})

        self.assertEqual(suggestions["yolo26n_int8"]["pairs"], 1, "yalnızca a.jpg/person")
        self.assertEqual(suggestions["yolo26n_int8"]["scale"], 2.0)
        self.assertFalse(suggestions["yolo26n_int8"]["enough"], "tek çift yetersiz")

    def test_median_resists_an_outlier(self):
        ref, int8 = self.photos(0.87)
        int8["0.jpg"]["chair"] = 0.05 + 0.31  # aykırı
        suggestions = cm.suggest_scales({"n_fp32": run(ref), "n_int8": run(int8)})

        self.assertEqual(suggestions["yolo26n_int8"]["scale"], 1.15)

    def test_reference_and_pt_rows_are_not_scaled(self):
        ref, int8 = self.photos(0.87)
        suggestions = cm.suggest_scales({"n_pt": run(ref), "n_fp32": run(ref), "n_int8": run(int8)})

        self.assertEqual(list(suggestions), ["yolo26n_int8"])

    def test_model_names(self):
        self.assertEqual(cm.model_name("n_int8"), "yolo26n_int8", "uygulamadaki varsayılan model")
        self.assertEqual(cm.model_name("n_int8c"), "variants/yolo26n_int8")
        self.assertEqual(cm.model_name("s_fp16"), "variants/yolo26s_float16")
        self.assertEqual(cm.model_name("s_w8a32"), "variants/yolo26s_w8a32")
        self.assertIsNone(cm.model_name("n_pt"))

    def test_report_contains_the_scale_section_and_json(self):
        ref, int8 = self.photos(0.87)
        results = {"n_fp32": run(ref), "n_int8c": run(int8)}
        labels = {f"{i}.jpg": {"chair"} for i in range(12)}
        text = cm.report(results, labels, [0.2, 0.4], 0.4, 0.9, 5)

        self.assertIn("Önerilen güven ölçeği", text)
        self.assertIn('"variants/yolo26n_int8": 1.15', text)
        self.assertIn("| variants/yolo26n_int8 | 1.15 | 0.870 | 12 | n_fp32 | evet |", text)


if __name__ == "__main__":
    unittest.main()
