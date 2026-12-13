"""Ape Escape level -> the map shell: a Valve map source (VMF) for vbsp (Task 4 of the levels plan; the dev level notes (private; players: README.md "Levels")
"Map shell").

write_vmf(path, name, chunks, level, spawns=8) writes a sealed room of six sky brushes around the level (bounds +
MARGIN) and the entities: one prop_static per world chunk and per still object, a named prop_dynamic per object
whose mover the Lua drives (MOVER_ENTITY_KINDS, named by mover_entity_name: the one naming rule; Task 6's data-file
writer uses it for the `ent` field of lua/spikegmod/levels/data/<map>.lua), `spawns` info_player_start around
Spike's start, one light_environment. The geometry is all in the props (Task 3 chunks); the only brushes are the
shell, so nothing in the level seals or splits the BSP. Output is deterministic (same input -> same bytes).

Coordinates: GMod units (chunks.gm: C . PSX x 0.25). Every number carries its origin tag.
"""
import math
import numpy as np

from builder.levels.chunks import gm, role, is_ground_patch, GROUND_PATCH_SOLID, tris_of
from builder.levels import columns

# --- the shell ---
MARGIN = 128          # CHOICE: GMod units of open space between the level's box and the sky walls
WALL = 16             # CHOICE: sky wall thickness (GMod units)
GRID = 16             # CHOICE: the room's corners are rounded outwards to this grid (whole-unit brush planes)
WORLD_LIMIT = 16384   # PUBLIC INFO: Source's coordinate limit (+-16384)
SKY_MATERIAL = 'TOOLS/TOOLSSKYBOX'
NODRAW_MATERIAL = 'TOOLS/TOOLSNODRAW'   # PUBLIC INFO: Valve's nodraw tool material (%compilenodraw); GMod ships it
                                        # (sourceengine/hl2_misc_dir.vpk), the compile stages its own copy
# s8 (helper/stadium-map): levels with column collision (Level.solids, builder/levels/columns.py) get one func_detail
# of nodraw brushes = the vanilla floors and walls (CHOICE: func_detail, so the invisible brushes never cut the
# visibility of the see-through scenery). Water volumes (Level.volumes 'water') become world water brushes: the top
# face WATER_MATERIAL (ours, written by the build next to the level's materials), the other faces nodraw.
# s10 (helper/fossil-borders): levels with edge walls (Level.clips, leveldata.edge_walls: Fossil Field) get one more
# func_detail of CLIP brushes (players and NPCs collide; no faces, no shadow in vrad, bullets / props / vis pass): the
# vanilla edge walls, invisible, while the level keeps its render-mesh collision. CHOICE: clip, not nodraw, so the
# compiled picture and lighting stay as they were (the walls are not opaque to vrad).
CLIP_MATERIAL = 'TOOLS/TOOLSCLIP'       # PUBLIC INFO: Valve's clip tool material (%compileclip); the compile stages it
WATER_MATERIAL = 'ae/%s/water'          # CHOICE look (vanilla draws its own see-through water surface model)
SKYNAME = 'painted'   # CHOICE: GMod's stock 2D sky (gm_construct's); the level's own sky model is placed as a prop
                      # inside the room and normally hides it (the dev level notes (private; players: README.md "Levels") "Map shell")

# --- entities ---
MOVER_ENTITY_KINDS = ('rotate',)   # mover kinds that get a named prop_dynamic; 'morph' (tree crowns) stays a still
                                   # prop_static (ruling 2026-12-11: a static model cannot morph; sway is parked)
BILLBOARD_CROSS = True             # CHOICE: a camera-facing billboard (kind 8) is placed as two cards crossed at 90
                                   # deg, so it never shows edge-on; GUESS until compared with the game in GMod

# Spike's player hull, the same numbers as addon/spikegmod/lua/spikegmod/player.lua:36 (GUESS there; the test
# test_hull_matches_addon reads the Lua file and checks these)
SPIKE_HULL_MIN = (-12.0, -12.0, 0.0)
SPIKE_HULL_MAX = (12.0, 12.0, 50.0)

SPAWN_LIFT = 1.0      # CHOICE: GMod units between the ground and a spawn point (players drop onto the ground)
SPAWN_STEP = 32.0     # CHOICE: ring spacing of the spawn search (>= the hull's 24-unit width)
SPAWN_RINGS = 24      # CHOICE: search radius = SPAWN_RINGS x SPAWN_STEP
SPAWN_RISE = 64.0     # CHOICE: a spawn's ground may lie this far above / below Spike's start (no tree tops)
SPAWN_YAW = 90.0      # GUESS: Fossil Field's start camera (entry 91 +0x0C, GUESS itself) looks along PSX +z = GMod
                      # +y (yaw 90) at Spike; used for every level
LIGHT = dict(_light='255 255 255 200', _ambient='255 255 255 60', pitch='-60', angles='-60 45 0')
                      # GUESS: the level materials are UnlitGeneric; this only lights the players and NPC models


def mover_entity_name(mover):
    """The map entity name of the object driven by Level.movers[mover] (the Lua data file's `ent`)."""
    return 'ae_mover%02d' % mover


def has_mover_entity(level, mover):
    return mover is not None and level.movers[mover].kind in MOVER_ENTITY_KINDS


# --- geometry ---
def level_bounds(level):
    """(mins, maxs) GMod units of every mesh of the level (terrain + every placement, the sky model included)."""
    pts = np.concatenate([gm(m.verts) for m in level.meshes])
    return pts.min(0), pts.max(0)


def room(level, points=()):
    """(lo, hi): the open room inside the sky walls, on GRID: the level's box and every entity origin in `points`
    (the world chunks' origin 0 0 0 may lie outside the meshes), + MARGIN."""
    bmin, bmax = level_bounds(level)
    if len(points):
        bmin = np.minimum(bmin, np.min(points, 0)); bmax = np.maximum(bmax, np.max(points, 0))
    lo = np.floor((bmin - MARGIN) / GRID) * GRID
    hi = np.ceil((bmax + MARGIN) / GRID) * GRID
    if np.any(lo - WALL < -WORLD_LIMIT) or np.any(hi + WALL > WORLD_LIMIT):
        raise ValueError('level does not fit in the Source world: %s .. %s' % (lo, hi))
    return lo, hi


def shell_boxes(lo, hi):
    """Six wall boxes (b0, b1) around the room: each covers a whole face and the walls overlap at the edges."""
    out = []
    for axis in range(3):
        for side in (0, 1):
            b0 = lo - WALL; b1 = hi + WALL                     # new arrays each time
            if side == 0: b1[axis] = lo[axis]
            else: b0[axis] = hi[axis]
            out.append((b0, b1))
    return out


def _yaw_matrix(deg):
    y = math.radians(deg)
    return np.array([[math.cos(y), -math.sin(y), 0], [math.sin(y), math.cos(y), 0], [0, 0, 1]])


def solid_triangles(level):
    """(N, 3, 3) GMod triangles of everything with collision, placed as chunks.export_chunks places it: the
    terrain, solid placements and ground patches (world chunks, world coordinates) and solid objects (model-local,
    turned by the start yaw, at the pivot)."""
    tris = []
    def add(verts, faces):
        g = gm(verts)
        for f in faces:
            for t in tris_of(len(f['idx'])): tris.append(g[[f['idx'][i] for i in t]])
    for m in level.meshes:
        if m.kind == 'terrain': add(m.verts, m.faces)
    for sd in getattr(level, 'solids', None) or ():          # column collision (Stadium Attack): brushes
        for f in columns.prism_faces(sd):
            for k in range(1, len(f) - 1): tris.append(np.array([f[0], f[k], f[k + 1]]))
    for o in level.objects:
        patch = GROUND_PATCH_SOLID and is_ground_patch(o, level.ground)
        if not (o.solid or patch): continue
        if role(o) == 'world' or patch:
            add(o.model.verts + np.asarray(o.pos), o.model.faces)
        else:
            yaw = -o.rot[1] * 360.0 / 4096 if o.rot[1] else 0
            g = gm(o.model.verts) @ _yaw_matrix(yaw).T + gm(o.pos)
            for f in o.model.faces:
                for t in tris_of(len(f['idx'])): tris.append(g[[f['idx'][i] for i in t]])
    return np.array(tris, np.float64).reshape(-1, 3, 3)


def ground_hits(tris, x, y):
    """Heights z of every triangle under (x, y) (vertical line through the point; barycentric in xy)."""
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    v0, v1 = b[:, :2] - a[:, :2], c[:, :2] - a[:, :2]
    p = np.array([x, y]) - a[:, :2]
    den = v0[:, 0] * v1[:, 1] - v0[:, 1] * v1[:, 0]
    ok = np.abs(den) > 1e-9
    den = np.where(ok, den, 1)
    s = (p[:, 0] * v1[:, 1] - p[:, 1] * v1[:, 0]) / den
    t = (v0[:, 0] * p[:, 1] - v0[:, 1] * p[:, 0]) / den
    ok &= (s >= 0) & (t >= 0) & (s + t <= 1)
    z = a[:, 2] + s * (b[:, 2] - a[:, 2]) + t * (c[:, 2] - a[:, 2])
    return np.sort(z[ok])


def box_hits(tris, lo, hi, eps=1e-6):
    """True if any triangle reaches into the OPEN box (lo, hi): separating-axis test (box axes, triangle normal,
    edge x axis cross products); touching faces do not count."""
    lo, hi = np.asarray(lo, float), np.asarray(hi, float)
    near = tris[np.all(tris.min(1) < hi - eps, 1) & np.all(tris.max(1) > lo + eps, 1)]
    if not len(near): return False
    c, h = (lo + hi) / 2, (hi - lo) / 2
    v = near - c
    e = [v[:, 1] - v[:, 0], v[:, 2] - v[:, 1], v[:, 0] - v[:, 2]]
    axes = [np.cross(e[0], e[1])]
    for k in range(3):
        u = np.zeros(3); u[k] = 1
        for ed in e: axes.append(np.cross(np.broadcast_to(u, ed.shape), ed))
    hit = np.ones(len(near), bool)
    for ax in axes:
        p = np.einsum('nij,nj->ni', v, ax)
        r = np.abs(ax) @ h
        sep = (p.min(1) >= r - eps) | (p.max(1) <= -r + eps)
        hit &= ~(sep & (np.abs(ax).sum(1) > 1e-12))
    return bool(hit.any())


def spawn_points(level, n=8):
    """n spawn points (GMod units) on the ground around Spike's start: candidates on rings SPAWN_STEP apart (the
    start first), each kept if there is ground under it within SPAWN_RISE of the start's height, Spike's hull
    standing on it touches no solid triangle, and it does not overlap a spawn kept before."""
    tris = solid_triangles(level)
    start = gm(level.start if level.start is not None else (0, 0, 0))
    hmin, hmax = np.array(SPIKE_HULL_MIN), np.array(SPIKE_HULL_MAX)
    width = hmax[:2] - hmin[:2]
    out = []
    cands = [(0.0, 0.0)]
    for k in range(1, SPAWN_RINGS + 1):
        r = k * SPAWN_STEP; m = max(6, int(2 * math.pi * r / SPAWN_STEP))
        cands += [(r * math.cos(2 * math.pi * i / m), r * math.sin(2 * math.pi * i / m)) for i in range(m)]
    for dx, dy in cands:
        x, y = round(start[0] + dx), round(start[1] + dy)          # whole units: exact in the VMF text
        zs = ground_hits(tris, x, y)
        zs = zs[np.abs(zs - start[2]) <= SPAWN_RISE]
        for z in zs[::-1]:                                          # highest ground in reach first
            p = np.array([x, y, float(z) + SPAWN_LIFT])
            if any(np.all(np.abs(p[:2] - q[:2]) < width) for q in out): break
            if box_hits(tris, p + hmin, p + hmax): continue
            out.append(p); break
        if len(out) == n: return out
    raise ValueError('only %d of %d clear spawn points near the start of %s' % (len(out), n, level.name))


# --- VMF text ---
def num(x):
    """Shortest exact text of a float (repr round-trips), no trailing .0, no -0."""
    x = float(x)
    if x == 0: return '0'
    s = repr(x)
    return s[:-2] if s.endswith('.0') else s


def vtext(v): return ' '.join(num(x) for x in v)


class _Writer:
    def __init__(self): self.lines = []; self.next_id = 1; self.depth = 0

    def id(self):
        i = self.next_id; self.next_id += 1; return str(i)

    def open(self, name): self.lines.append('\t' * self.depth + name); self.lines.append('\t' * self.depth + '{'); self.depth += 1

    def close(self): self.depth -= 1; self.lines.append('\t' * self.depth + '}')

    def kv(self, k, v): self.lines.append('\t' * self.depth + '"%s" "%s"' % (k, v))

    def entity(self, classname, keys):
        self.open('entity'); self.kv('id', self.id()); self.kv('classname', classname)
        for k, v in keys: self.kv(k, v)
        self.close()


def _side_planes(b0, b1):
    """(plane points, uaxis, vaxis) per side of an axis-aligned box, in Hammer's order (vbsp: normal =
    (p0 - p1) x (p2 - p1) points out)."""
    x0, y0, z0 = b0; x1, y1, z1 = b1
    ua, va = '[1 0 0 0] 0.25', '[0 -1 0 0] 0.25'
    ux, vz = '[0 1 0 0] 0.25', '[0 0 -1 0] 0.25'
    return [
        (((x0, y1, z1), (x1, y1, z1), (x1, y0, z1)), ua, va),     # top
        (((x0, y0, z0), (x1, y0, z0), (x1, y1, z0)), ua, va),     # bottom
        (((x0, y1, z1), (x0, y0, z1), (x0, y0, z0)), ux, vz),     # -x
        (((x1, y1, z0), (x1, y0, z0), (x1, y0, z1)), ux, vz),     # +x
        (((x1, y1, z1), (x0, y1, z1), (x0, y1, z0)), ua, vz),     # +y
        (((x1, y0, z0), (x0, y0, z0), (x0, y0, z1)), ua, vz),     # -y
    ]


def water_box_faces(v):
    """Faces (columns.prism_faces order: top first) of a water volume's box in GMod units: x +- size x, z +- size z,
    from its bottom up to its top (volume_info mins / maxs, PSX y down)."""
    (x0, ytop, z0), (x1, ybot, z1) = v['mins'], v['maxs']
    return columns.prism_faces(dict(poly=[(x0, z0), (x1, z0), (x1, z1), (x0, z1)], bottom=-ybot, top=(-ytop, 0, 0)))


def _brush(w, faces, material):
    """One VMF solid from convex faces (GMod polygons, counter-clockwise seen from outside): each side's plane
    is 3 of its points in vbsp's order (normal = (p0 - p1) x (p2 - p1) points out). material(k) names face k."""
    w.open('solid'); w.kv('id', w.id())
    for k, f in enumerate(faces):
        a, b, c = np.array(f[0]), np.array(f[1]), np.array(f[2])
        n = np.cross(b - a, c - a); n = n / np.linalg.norm(n)
        u = (b - a) / np.linalg.norm(b - a); v = np.cross(n, u)
        w.open('side'); w.kv('id', w.id())
        w.kv('plane', ' '.join('(%s)' % vtext(p) for p in (f[1], f[0], f[2])))
        w.kv('material', material(k))
        w.kv('uaxis', '[%s 0] 0.25' % vtext(u)); w.kv('vaxis', '[%s 0] 0.25' % vtext(v))
        w.kv('rotation', '0'); w.kv('lightmapscale', '16'); w.kv('smoothing_groups', '0')
        w.close()
    w.close()


def _prop(model, origin, angles, solid):
    return [('model', 'models/' + model), ('origin', vtext(origin)), ('angles', vtext(angles)),
            ('solid', '6' if solid else '0'), ('skin', '0'), ('disableshadows', '1'), ('fademindist', '-1'),
            ('fadescale', '1'), ('screenspacefade', '0')]


def write_vmf(path, name, chunks, level, spawns=8):
    """Write the map source of level `name` (module docstring). chunks = export_chunks' [ChunkJob]."""
    starts = spawn_points(level, spawns)
    lo, hi = room(level, np.array([j.origin for j in chunks] + starts, np.float64).reshape(-1, 3))
    w = _Writer()
    w.open('versioninfo')
    for k, v in (('editorversion', '400'), ('editorbuild', '0'), ('mapversion', '1'), ('formatversion', '100'),
                 ('prefab', '0')): w.kv(k, v)
    w.close()
    w.open('world')
    w.kv('id', w.id()); w.kv('mapversion', '1'); w.kv('classname', 'worldspawn'); w.kv('skyname', SKYNAME)
    w.kv('message', name); w.kv('maxpropscreenwidth', '-1')
    water = WATER_MATERIAL % name
    for v in [v for v in getattr(level, 'volumes', ()) if v['what'] == 'water']:
        _brush(w, water_box_faces(v), lambda k: water if k == 0 else NODRAW_MATERIAL)
    for b0, b1 in shell_boxes(lo, hi):
        w.open('solid'); w.kv('id', w.id())
        for pts, ua, va in _side_planes(b0, b1):
            w.open('side'); w.kv('id', w.id())
            w.kv('plane', ' '.join('(%s)' % vtext(p) for p in pts))
            w.kv('material', SKY_MATERIAL); w.kv('uaxis', ua); w.kv('vaxis', va); w.kv('rotation', '0')
            w.kv('lightmapscale', '16'); w.kv('smoothing_groups', '0')
            w.close()
        w.close()
    w.close()
    for j in chunks:
        if j.kind == 'world' or not has_mover_entity(level, j.mover):
            if j.role == 'billboard' and BILLBOARD_CROSS:
                for turn in (0.0, 90.0):
                    a = (j.angles[0], j.angles[1] + turn, j.angles[2])
                    w.entity('prop_static', _prop(j.model, j.origin, a, j.solid))
            else:
                w.entity('prop_static', _prop(j.model, j.origin, j.angles, j.solid))
        else:
            w.entity('prop_dynamic', [('targetname', mover_entity_name(j.mover))] + _prop(j.model, j.origin, j.angles, j.solid)
                     + [('DisableBoneFollowers', '1'), ('spawnflags', '0'), ('StartDisabled', '0'),
                        ('RandomAnimation', '0'), ('rendercolor', '255 255 255'), ('renderamt', '255')])
    solids = getattr(level, 'solids', None)
    if solids:
        w.open('entity'); w.kv('id', w.id()); w.kv('classname', 'func_detail')
        for sd in solids: _brush(w, columns.prism_faces(sd), lambda k: NODRAW_MATERIAL)
        w.close()
    clips = getattr(level, 'clips', None)
    if clips:
        w.open('entity'); w.kv('id', w.id()); w.kv('classname', 'func_detail')
        for sd in clips: _brush(w, columns.prism_faces(sd), lambda k: CLIP_MATERIAL)
        w.close()
    yaw = SPAWN_YAW if getattr(level, 'spawn_yaw', None) is None else level.spawn_yaw
    for p in starts:
        w.entity('info_player_start', [('origin', vtext(p)), ('angles', vtext((0, yaw, 0)))])
    light = starts[0] + np.array([0, 0, 64.0])
    w.entity('light_environment', [('origin', vtext(light))] + sorted(LIGHT.items()))
    w.open('cameras'); w.kv('activecamera', '-1'); w.close()
    with open(path, 'w', newline='\n') as f: f.write('\n'.join(w.lines) + '\n')
