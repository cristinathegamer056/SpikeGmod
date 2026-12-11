"""Monkey colour rows (builder/apeexport.write_clut_rows): one TGA per distinct CLUT row, named <material>_k<row>.
Synthetic VRAM only (no disc data)."""
import os, sys, tempfile, unittest
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, ROOT)
from builder import apeexport as ae  # noqa: E402


class ClutRows(unittest.TestCase):
    def test_distinct_rows_only(self):
        vram = np.zeros((512, 1024), np.uint16)
        vram[0:256, 0:64] = 0x1111                 # 4-bit page 0: every texel index 1
        clut = (300 << 6) | 0                      # CLUT at x 0, y 300
        for k in range(ae.CLUT_ROWS):              # lamp-like: colour by k // 7 (rows 0 / 7 / 14 distinct)
            vram[300 + k, 1] = (0x7C00, 0x03FF, 0x001F)[k // 7]
        with tempfile.TemporaryDirectory() as d:
            ae.write_clut_rows(vram, 0, clut, d, 'lamp')
            self.assertEqual(sorted(os.listdir(d)), ['lamp_k14.tga', 'lamp_k7.tga'])
        for k in range(ae.CLUT_ROWS):              # pants-like: colour by k % 7 (rows 0-6 distinct)
            vram[300 + k, 1] = 0x0400 * (k % 7 + 1)
        with tempfile.TemporaryDirectory() as d:
            ae.write_clut_rows(vram, 0, clut, d, 'pants')
            self.assertEqual(sorted(os.listdir(d)), ['pants_k%d.tga' % k for k in range(1, 7)])

    def test_monkeys_only(self):
        self.assertEqual(ae.CLUT_ROW_CHARS, {'monkey', 'monkey_snow', 'monkey_suit'})


if __name__ == '__main__':
    unittest.main()
