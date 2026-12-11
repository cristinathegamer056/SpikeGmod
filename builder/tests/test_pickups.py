"""Pickup models (builder/pickups.py): cookie, energy chip, big chip, 1-up from disc entry 8 block 0x8E18.

The RAM check uses the Fossil Field capture (research/captures/fossil_field_ram1.bin, git-ignored, game data):
the chip counter's 3-D chip descriptor 0x800F4D20 points at item 15 (entry 8 loaded at 0x80103000).
"""
import os, struct, tempfile, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
E8 = 0x80103000


def entry(n):
    from builder.disc import open_disc
    with open_disc(DISC) as d: return d.entry(n)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestPickupDecode(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.d = entry(8)

    def test_shapes(self):
        from builder import pickups
        ms = pickups.models(self.d)
        self.assertEqual({k: (m.nv, m.nf) for k, m in ms.items()},
                         {'pickup_cookie': (34, 32), 'pickup_chip': (6, 5), 'pickup_chip_big': (24, 24),
                          'pickup_life': (20, 40), 'pickup_ammo_explosive': (22, 34), 'pickup_ammo_homing': (20, 21)})
        c = ms['pickup_cookie'].v   # a disc standing in the PSX x-y plane (vertical), 108 across, 22 thick
        self.assertEqual(tuple(c.max(0) - c.min(0)), (108.0, 108.0, 22.0))
        self.assertTrue(all(f['tex'] and f['tpage'] == 0x3D and f['clut'] == 0x70B7 for f in ms['pickup_cookie'].faces))

    def test_ammo_items_are_the_world_object_draw_items(self):
        """EXE 0x80084454: the world-object draw switch (jump table 0x800A61B8, object kind - 1) loads the item number
        into a0 before 0x800845E0 / 0x800846D8. Kinds 6 / 7 (slingback ammo) -> items 18 / 19."""
        p = os.path.join(CAPS, 'gadget_club_ram.bin')
        if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
        from builder import pickups
        with open(p, 'rb') as f: ram = f.read()
        table = struct.unpack_from('<7I', ram, 0x800A61B8 - 0x80000000)
        def item(kind):
            a = table[kind - 1]
            for k in range(2):        # 'addiu a0, zero, imm' in the case or in its jump's delay slot
                w = struct.unpack_from('<I', ram, a + 4 * k - 0x80000000)[0]
                if w >> 16 == 0x2404: return w & 0xFFFF
            w = struct.unpack_from('<I', ram, a - 0x80000000)[0]
            return None if w >> 16 != 0x2404 else w & 0xFFFF
        self.assertEqual([item(k) for k in (1, 3, 5, 6, 7)], [14, 15, 16, 18, 19])
        self.assertEqual(pickups.ITEMS['pickup_ammo_explosive'], item(6))
        self.assertEqual(pickups.ITEMS['pickup_ammo_homing'], item(7))
        m = pickups.models(self.d)
        for n in ('pickup_ammo_explosive', 'pickup_ammo_homing'):
            tex = [f for f in m[n].faces if f['tex']]
            self.assertTrue(tex and all(f['tpage'] == 0x5E and f['clut'] == 0x71FB for f in tex), n)

    def test_chip_is_the_counter_chip(self):
        p = os.path.join(CAPS, 'fossil_field_ram1.bin')
        if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
        from builder import pickups
        from builder.rigid import bundle
        with open(p, 'rb') as f: ram = f.read()
        hdr = struct.unpack_from('<I', ram, 0x800F4D20 - 0x80000000)[0]     # descriptor used by 0x8005FFA0
        self.assertEqual(hdr, E8 + bundle(self.d, pickups.BLOCK)[pickups.ITEMS['pickup_chip']])
        n = 0x40
        self.assertEqual(ram[hdr - 0x80000000:hdr - 0x80000000 + n], self.d[hdr - E8:hdr - E8 + n])

    def test_export_files(self):
        from builder import pickups
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            names = pickups.export_pickups(disc, t)
            self.assertEqual(sorted(names), sorted(pickups.ITEMS))
            for n in names:
                for suf in ('.qc', '_ref.smd', '_phys.smd'):
                    self.assertTrue(os.path.exists(os.path.join(t, n + suf)), n + suf)
                with open(os.path.join(t, n + '.qc')) as f: self.assertIn('"spikegmod/%s.mdl"' % n, f.read())
            tgas = os.listdir(os.path.join(t, 'materials'))
            self.assertIn('pickup_chip_colours.tga', tgas)
            self.assertIn('gadget_p003d_c70b7.tga', tgas)       # the cookie texture page


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompilePickups(unittest.TestCase):
    def test_compiled_vertices(self):
        """.vvd = C . v . 0.25 (identity static_prop bone, pre-turned SMD like the gadgets)."""
        from builder import mdlread as R, pickups
        from builder.apeexport import C
        from builder.compile import compile_qc
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            src = os.path.join(t, 'src'); names = pickups.export_pickups(disc, src)
            ms = pickups.models(disc.entry(8))
            for n in names:
                res = compile_qc(os.path.join(src, n + '.qc'), STUDIOMDL, os.path.join(t, 'work_' + n))
                mdl = os.path.join(res, n + '.mdl')
                self.assertTrue(os.path.exists(mdl[:-4] + '.phy'), n)
                pos, _ = R.vvd_lods(mdl[:-4] + '.vvd')[0]
                want = (ms[n].v @ C.T) * 0.25
                worst = max(np.abs(want - p).max(1).min() for p in pos)
                self.assertLess(worst, 0.001, n)


if __name__ == '__main__':
    unittest.main()
