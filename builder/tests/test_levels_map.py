"""Task 4 of the levels plan: the map shell (VMF) and its reproducible compile (vbsp / vvis / vrad from the GMod
install, run read-only into a temp work folder). Stub levels, except the disc tests (SPIKE_DISC; the compile test
also needs tools/studiomdl and the GMod map tools)."""
import math, os, re, shutil, tempfile, unittest
import numpy as np

from builder.levels import chunks, vmf, mapcompile
from builder.levels.leveldata import Mover
from builder.copy_studiomdl import find_gmod
from builder.tests.test_levels_chunks import (terrain, obj, face, level, read_smd, STUDIOMDL, ROOT)

# Garry's Mod folder: SPIKE_GMOD, else found via Steam (read-only); '' = not found (the tests that need it skip).
# No literal path here: the public tree scrubs install paths, and a scrubbed literal must still parse.
GMOD = os.environ.get('SPIKE_GMOD') or find_gmod() or ''
DISC = os.environ.get('SPIKE_DISC')
PLAYER_LUA = os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'player.lua')


# ---- a small VMF reader (KeyValues: "key" "value" pairs and named blocks) ----
def parse_vmf(text):
    toks = re.findall(r'"[^"]*"|[{}]|[^\s{}"]+', text)
    def block(i):
        out = []
        while i < len(toks):
            t = toks[i]
            if t == '}': return out, i + 1
            if toks[i + 1] == '{':
                sub, i = block(i + 2); out.append((t.strip('"'), sub))
            else:
                out.append((t.strip('"'), toks[i + 1].strip('"'))); i += 2
        return out, i
    return block(0)[0]


def kv(node, key, default=None):
    for k, v in node:
        if k == key and isinstance(v, str): return v
    return default


def subs(node, name): return [v for k, v in node if k == name and isinstance(v, list)]


def entities(tree): return [v for k, v in tree if k == 'entity']


def vec(s): return tuple(float(x) for x in s.split())


def brush_box(solid):
    """Axis-aligned box of a brush from its side plane points (every side of our shell is axis-aligned)."""
    pts = np.array([[float(x) for x in re.findall(r'-?[\d.]+', kv(s, 'plane'))] for s in subs(solid, 'side')])
    pts = pts.reshape(-1, 3)
    return pts.min(0), pts.max(0)


def spike_hull():
    """Spike's player hull, read from the addon: addon/spikegmod/lua/spikegmod/player.lua:36
    (hullMins = Vector(-12, -12, 0), hullMaxs = Vector(12, 12, 50))."""
    src = open(PLAYER_LUA).read()
    m = re.search(r'local SPIKE = \{\s*hullMins = Vector\(([^)]*)\), hullMaxs = Vector\(([^)]*)\)', src)
    return np.array(vec(m.group(1).replace(',', ''))), np.array(vec(m.group(2).replace(',', '')))


def stub_level():
    cube = [(-64, -64, -64), (64, -64, -64), (-64, 64, -64), (64, 64, -64)]
    uv = [(0, 0), (63, 0), (0, 63), (63, 63)]
    ring = obj(cube, [face((0, 1, 2, 3), uv)], (1000, -2000, 1000), kind='ring', solid=False, mover=0, rot=(0, 1024, 0))
    crown = obj(cube, [face((0, 1, 2, 3), uv)], (-400, -1800, 400), solid=True, mover=1)
    board = obj([(-64, 0, 0), (64, 0, 0), (-64, -256, 0), (64, -256, 0)], [face((0, 1, 2, 3), uv)], (500, -1536, 500),
                kind='billboard', solid=False)
    sky = obj([(-3000, -3000, -3000), (3000, -3000, -3000), (-3000, -3000, 3000)], [face((0, 1, 2), uv[:3])],
              (0, 0, 0), kind='sky', solid=False)
    movers = [Mover('rotate', dict(axis='y', period_ticks=2160, psx_sign=-1, start_tick=0)),
              Mover('morph', dict(keys=[0], period_ticks=1, vertex_frames=1, start_tick=0))]
    lv = level(meshes=[terrain(6, 6)], objects=[ring, crown, board, sky], movers=movers)
    lv.start = (0, -1536, 0)
    return lv


class MapTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='spike_map_')
        self.lv = stub_level()
        self.jobs = chunks.export_chunks(self.lv, os.path.join(self.tmp, 'out'))
        self.path = os.path.join(self.tmp, 'ae_test.vmf')
        vmf.write_vmf(self.path, 'ae_test', self.jobs, self.lv)
        self.tree = parse_vmf(open(self.path).read())

    def tearDown(self): shutil.rmtree(self.tmp, True)


class VmfTests(MapTestCase):
    def test_vmf_sealed(self):
        world = subs(self.tree, 'world')[0]
        self.assertEqual(kv(world, 'classname'), 'worldspawn')
        solids = subs(world, 'solid')
        self.assertEqual(len(solids), 6)
        for s in solids:
            for side in subs(s, 'side'): self.assertEqual(kv(side, 'material').upper(), 'TOOLS/TOOLSSKYBOX')
        boxes = [brush_box(s) for s in solids]
        lo = np.min([b[0] for b in boxes], 0); hi = np.max([b[1] for b in boxes], 0)
        # inner room = outer box minus one wall each side; the 6 walls each cover a whole face of it (no gap)
        bmin, bmax = vmf.level_bounds(self.lv)
        inner_lo, inner_hi = lo + vmf.WALL, hi - vmf.WALL
        self.assertTrue(np.all(inner_lo <= bmin - vmf.MARGIN + 1e-6) and np.all(inner_hi >= bmax + vmf.MARGIN - 1e-6))
        for axis in range(3):
            for side, plane in ((0, inner_lo[axis]), (1, inner_hi[axis])):
                covered = False
                for b0, b1 in boxes:
                    touches = (b1[axis] == plane) if side == 0 else (b0[axis] == plane)
                    others = [a for a in range(3) if a != axis]
                    if touches and all(b0[a] <= inner_lo[a] and b1[a] >= inner_hi[a] for a in others): covered = True
                self.assertTrue(covered, 'no wall on axis %d side %d' % (axis, side))
        # coordinates are whole numbers inside Source's +-16384 world
        self.assertTrue(np.all(np.abs(lo) <= 16384) and np.all(np.abs(hi) <= 16384))
        for b0, b1 in boxes: self.assertTrue(np.all(b0 == np.round(b0)) and np.all(b1 == np.round(b1)))

    def test_vmf_entities(self):
        ents = entities(self.tree)
        cls = lambda c: [e for e in ents if kv(e, 'classname') == c]
        statics = cls('prop_static')
        world = [j for j in self.jobs if j.kind == 'world']
        for j in world:
            got = [e for e in statics if kv(e, 'model') == 'models/' + j.model]
            self.assertEqual(len(got), 1, j.name)
            self.assertEqual(vec(kv(got[0], 'origin')), tuple(j.origin)); self.assertEqual(vec(kv(got[0], 'angles')), tuple(j.angles))
            self.assertEqual(kv(got[0], 'solid'), '6' if j.solid else '0')
        self.assertEqual(len(cls('info_player_start')), 8)
        self.assertEqual(len(cls('light_environment')), 1)
        dyn = cls('prop_dynamic')
        objs = {j.placement: j for j in self.jobs if j.kind == 'object'}
        # rotate mover (ring, placement 0): a named prop_dynamic at its pivot, not solid
        ring = objs[0]
        self.assertEqual(len(dyn), 1)
        self.assertEqual(kv(dyn[0], 'targetname'), vmf.mover_entity_name(0))
        self.assertEqual(kv(dyn[0], 'model'), 'models/' + ring.model)
        self.assertEqual(vec(kv(dyn[0], 'origin')), tuple(ring.origin)); self.assertEqual(vec(kv(dyn[0], 'angles')), tuple(ring.angles))
        self.assertEqual(kv(dyn[0], 'solid'), '0')
        # morph mover (crown, placement 1): a still, solid prop_static, no name (ruling: sway is a parked follow-up)
        crown = [e for e in statics if kv(e, 'model') == 'models/' + objs[1].model]
        self.assertEqual(len(crown), 1); self.assertIsNone(kv(crown[0], 'targetname')); self.assertEqual(kv(crown[0], 'solid'), '6')
        # billboard: still, not solid (two crossed cards when vmf.BILLBOARD_CROSS)
        board = [e for e in statics if kv(e, 'model') == 'models/' + objs[2].model]
        self.assertEqual(len(board), 2 if vmf.BILLBOARD_CROSS else 1)
        self.assertEqual({kv(e, 'solid') for e in board}, {'0'})
        # the level's sky model: a still, not solid prop
        sky = [e for e in statics if kv(e, 'model') == 'models/' + objs[3].model]
        self.assertEqual(len(sky), 1); self.assertEqual(kv(sky[0], 'solid'), '0')
        # every entity origin (the world chunks' 0 0 0 included) lies inside the sky walls' room
        boxes = [brush_box(s) for s in subs(subs(self.tree, 'world')[0], 'solid')]
        lo = np.min([b[0] for b in boxes], 0) + vmf.WALL; hi = np.max([b[1] for b in boxes], 0) - vmf.WALL
        for e in ents:
            if kv(e, 'origin'):
                o = np.array(vec(kv(e, 'origin')))
                self.assertTrue(np.all(o > lo) and np.all(o < hi), kv(e, 'classname'))

    def test_mover_entity_kinds(self):
        self.assertEqual(vmf.MOVER_ENTITY_KINDS, ('rotate',))
        self.assertEqual(vmf.mover_entity_name(3), 'ae_mover03')

    def test_deterministic(self):
        p2 = os.path.join(self.tmp, 'again.vmf')
        vmf.write_vmf(p2, 'ae_test', self.jobs, self.lv)
        self.assertEqual(open(self.path, 'rb').read(), open(p2, 'rb').read())

    def test_hull_matches_addon(self):
        mins, maxs = spike_hull()
        self.assertEqual(tuple(mins), vmf.SPIKE_HULL_MIN); self.assertEqual(tuple(maxs), vmf.SPIKE_HULL_MAX)


class ToolTests(unittest.TestCase):
    def test_find_map_tools_missing(self):
        self.assertIsNone(mapcompile.find_map_tools(tempfile.gettempdir()))

    @unittest.skipUnless(os.path.isdir(GMOD), 'needs Garry\'s Mod')
    def test_find_map_tools(self):
        t = mapcompile.find_map_tools(GMOD)
        for k in ('vbsp', 'vvis', 'vrad'): self.assertTrue(os.path.isfile(t[k]), k)


# ---- independent geometry for the spawn check (not vmf's own code) ----
def ray_down(tris, p, reach):
    """Distance down from p to the first triangle (Moller-Trumbore), or None within reach."""
    best = None
    d = np.array([0.0, 0.0, -1.0])
    for a, b, c in tris:
        e1, e2 = b - a, c - a; h = np.cross(d, e2); det = e1 @ h
        if abs(det) < 1e-9: continue
        s = p - a; u = (s @ h) / det
        if u < 0 or u > 1: continue
        q = np.cross(s, e1); v = (d @ q) / det
        if v < 0 or u + v > 1: continue
        t = (e2 @ q) / det
        if 0 <= t <= reach and (best is None or t < best): best = t
    return best


def clip_hits_box(tri, lo, hi):
    """True if the triangle has a part strictly inside the open box (Sutherland-Hodgman clip, then any area or
    point left inside)."""
    poly = [np.asarray(p, float) for p in tri]
    for axis in range(3):
        for bound, keep in ((lo[axis], lambda x, b: x > b), (hi[axis], lambda x, b: x < b)):
            out = []
            for i in range(len(poly)):
                a, b = poly[i], poly[(i + 1) % len(poly)]
                ia, ib = keep(a[axis], bound), keep(b[axis], bound)
                if ia: out.append(a)
                if ia != ib:
                    t = (bound - a[axis]) / (b[axis] - a[axis]); out.append(a + t * (b - a))
            poly = out
            if not poly: return False
    return len(poly) > 0


def solid_tris(jobs):
    """GMod-space triangles of every solid model, read back from the exported SMDs and placed by origin / yaw."""
    out = []
    for j in jobs:
        if not j.solid: continue
        y = math.radians(j.angles[1]); R = np.array([[math.cos(y), -math.sin(y), 0], [math.sin(y), math.cos(y), 0], [0, 0, 1]])
        smd = os.path.join(os.path.dirname(j.qc), os.path.basename(j.qc)[:-3] + '_ref.smd')
        for _, c in read_smd(smd):
            out.append([R @ np.array(p) + np.array(j.origin) for p, _, _ in c])
    return np.array(out)


@unittest.skipUnless(DISC and os.path.isfile(DISC), 'needs SPIKE_DISC')
class DiscMapTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        cls.tmp = tempfile.mkdtemp(prefix='spike_map_disc_')
        cls.levels = {}
        with open_disc(DISC) as disc:
            for name in ('ae_fossil_field', 'ae_time_station'):
                lv = read_level(disc, name)
                jobs = chunks.export_chunks(lv, os.path.join(cls.tmp, name))
                cls.levels[name] = (lv, jobs)

    @classmethod
    def tearDownClass(cls): shutil.rmtree(cls.tmp, True)

    def test_spawns_clear(self):
        mins, maxs = spike_hull()                     # addon/spikegmod/lua/spikegmod/player.lua:36
        for name, (lv, jobs) in self.levels.items():
            path = os.path.join(self.tmp, name + '.vmf')
            vmf.write_vmf(path, name, jobs, lv)
            spawns = [np.array(vec(kv(e, 'origin'))) for e in entities(parse_vmf(open(path).read()))
                      if kv(e, 'classname') == 'info_player_start']
            self.assertEqual(len(spawns), 8, name)
            tris = solid_tris(jobs)
            for p in spawns:
                self.assertIsNotNone(ray_down(tris, p + np.array([0, 0, 0.01]), 64), '%s %s: no ground' % (name, p))
                lo, hi = p + mins, p + maxs
                near = tris[np.all(tris.min(1) < hi, 1) & np.all(tris.max(1) > lo, 1)]
                for t in near: self.assertFalse(clip_hits_box(t, lo, hi), '%s %s: hull hits %s' % (name, p, t))
            # players do not spawn inside each other
            for i in range(len(spawns)):
                for k in range(i):
                    d = np.abs(spawns[i] - spawns[k])[:2]
                    self.assertTrue(np.any(d >= (maxs - mins)[:2]), name)

    @unittest.skipUnless(os.path.isfile(STUDIOMDL) and os.path.isdir(GMOD), 'needs tools/studiomdl and Garry\'s Mod')
    def test_compile_reproducible(self):
        name = 'ae_fossil_field'
        lv, jobs = self.levels[name]
        tools = mapcompile.find_map_tools(GMOD)
        self.assertIsNotNone(tools)
        out = os.path.join(self.tmp, name)
        compiled = chunks.compile_chunks(jobs, STUDIOMDL, os.path.join(self.tmp, 'mdl'))
        game = os.path.join(self.tmp, 'game')
        mapcompile.stage_content(out, compiled, game)
        bsps = []
        for run in ('a', 'b'):
            v = os.path.join(self.tmp, 'vmf_' + run, name + '.vmf'); os.makedirs(os.path.dirname(v))
            vmf.write_vmf(v, name, jobs, lv)
            bsps.append(mapcompile.compile_map(v, tools, os.path.join(self.tmp, 'work_' + run), game))
        a, b = (open(p, 'rb').read() for p in bsps)
        self.assertEqual(os.path.basename(bsps[0]), name + '.bsp')
        # the props are really in the map (vbsp found every chunk model)
        ents = entities(parse_vmf(open(v).read()))
        want = [e for e in ents if kv(e, 'classname') == 'prop_static']
        names, count = mapcompile.static_props(bsps[0])
        self.assertEqual(count, len(want))
        self.assertEqual(sorted(names), sorted({kv(e, 'model') for e in want}))
        self.assertGreater(len(a), 1000)
        self.assertEqual(a, b)


if __name__ == '__main__':
    unittest.main()
