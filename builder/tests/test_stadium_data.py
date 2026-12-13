"""Stadium Attack (entry 288): surfaces, water / lava / death volumes, world hit objects, Spike's start.

docs/stadium.md "Surfaces", "Water, lava and the death floor", "World hit objects of 288", "Start". The stub tests
check the EXE rules on hand-made words; the disc tests need SPIKE_DISC and check the GAME DATA numbers in the doc.
"""
import os, struct, unittest
from collections import Counter

DISC = os.environ.get('SPIKE_DISC')


class TestSurfaceRules(unittest.TestCase):
    def test_surface_effects(self):
        """EXE 0x80062430 / 0x80062508 / 0x8006262C: row = (word >> 1) & 7, bit 0 = hurts."""
        from builder.levels.leveldata import surface_effect, HURT_SOUND
        self.assertIsNone(surface_effect(6))           # row 3: plain ground (Fossil Field and most of the stadium)
        self.assertIsNone(surface_effect(0x4006))      # same ground, no ledge grab on its edge
        self.assertEqual(surface_effect(12), 'slide')  # row 6: the slide
        self.assertEqual(surface_effect(14), 'slide')  # row 7: the water banks
        self.assertEqual(surface_effect(5), 'hurt')    # row 2 + bit 0: the lava floor
        self.assertEqual(surface_effect(1), 'kill')    # row 0 + bit 0: the death floor
        self.assertEqual(HURT_SOUND[(5 >> 1) & 7], 51)


def _area(d, blk=0x80C):
    from builder.levels.leveldata import words
    area = blk + 4 * words(d, blk + 0x10, 1)[0]
    return area, struct.unpack_from('<5I', d, area)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestStadiumData(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as disc: cls.d = disc.entry(288)

    def hits(self):
        from builder.levels.leveldata import parse_hit_objects
        area, offs = _area(self.d)
        return parse_hit_objects(self.d, area + offs[2])

    def test_column_surfaces(self):
        """GAME DATA: the column surface words and where the slide / bank words sit."""
        area, offs = _area(self.d)
        W, H = struct.unpack_from('<2h', self.d, area + offs[0])
        rec = area + offs[1]
        n = struct.unpack_from('<H', self.d, rec)[0]
        cols = [struct.unpack_from('<9hBB', self.d, rec + 2 + 20 * i) for i in range(n)]
        self.assertEqual((W, H, n), (40, 56, 1178))
        self.assertEqual(Counter(c[6] & 0xFFFF for c in cols), {6: 947, 0x4006: 177, 14: 30, 12: 24})
        slide = [c for c in cols if c[6] == 12]
        xs = {c[0] * 512 - W * 256 for c in slide}                         # cell x -> world (cell min edge)
        zs = {c[2] * 512 - H * 256 for c in slide}
        self.assertEqual((min(xs), max(xs) + 512, min(zs), max(zs) + 512), (3584, 5120, -512, 3584))
        self.assertEqual({c[9] for c in slide}, {15, 16})
        self.assertEqual(Counter(c[9] for c in cols if c[6] == 0x4006),
                         {48: 54, 46: 54, 58: 22, 55: 17, 49: 16, 47: 14})

    def test_volumes(self):
        """GAME DATA: water 20-22 (class 1), lava 0-1 (class 4, surface 5), death floor 23 (class 5, surface 1)."""
        from builder.levels.leveldata import volume_info
        hs = self.hits()
        self.assertEqual(len(hs), 24)
        vols = {i: volume_info(h) for i, h in enumerate(hs) if volume_info(h)}
        self.assertEqual(sorted(vols), [0, 1, 20, 21, 22, 23])
        for i in (20, 21, 22): self.assertEqual(vols[i]['what'], 'water')
        self.assertEqual([vols[i]['top'] for i in (20, 21, 22)], [-2304, -1280, -1280])
        self.assertEqual(vols[20]['mins'], (-3584, -2304, -11520))
        self.assertEqual(vols[20]['maxs'], (1024, -1280, -8448))
        for i in (0, 1):
            self.assertEqual((vols[i]['what'], vols[i]['surface'], vols[i]['effect'], vols[i]['top']),
                             ('floor', 5, 'hurt', -3104))
        self.assertEqual(vols[0]['mins'][::2], (-7168, -7168))
        self.assertEqual(vols[1]['maxs'][::2], (512, -2560))
        self.assertEqual((vols[23]['surface'], vols[23]['effect'], vols[23]['top']), (1, 'kill', -256))
        self.assertEqual((vols[23]['mins'][::2], vols[23]['maxs'][::2]), ((-10240, -14336), (10240, 14336)))

    def test_no_movers(self):
        """GAME DATA: no path points, no kind 2 / 3 objects: nothing in Stadium Attack moves."""
        area, offs = _area(self.d)
        self.assertEqual(struct.unpack_from('<H', self.d, area + offs[3])[0], 0)
        hs = self.hits()
        self.assertEqual(Counter(h['kind'] for h in hs), {0: 18, 9: 6})
        for i, h in enumerate(hs):
            if h['kind'] == 0: self.assertEqual(h['flags'] & 0xF, 1, i)        # all static
        self.assertEqual([hs[i]['place'] for i in (8, 9)], [123, 124])      # the dash-zone regions
        self.assertEqual(hs[8]['pos'], (3328, -3072, -9472))
        self.assertEqual(hs[9]['pos'], (3328, -3072, -10496))

    def test_start(self):
        """GAME DATA (+ MEASURED twice in the research copy): start (5559, -3072, -10527); +0x18 = facing -x."""
        self.assertEqual(struct.unpack_from('<3i', self.d, 0), (5559, -3072, -10527))
        self.assertEqual(struct.unpack_from('<3i', self.d, 0x18), (-4094, 0, 0))



class TestColumnShapes(unittest.TestCase):
    """builder/levels/columns.py: the handler rules (EXE table 0x800AF180), checked against the real EXE code run in
    research/tools/hitgrid/mipsrun.py (stadcheck.py: 623,162 handler samples and 394,240 floor queries, 0 mismatches).
    Hand-made records here, offsets inside a cell (-256..255)."""
    def rec(self, shape, top=512, layer=0):
        return dict(i=0, cx=0, layer=layer, cz=0, hx=256, top=top, hz=256, surface=6, next=-1, shape=shape)

    def test_ramps_and_half_ramps(self):
        from builder.levels.columns import height
        self.assertEqual(height(self.rec(7), 0, 0), 256)
        self.assertEqual(height(self.rec(7), 0, 200), 456)          # 7: 256 + z
        self.assertEqual(height(self.rec(8), 100, 0), 156)          # 8: 256 - x
        self.assertEqual(height(self.rec(12), 0, 100), 434)         # 12: 384 + z / 2
        self.assertEqual(height(self.rec(15), 0, -101), 178)        # 15: 128 - z / 2 (truncated)
        self.assertEqual(height(self.rec(18), 64, 0), 416)          # 18: 384 + x / 2

    def test_flat_and_diagonal_halves(self):
        from builder.levels.columns import height
        self.assertEqual(height(self.rec(0, top=300), 10, 10), 300)
        self.assertEqual(height(self.rec(38, top=300), 10, 10), 300)    # 38: x + z >= 0
        self.assertIsNone(height(self.rec(38, top=300), -10, -10))
        self.assertEqual(height(self.rec(39, top=300), 10, -10), 300)   # 39: x >= z
        self.assertIsNone(height(self.rec(41, top=300), 10, -10))       # 41: x <= z

    def test_ledge_only_shapes_have_no_floor(self):
        """46-53 / 55-58 answer only Spike's ledge probe (G+0x296 = 1): no floor for walking."""
        from builder.levels.columns import height, LEDGE_ONLY
        for s in (46, 47, 48, 49, 55, 58):
            self.assertIn(s, LEDGE_ONLY)
            self.assertIsNone(height(self.rec(s), 0, 0))


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestStadiumLevel(unittest.TestCase):
    """read_level + level_extras + the VMF for ae_stadium_attack (helper/stadium-map)."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        with open_disc(DISC) as disc: cls.L = read_level(disc, 'ae_stadium_attack')

    def test_flip_frames_not_blank(self):
        """Every flip frame holds a real picture. GAME DATA: the 3 load-time copies (type 1, +1 == 1; EXE 0x80069168)
        fill VRAM x 880 (empty on the disc) with each animated texture's first look; frames at u 192 read it back.
        Without them those frames were one flat colour (purple flashes, user s9)."""
        import numpy as np
        from builder.levels.chunks import frame_key
        flips = [ta for ta in self.L.texanims if ta.kind == 'flip']
        self.assertEqual(len(flips), 4)
        for ta in flips:
            _, _, w, h = ta.params['rect']
            for t, (fu, fv) in ta.params['frames']:
                tex = self.L.textures[frame_key(ta.key, fu)][fv:fv + h, fu % 256:fu % 256 + w]
                self.assertGreater(len(np.unique(tex.reshape(-1, 4), axis=0)), 1, (ta.key, t, fu, fv))

    def test_floor_queries(self):
        """EXE floor query (run in mipsrun): start -3072 (MEASURED stand height), lava column -3072 (MEASURED landing),
        slide (4352, 1000) -3340 (shape 16, surface 12)."""
        from builder.levels import columns as C
        W, H, grid, recs = self.L.columns
        self.assertEqual(C.floor(W, H, grid, recs, 5559, -3500, -10527)[0], -3072)
        self.assertEqual(C.floor(W, H, grid, recs, -2048, -3300, -3840)[0], -3072)
        v, r = C.floor(W, H, grid, recs, 4352, -4300, 1000)
        self.assertEqual((v, r['shape'], r['surface']), (-3340, 16, 12))

    def test_solids(self):
        from builder.levels import columns as C
        self.assertEqual(len(self.L.solids), 260)
        self.assertTrue(all(C.check_prism(s) for s in self.L.solids))
        self.assertFalse(any(o.solid for o in self.L.objects))   # render props are see-through only (glass, slide)
        self.assertEqual(self.L.spawn_yaw, 180)

    def test_level_extras(self):
        from builder.levels.export import level_extras
        ex = level_extras(self.L)
        self.assertEqual([v['kind'] for v in ex['volumes']], ['lava', 'lava', 'kill'])
        self.assertEqual(ex['volumes'][0]['top'], 776)                 # -3104 PSX
        self.assertEqual(ex['volumes'][0]['sound'], 'spike_hit_2')     # PlaySe 51
        self.assertEqual(len(ex['surfaces']), 54)                      # 24 slide + 30 bank cells (rows 6 / 7)
        self.assertEqual({s['row'] for s in ex['surfaces']}, {6, 7})
        c = ex['course']
        self.assertEqual((c['start']['x'], c['start']['y'], c['start']['z'], c['yaw']), (1389.75, -2631.75, 768, 180))
        self.assertEqual(c['goal'], dict(x=1568, y=2880, z=640, hx=192, hy=192))   # (6272, -2560, 11520) half 768
        self.assertEqual([(d['mins']['x'], d['maxs']['x'], d['mins']['z'], d['maxs']['z']) for d in c['dash']],
                         [(768, 896, 768, 896)] * 2)

    def test_vmf_collision_water_spawn(self):
        import tempfile, shutil
        from builder.levels import vmf
        tmp = tempfile.mkdtemp(prefix='spike_stadvmf_')
        try:
            self.L.name = 'ae_stadium_attack'
            p = os.path.join(tmp, 'm.vmf')
            vmf.write_vmf(p, 'ae_stadium_attack', [], self.L)
            with open(p) as f: t = f.read()
        finally:
            shutil.rmtree(tmp, True)
        self.assertEqual(t.count('"classname" "func_detail"'), 1)
        self.assertEqual(t.count('"material" "ae/ae_stadium_attack/water"'), 3)   # one top face per pool
        self.assertIn('"angles" "0 180 0"', t)


if __name__ == '__main__':
    unittest.main()
