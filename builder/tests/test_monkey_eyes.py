"""Monkey eyes (helper/monkeyeyes): the game draws them as rigid models (entry 8 +0xD788 items 0-4) on the head bone;
the exporter adds them as the "eyes" bodygroup of every monkey model."""
import os, re, struct, sys, tempfile, unittest
import numpy as np
from builder import apeexport as X
from builder.rigid import RigidModel, bundle

DISC = os.environ.get('SPIKE_DISC')
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'research', 'export'))
MONKEYS = ('monkey', 'monkey_snow', 'monkey_suit')


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestMonkeyEyes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.out = {}
        for c in MONKEYS + ('spike',):
            o = os.path.join(cls.tmp.name, c); X.export(DISC, o, which=c); cls.out[c] = o
        with X.open_disc(DISC) as disc:
            cls.d8 = disc.entry(8)
            cls.models = {c: X.Model(d, hdr=cfg['hdrs'][0], **cfg['sets'][0][1])
                          for c in MONKEYS for cfg, d in [X.char_cfg(disc, c)]}

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def test_bundle_items_are_head_models(self):
        items = bundle(self.d8, X.EYE_BUNDLE)
        for i in range(X.EYE_ITEMS):
            r = RigidModel(self.d8, items[i])
            self.assertEqual(r.b, 6, i)                      # matrix 6 = bone 5, the head
            self.assertFalse(any(f['tex'] for f in r.faces))
        self.assertEqual(RigidModel(self.d8, items[5]).b, 17)  # item 5 is a held item, not eyes

    def test_qc_has_the_eyes_bodygroup(self):
        for c in MONKEYS:
            with open(os.path.join(self.out[c], c + '.qc')) as f: qc = f.read()
            self.assertIn('$bodygroup "eyes"', qc)
            self.assertEqual(re.findall(r'studio "(eyes_\d)\.smd"', qc), [f'eyes_{i}' for i in range(5)])
        with open(os.path.join(self.out['spike'], 'spike.qc')) as f: self.assertNotIn('$bodygroup', f.read())

    def test_eyes_sit_on_the_face(self):
        import verify_smd as V
        for c in MONKEYS:
            _, bind, body = V.read_smd(os.path.join(self.out[c], c + '_ref.smd'))
            head = np.array([pp for _, vs in body for b, pp, *_r in vs if b == 5])
            for i in range(5):
                _, b2, tris = V.read_smd(os.path.join(self.out[c], f'eyes_{i}.smd'))
                self.assertEqual(b2[0], bind[0], 'same skeleton as the body')
                self.assertTrue(tris and all(mat == f'{c}_eyes_colours' for mat, _ in tris))
                P = np.array([pp for _, vs in tris for b, pp, *_r in vs])
                self.assertTrue(all(b == 5 for _, vs in tris for b, *_r in vs))
                # in front of the head (the SMD faces -Y), at face height, centred left / right
                self.assertLess(P[:, 1].mean(), head[:, 1].mean(), (c, i))
                self.assertTrue(head[:, 2].min() < P[:, 2].mean() < head[:, 2].max(), (c, i))
                self.assertLess(abs(P[:, 0].mean()), 1.0, (c, i))
                # winding agrees with the normals (outward)
                bad = sum(np.dot(np.cross(vs[1][1] - vs[0][1], vs[2][1] - vs[0][1]), vs[0][2] + vs[1][2] + vs[2][2]) < 0
                          for _, vs in tris)
                self.assertLessEqual(bad, len(tris) // 10, (c, i))

    def test_plain_eyes_are_white_with_black_pupils(self):
        from builder.build import read_tga
        t = read_tga(os.path.join(self.out['monkey'], 'materials', 'monkey_eyes_colours.tga'))
        import verify_smd as V
        _, _, tris = V.read_smd(os.path.join(self.out['monkey'], 'eyes_0.smd'))
        cols = {tuple(t[int((1 - vs[0][4]) * 256), int(vs[0][3] * 256)][:3]) for _, vs in tris}
        self.assertEqual(cols, {(0, 0, 0), (248, 248, 248)})

    def test_lua_table_matches_the_exe_bytes(self):
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'core', 'eyes.lua')) as f: src = f.read()
        m = re.search(r'M\.MONKEY_EYES = \{([^}]*)\}', src)
        vals = [int(v) for v in re.findall(r'\] = (\d+)', m.group(1))]
        self.assertEqual(vals, [1, 2, 0, 2, 3, 4, 0])        # 0x800AEBF8 (fossil_field_ram1.bin)
        self.assertTrue(all(0 <= v < X.EYE_ITEMS for v in vals))


if __name__ == '__main__':
    unittest.main()
