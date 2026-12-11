import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import run_lua_tests  # noqa: E402


class LuaSuite(unittest.TestCase):
    def test_lua_tests_pass(self):
        code, out = run_lua_tests.run()
        if code is None:
            self.skipTest(out)
        self.assertEqual(code, 0, out)
        self.assertIn("0 failed", out)


if __name__ == "__main__":
    unittest.main()
