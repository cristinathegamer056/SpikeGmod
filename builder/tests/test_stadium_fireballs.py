"""Stadium Attack's lava fireballs (builder/levels/actors.py; docs/stadium.md "Lava fireballs").

Pure tests: the Gouraud atlas on a stub model, the Lua constants = the builder's EXE numbers, the level data file.
Disc tests (SPIKE_DISC): the 4 type-0x2F records and their model (GAME DATA numbers in the doc). Compile test (+ the
studiomdl copy): the model builds, its material is unlit.
"""
import os, re, tempfile, unittest

import numpy as np

DISC = os.environ.get('SPIKE_DISC')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
STUDIOMDL = os.path.join(os.environ.get('SPIKE_TOOLS', 'tools'), 'studiomdl', 'studiomdl.exe')
LUA = os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'levels', 'fireballs.lua')


class TestRules(unittest.TestCase):
    def test_lua_constants_match(self):
        from builder.levels import actors as A
        src = open(LUA, encoding='utf-8').read()
        def num(name):
            m = re.search(r'F\.%s = (0x[0-9A-Fa-f]+|-?\d+)' % name, src); self.assertIsNotNone(m, name)
            return int(m.group(1), 0)
        self.assertEqual(num('GRAVITY'), A.FB_GRAVITY)
        self.assertEqual(num('VY_BASE'), A.FB_VY_BASE)
        self.assertEqual(num('START_DROP'), A.FB_START_DROP)
        self.assertEqual(num('START_R'), A.FB_START_R)
        self.assertEqual(num('LAUNCH_R'), A.FB_LAUNCH_R)
        self.assertEqual(num('REARM'), A.FB_REARM)
        self.assertEqual(num('ATTACK_R'), A.FB_ATTACK_R)
        self.assertEqual(num('KNOCK'), A.FB_KNOCK_WORD & 0x3FFF)      # contact handler 0x80067290
        self.assertEqual(num('DAMAGE'), A.FB_DAMAGE_WORD & 0xF)
        self.assertEqual(num('SOUND_RANGE'), A.FB_SOUND_RANGE)
        self.assertEqual(num('MODEL_YAW'), -90)

    def test_sound_rows(self):
        from builder import soundexport as X
        rows = {r[0]: r for r in X.SOUNDS}
        self.assertEqual(rows['stadium_fireball'][3], 0x94)
        self.assertEqual(rows['stadium_fireball_2'][3], 0x43)
        src = open(LUA, encoding='utf-8').read()
        self.assertIn('F.SOUNDS = {"stadium_fireball", "stadium_fireball_2"}', src)
        for n in ('spike_hit_2', 'spike_voice_hit', 'spike_knock', 'spike_voice_hurt'):   # F.HIT_SOUNDS
            self.assertIn(n, rows)
        self.assertEqual([rows[n][3] for n in ('spike_hit_2', 'spike_voice_hit', 'spike_knock', 'spike_voice_hurt')],
                         [51, 139, 95, 137])

    def test_gouraud_atlas(self):
        """A triangle's cell holds its 3 vertex colours at the UV corners; a quad's 4th corner its own colour."""
        from builder.levels.actors import gouraud_atlas
        class M: pass
        m = M()
        m.pal = [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)]
        m.faces = [dict(cmd=0x30, idx=(0, 1, 2), col=[0, 1, 2, 0], tex=False),
                   dict(cmd=0x38, idx=(0, 1, 2, 3), col=[0, 1, 2, 3], tex=False),
                   dict(cmd=0x20, idx=(0, 1, 2), col=[3, 0, 0, 0], tex=False)]       # flat: one colour
        img, uvs = gouraud_atlas(m, cell=32, size=128)
        def at(u, v): return img[int(v * 128), int(u * 128), :3].astype(int)
        for fi, corners in ((0, [(255, 0, 0), (0, 255, 0), (0, 0, 255)]), (1, [(255, 0, 0), (0, 255, 0), (0, 0, 255), (255, 255, 255)])):
            for (u, v), want in zip(uvs[fi], corners):
                self.assertTrue(np.abs(at(u, v) - want).max() <= 16, (fi, at(u, v), want))
        self.assertTrue((img[0:32, 64:96, :3] == 255).all())        # face 2, flat white
        self.assertTrue((img[..., 3][0:32, 0:96] == 255).all())

    def test_level_data_file(self):
        from builder.levels import export as E
        class L: movers, texanims, volumes, solids, course, name = [], [], [], [], None, 'x'
        fires = [dict(pos=dict(x=-1216.0, y=-1088.0, z=768.0), type=0x2F, model='models/ae/x/fireball.mdl')]
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'x.lua')
            d = E.write_level_data(p, L(), [], None, fires)
            txt = open(p).read()
        self.assertEqual(d['fireballs'], fires)
        self.assertIn('fireballs = {', txt)
        self.assertNotIn('spikeballs', txt)


@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as disc: cls.d = disc.entry(288)

    def test_records(self):
        """GAME DATA: 4 x 0x2F at the lava floor height (-3072), one model (offA 0x130) and channel list (offB 0x370)."""
        from builder.levels.actors import fireball_records, STADIUM_ZED
        r = fireball_records(self.d)
        self.assertEqual([x['pos'] for x in r], [(-4864, -3072, -4352), (-2816, -3072, -3328),
                                                 (-5376, -3072, -5888), (-1280, -3072, -3840)])
        self.assertEqual({(x['offA'], x['offB']) for x in r}, {(STADIUM_ZED + 0x130, STADIUM_ZED + 0x370)})
        self.assertEqual({(x['p8'], x['pA']) for x in r}, {(0x800, 0x800)})

    def test_model(self):
        """GAME DATA: 1 bone / 20 verts / 22 faces, all untextured Gouraud (cmd 0x30 / 0x38); about 210 PSX across;
        the channel list = one still pose (range (0, 1))."""
        from builder.levels.actors import fireball_records, ball_model
        m, ca = ball_model(self.d, fireball_records(self.d)[0])
        self.assertEqual((m.nb, m.nv, m.nf), (1, 20, 22))
        self.assertTrue(all(not f['tex'] and f['cmd'] & 0x10 for f in m.faces))
        self.assertEqual(ca.ranges, [(0, 1)])
        lo, hi = m.vloc.min(0), m.vloc.max(0)
        self.assertTrue(((hi - lo) > 190).all() and ((hi - lo) < 240).all(), (lo, hi))
        reds = [c for c in m.pal if c[0] > 2 * max(c[1], c[2], 1)]
        self.assertGreaterEqual(len(reds), 5)                 # a red rock

    def test_level_fireballs(self):
        from builder.levels.actors import level_fireballs
        L = level_fireballs(self.d, 'm.mdl')
        self.assertEqual(len(L), 4)
        self.assertEqual(L[1]['pos'], dict(x=-704.0, y=-832.0, z=768.0))     # (-2816, -3072, -3328) / 4


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompile(unittest.TestCase):
    def test_compile(self):
        from builder.disc import open_disc
        from builder.levels import actors
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            fires = actors.export_fireballs(disc, 'ae_stadium_attack', os.path.join(t, 'game'), STUDIOMDL, os.path.join(t, 'w'))
            self.assertEqual(len(fires), 4)
            self.assertTrue(os.path.exists(os.path.join(t, 'game', 'models', 'ae', 'ae_stadium_attack', 'fireball.mdl')))
            md = os.path.join(t, 'game', 'materials', 'ae', 'ae_stadium_attack')
            self.assertIn('fireball_colours.vtf', os.listdir(md))
            self.assertTrue(open(os.path.join(md, 'fireball_colours.vmt')).read().startswith('"UnlitGeneric"'))


if __name__ == '__main__':
    unittest.main()
