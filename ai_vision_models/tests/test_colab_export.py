"""colab_export.py testleri (Colab/LiteRT dışa aktarımı gerekmez).

    cd ai_vision_models
    python -m unittest discover -s tests -v

Gerçek dışa aktarımlar (LiteRT, kalibrasyon, FP16 dönüşümü) yalnızca Colab'da çalışır ve burada
DOĞRULANMAZ. Burada sınananlar: çıktı yolu çözümleme, anında yeniden adlandırma, hata yalıtımı,
özet tablosu, ön denetim, eklenti uyumluluk kuralları ve uygulamadaki GERÇEK modelin
(mobile_app/assets/models/yolo26n_int8.tflite) ai_edge_litert ile incelenmesi.
"""
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(__file__)
SCRIPT = os.path.join(HERE, "..", "scripts", "colab_export.py")
APP_MODEL = os.path.abspath(os.path.join(HERE, "..", "..", "mobile_app", "assets", "models", "yolo26n_int8.tflite"))


def load():
    spec = importlib.util.spec_from_file_location("colab_export_under_test", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)

    return module


ce = load()


def touch(directory, name, size=10):
    path = os.path.join(directory, name)

    with open(path, "wb") as f:
        f.write(b"x" * size)

    return path


def fake_publisher(produced, name):
    return (f"/out/{name}", 1.5)


def have_litert():
    try:
        import ai_edge_litert  # noqa: F401
        import cv2  # noqa: F401

        return os.path.exists(APP_MODEL)
    except Exception:
        return False


def sample_image():
    try:
        import ultralytics

        path = os.path.join(os.path.dirname(ultralytics.__file__), "assets", "bus.jpg")

        return path if os.path.exists(path) else None
    except Exception:
        return None


class ResolveOutputTests(unittest.TestCase):
    """Gerçek hata: eski betik `yolo26n_saved_model/...` arıyordu; dosya doğrudan /content/yolo26n.tflite'a yazılıyor."""

    def test_uses_the_path_returned_by_export(self):
        with tempfile.TemporaryDirectory() as d:
            real = touch(d, "yolo26n.tflite")

            self.assertEqual(ce.resolve_output(real, "n", None, search_dirs=["/yok"]), real)

    def test_float32_is_written_directly_next_to_the_weights_not_in_saved_model(self):
        with tempfile.TemporaryDirectory() as d:
            touch(d, "yolo26n.tflite")

            found = ce.resolve_output(None, "n", None, search_dirs=[d])

            self.assertEqual(os.path.basename(found), "yolo26n.tflite")
            self.assertNotIn("saved_model", found)

    def test_falls_back_to_the_expected_name_when_return_value_is_unusable(self):
        with tempfile.TemporaryDirectory() as d:
            touch(d, "yolo26s_int8.tflite")

            found = ce.resolve_output("/yok/yolo26s_int8.tflite", "s", 8, search_dirs=[d])

            self.assertEqual(os.path.basename(found), "yolo26s_int8.tflite")

    def test_expected_names_per_quantize(self):
        with tempfile.TemporaryDirectory() as d:
            for quantize, name in {
                None: "yolo26n.tflite",
                8: "yolo26n_int8.tflite",
                "w8a16": "yolo26n_w8a16.tflite",
                "w8a32": "yolo26n_w8a32.tflite",
            }.items():
                touch(d, name)

                self.assertEqual(
                    os.path.basename(ce.resolve_output(None, "n", quantize, search_dirs=[d])), name
                )

    def test_error_lists_what_is_actually_in_the_folder(self):
        with tempfile.TemporaryDirectory() as d:
            touch(d, "baska.tflite")

            with self.assertRaises(FileNotFoundError) as ctx:
                ce.resolve_output(None, "n", None, search_dirs=[d])

        message = str(ctx.exception)

        self.assertIn("yolo26n.tflite bulunamadı", message)
        self.assertIn("baska.tflite", message)
        self.assertNotIn("Üretilenler: []", message)


class MoveToFinalTests(unittest.TestCase):
    def test_result_is_moved_to_its_final_name_immediately(self):
        with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as out:
            src = touch(work, "yolo26n.tflite", 2_000_000)

            path, mb = ce.move_to_final(src, "yolo26n_float32.tflite", out_dir=out)

            self.assertEqual(os.path.basename(path), "yolo26n_float32.tflite")
            self.assertEqual(mb, 2.0)
            self.assertFalse(os.path.exists(src), "kaynak taşındı, bir sonraki dışa aktarma ona dokunamaz")

    def test_variants_never_overwrite_each_other(self):
        with tempfile.TemporaryDirectory() as work, tempfile.TemporaryDirectory() as out:
            produced = {
                ("n", "float32"): touch(work, "yolo26n.tflite", 100),
                ("n", "int8"): touch(work, "yolo26n_int8.tflite", 200),
                ("n", "w8a32"): touch(work, "yolo26n_w8a32.tflite", 300),
            }

            def exporter(size, variant):
                return produced[(size, variant)]

            def publisher(path, name):
                return ce.move_to_final(path, name, out_dir=out)

            results = ce.run_plan(["n"], ["float32", "int8", "w8a32"], exporter, publisher, lambda _: None)

            self.assertTrue(all(r["status"] == "ok" for r in results.values()))
            self.assertEqual(
                sorted(os.listdir(out)),
                ["yolo26n_float32.tflite", "yolo26n_int8.tflite", "yolo26n_w8a32.tflite"],
            )
            self.assertEqual(
                [os.path.getsize(os.path.join(out, n)) for n in sorted(os.listdir(out))], [100, 200, 300]
            )
            self.assertEqual(os.listdir(work), [])

    def test_missing_source_is_an_error(self):
        with self.assertRaises(FileNotFoundError):
            ce.move_to_final("/yok/x.tflite", "a.tflite", out_dir=tempfile.gettempdir())

    def test_target_names(self):
        self.assertEqual(ce.target_name("n", "int8"), "yolo26n_int8.tflite")
        self.assertEqual(ce.target_name("s", "float16"), "yolo26s_float16.tflite")


class RunPlanTests(unittest.TestCase):
    def test_one_failing_variant_does_not_stop_the_others(self):
        calls = []

        def exporter(size, variant):
            calls.append((size, variant))

            if (size, variant) in {("n", "int8"), ("s", "float32")}:
                raise RuntimeError(f"{size} {variant} bozuk")

            return f"/tmp/{size}_{variant}.tflite"

        results = ce.run_plan(
            ["n", "s"], ["float32", "int8", "w8a32"], exporter, fake_publisher, lambda _: None
        )

        self.assertEqual(len(calls), 6)
        self.assertEqual(results["yolo26n_int8"]["status"], "failed")
        self.assertIn("n int8 bozuk", results["yolo26n_int8"]["error"])
        self.assertEqual(results["yolo26s_float32"]["status"], "failed")
        self.assertEqual(results["yolo26n_float32"]["status"], "ok")
        self.assertEqual(results["yolo26n_w8a32"]["file"], "yolo26n_w8a32.tflite")

    def test_publish_failure_is_also_isolated(self):
        def publisher(produced, name):
            if "int8" in name:
                raise FileNotFoundError("yok")

            return (f"/out/{name}", 2.0)

        results = ce.run_plan(["n"], ["float32", "int8"], lambda s, v: "x", publisher, lambda _: None)

        self.assertEqual(results["yolo26n_float32"]["status"], "ok")
        self.assertEqual(results["yolo26n_int8"]["status"], "failed")

    def test_fallback_is_chosen_only_for_sizes_with_failures(self):
        results = {
            "yolo26n_float32": {"status": "ok"},
            "yolo26n_int8": {"status": "failed", "error": "x"},
            "yolo26s_float32": {"status": "ok"},
            "yolo26s_int8": {"status": "ok"},
            "yolo26s_fp32.onnx": {"status": "failed", "error": "x"},
        }

        self.assertEqual(ce.failed_sizes(results), ["n"])
        self.assertEqual(ce.failed_sizes({"yolo26n_a": {"status": "ok"}}), [])


class SummaryTableTests(unittest.TestCase):
    def results(self):
        return {
            "yolo26n_float32": {
                "status": "ok", "file": "yolo26n_float32.tflite", "mb": 9.5, "size": "n",
                "plugin_compat": "uyumlu-ham", "same_layout_as_app_model": True,
                "top_score": 0.88, "ratio_vs_float32_tflite": 1.0, "ratio_vs_float_pt": 1.0,
            },
            "yolo26n_int8": {
                "status": "ok", "file": "yolo26n_int8.tflite", "mb": 2.93, "size": "n",
                "plugin_compat": "uyumlu-ham", "same_layout_as_app_model": True,
                "top_score": 0.69, "ratio_vs_float32_tflite": 0.78, "ratio_vs_float_pt": 0.78,
            },
            "yolo26n_float16": {"status": "failed", "error": "AttributeError: boom"},
        }

    def test_table_shows_status_size_compat_and_ratio_per_variant(self):
        table = ce.format_table(self.results())

        self.assertIn("yolo26n_float32", table)
        self.assertIn("9.50", table)
        self.assertIn("2.93", table)
        self.assertIn("uyumlu-ham", table)
        self.assertIn("0.78", table)
        self.assertIn("HATA", table)
        self.assertIn("AttributeError: boom", table)

    def test_summary_names_successes_failures_and_incompatible_files(self):
        results = self.results()
        results["yolo26n_int8"]["plugin_compat"] = "UYUMSUZ"
        results["yolo26n_int8"]["plugin_compat_reasons"] = ["çıkış dtype int8"]
        lines = []
        ok, failed = ce.summarize(results, lines.append)
        text = "\n".join(lines)

        self.assertEqual(ok, ["yolo26n_float32", "yolo26n_int8"])
        self.assertEqual(failed, ["yolo26n_float16"])
        self.assertIn("BAŞARILI (2)", text)
        self.assertIn("BAŞARISIZ (1): yolo26n_float16", text)
        self.assertIn("yolo26n_int8 eklentiyle UYUMSUZ: çıkış dtype int8", text)

    def test_ratios_use_the_same_size_float32_and_pt(self):
        results = {
            "yolo26n_float32": {"status": "ok", "size": "n", "top_score": 0.88},
            "yolo26n_int8": {"status": "ok", "size": "n", "top_score": 0.66},
            "yolo26s_int8": {"status": "ok", "size": "s", "top_score": 0.5},
        }
        ce.add_score_ratios(results, {"n": 0.88, "s": 0.90})

        self.assertEqual(results["yolo26n_int8"]["ratio_vs_float32_tflite"], 0.75)
        self.assertEqual(results["yolo26n_int8"]["ratio_vs_float_pt"], 0.75)
        self.assertNotIn("ratio_vs_float32_tflite", results["yolo26s_int8"], "s için float32 yok")
        self.assertEqual(results["yolo26s_int8"]["ratio_vs_float_pt"], 0.556)


def layout(input_shape, output_shape, input_dtype="float32", output_dtype="float32", classes=80, end2end=None):
    return {
        "inputs": [{"name": "args_0", "shape": input_shape, "dtype": input_dtype, "quantization": [0.0, 0]}],
        "outputs": [{"name": "out", "shape": output_shape, "dtype": output_dtype, "quantization": [0.0, 0]}],
        "metadata": {"classes": classes, "end2end": end2end},
    }


class PluginCompatTests(unittest.TestCase):
    def test_same_layout_as_current_app_model_is_compatible_raw(self):
        verdict, reasons = ce.check_plugin_compat(layout([1, 3, 640, 640], [1, 84, 8400], end2end=False))

        self.assertEqual((verdict, reasons), ("uyumlu-ham", []))
        self.assertTrue(ce.same_as_reference(layout([1, 3, 640, 640], [1, 84, 8400])))

    def test_end_to_end_rows_layout_is_compatible(self):
        verdict, _ = ce.check_plugin_compat(layout([1, 3, 640, 640], [1, 300, 6], end2end=True))

        self.assertEqual(verdict, "uyumlu-uctan-uca")
        self.assertFalse(ce.same_as_reference(layout([1, 3, 640, 640], [1, 300, 6])))

    def test_legacy_nhwc_input_is_accepted(self):
        verdict, _ = ce.check_plugin_compat(layout([1, 640, 640, 3], [1, 84, 8400]))

        self.assertEqual(verdict, "uyumlu-ham")

    def test_quantized_io_is_incompatible_because_plugin_does_not_dequantize(self):
        verdict, reasons = ce.check_plugin_compat(
            layout([1, 3, 640, 640], [1, 84, 8400], input_dtype="int8", output_dtype="int8")
        )

        self.assertEqual(verdict, "UYUMSUZ")
        self.assertTrue(any("giriş dtype int8" in r for r in reasons))
        self.assertTrue(any("çıkış dtype int8" in r for r in reasons))

    def test_wrong_class_count_or_shape_is_incompatible(self):
        self.assertEqual(ce.check_plugin_compat(layout([1, 3, 640, 640], [1, 70, 8400]))[0], "UYUMSUZ")
        self.assertEqual(ce.check_plugin_compat(layout([1, 3, 640, 640], [84, 8400]))[0], "UYUMSUZ")
        self.assertEqual(ce.check_plugin_compat(layout([1, 4, 640, 640], [1, 84, 8400]))[0], "UYUMSUZ")
        self.assertEqual(ce.check_plugin_compat(layout([1, 3, 640, 480], [1, 84, 8400]))[0], "UYUMSUZ")

    def test_metadata_contradicting_the_output_shape_is_flagged(self):
        verdict, reasons = ce.check_plugin_compat(
            layout([1, 3, 640, 640], [1, 84, 8400], end2end=True)
        )

        self.assertEqual(verdict, "UYUMSUZ")
        self.assertTrue(any("end2end" in r for r in reasons))

    def test_no_outputs(self):
        self.assertEqual(ce.check_plugin_compat({"inputs": [], "outputs": []})[0], "UYUMSUZ")


@unittest.skipUnless(have_litert(), "ai_edge_litert / cv2 / uygulama modeli yok")
class RealAppModelTests(unittest.TestCase):
    """Uygulamada şu an çalışan model gerçekten bu düzende mi (ai_edge_litert ile ölçüm)."""

    def test_inspect_reads_shapes_dtypes_and_metadata(self):
        info = ce.inspect_tflite(APP_MODEL)

        self.assertEqual(info["inputs"][0]["shape"], [1, 3, 640, 640])
        self.assertEqual(info["inputs"][0]["dtype"], "float32")
        self.assertEqual(info["outputs"][0]["shape"], [1, 84, 8400])
        self.assertEqual(info["outputs"][0]["dtype"], "float32")
        self.assertEqual(info["metadata"]["end2end"], False)
        self.assertEqual(info["metadata"]["classes"], 80)
        self.assertEqual(info["metadata"]["args"]["quantize"], 8)
        self.assertEqual(info["metadata"]["args"]["data"], "coco8.yaml")

    def test_current_app_model_matches_the_reference_and_is_plugin_compatible(self):
        info = ce.inspect_tflite(APP_MODEL)

        self.assertTrue(ce.same_as_reference(info))
        self.assertEqual(ce.check_plugin_compat(info), ("uyumlu-ham", []))

    @unittest.skipUnless(sample_image(), "örnek görüntü yok")
    def test_top_score_with_ai_edge_litert_and_normalised_coordinates(self):
        score, coord_range = ce.litert_top_score(APP_MODEL, sample_image())

        self.assertAlmostEqual(score, 0.69, delta=0.03, msg="mevcut INT8 modelin bilinen tavanı")
        self.assertLessEqual(coord_range[1], 2.0, "xywh normalize (plugin <=2 ise normalize sayar)")

    @unittest.skipUnless(sample_image(), "örnek görüntü yok")
    def test_annotate_layouts_fills_compat_score_and_isolates_errors(self):
        results = {
            "yolo26n_int8": {"status": "ok", "file": "x.tflite", "path": APP_MODEL, "mb": 2.9, "size": "n"},
            "yolo26n_bad": {"status": "ok", "file": "y.tflite", "path": "/yok/y.tflite", "mb": 1.0, "size": "n"},
        }
        ce.annotate_layouts(results, sample_image(), log=lambda _: None)

        self.assertEqual(results["yolo26n_int8"]["plugin_compat"], "uyumlu-ham")
        self.assertTrue(results["yolo26n_int8"]["same_layout_as_app_model"])
        self.assertIn("top_score", results["yolo26n_int8"])
        self.assertIn("layout_error", results["yolo26n_bad"])


class ExportCallTests(unittest.TestCase):
    def test_uses_litert_format_and_quantize_never_half_or_int8(self):
        fake_yolo = mock.MagicMock()
        fake_yolo.return_value.export.return_value = "/content/yolo26n.tflite"
        fake_module = mock.MagicMock(YOLO=fake_yolo)

        with tempfile.TemporaryDirectory() as d:
            for name in ("yolo26n.tflite", "yolo26s_w8a32.tflite", "yolo26n_int8.tflite"):
                touch(d, name)

            with mock.patch.dict(sys.modules, {"ultralytics": fake_module}), \
                    mock.patch.object(ce, "resolve_output", side_effect=lambda r, s, q, **k: r or "x"):
                ce.export_litert("n", None, None)
                ce.export_litert("s", "w8a32", None)
                ce.export_litert("n", 8, "/c/calib.yaml")

        calls = [c.kwargs for c in fake_yolo.return_value.export.call_args_list]

        self.assertEqual(calls[0], {"format": "litert", "imgsz": 640, "quantize": None})
        self.assertEqual(calls[1], {"format": "litert", "imgsz": 640, "quantize": "w8a32"})
        self.assertEqual(
            calls[2], {"format": "litert", "imgsz": 640, "quantize": 8, "data": "/c/calib.yaml"}
        )
        for call in calls:
            self.assertNotIn("half", call, "half=True -> quantize=16 -> FP32 AYNI dosya adı")
            self.assertNotIn("int8", call)
            self.assertNotEqual(call["quantize"], 16)
            self.assertNotEqual(call["format"], "tflite")

    def test_returned_path_is_what_gets_used(self):
        fake_yolo = mock.MagicMock()
        fake_yolo.return_value.export.return_value = "/content/yolo26n.tflite"

        with mock.patch.dict(sys.modules, {"ultralytics": mock.MagicMock(YOLO=fake_yolo)}), \
                mock.patch.object(ce, "resolve_output", return_value="/content/yolo26n.tflite") as resolve:
            path = ce.export_litert("n", None, None)

        resolve.assert_called_once_with("/content/yolo26n.tflite", "n", None)
        self.assertEqual(path, "/content/yolo26n.tflite")

    def test_static_int8_without_calibration_fails_clearly(self):
        with mock.patch.dict(sys.modules, {"ultralytics": mock.MagicMock()}):
            with self.assertRaises(RuntimeError) as ctx:
                ce.export_litert("n", 8, None)

        self.assertIn("kalibrasyon", str(ctx.exception))

    def test_float16_requires_a_successful_float32_first(self):
        with self.assertRaises(RuntimeError):
            ce.run_litert_variant("n", "float16", None, {})

    def test_unknown_variant(self):
        with self.assertRaises(ValueError):
            ce.run_litert_variant("n", "bogus", None, {})

    def test_float16_uses_the_published_float32_copy(self):
        with mock.patch.object(ce, "float16_from_float32", return_value="/w/x.tflite") as convert, \
                tempfile.TemporaryDirectory() as d:
            base = touch(d, "yolo26n_float32.tflite")
            out = ce.run_litert_variant("n", "float16", None, {("n", "float32"): base})

        self.assertEqual(out, "/w/x.tflite")
        self.assertEqual(convert.call_args.args[0], base)


class PreflightTests(unittest.TestCase):
    def versions(self, mapping):
        return lambda package: mapping.get(package)

    def test_missing_packages_are_reported(self):
        with mock.patch.object(ce, "installed_version", self.versions({"ultralytics": "8.4.183"})):
            problems, _ = ce.preflight()

        text = " ".join(problems)

        self.assertIn("litert-torch kurulu değil", text)
        self.assertIn("ai-edge-litert kurulu değil", text)

    def test_all_present_passes(self):
        mapping = {
            "ultralytics": "8.4.183", "litert-torch": "0.10.0",
            "ai-edge-litert": "2.3.0", "ai-edge-quantizer": "0.6.0",
        }
        with mock.patch.object(ce, "installed_version", self.versions(mapping)):
            problems, warnings = ce.preflight()

        self.assertEqual((problems, warnings), ([], []))

    def test_too_old_version_is_a_problem_and_missing_quantizer_a_warning(self):
        mapping = {"ultralytics": "8.4.183", "litert-torch": "0.8.9", "ai-edge-litert": "2.1.4"}
        with mock.patch.object(ce, "installed_version", self.versions(mapping)):
            problems, warnings = ce.preflight()

        self.assertTrue(any("litert-torch 0.8.9 çok eski" in p for p in problems))
        self.assertTrue(any("ai-edge-quantizer" in w for w in warnings))

    def test_version_tuple_compares_numerically(self):
        self.assertGreater(ce._version_tuple("2.10.0"), ce._version_tuple("2.9.9"))

    def test_main_stops_with_install_and_restart_instructions(self):
        with mock.patch.object(sys, "argv", ["colab_export.py"]), \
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
