"""Time Station hub decoder (builder/levels/leveldata.py, Task 8 of the levels plan): its areas, joined by doorways.

The stub tests use hand-made numbers (not game data). The disc tests need SPIKE_DISC and check the numbers written in
the dev level notes (private; players: README.md "Levels") "Time Station" (GAME DATA: entries 311-316; the joins come from the doorways, see the docs).
"""
import os, unittest, warnings
import numpy as np

from builder.tests.test_levels_objects import doc_table, TAGS

DISC = os.environ.get('SPIKE_DISC')


class StationStub(unittest.TestCase):
    def test_turn_quarters(self):
        from builder.levels.leveldata import place_points
        p = np.array([[1, 2, 3]])
        # quarter turn q = PSX RotMatrixY(q * 1024): x' = x cos + z sin, z' = -x sin + z cos (y down)
        np.testing.assert_array_equal(place_points(p, 0, (0, 0, 0)), [[1, 2, 3]])
        np.testing.assert_array_equal(place_points(p, 1, (0, 0, 0)), [[3, 2, -1]])
        np.testing.assert_array_equal(place_points(p, 2, (0, 0, 0)), [[-1, 2, -3]])
        np.testing.assert_array_equal(place_points(p, 3, (10, 20, 30)), [[7, 22, 31]])

    def test_doorway_edge_and_cut(self):
        from builder.levels.leveldata import Mesh, doorway_edge, cut_beyond
        verts = np.array([[0, 0, 0], [100, 0, 0], [100, 0, 50], [0, 0, 50],          # floor up to the plane x = 100
                          [150, -50, 0], [150, -50, 50], [150, 0, 0],                 # backdrop beyond it
                          [100, -50, 0], [100, -50, 50]], np.int32)                   # a wall on the plane
        faces = [dict(idx=(0, 1, 3, 2), tex=False, vcol=[(0, 0, 0)] * 4, cmd=0x28),
                 dict(idx=(4, 5, 6), tex=False, vcol=[(0, 0, 0)] * 3, cmd=0x20),
                 dict(idx=(1, 2, 7, 8), tex=False, vcol=[(255, 255, 255)] * 4, cmd=0x28)]
        m = Mesh(verts=verts, faces=faces)
        self.assertEqual(doorway_edge([m], 'x', 100, 0), [(100, 0, 0), (100, 0, 50)])
        out = cut_beyond(m, 'x', +1, 100)
        self.assertEqual(len(out.faces), 1)
        self.assertEqual(len(out.verts), 4)                     # unused vertices dropped, indices remapped
        self.assertEqual(sorted(map(tuple, out.verts[list(out.faces[0]['idx'])].tolist())),
                         sorted(map(tuple, verts[:4].tolist())))


    def test_close_riser(self):
        # Task 9: two corridors meet at x = 100; area 0's ceiling at y -90, area 1's at y -100 (higher, y down)
        from builder.levels.leveldata import Mesh, close_riser
        uv = [(0, 0), (0, 10), (10, 0), (10, 10)]
        c0 = Mesh(verts=np.array([[50, -90, 0], [50, -90, 40], [100, -90, 0], [100, -90, 40]], np.int32),
                  faces=[dict(idx=(0, 1, 2, 3), tex=True, uv=uv, vcol=[(1, 1, 1)] * 4, tcol=[0] * 4, cmd=0x2C)], area=0)
        c1 = Mesh(verts=np.array([[100, -100, 0], [100, -100, 40], [140, -100, 0], [140, -100, 40]], np.int32),
                  faces=[dict(idx=(0, 1, 2, 3), tex=True, uv=uv, vcol=[(2, 2, 2)] * 4, tcol=[0] * 4, cmd=0x2C)], area=1)
        door = dict(a='a', a_plane=('x', +1, 100, 600), b='b', b_plane=('z', -1, 0, 0))
        self.assertEqual(close_riser([c0, c1], door, 0, 1), 1)
        f = c1.faces[-1]
        P = c1.verts[list(f['idx'])]
        self.assertTrue((P[:, 0] == 100).all())                                   # on the doorway plane
        self.assertEqual(sorted(set(P[:, 1].tolist())), [-100, -90])              # spans the step
        self.assertEqual(sorted(set(P[:, 2].tolist())), [0, 40])                  # the corridor width
        n = np.cross(P[1] - P[0], P[2] - P[0]).astype(float)
        fn = np.cross(c1.verts[1] - c1.verts[0], c1.verts[2] - c1.verts[0]).astype(float)
        self.assertEqual(np.sign(n[0]), np.sign(fn[1]) * 1)                     # faces the higher side (+x), as the ceiling faces its viewer
        self.assertEqual(close_riser([c0, c1], door, 0, 1) - 1, 0)                # adds again only per call (caller runs it once)
        # equal heights: nothing to close
        c1b = Mesh(verts=c1.verts[:4].copy(), faces=[dict(c1.faces[0])], area=1); c1b.verts[:, 1] = -90
        self.assertEqual(close_riser([c0, c1b], door, 0, 1), 0)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class StationDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level, LEVELS
        cls.cfg = LEVELS['ae_time_station']
        with warnings.catch_warnings():
            warnings.simplefilter('error')                     # no undecoded model kinds in the station
            with open_disc(DISC) as disc:
                cls.lv = read_level(disc, 'ae_time_station')
                cls.raw = {a['entry']: disc.entry(a['entry']) for a in cls.cfg['areas']}

    def test_station_areas(self):
        # the dev level notes (private; players: README.md "Levels") "Time Station": the hub = 3 areas of the load group with sound 310 and overlay 426
        rows = doc_table('### Time Station areas')
        areas = self.cfg['areas']
        self.assertEqual([(a['name'], a['entry'], a['tex']) for a in areas],
                         [('select1', 312, (311,)), ('select3', 314, (313,)), ('select4', 316, (315,))])
        self.assertEqual([(r[0], int(r[1]), int(r[2])) for r in rows],
                         [(a['name'], a['entry'], a['tex'][0]) for a in areas])
        for a in areas:
            d = self.raw[a['entry']]
            self.assertEqual(int.from_bytes(d[0x4D0:0x4D4], 'little'), 0x800)      # level block at +0x800
            self.assertIn(('%s_' % a['name']).encode(), d)                          # its camera-zone names
        self.assertEqual([a['name'] for a in self.lv.areas], ['select1', 'select3', 'select4'])
        self.assertEqual(self.lv.start, (0, 0, 0))                                   # entry 312 +0

    def test_station_risers(self):
        # Task 9: each joined doorway's ceilings either meet at one height or get a closing face on the plane
        from builder.levels.leveldata import _ceilings_at
        names = [a['name'] for a in self.lv.areas]
        for door in self.cfg['doors']:
            axis, sign, plane, fl = door['a_plane']
            k = 'xyz'.index(axis)
            ya = {y for *_, y in _ceilings_at(self.lv.meshes, names.index(door['a']), axis, plane, -sign, fl)}
            yb = {y for *_, y in _ceilings_at(self.lv.meshes, names.index(door['b']), axis, plane, sign, fl)}
            self.assertEqual((ya, yb), ({-1024}, {-1152}), door)          # GAME DATA: 896 / 1024 high over y -128
            risers = [f for m in self.lv.meshes for f in m.faces
                      if (np.abs(m.verts[list(f['idx'])][:, k] - plane) <= 1).all()
                      and set(m.verts[list(f['idx'])][:, 1].tolist()) == {-1024, -1152}]
            self.assertEqual(len(risers), 2, door)                        # the two 512-wide ceiling faces

    def test_station_joined(self):
        from builder.levels.leveldata import doorway_edge, place_points, parse_block
        areas = {a['name']: a for a in self.cfg['areas']}
        self.assertEqual(len(self.cfg['doors']), 2)
        for door in self.cfg['doors']:
            pts = []
            for side in ('a', 'b'):
                a = areas[door[side]]
                axis, _sign, plane, floor = door[side + '_plane']
                meshes, _ = parse_block(self.raw[a['entry']], a['block'])
                edge = doorway_edge(meshes, axis, plane, floor)
                self.assertEqual(len(edge), 3, (door, side))                       # 2 floor corners + middle
                pts.append(np.array(sorted(map(tuple, place_points(np.array(edge), a['turn'], a['offset'])))))
            np.testing.assert_allclose(pts[0], pts[1], atol=1)
        # nothing of an area lies beyond a doorway of the joined level (the backdrops were cut)
        for door in self.cfg['doors']:
            for side in ('a', 'b'):
                a = areas[door[side]]
                axis, sign, plane, _ = door[side + '_plane']
                n = [x['name'] for x in self.lv.areas].index(a['name'])
                k = 'xyz'.index(axis)
                for m in self.lv.meshes:
                    if m.area != n: continue
                    loc = place_points(m.verts, (4 - a['turn']) % 4, (0, 0, 0)) - \
                        place_points(np.array([a['offset']]), (4 - a['turn']) % 4, (0, 0, 0))
                    for f in m.faces:
                        if f in m.faces[-2:] and set(m.verts[list(f['idx'])][:, 1].tolist()) == {-1024, -1152}:
                            continue                     # the riser close_riser adds ON the doorway plane (Task 9)
                        self.assertFalse((sign * loc[list(f['idx']), k] >= sign * plane - 1).all())

    def test_station_counts(self):
        lv = self.lv
        # the dev level notes (private; players: README.md "Levels") "Time Station numbers" (GAME DATA, entries 312 / 314 / 316)
        self.assertEqual(len(lv.meshes), 155)                                # 35 + 78 + 42 placements, no terrain
        self.assertEqual(sum(len(m.faces) for m in lv.meshes), 799 - 16 + 1571 - 4 + 965 - 8 + 4)  # minus the cut, plus
        # the 4 ceiling risers at the joined doorways (close_riser, Task 9)
        kinds = {}
        for m in lv.meshes: kinds[m.kind] = kinds.get(m.kind, 0) + 1
        self.assertEqual(kinds, {'static': 154, 'ring': 1})
        self.assertEqual(len(lv.textures), 35 + 25 + 22)                  # 2 keys of 312 only on the cut backdrops
        for m in lv.meshes:
            for f in m.faces:
                self.assertLess(max(f['idx']), len(m.verts))
                if f['tex']: self.assertIn((f['tpage'], f['clut']), lv.textures)
        for t in lv.textures.values():
            self.assertEqual((t.shape, t.dtype), ((256, 256, 4), np.uint8))

    def test_station_bounds(self):
        row = {r[0]: r[1] for r in doc_table('### Time Station numbers')}
        v = np.concatenate([m.verts for m in self.lv.meshes]) * 0.25
        size = v.max(0) - v.min(0)
        want = [float(x) for x in row['Size x 0.25'].split(' GMod')[0].split(' x ')]
        np.testing.assert_allclose(size, want, atol=1)

    def test_station_objects(self):
        lv = self.lv
        self.assertEqual(len(lv.objects), 155)
        self.assertEqual(sum(o.solid for o in lv.objects), 29 + 77 + 41)               # docs "Time Station objects"
        self.assertEqual([i for i, o in enumerate(lv.objects) if not o.solid], [20, 21, 22, 23, 24, 25, 96, 143])
        for o, m in zip(lv.objects, lv.meshes):                          # same order as the placement meshes
            self.assertEqual(o.pos, m.pos)
            np.testing.assert_array_equal(o.model.verts + np.array(o.pos), m.verts)
        rows = doc_table('### Time Station movers')
        self.assertEqual(len(lv.movers), len(rows))
        for n, (row, mv) in enumerate(zip(rows, lv.movers)):
            self.assertEqual((int(row[0]), row[1]), (n, mv.kind))
            users = [i for i, o in enumerate(lv.objects) if o.mover == n]
            self.assertEqual(users, [int(row[2])])
            self.assertEqual(mv.params['period_ticks'], int(row[4]))
        anims = doc_table('### Time Station texture animations')
        self.assertEqual([(a.kind, '(0x%X, 0x%X)' % a.key) for a in lv.texanims], [(r[1], r[2]) for r in anims])
        tagged = {r[0].strip('`'): r[-1] for r in doc_table('### Mover parameters')}
        for mv in lv.movers + lv.texanims:
            for k in mv.params:
                self.assertTrue(any(t in tagged.get('%s.%s' % (mv.kind, k), '') for t in TAGS), k)


if __name__ == '__main__':
    unittest.main()
