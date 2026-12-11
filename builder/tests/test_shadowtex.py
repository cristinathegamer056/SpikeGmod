"""Vanilla blob shadow texture (builder/shadowtex.py, docs/shadow.md). Disc tests need SPIKE_DISC; the live-VRAM check
needs the research capture fossil_field_vram1.bin (SPIKE_CAPTURES, git-ignored); without them those tests skip."""
import os, tempfile, unittest
import numpy as np

from builder import shadowtex, vtf

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
VRAM_CAP = os.path.join(CAPS, 'fossil_field_vram1.bin')


class BlobTests(unittest.TestCase):
    def test_nibbles_clut_and_transparent(self):
        v = np.zeros((512, 1024), np.uint16)
        v[0x40, 960 + 0xE0 // 4] = 0xF0E1          # u 0xE0..0xE3 = 1, 0xE, 0, 0xF (low nibble first)
        v[244, 1008:1024] = [0xFFFF] + [0x8000 | (i * 0x421) for i in range(1, 15)] + [0]
        px = shadowtex.blob(v)
        self.assertEqual(px.shape, (32, 32, 4))
        self.assertEqual(tuple(px[0, 0]), (8, 8, 8, 255))          # CLUT 0x8421: 1 << 3 per channel
        self.assertEqual(tuple(px[0, 1]), (112, 112, 112, 255))    # index 14 = 0xB9CE: 14 << 3
        self.assertEqual(tuple(px[0, 2]), (248, 248, 248, 255))    # index 0 = 0xFFFF
        self.assertEqual(tuple(px[0, 3]), (0, 0, 0, 0))            # index 15 = 0x0000: subtracts nothing


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class DiscBlobTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cls.vram = shadowtex.load_vram(d)
        cls.px = shadowtex.blob(cls.vram)

    def test_soft_round_blob(self):
        px = self.px
        self.assertEqual(tuple(px[0, 0]), (0, 0, 0, 0), 'corner outside the disc')
        self.assertEqual(tuple(px[16, 16]), (120, 120, 120, 255), 'centre: CLUT 0xBDEF = 15 << 3')
        self.assertTrue((px[..., 0] == px[..., 1]).all() and (px[..., 1] == px[..., 2]).all(), 'grey')
        self.assertTrue(px[16, 16, 0] > px[16, 3, 0] > px[16, 0, 0], 'fades toward the rim')
        self.assertEqual(int(px[..., 0].max()), 120)

    @unittest.skipUnless(os.path.exists(VRAM_CAP), 'no VRAM capture')
    def test_matches_live_vram(self):
        live = np.frombuffer(open(VRAM_CAP, 'rb').read(), '>u2').reshape(512, 1024)
        np.testing.assert_array_equal(live[244, 1008:1024], self.vram[244, 1008:1024])
        np.testing.assert_array_equal(live[0x40:0x60, 1016:1024], self.vram[0x40:0x60, 1016:1024])

    def test_export_vtf_vmt(self):
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t:
            with open_disc(DISC) as d:
                p = shadowtex.export(d, t)
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['height'], info['mips']), (32, 32, 1))
            np.testing.assert_array_equal(vtf.read_vtf(p), self.px)
            vmt = open(os.path.join(t, 'materials/spikegmod/shadow/blob.vmt')).read()
            self.assertIn('"$basetexture" "spikegmod/shadow/blob"', vmt)
            self.assertIn('"$translucent" "1"', vmt)


if __name__ == '__main__':
    unittest.main()
