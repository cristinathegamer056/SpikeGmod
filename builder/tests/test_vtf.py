import os
import struct
import tempfile
import unittest

import numpy as np

from builder import vtf
from builder.vtf import read_vtf, read_vtf_info, write_vmt, write_vtf


class VtfTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def p(self, name):
        return os.path.join(self.tmp.name, name)

    def _img(self, w=256, h=256, alpha=255):
        rng = np.random.default_rng(1)
        a = rng.integers(0, 256, (h, w, 4), dtype=np.uint8)
        a[..., 3] = alpha
        return a

    def test_header(self):
        write_vtf(self.p("a.vtf"), self._img(64, 128))
        with open(self.p("a.vtf"), "rb") as f:
            d = f.read()
        self.assertEqual(d[:4], b"VTF\0")
        self.assertEqual(struct.unpack_from("<II", d, 4), (7, 2))
        self.assertEqual(struct.unpack_from("<I", d, 12)[0], 80)
        self.assertEqual(struct.unpack_from("<HH", d, 16), (64, 128))
        self.assertEqual(struct.unpack_from("<i", d, 52)[0], 12)
        self.assertEqual(d[56], 1)
        self.assertEqual(struct.unpack_from("<i", d, 57)[0], -1)
        self.assertEqual(len(d), 80 + 64 * 128 * 4)

    def test_roundtrip(self):
        img = self._img()
        write_vtf(self.p("a.vtf"), img)
        self.assertTrue(np.array_equal(read_vtf(self.p("a.vtf")), img))

    def test_alpha_flag(self):
        def flags(img):
            write_vtf(self.p("a.vtf"), img)
            with open(self.p("a.vtf"), "rb") as f:
                return struct.unpack_from("<I", f.read(24), 20)[0]
        fo = flags(self._img(16, 16))
        self.assertEqual(fo & 0x3000, 0)
        self.assertEqual(fo & 0xD, 0xD)
        img = self._img(16, 16)
        img[3, 3, 3] = 0                       # PSX colour 0 = cutout: 1-bit alpha
        self.assertEqual(flags(img) & 0x3000, 0x1000)
        img[4, 4, 3] = 100                     # real partial alpha: 8-bit
        self.assertEqual(flags(img) & 0x3000, 0x2000)

    def test_vanilla_flags_no_mips(self):
        # GLITCHES s2: 1 mip level without NOMIP spams the console. Vanilla = point sample, no mips, no LOD.
        write_vtf(self.p("a.vtf"), self._img(256, 256))
        info = read_vtf_info(self.p("a.vtf"))
        self.assertEqual(info["mips"], 1)
        for fl in (vtf.FLAG_POINTSAMPLE, vtf.FLAG_NOMIP, vtf.FLAG_NOLOD, vtf.FLAG_CLAMPS, vtf.FLAG_CLAMPT):
            self.assertTrue(info["flags"] & fl, hex(fl))
        for fl in (vtf.FLAG_TRILINEAR, vtf.FLAG_ANISOTROPIC):
            self.assertFalse(info["flags"] & fl, hex(fl))
        self.assertEqual(os.path.getsize(self.p("a.vtf")), 80 + 256 * 256 * 4)

    def test_smooth_mips(self):
        img = self._img(64, 32)
        img[0, 0, 3] = 0
        write_vtf(self.p("s.vtf"), img, style="smooth")
        info = read_vtf_info(self.p("s.vtf"))
        k = vtf.SMOOTH_STEP
        self.assertEqual((info["width"], info["height"]), (64 * k, 32 * k))
        self.assertEqual(info["mips"], 9)      # 256x128 .. 1x1
        self.assertFalse(info["flags"] & (vtf.FLAG_POINTSAMPLE | vtf.FLAG_NOMIP | vtf.FLAG_NOLOD))
        self.assertTrue(info["flags"] & vtf.FLAG_TRILINEAR)
        size = 80 + sum(max(256 >> i, 1) * max(128 >> i, 1) * 4 for i in range(9))
        self.assertEqual(os.path.getsize(self.p("s.vtf")), size)
        top = read_vtf(self.p("s.vtf"), 0)
        # mip 0 = nearest upscale: every k x k block is one source texel (opaque texels exact, alpha exact)
        opaque = img[..., 3] == 255
        self.assertTrue(np.array_equal(top[::k, ::k][opaque], img[opaque]))
        self.assertTrue(np.array_equal(top[::k, ::k, 3], img[..., 3]))
        self.assertTrue(np.array_equal(top[k - 1::k, k - 1::k], top[::k, ::k]))
        last = read_vtf(self.p("s.vtf"), 8)
        self.assertEqual(last.shape, (1, 1, 4))
        self.assertIn(last[0, 0, 3], (0, 255))  # binary alpha stays binary for $alphatest

    def test_dilate_fills_transparent(self):
        img = np.zeros((4, 4, 4), np.uint8)
        img[1, 1] = (200, 100, 50, 255)
        out = vtf.dilate_rgb(img)
        self.assertTrue((out[..., :3] == (200, 100, 50)).all())
        self.assertTrue(np.array_equal(out[..., 3], img[..., 3]))

    def test_bad_style(self):
        with self.assertRaises(ValueError):
            write_vtf(self.p("a.vtf"), self._img(16, 16), style="bilinear")

    def test_non_power_of_two(self):
        with self.assertRaises(ValueError):
            write_vtf(self.p("a.vtf"), self._img(24, 16))

    def test_vmt_alphatest(self):
        write_vmt(self.p("a.vmt"), "spike/x", True)
        write_vmt(self.p("b.vmt"), "spike/x", False)
        with open(self.p("a.vmt")) as f:
            a = f.read()
        with open(self.p("b.vmt")) as f:
            b = f.read()
        self.assertIn('"$basetexture" "spike/x"', a)
        self.assertIn("$alphatest", a)
        self.assertNotIn("$alphatest", b)
        self.assertIn("VertexLitGeneric", b)


if __name__ == "__main__":
    unittest.main()
