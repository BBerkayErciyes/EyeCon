import tempfile
import unittest
from pathlib import Path

import count_loc


class CountTextTest(unittest.TestCase):
    def test_dart_comments_and_blanks(self):
        src = "// a\n\nint x = 1; // sonek\n/* b\n c */\n/// doc\nvoid f() {}\n"
        c = count_loc.count_text(src, "c")
        self.assertEqual((c.total, c.nonblank, c.sloc), (7, 6, 2))

    def test_python_docstring_and_comment(self):
        q = '"' * 3
        src = f"{q}doc\nmore\n{q}\n# c\nx = 1\n\ny = 2\n"
        c = count_loc.count_text(src, "py")
        self.assertEqual((c.total, c.nonblank, c.sloc), (7, 6, 2))


class MeasureTest(unittest.TestCase):
    def test_skips_generated_and_build(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            lib = root / "mobile_app" / "lib"
            lib.mkdir(parents=True)
            (lib / "a.dart").write_text("int a = 1;\nint b = 2;\n", encoding="utf-8")
            (lib / "a.g.dart").write_text("int g = 1;\n", encoding="utf-8")
            (lib / "app_localizations_tr.dart").write_text("int l = 1;\n", encoding="utf-8")
            (lib / "build").mkdir()
            (lib / "build" / "x.dart").write_text("int z = 1;\n", encoding="utf-8")
            rows = dict(count_loc.measure(root))
            c = rows["Dart lib (mobile_app/lib)"]
            self.assertEqual((c.files, c.sloc), (1, 2))
            self.assertEqual(rows["Kotlin (mobile_app/android)"].files, 0)


if __name__ == "__main__":
    unittest.main()
