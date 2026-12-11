"""Monkey Radar content (builder/radar.py, builder/gadgetmodels.py radar parts) and the Lua constants that must match
it (addon/spikegmod/lua/spikegmod/core/radar.lua). docs/radar.md.

RAM / VRAM checks use the research captures (git-ignored, game data): gadget_club_ram.bin (Fossil Field, 2 MB from
0x80000000) and gadget_vram.npy. Set SPIKE_CAPTURES to another folder if needed; without them those tests skip.
"""
import os, re, struct, tempfile, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
ROOT = os.path.join(os.path.dirname(__file__), '..', '..')
CORE = os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'core', 'radar.lua')

def entry(n):
    from builder.disc import open_disc
    with open_disc(DISC) as d: return d.entry(n)

def cap(name):
    p = os.path.join(CAPS, name)
    if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
    return p

def lua():
    with open(CORE) as f: return f.read()

class TestLuaMatchesBuilder(unittest.TestCase):
    def test_atlas_positions(self):
        from builder import radar as R
        src = lua()
        self.assertIn('M.ATLAS_W, M.ATLAS_H = %d, %d' % (R.ATLAS_W, R.ATLAS_H), src)
        for name, (tp, u, v, w, h, clut, (x, y)) in R.SPRITES.items():
            m = re.search(r'\b%s = \{(\d+), (\d+), (\d+), (\d+), (\d)\}' % name, src)
            self.assertIsNotNone(m, name)
            self.assertEqual(tuple(int(g) for g in m.groups()[:4]), (x, y, w, h), name)
            self.assertLessEqual(x + w, R.ATLAS_W); self.assertLessEqual(y + h, R.ATLAS_H)

    def test_chip_sprites(self):
        from builder import radar as R
        src = lua()
        for i in range(8):
            tp, u, v, w, h, clut, _ = R.SPRITES['chip%d' % i]
            want = '[%d] = {u = %d, v = %d, w = %d, h = %d, clut = 0x%04X, tpage = 0x%02X}' % (i, u, v, w, h, clut, tp)
            self.assertIn(want, src)

    def test_text_decoding(self):
        from builder.radar import decode_text
        self.assertEqual(decode_text(bytes([0x1d, 0x3e, 0x3e, 0x3d, 0x30, 0x3d, 0])), 'Noonan')
        self.assertEqual(decode_text(bytes([0x23, 0x41, 0x30, 0x48, 0xff, 0x12, 0])), 'Tray C')

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestRadarModels(unittest.TestCase):
    def test_items_and_tip(self):
        from builder import gadgetmodels as G
        d = entry(8)
        got = {n: (f(d)[0][1].nv, f(d)[0][1].nf) for n, f in {'radar': G.PARTS['radar'], **G.RADAR}.items()}
        self.assertEqual(got, {'radar': (81, got['radar'][1]), 'radar_screen': (8, 6), 'radar_head': (32, 36),
                               'radar_beam': (30, 48)})
        m = G.PARTS['radar'](d)[0][1]
        self.assertEqual(tuple(m.v[40]), (2, 205, -25))              # EXE 0x8009A574: item 2 vertex 40 = the tip
        self.assertIn('M.TIP = {2, 205, -25}', lua())
        beam = G.RADAR['radar_beam'](d)[0][1]
        tex = {(f['tpage'], f['clut'], f['cmd']) for f in beam.faces}
        self.assertEqual(tex, {(0x3D, 0x7B77, 0x3E)})               # additive (tpage mode 1), semi-transparent quads
        uv = np.array([p for f in beam.faces for p in f['uv']])
        self.assertTrue(((uv[:, 0] >= 192) & (uv[:, 0] < 224) & (uv[:, 1] >= 128) & (uv[:, 1] < 160)).all())
        scr = G.RADAR['radar_screen'](d)[0][1]
        self.assertEqual({(f['tpage'], f['clut']) for f in scr.faces}, {(0x3E, 0x7AFB)})

    def test_beam_strip_repeats_every_32_rows(self):
        """the beam's texture offset (v += frame & 31, u += 32 without a signal) stays on one 32-periodic strip."""
        from builder.apeexport import sample_page, tim_stream
        vram = np.zeros((512, 1024), np.uint16)
        for e in (5, 9): tim_stream(entry(e), vram)
        page = sample_page(vram, 0x3D, 0x7B77)
        strip = page[128:192, 192:256]
        self.assertTrue((strip[:32] == strip[32:]).all())

    def test_export_writes_the_beam_material(self):
        from builder import gadgetmodels as G
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            names = G.export_gadgets(disc, t)
            for n in ('radar', 'radar_screen', 'radar_head', 'radar_beam'): self.assertIn(n, names)
            self.assertIn('radar_beam_add.tga', os.listdir(os.path.join(t, 'materials')))
            with open(os.path.join(t, 'radar_beam_ref.smd')) as f: smd = f.read()
            self.assertNotIn('gadget_p003d_c7b77', smd)
        self.assertIn('radar_beam_add', G.GLOW_MATERIALS)

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestRadarSprites(unittest.TestCase):
    def test_atlas_matches_live_vram(self):
        from builder import radar as R
        from builder.disc import open_disc
        with open_disc(DISC) as disc: v = R.load_vram(disc)
        live = np.load(cap('gadget_vram.npy'))
        a, b = R.atlases(v), R.atlases(live)
        self.assertTrue((a[0] == b[0]).all() and (a[1] == b[1]).all())
        for name, (tp, u, vv, w, h, clut, (x, y)) in R.SPRITES.items():
            px = a[0][y:y + h, x:x + w, 3].astype(int) + a[1][y:y + h, x:x + w, 3]
            self.assertGreater((px > 0).sum(), w * h // 8, name)   # not an empty sprite

    def test_chip_table_in_ram(self):
        from builder import radar as R
        with open(cap('gadget_club_ram.bin'), 'rb') as f: ram = f.read()
        for i in range(8):
            u, v, w, h, clut, tp = struct.unpack_from('<BBBBHH', ram, R.CHIP_TABLE - 0x80000000 + 8 * i)
            self.assertEqual(R.SPRITES['chip%d' % i][:6], (tp, u, v, w, h, clut), i)

    def test_profiles_are_the_ram_records(self):
        from builder import radar as R
        from builder.disc import open_disc
        with open(cap('gadget_club_ram.bin'), 'rb') as f: ram = f.read()
        ptr = struct.unpack_from('<I', ram, 0x800B4CF0 - 0x80000000)[0]
        self.assertEqual(ptr, 0x80154000 + R.PROFILE_OFF)
        d = entry(R.PROFILE_ENTRY)
        n = R.PROFILE_STRIDE * 4
        self.assertEqual(d[R.PROFILE_OFF:R.PROFILE_OFF + n], ram[ptr - 0x80000000:ptr - 0x80000000 + n])
        with open_disc(DISC) as disc: p = R.profiles(disc)
        self.assertEqual(sorted(p), ['fossil_0', 'fossil_1', 'fossil_2', 'fossil_3'])
        for k, (name, line, stats) in p.items():
            self.assertTrue(name and line and '?' not in name + line, k)
            self.assertTrue(1000 <= stats <= 9999, k)
        with tempfile.TemporaryDirectory() as t:
            with open_disc(DISC) as disc: paths = R.export(disc, t)
            for q in paths: self.assertTrue(os.path.exists(q), q)
            with open(paths[-1]) as f: self.assertIn('fossil_3 = {name = ', f.read())

if __name__ == '__main__': unittest.main()
