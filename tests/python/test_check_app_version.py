"""Tests for scripts/check_app_version.py."""

import importlib.util
import io
import plistlib
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

SCRIPT = (
    Path(__file__).resolve().parent.parent.parent / "scripts" / "check_app_version.py"
)
_spec = importlib.util.spec_from_file_location("check_app_version", SCRIPT)
cav = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cav)


class CheckAppVersionTest(unittest.TestCase):
    def run_check(self, info: dict, control: str) -> tuple[int, str]:
        with tempfile.TemporaryDirectory() as tmp:
            plist = Path(tmp) / "Info.plist"
            plist.write_bytes(plistlib.dumps(info))
            ctrl = Path(tmp) / "control"
            ctrl.write_text(control)
            err = io.StringIO()
            with redirect_stderr(err), redirect_stdout(io.StringIO()):
                code = cav.main([str(plist), str(ctrl)])
        return code, err.getvalue()

    def test_numeric_base(self):
        self.assertEqual(cav.numeric_base("1.0.0~beta1"), "1.0.0")
        self.assertEqual(cav.numeric_base("1.2"), "1.2")
        self.assertEqual(cav.numeric_base("1.0.0+git1"), "1.0.0")

    def test_matching_plist_passes(self):
        info = {
            "TMBPackageVersion": "1.0.0~beta1",
            "CFBundleShortVersionString": "1.0.0",
        }
        self.assertEqual(
            self.run_check(info, "Package: x\nVersion: 1.0.0~beta1\n")[0], 0
        )

    def test_stale_plist_fails(self):
        code, err = self.run_check(
            {"CFBundleShortVersionString": "1.0.0"},
            "Package: x\nVersion: 1.0.0~beta1\n",
        )
        self.assertEqual(code, 1)
        self.assertIn("TMBPackageVersion", err)

    def test_wrong_short_version_fails(self):
        info = {"TMBPackageVersion": "1.1.0", "CFBundleShortVersionString": "1.0.0"}
        code, err = self.run_check(info, "Version: 1.1.0\n")
        self.assertEqual(code, 1)
        self.assertIn("CFBundleShortVersionString", err)

    def test_control_without_version_raises(self):
        with self.assertRaises(ValueError):
            cav.control_version("Package: x\n")


if __name__ == "__main__":
    unittest.main()
