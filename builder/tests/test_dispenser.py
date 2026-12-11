"""Cookie dispenser (builder/dispenser.py): model and bob / squash table from the user's disc, and the compile.

GAME DATA checks need SPIKE_DISC; the compile needs the studiomdl copy in tools/studiomdl (git-ignored).
"""
import os, struct, tempfile, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
BUNDLES = {149: 0x800, 151: 0x800, 156: 0x84C, 193: 0x864, 237: 0x800, 244: 0x84C, 270: 0x800}   # GAME DATA


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDispenserDecode(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.e = {n: d.entry(n) for n in BUNDLES}

    def test_model_shape(self):
        from builder import dispenser
        m = dispenser.model(self.e[dispenser.ENTRY])
        self.assertEqual((m.nv, m.nf, m.nb), (34, 48, 1))
        self.assertTrue(all(f['tex'] and f['tpage'] == 0x3A and f['clut'] in (0x7C2B, 0x7BEB) for f in m.faces))
        lo, hi = m.vloc.min(0), m.vloc.max(0)
        self.assertEqual((tuple(lo), tuple(hi)), ((-64.0, -191.0, -64.0), (64.0, -50.0, 64.0)))

    def test_same_block_in_every_bundle(self):
        from builder import dispenser
        ref = None
        for n, h in BUNDLES.items():
            d = self.e[n]; o = dispenser.block(d, header=h)
            body = d[o:o + 0x6B4 + 0x10 + 12 * dispenser.FRAMES]
            if ref is None: ref = body
            self.assertEqual(body, ref, 'entry %d' % n)

    def test_anim_table(self):
        from builder import dispenser
        fr = dispenser.anim_table(self.e[dispenser.ENTRY])
        self.assertEqual(len(fr), 88)
        self.assertEqual(fr[0], (-69, 1024, 1024, 1024))
        self.assertTrue(all(f[1:] == (1024, 1024, 1024) for f in fr[:58]), 'idle: no squash')
        self.assertEqual(fr[58], (-46, 1380, 440, 1380))
        self.assertEqual(fr[87], (-69, 1024, 1024, 1024), 'the hit ends at rest')
        self.assertTrue(all(f[1] == f[3] for f in fr), 'x = z')

    def test_export_files_and_lua(self):
        from builder import dispenser
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            self.assertEqual(dispenser.export_model(disc, t), ['dispenser'])
            for suf in ('.qc', '_ref.smd', '_phys.smd'): self.assertTrue(os.path.exists(os.path.join(t, 'dispenser' + suf)))
            self.assertIn('gadget_p003a_c7c2b.tga', os.listdir(os.path.join(t, 'materials')))
            p = dispenser.export_data(disc, t)
            src = open(p).read()
            self.assertIn('{-69, 1024, 1024, 1024},', src)
            self.assertEqual(src.count('    {'), 88)


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompileDispenser(unittest.TestCase):
    def test_compiled_vertices(self):
        """.vvd = C . v . 0.25 (identity static_prop bone, pre-turned SMD like the gadgets and pickups)."""
        from builder import mdlread as R, dispenser
        from builder.apeexport import C
        from builder.compile import compile_qc
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            src = os.path.join(t, 'src'); dispenser.export_model(disc, src)
            m = dispenser.model(disc.entry(dispenser.ENTRY))
            res = compile_qc(os.path.join(src, 'dispenser.qc'), STUDIOMDL, os.path.join(t, 'work'))
            mdl = os.path.join(res, 'dispenser.mdl')
            self.assertTrue(os.path.exists(mdl[:-4] + '.phy'))
            pos, _ = R.vvd_lods(mdl[:-4] + '.vvd')[0]
            want = (m.vloc @ C.T) * 0.25
            worst = max(np.abs(want - p).max(1).min() for p in pos)
            self.assertLess(worst, 0.001)


if __name__ == '__main__':
    unittest.main()
