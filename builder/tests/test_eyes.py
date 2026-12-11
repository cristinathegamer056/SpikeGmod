"""Spike's eyes (helper/eyes): the face plates must not be coplanar with the skin (GMod z-fight = "no eyes"), the eye
frames the vanilla VRAM copy uses must be where core/eyes.lua points, and the plate material carries the proxy."""
import os, re, sys, tempfile, unittest
import numpy as np
from builder import apeexport as X

DISC = os.environ.get('SPIKE_DISC')
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'research', 'export'))


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestEyes(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.out = {}
        for c in ('spike', 'monkey'):
            o = os.path.join(cls.tmp.name, c); X.export(DISC, o, which=c); cls.out[c] = o
        import verify_smd as V
        cls.tris = {c: V.read_smd(os.path.join(o, c + '_ref.smd'))[2] for c, o in cls.out.items()}
        cls.eye = X.eye_material('spike')

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def test_decal_groups_are_the_three_plates(self):
        with X.open_disc(DISC) as disc:
            cfg, d = X.char_cfg(disc, 'spike')
            mon = {c: X.char_cfg(disc, c) for c in ('monkey', 'monkey_snow', 'monkey_suit')}
        m = X.Model(d, hdr=cfg['hdrs'][0], **cfg['sets'][0][1])
        W = X.world(m.local_from(*m.anim_frames(0)[0]))
        vw = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
        off = X.decal_offsets(m, vw)
        self.assertEqual(sorted(off), [11, 12, 13])          # over skin quads 358, 228, 359 (same 4 vertices)
        for i in off:
            f = m.faces[i]
            self.assertTrue(f['tex']); self.assertEqual((f['tpage'], f['clut']), (0x0F, 0x3FBF))
            for k, v in off[i].items():
                self.assertAlmostEqual(float(np.linalg.norm(v)), X.DECAL_OFFSET, places=6)
                self.assertEqual(m.vbone[k], 3)                # the head bone: the offset moves with it
        # outward: the plates move forward, away from the head bone's centre
        head = vw[m.vbone == 3].mean(0)
        for i in off:
            for k, v in off[i].items(): self.assertGreater(float(np.dot(vw[k] - head, v)), 0)
        for c, (cfg, d) in mon.items():
            mm = X.Model(d, hdr=cfg['hdrs'][0], **cfg['sets'][0][1])
            self.assertEqual(X.decal_offsets(mm, np.zeros((mm.nv, 3))), {}, c)

    def test_no_coplanar_triangles_in_the_smd(self):
        for c, tris in self.tris.items():
            seen = {}
            for mat, vs in tris:
                key = frozenset(tuple(np.round(pp, 4)) for _, pp, *_r in vs)
                self.assertNotIn(key, seen, f'{c}: {mat} on top of {seen.get(key)}')
                seen[key] = mat

    def test_plates_sit_just_in_front_of_the_skin(self):
        plates = [vs for mat, vs in self.tris['spike'] if mat == self.eye]
        self.assertEqual(len(plates), 6)                       # 3 quads, nothing else uses the plate material
        skin = np.array([pp for mat, vs in self.tris['spike'] if mat != self.eye for _, pp, *_r in vs])
        want = X.DECAL_OFFSET * 0.25
        for vs in plates:
            for _, pp, *_r in vs:
                self.assertAlmostEqual(float(np.linalg.norm(skin - pp, axis=1).min()), want, places=4)

    def test_eye_frames_match_the_vram_copy(self):
        from builder.build import read_tga
        t = read_tga(os.path.join(self.out['spike'], 'materials', self.eye + '.tga'))
        e = X.EYES['spike']
        # EXE 0x80067C08: RECT x = 0x3D0 + 16n (VRAM words, 4 texels each) -> 0x3C0
        self.assertEqual(e['frame_u'], tuple((0x3D0 + 16 * n - 0x3C0) * 4 for n in range(3)))
        f = lambda u: t[0:e['h'], u:u + e['w']]
        self.assertTrue(np.array_equal(f(0), f(64)), 'u 0 at load = frame 0 (open)')
        self.assertFalse(np.array_equal(f(64), f(128))); self.assertFalse(np.array_equal(f(128), f(192)))
        self.assertTrue((f(192)[..., 3] > 0).any())
        # the plates' UVs stay inside u 0-63 / v 0-63, so a shift of a whole frame never reads a neighbour
        for mat, vs in self.tris['spike']:
            if mat != self.eye: continue
            for *_a, u, v in vs:
                self.assertTrue(0 < u * 256 < 64 and 0 < (1 - v) * 256 < 64, (u, v))

    def test_lua_offsets_match_the_exporter(self):
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'core', 'eyes.lua')) as f: src = f.read()
        m = re.search(r'M\.U = \{\[0\] = ([\d.]+), \[1\] = ([\d.]+), \[2\] = ([\d.]+)\}', src)
        self.assertEqual(tuple(float(x) for x in m.groups()), tuple(u / 256 for u in X.EYES['spike']['frame_u']))

    def test_vmt_proxy_on_the_plate_material_only(self):
        from builder import build
        out = os.path.join(self.tmp.name, 'mat')
        build.convert_materials(os.path.join(self.out['spike'], 'materials'), out)
        for fn in os.listdir(out):
            if not fn.endswith('.vmt'): continue
            with open(os.path.join(out, fn)) as f: t = f.read()
            self.assertEqual(t.count('{'), t.count('}'), fn)
            if fn == self.eye + '.vmt':
                self.assertRegex(t, r'"Proxies"\s*\{\s*"SpikeEyes"\s*\{\s*\}\s*\}\s*\}\s*$')
                self.assertIn('"$alphatest" "1"', t)
            else:
                self.assertNotIn('SpikeEyes', t, fn)


if __name__ == '__main__':
    unittest.main()
