"""Level scenery objects, movers and texture animations (builder/levels/leveldata.py, Task 2 of the levels plan).

The stub tests build records by hand (not game data). The disc tests need SPIKE_DISC and compare with the tables in
the dev level notes (private; players: README.md "Levels") ("Fossil Field movers", "Mover parameters", "Texture animations"), which they read. That doc is
private (not in the public tree): there the doc-table tests skip.
"""
import math, os, re, struct, unittest
import numpy as np

from builder.tests.test_levels_data import stub_level

DISC = os.environ.get('SPIKE_DISC')
DOC = os.path.join(os.path.dirname(__file__), '..', '..', 'docs', 'levels.md')
TAGS = ('EXE', 'GAME DATA', 'MEASURED', 'PUBLIC INFO', 'GUESS')


def doc_table(heading):
    """Rows (lists of cell strings) of the first markdown table after the line `heading` in the dev level notes (private; players: README.md "Levels").
    Skips the calling test when the doc is missing (the public tree leaves the private the dev level notes (private; players: README.md "Levels") out)."""
    if not os.path.isfile(DOC): raise unittest.SkipTest('needs the private level doc (not in the public tree)')
    with open(DOC, encoding='utf-8') as f: lines = f.read().splitlines()
    i = lines.index(heading) + 1
    while not lines[i].startswith('|'): i += 1
    rows = []
    while i < len(lines) and lines[i].startswith('|'):
        cells = [c.strip() for c in lines[i].strip().strip('|').split('|')]
        if not set(cells[0]) <= set('-: '): rows.append(cells)
        i += 1
    return rows[1:]                                    # without the header row


def stub_models(kind_byte):
    """The stub level's model, parsed, with its kind byte replaced."""
    from builder.levels.leveldata import parse_model, words
    d, hdr = stub_level()
    d = bytearray(d)
    bw = words(d, hdr + 8, 1)[0]
    m0 = hdr + 4 * bw + 4 * words(d, hdr + 4 * bw + 4, 1)[0]
    d[m0] = kind_byte
    return [parse_model(bytes(d), m0)]


def hit_record(pos, place, kind, flags, f10=0x3000, waypoint=-1, periods=(0, 0, 0)):
    """A 0x38-byte world hit object record (layout: the dev level notes (private; players: README.md "Levels") "World hit objects")."""
    r = bytearray(0x38)
    struct.pack_into('<3h3hhhHBB', r, 0, *pos, 16, 32, 16, 0, place, f10, kind, 0)
    struct.pack_into('<H', r, 0x18, flags)
    struct.pack_into('<h', r, 0x22, waypoint)
    struct.pack_into('<3h', r, 0x2A, *periods)
    return bytes(r)


class TestStub(unittest.TestCase):
    def test_objects_stub(self):
        from builder.levels.leveldata import scene_objects, SceneObject
        models = stub_models(0)
        # placement word: low 16 bits = model, high 16 bits = per-placement value (ignored for kind 0)
        objs = scene_objects(models, [(0x017A0000, 512, -1536, -1024)])
        self.assertEqual(len(objs), 1)
        o = objs[0]
        self.assertIsInstance(o, SceneObject)
        self.assertEqual(o.pos, (512, -1536, -1024))
        self.assertEqual(o.rot, (0, 0, 0))
        self.assertTrue(o.solid)                                         # static model with height
        self.assertIsNone(o.mover)
        self.assertEqual(o.model.verts.tolist(), [[0, 0, 0], [100, 0, 0], [0, 0, 100], [100, -50, 100]])  # local
        self.assertEqual(o.model.kind, 'static')
        # kind 3 (ring): the high 16 bits are its start angle about y (EXE 0x80032660 -> 0x80030890)
        ring = scene_objects(stub_models(3), [(0x04000000, 0, -256, 0)])[0]
        self.assertEqual((ring.rot, ring.solid, ring.model.kind), ((0, 0x400, 0), False, 'ring'))
        bb = scene_objects(stub_models(8), [(0, 1, 2, 3)])[0]
        self.assertFalse(bb.solid)                                       # billboards turn to the camera
        from builder.levels.leveldata import is_solid
        m = stub_models(0)[0]
        see = [dict(f, cmd=f['cmd'] | 2) for f in m['faces']]
        self.assertFalse(is_solid('static', m['verts'][0], see))         # every face semi-transparent

    def test_unknown_kind_warns(self):
        from builder.levels.leveldata import scene_objects
        with self.assertWarns(UserWarning):
            o = scene_objects(stub_models(7), [(0, 0, 0, 0)])[0]
        self.assertEqual(o.model.kind, 'static')
        o = scene_objects(stub_models(9), [(0, 0, 0, 0)])[0]               # jump table 0x800A4550: 9 -> plain
        self.assertEqual(o.model.kind, 'static')

    def test_rotate_mover_stub(self):
        from builder.levels.leveldata import parse_hit_objects, ring_movers
        recs = struct.pack('<H', 2) + hit_record((0, -1536, 0), 0, 2, 0x8002, periods=(0, 1080, 0)) \
            + hit_record((0, 0, 0), -1, 0, 1)
        hits = parse_hit_objects(recs, 0)
        self.assertEqual(len(hits), 2)
        self.assertEqual((hits[0]['place'], hits[0]['kind'], hits[0]['flags']), (0, 2, 0x8002))
        movers = ring_movers(hits, {0: 'ring'})
        self.assertEqual(len(movers), 1)
        place, mv = movers[0]
        self.assertEqual(place, 0)
        self.assertEqual(mv.kind, 'rotate')
        self.assertEqual(mv.params['axis'], 'y')
        self.assertEqual(mv.params['period_ticks'], 2160)                # x 2 at init (EXE 0x8008892C)
        self.assertEqual(mv.params['psx_sign'], -1)                      # angle = -4096 * n / P (EXE 0x8008B060)
        # a z-axis period flips the sign rule (EXE 0x8008B18C: negated when P < 0)
        hits = parse_hit_objects(struct.pack('<H', 1) + hit_record((0, 0, 0), 0, 2, 2, periods=(0, 0, 90)), 0)
        self.assertEqual(ring_movers(hits, {0: 'ring'})[0][1].params['psx_sign'], 1)
        # not a ring placement, or flags & 0xF == 1 (static box): no mover
        self.assertEqual(ring_movers(hits, {0: 'static'}), [])

    def test_rotate_angle_matches_exe(self):
        from builder.levels.leveldata import Mover, rotate_angle
        mv = Mover('rotate', dict(axis='y', period_ticks=2160, psx_sign=-1, start_tick=0))
        # MEASURED-consistent: the RAM capture's ring matrix 0x800E7900 (cos 750, sin -4027) at counter 477
        a = rotate_angle(mv, 477)
        self.assertEqual(a, -904)
        self.assertAlmostEqual(math.cos(a * 2 * math.pi / 4096) * 4096, 750, delta=6)
        self.assertEqual(rotate_angle(mv, 2160), 0)                      # wraps after one period

    def test_morph_keys_stub(self):
        from builder.levels.leveldata import Mover, morph_pose
        frames = np.array([[[0, 0, 0]], [[100, 0, 0]], [[100, 200, 0]]])
        mv = Mover('morph', dict(keys=[0, 2048, 4096, 6144, 8192, 0], period_ticks=6, vertex_frames=3))
        self.assertEqual(morph_pose(mv, frames, 1).tolist(), [[50, 0, 0]])
        self.assertEqual(morph_pose(mv, frames, 4).tolist(), [[100, 200, 0]])
        self.assertEqual(morph_pose(mv, frames, 6).tolist(), [[0, 0, 0]])   # wraps

    def test_texanim_stub(self):
        from builder.levels.leveldata import parse_texanims
        rec = struct.pack('<BBHHHHHBBBB', 2, 0, 0, 864, 0, 848, 0, 16, 64, 0, 8) + bytes(16)
        faces = [dict(tex=True, tpage=0x2D, clut=12663, uv=[(130, 2), (190, 2), (130, 60)]),
                 dict(tex=True, tpage=0x2D, clut=1, uv=[(0, 0), (60, 0), (0, 60)])]      # outside the rect
        anims = parse_texanims(rec, 0, faces)
        self.assertEqual(len(anims), 1)
        a = anims[0]
        self.assertEqual((a.key, a.kind), ((0x2D, 12663), 'scroll'))
        self.assertEqual(a.params['rect'], (128, 0, 64, 64))             # texels in the page (4-bit: 4 per halfword)
        self.assertEqual(a.params['v_per_tick'], 2)                      # direction 0: content moves to +v
        self.assertEqual(a.params['period_ticks'], 32)

    def test_ground_height_interpolation(self):
        from builder.levels.leveldata import Ground
        g = Ground(1, 1, 512, np.ones((1, 1), np.uint32), np.array([[0, 100], [200, 300]]), np.array([[1000]]),
                   [], np.zeros((1, 1, 8), np.uint8))
        self.assertEqual(g.height(-256, -256), 0)                       # corners exact
        self.assertEqual(g.height(256, 256), 300)
        self.assertEqual(g.height(0, 0), 1000)                          # centre exact
        self.assertEqual(g.height(0, -256), 50)                         # edge midpoint: the two corners' mean
        self.assertEqual(g.height(-128, -128), 500)                     # half way corner -> centre
        self.assertEqual(g.height(-10000, -10000), 0)                   # outside: clamped to the edge cell
        self.assertEqual(g.height(10000, 10000), 300)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestFossilField(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        with open_disc(DISC) as disc: cls.lv = read_level(disc, 'ae_fossil_field')

    def test_fossil_field_objects(self):
        lv = self.lv
        self.assertEqual(len(lv.objects), 52)                            # the dev level notes (private; players: README.md "Levels"): one per placement
        self.assertEqual(sum(o.solid for o in lv.objects), 20)              # the dev level notes (private; players: README.md "Levels") "Scene objects"
        self.assertEqual([i for i, o in enumerate(lv.objects) if o.model.kind == 'static' and not o.solid],
                         [34, 35, 38, 51])                               # 3 ground patches + the flames
        for o, m in zip(lv.objects, lv.meshes):                          # same order as the placement meshes
            self.assertEqual(o.pos, m.pos)
            np.testing.assert_array_equal(o.model.verts + np.array(o.pos), m.verts)
        rows = doc_table('### Fossil Field movers')
        self.assertEqual(len(lv.movers), len(rows))
        for n, (row, mv) in enumerate(zip(rows, lv.movers)):
            self.assertEqual(int(row[0]), n)
            self.assertEqual(row[1], mv.kind)
            users = [i for i, o in enumerate(lv.objects) if o.mover == n]
            self.assertEqual(users, [int(row[2])])
            self.assertEqual(int(row[3]), lv.objects[users[0]].model.model)
        anims = doc_table('### Texture animations')
        self.assertEqual([(a.kind, '(0x%X, %d)' % a.key) for a in lv.texanims], [(r[1], r[2]) for r in anims])

    def test_mover_values_tagged(self):
        tagged = {}
        for row in doc_table('### Mover parameters'):
            tagged[row[0].strip('`')] = row[-1]
        for mv in self.lv.movers + self.lv.texanims:
            for k in mv.params:
                name = '%s.%s' % (mv.kind, k)
                self.assertIn(name, tagged, 'no row for %s in the dev level notes (private; players: README.md "Levels") "Mover parameters"' % name)
                self.assertTrue(any(t in tagged[name] for t in TAGS), 'no origin tag for ' + name)

    def test_ring_spin_values(self):
        rot = [m for m in self.lv.movers if m.kind == 'rotate']
        self.assertEqual([m.params['period_ticks'] for m in rot], [2160, 2880, 2160])
        self.assertEqual({m.params['axis'] for m in rot}, {'y'})
        self.assertEqual({m.params['psx_sign'] for m in rot}, {-1})


if __name__ == '__main__':
    unittest.main()


class PlacementTurn(unittest.TestCase):
    """Plain models are turned by the placement's high 16 bits: quarter = (hi >> 10) & 3 (EXE draw 0x80016294 reads
    record +0x1C, stored by the loader 0x80032648 for every non-ring kind); q1: (x, y, z) -> (z, y, -x)."""

    def test_quarter_turn_of_plain_model(self):
        from builder.levels.leveldata import scene_objects, placement_quarter
        models = stub_models(0)
        v = models[0]['verts'][0]
        for hi, q in ((0, 0), (0x17A, 0), (1024, 1), (2048, 2), (3072, 3), (0xE93, 3)):
            self.assertEqual(placement_quarter(hi << 16, 'static'), q)
            o = scene_objects(models, [(hi << 16, 10, 20, 30)])[0]
            want = v.copy()
            for _ in range(q): want = np.stack([want[:, 2], want[:, 1], -want[:, 0]], -1)
            np.testing.assert_array_equal(o.model.verts, want)
            self.assertEqual(o.rot, (0, 0, 0))

    def test_ring_keeps_its_angle_not_a_quarter(self):
        from builder.levels.leveldata import scene_objects, placement_quarter
        models = stub_models(3)
        self.assertEqual(placement_quarter(1024 << 16, 'ring'), 0)
        o = scene_objects(models, [(1024 << 16, 0, 0, 0)])[0]
        np.testing.assert_array_equal(o.model.verts, models[0]['verts'][0])
        self.assertEqual(o.rot, (0, 1024, 0))


@unittest.skipUnless(DISC, 'needs SPIKE_DISC')
class StationPanelsTurned(unittest.TestCase):
    """GAME DATA: the green room's (entry 314) models 37 / 41 at x = -1792 / -2304 carry 3072, at +1792 / +2304 1024."""

    def test_green_room_quarters(self):
        from builder.disc import Disc
        from builder.levels.leveldata import parse_block
        with Disc(DISC) as disc: meshes, _ = parse_block(disc.entry(314), 0x800)
        panels = [m for m in meshes if m.model in (37, 41) and abs(m.pos[0]) in (1792, 2304)]
        self.assertEqual(len(panels), 12)
        for m in panels:
            c = m.verts.mean(0)
            # model 37 is 1024 wide (x) and 1536 deep (z) unturned: turned a quarter, its z extent is 1024
            if m.model == 37: self.assertEqual(int(np.ptp(m.verts[:, 2])), 1024)
            self.assertTrue(abs(c[0] - m.pos[0]) < 600)
