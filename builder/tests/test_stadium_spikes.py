"""Stadium Attack's swinging spike balls (builder/levels/actors.py; docs/stadium.md "Spike balls").

Pure tests: the EXE hit formula and the MEASURED phase rule on numbers only. Disc tests (SPIKE_DISC): the .ZED table,
the model and its animation (GAME DATA numbers in the doc). Compile test (+ the studiomdl copy): the model builds and
studiomdl's +90 deg yaw is what the Lua undoes (spikeballs.lua MODEL_YAW = -90).
"""
import math, os, re, struct, tempfile, unittest

DISC = os.environ.get('SPIKE_DISC')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
STUDIOMDL = os.path.join(os.environ.get('SPIKE_TOOLS', 'tools'), 'studiomdl', 'studiomdl.exe')
LUA = os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'levels', 'spikeballs.lua')


class TestRules(unittest.TestCase):
    def test_hit_offset_circle(self):
        """EXE 0x8013D930..0x8013DA2C: 797 from the post, angle 4096 f / 100 + 0x5FA."""
        from builder.levels.actors import hit_offset, HIT_RADIUS
        for f in range(100):
            dx, dz = hit_offset(f)
            self.assertAlmostEqual(math.hypot(dx, dz), HIT_RADIUS, delta=2)
        self.assertEqual(hit_offset(0), (-559, 568))      # a = 0x5FA = 134.5 deg
        self.assertEqual(hit_offset(25), (-569, -559))    # a quarter turn later (+x toward +z, PSX)

    def test_phase_rule(self):
        """MEASURED: frame(0x59) = (47 - frame(0x5C)) mod 100; 0x5C counts up from 0."""
        from builder.levels.actors import start_frame
        self.assertEqual(start_frame(0x5C), 0)
        self.assertEqual(start_frame(0x59), 47)

    def test_lua_constants_match(self):
        """The Lua side uses the same EXE numbers as the builder."""
        from builder.levels import actors as A
        src = open(LUA, encoding='utf-8').read()
        def num(name):
            m = re.search(r'B\.%s = (0x[0-9A-Fa-f]+|-?\d+)' % name, src); self.assertIsNotNone(m, name)
            return int(m.group(1), 0)
        self.assertEqual(num('FRAMES'), A.FRAMES)
        self.assertEqual(num('HIT_RADIUS'), A.HIT_RADIUS)
        self.assertEqual(num('HIT_PHASE'), A.HIT_PHASE)
        self.assertEqual(num('ATTACK_R'), A.ATTACK_R)
        self.assertEqual(num('KNOCK'), A.ATTACK_KNOCK)
        self.assertEqual(num('SOUND_TICKS'), A.SOUND_TICKS)
        self.assertEqual(num('SOUND_RANGE'), A.SOUND_RANGE)
        self.assertEqual(num('MODEL_YAW'), -90)

    def test_level_data_file(self):
        """write_level_data writes the spikeballs list (stub level, no game data)."""
        from builder.levels import export as E
        class L: movers, texanims, volumes, solids, course, name = [], [], [], [], None, 'x'
        balls = [dict(pos=dict(x=704, y=2688, z=565.75), dir=1, frame0=0, type=0x5C, model='models/ae/x/spikeball.mdl')]
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'x.lua')
            d = E.write_level_data(p, L(), [], balls)
            txt = open(p).read()
        self.assertEqual(d['spikeballs'], balls)
        self.assertIn('spikeballs = {', txt)
        self.assertIn('frame0 = 0', txt)
        self.assertIn('z = 565.75', txt)


@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as disc: cls.d = disc.entry(288)

    def test_zed_table(self):
        """GAME DATA: entry 288 +0x1FB94, 9 records: 4 x 0x2F, 3 x 0x5C, 2 x 0x59."""
        from builder.levels.actors import read_zed, ball_records
        r = read_zed(self.d)
        self.assertEqual([x['type'] for x in r], [0x2F] * 4 + [0x5C, 0x59, 0x5C, 0x5C, 0x59])
        b = ball_records(self.d)
        self.assertEqual([x['pos'] for x in b], [(2816, -2048, 10752), (256, -2048, 12288), (1536, -2048, 11520),
                                                 (256, -2048, 10752), (2816, -2048, 12288)])
        self.assertEqual({x['offA'] for x in b}, {0x1FF38, 0x1FB94 + 0x23C8})

    def test_model_and_swing(self):
        """GAME DATA: 5 bones / 168 verts / 95 faces; 100 frames; the ball (bone 4) goes round at 784 from the post,
        +x at frame 0, +z at frame 25 (PSX); both copies identical."""
        import numpy as np
        from builder import apeexport as A
        from builder.levels.actors import ball_records, ball_model
        b = ball_records(self.d)
        m, ca = ball_model(self.d, b[0]); m2, ca2 = ball_model(self.d, b[1])
        self.assertEqual((m.nb, m.nv, m.nf, ca.nframes), (5, 168, 95, 100))
        self.assertTrue((m.vloc == m2.vloc).all())
        self.assertTrue(all(ca.frame(f) == ca2.frame(f) for f in range(100)))
        for f, want in ((0, (784, 0)), (25, (0, 784)), (50, (-784, 0)), (75, (0, -784))):
            R, t = A.world(ca.local(m, f))[4]
            self.assertAlmostEqual(t[0], want[0], delta=1); self.assertAlmostEqual(t[2], want[1], delta=1)

    def test_level_balls(self):
        from builder.levels.actors import level_balls
        L = level_balls(self.d, 'm.mdl')
        self.assertEqual(len(L), 5)
        self.assertEqual(L[0]['pos'], dict(x=704.0, y=2688.0, z=565.75))   # (2816, -2048 - 215, 10752) / 4
        self.assertEqual([x['dir'] for x in L], [1, -1, 1, 1, -1])


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompile(unittest.TestCase):
    def test_compile_and_turn(self):
        import numpy as np
        from builder.disc import open_disc
        from builder.levels import actors
        from builder import mdlread as R
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            balls = actors.export_balls(disc, 'ae_stadium_attack', os.path.join(t, 'game'), STUDIOMDL, os.path.join(t, 'w'))
            mdl = os.path.join(t, 'game', 'models', 'ae', 'ae_stadium_attack', 'spikeball.mdl')
            self.assertTrue(os.path.exists(mdl))
            self.assertEqual(len(balls), 5)
            T = R.ref_turn(mdl)
            self.assertTrue(np.allclose(T, [[0, -1, 0], [1, 0, 0], [0, 0, 1]], atol=0.01), T)   # undone by yaw -90
            mats = os.listdir(os.path.join(t, 'game', 'materials', 'ae', 'ae_stadium_attack'))
            self.assertIn('spikeball_p002e_c3638.vtf', mats)


if __name__ == '__main__':
    unittest.main()
