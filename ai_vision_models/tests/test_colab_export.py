"""colab_export.py kontrol akışı testleri (Colab/LiteRT gerekmez, sahte dışa aktarıcılarla).

    cd ai_vision_models
    python -m unittest discover -s tests -v

Gerçek dışa aktarımlar (LiteRT, kalibrasyon, FP16 dönüşümü) yalnızca Colab'da çalışır ve
burada DOĞRULANMAZ; bu testler yalnızca hata yalıtımı, özet, ön denetim ve yedek seçimini sınar.
"""
import importlib.util
import os
import subprocess
import sys
import unittest
from unittest import mock

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "scripts", "colab_export.py")


def load():
    spec = importlib.util.spec_from_file_location("colab_export_under_test", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)

    return module


ce = load()


def fake_publisher(produced, name):
    return (f"/out/{name}", 1.5)


class RunPlanTests(unittest.TestCase):
    def test_one_failing_variant_does_not_stop_the_others(self):
        calls = []

        def exporter(size, variant):
            calls.append((size, variant))

            if (size, variant) in {("n", "int8"), ("s", "float32")}:
                raise RuntimeError(f"{size} {variant} bozuk")

            return f"/tmp/{size}_{variant}.tflite"

        logs = []
        results = ce.run_plan(
            ["n", "s"], ["float32", "int8", "w8a32"], exporter, fake_publisher, logs.append
        )

        self.assertEqual(len(calls), 6, "altı çiftin hepsi denendi")
        self.assertEqual(results["yolo26n_int8"]["status"], "failed")
        self.assertIn("n int8 bozuk", results["yolo26n_int8"]["error"])
        self.assertEqual(results["yolo26s_float32"]["status"], "failed")
        self.assertEqual(results["yolo26n_float32"]["status"], "ok")
        self.assertEqual(results["yolo26n_w8a32"]["status"], "ok")
        self.assertEqual(results["yolo26s_w8a32"]["status"], "ok")
        self.assertEqual(results["yolo26s_int8"]["status"], "ok")
        self.assertEqual(results["yolo26n_w8a32"]["file"], "yolo26n_w8a32.tflite")

    def test_publish_failure_is_also_isolated(self):
        def publisher(produced, name):
            if "int8" in name:
                raise FileNotFoundError("yok")

            return (f"/out/{name}", 2.0)

        results = ce.run_plan(["n"], ["float32", "int8"], lambda s, v: "x", publisher, lambda _: None)

        self.assertEqual(results["yolo26n_float32"]["status"], "ok")
        self.assertEqual(results["yolo26n_int8"]["status"], "failed")

    def test_summary_names_successes_and_failures(self):
        results = {
            "yolo26n_float32": {"status": "ok", "file": "a.tflite", "mb": 9.0},
            "yolo26n_int8": {"status": "failed", "error": "RuntimeError: boom"},
        }
        lines = []
        ok, failed = ce.summarize(results, lines.append)
        text = "\n".join(lines)

        self.assertEqual(ok, ["yolo26n_float32"])
        self.assertEqual(failed, ["yolo26n_int8"])
        self.assertIn("BAŞARILI (1): yolo26n_float32", text)
        self.assertIn("BAŞARISIZ (1): yolo26n_int8", text)
        self.assertIn("boom", text)

    def test_fallback_is_chosen_only_for_sizes_with_failures(self):
        results = {
            "yolo26n_float32": {"status": "ok"},
            "yolo26n_int8": {"status": "failed", "error": "x"},
            "yolo26s_float32": {"status": "ok"},
            "yolo26s_int8": {"status": "ok"},
            "yolo26s_fp32.onnx": {"status": "failed", "error": "x"},  # ONNX satırları sayılmaz
        }

        self.assertEqual(ce.failed_sizes(results), ["n"])
        self.assertEqual(ce.failed_sizes({"yolo26n_a": {"status": "ok"}}), [])

    def test_target_names(self):
        self.assertEqual(ce.target_name("n", "int8"), "yolo26n_int8.tflite")
        self.assertEqual(ce.target_name("s", "float32"), "yolo26s_float32.tflite")


class Fp16DependencyTests(unittest.TestCase):
    def test_fp16_requires_a_successful_float32_first(self):
        with self.assertRaises(RuntimeError):
            ce.run_litert_variant("n", "fp16", None, {})

    def test_static_int8_without_calibration_fails_clearly(self):
        with mock.patch.dict(sys.modules, {"ultralytics": mock.MagicMock()}):
            with self.assertRaises(RuntimeError) as ctx:
                ce.export_litert("n", 8, None)

        self.assertIn("kalibrasyon", str(ctx.exception))

    def test_unknown_variant(self):
        with self.assertRaises(ValueError):
            ce.run_litert_variant("n", "bogus", None, {})


class ExportCallTests(unittest.TestCase):
    def test_uses_litert_format_explicitly_and_quantize_argument(self):
        fake_yolo = mock.MagicMock()
        fake_module = mock.MagicMock(YOLO=fake_yolo)

        with mock.patch.dict(sys.modules, {"ultralytics": fake_module}):
            ce.export_litert("n", None, None)
            ce.export_litert("s", "w8a32", None)
            ce.export_litert("n", 8, "/c/calib.yaml")

        export = fake_yolo.return_value.export
        calls = [c.kwargs for c in export.call_args_list]

        self.assertEqual(calls[0], {"format": "litert", "imgsz": 640, "quantize": None})
        self.assertEqual(calls[1], {"format": "litert", "imgsz": 640, "quantize": "w8a32"})
        self.assertEqual(
            calls[2],
            {"format": "litert", "imgsz": 640, "quantize": 8, "data": "/c/calib.yaml"},
        )
        self.assertTrue(all("tflite" != c["format"] for c in calls))
        self.assertTrue(all("int8" not in c and "half" not in c for c in calls))
        fake_yolo.assert_any_call("yolo26n.pt")
        fake_yolo.assert_any_call("yolo26s.pt")


class PreflightTests(unittest.TestCase):
    def versions(self, mapping):
        return lambda package: mapping.get(package)

    def test_missing_packages_are_reported_and_nothing_is_installed(self):
        with mock.patch.object(ce, "installed_version", self.versions({"ultralytics": "8.4.183"})):
            problems, warnings = ce.preflight()

        text = " ".join(problems)

        self.assertIn("litert-torch kurulu değil", text)
        self.assertIn("ai-edge-litert kurulu değil", text)

    def test_all_present_passes(self):
        mapping = {
            "ultralytics": "8.4.183",
            "litert-torch": "0.9.1",
            "ai-edge-litert": "2.3.0",
            "ai-edge-quantizer": "0.6.0",
        }
        with mock.patch.object(ce, "installed_version", self.versions(mapping)):
            problems, warnings = ce.preflight()

        self.assertEqual(problems, [])
        self.assertEqual(warnings, [])

    def test_too_old_version_is_a_problem_and_missing_quantizer_a_warning(self):
        mapping = {"ultralytics": "8.4.183", "litert-torch": "0.8.9", "ai-edge-litert": "2.1.4"}
        with mock.patch.object(ce, "installed_version", self.versions(mapping)):
            problems, warnings = ce.preflight()

        self.assertTrue(any("litert-torch 0.8.9 çok eski" in p for p in problems))
        self.assertTrue(any("ai-edge-quantizer" in w for w in warnings))

    def test_other_ultralytics_version_is_only_a_warning(self):
        mapping = {"ultralytics": "8.4.200", "litert-torch": "0.9.0", "ai-edge-litert": "2.1.4", "ai-edge-quantizer": "0.6.0"}
        with mock.patch.object(ce, "installed_version", self.versions(mapping)):
            problems, warnings = ce.preflight()

        self.assertEqual(problems, [])
        self.assertTrue(any("8.4.200" in w for w in warnings))

    def test_version_tuple_compares_numerically(self):
        self.assertGreater(ce._version_tuple("2.10.0"), ce._version_tuple("2.9.9"))
        self.assertEqual(ce._version_tuple("0.9"), (0, 9, 0))

    def test_main_stops_with_install_and_restart_instructions(self):
        argv = ["colab_export.py"]
        with mock.patch.object(sys, "argv", argv), \
                mock.patch.object(ce.platform, "system", return_value="Linux"), \
                mock.patch.object(ce, "preflight", return_value=(["litert-torch kurulu değil"], [])), \
                mock.patch.object(ce, "run_plan") as run_plan:
            with self.assertRaises(SystemExit) as ctx:
                ce.main()

        message = str(ctx.exception)

        self.assertIn(ce.INSTALL_CELL, message)
        self.assertIn("Restart session", message)
        self.assertIn("hiçbir şey kurmaz", message)
        run_plan.assert_not_called()

    def test_install_cell_is_exactly_the_documented_one(self):
        self.assertEqual(
            ce.INSTALL_CELL,
            '!pip install -q ultralytics==8.4.183 "litert-torch>=0.9.0" "ai-edge-litert>=2.1.4"',
        )


class AutoInstallTests(unittest.TestCase):
    def test_autoinstall_disabled_before_ultralytics_is_imported(self):
        env = {k: v for k, v in os.environ.items() if k != "YOLO_AUTOINSTALL"}
        code = (
            "import importlib.util, os, sys;"
            f"spec = importlib.util.spec_from_file_location('m', r'{os.path.abspath(SCRIPT)}');"
            "m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m);"
            "print(os.environ.get('YOLO_AUTOINSTALL'), 'ultralytics' in sys.modules)"
        )
        out = subprocess.run([sys.executable, "-c", code], env=env, capture_output=True, text=True)

        self.assertEqual(out.stdout.split(), ["False", "False"], out.stderr)


class OnnxFallbackTests(unittest.TestCase):
    def test_fallback_records_each_onnx_variant_separately(self):
        fake_yolo = mock.MagicMock()
        fake_yolo.return_value.export.side_effect = RuntimeError("onnx yok")

        results = {}
        with mock.patch.dict(sys.modules, {"ultralytics": mock.MagicMock(YOLO=fake_yolo)}):
            ce.onnx_fallback("n", results, log=lambda _: None)

        self.assertEqual(results["yolo26n_fp32.onnx"]["status"], "failed")
        self.assertEqual(results["yolo26n_fp32.onnx"]["fallback"], "onnx")
        self.assertEqual(len(results), 1, "ONNX FP32 yoksa FP16/INT8 denenmez")


if __name__ == "__main__":
    unittest.main()
