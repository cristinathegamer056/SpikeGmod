"""Monkey attack models and the banana peel sprite (builder/monkeyattack.py), from the user's disc (SPIKE_DISC).

Held items: entry 8 block 0xD788 items 5 / 6 / 7 (header matrix index 17 = hand, 3 = back); shots: block 0x8E18 items
1 / 3 / 12; banana: entry 2, page 0x5B, CLUT 0x7CAD, 8 frames of 32 x 32 at v 64.
"""
import os, tempfile, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
LUA_ATTACK = os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                          'monkey_attack.lua')


class TestAttackSounds(unittest.TestCase):
    def test_lua_sound_names_in_the_table(self):
        """Every sound name the attack code sends exists in builder/soundexport.SOUNDS."""
        import re
        from builder import soundexport as X
        names = {r[0] for r in X.SOUNDS}
        with open(LUA_ATTACK) as f: lua = f.read()
        used = set(re.findall(r'\{"((?:monkey|spike)_[a-z0-9_]+)", \d+\}', lua))          # group sounds {name, delay}
        for m in re.findall(r'_SOUNDS = \{([^}]*)\}', lua): used |= set(re.findall(r'"([a-z0-9_]+)"', m))
        used |= set(re.findall(r'(?:hit|\["end"\]) = "([a-z0-9_]+)"', lua))
        used |= set(re.findall(r'name = "((?:monkey|spike)_[a-z0-9_]+)"', lua))
        used -= {'end'}; used |= {'monkey_flee_cry', 'monkey_boom'}                                       # sent by the entities
        self.assertGreater(len(used), 10)
        self.assertEqual(sorted(used - names), [])


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestAttackDecode(unittest.TestCase):
    def test_shapes_and_bones(self):
        from builder import monkeyattack as ma
        from builder.disc import open_disc
        with open_disc(DISC) as disc: ms = ma.models(disc.entry(8))
        self.assertEqual({k: (m.nv, m.nf) for k, m in ms.items()},
                         {'monkey_gun': (31, 28), 'monkey_blaster': (48, 49), 'monkey_pack': (12, 10),
                          'monkey_missile': (21, 14), 'monkey_rock': (14, 16), 'monkey_bomb': (27, 31)})
        # header +4 = matrix index: the hand (17 -> bone 16) for the guns, the back (3 -> bone 2) for the pack
        self.assertEqual((ms['monkey_gun'].b, ms['monkey_blaster'].b, ms['monkey_pack'].b), (17, 17, 3))

    def test_lua_bones_match(self):
        with open(LUA_ATTACK) as f: lua = f.read()
        self.assertIn('monkey_gun = {bone = "monkey_b16", item = 5}', lua)
        self.assertIn('monkey_pack = {bone = "monkey_b02", item = 7}', lua)

    def test_banana_frames(self):
        from builder import monkeyattack as ma
        from builder.disc import open_disc
        with open_disc(DISC) as disc: fr = ma.banana_frames(disc)
        self.assertEqual(len(fr), 8)
        for f in fr:
            self.assertEqual(f.shape, (32, 32, 4))
            n = int((f[..., 3] > 0).sum())
            self.assertTrue(200 < n < 600, n)                 # a peel, not an empty or a full square
            yellow = f[f[..., 3] > 0][:, :3].astype(int)
            self.assertGreater((yellow[:, 0] + yellow[:, 1]).mean(), 2 * yellow[:, 2].mean())   # yellow-ish

    def test_export_files(self):
        from builder import monkeyattack as ma
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            names = ma.export_models(disc, os.path.join(t, 'src'))
            self.assertEqual(sorted(names), sorted(list(ma.HELD) + list(ma.SHOTS)))
            for n in names:
                with open(os.path.join(t, 'src', n + '.qc')) as f: self.assertIn('"spikegmod/%s.mdl"' % n, f.read())
            sp = ma.export_sprites(disc, os.path.join(t, 'addon'))
            self.assertEqual(len(sp), 8)
            mat = os.path.join(t, 'addon', 'materials', 'spikegmod', 'attack')
            for n in sp:
                self.assertTrue(os.path.exists(os.path.join(mat, n + '.vtf')))
                with open(os.path.join(mat, n + '.vmt')) as f: self.assertIn('spikegmod/attack/' + n, f.read())


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompileAttack(unittest.TestCase):
    def test_compiled_vertices(self):
        from builder import mdlread as R, monkeyattack as ma
        from builder.apeexport import C
        from builder.compile import compile_qc
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            src = os.path.join(t, 'src'); names = ma.export_models(disc, src)
            ms = ma.models(disc.entry(8))
            for n in names:
                res = compile_qc(os.path.join(src, n + '.qc'), STUDIOMDL, os.path.join(t, 'work_' + n))
                mdl = os.path.join(res, n + '.mdl')
                self.assertTrue(os.path.exists(mdl), n)
                pos, _ = R.vvd_lods(mdl[:-4] + '.vvd')[0]
                want = (ms[n].v @ C.T) * 0.25
                worst = max(np.abs(want - p).max(1).min() for p in pos)
                self.assertLess(worst, 0.001, n)


if __name__ == '__main__':
    unittest.main()
