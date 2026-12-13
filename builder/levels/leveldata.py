"""Ape Escape level decoder: level mesh (placed models), textures and the ground height map, read from the user's disc.

Format: the dev level notes (private; players: README.md "Levels") (decoded 2026-12-11, helper/levels; disc entry 91 checked against the Fossil Field RAM capture
research/captures/fossil_field_ram1.bin, where entry 91 sits verbatim at 0x80154000).
Origin tags: GAME DATA = read from the disc entry, EXE = read from the game's code, MEASURED = research copy, GUESS.

A level entry holds a LEVEL BLOCK: words of offsets (in 4-byte words from the block start):
    +0x04 ground height map, +0x08 model bundle, +0x0C placement list (the rest: not decoded yet).
The level's picture = the placed models + the terrain: the height map drawn as textured quads (terrain_mesh). The same
height map is the ground collision (probe 0x80043400).
Coordinates are PSX units, y points DOWN (feet at the start: y = -1536).
"""
import struct, warnings
from dataclasses import dataclass, field
import numpy as np

from builder.rigid import parse_faces
from builder.apeexport import tim_stream, sample_page

# GAME DATA: entry = level piece, tex = TIM-stream entries loaded with it, block = level block offset in the entry
# (entry 91 +0x4D0 holds 0x84C, the same table the game reads; checked by the disc test), start = Spike's start position
# (s32 x, y, z at entry +0).
LEVELS = {
    # s10 (helper/fossil-borders): edges='columns' = the vanilla edge walls (edge_walls; the dev level notes (private; players: README.md "Levels") "Edge walls").
    'ae_fossil_field': dict(entry=91, tex=(90,), block=0x84C, table=0x4D0, start=0x0, edges='columns'),
    # Stadium Attack (docs/stadium.md, s8): level id 0x13, DAT 287 TIM stream + 288 level piece; no height map.
    # start: entry +0 as Fossil Field = (5559, -3072, -10527), the far -z end (the goal box is at z 11520). MEASURED
    # s8 (research copy, twice): Spike starts exactly there, facing -x (entry +0x18 = (-4094, 0, 0); docs/stadium.md).
    # s8 (helper/stadium-map): collision = the vanilla columns + solid hit boxes (builder/levels/columns.py; the see-
    # through slide and glass walls are columns, not solid models), spawn facing -x (yaw 180: start camera MEASURED
    # behind Spike on +x, entry +0x18 = (-4094, 0, 0)), the race course (goal = overlay object at entry +0x1FAA4,
    # dash zones = world hit objects 8 / 9, docs/RACE.md), hazards = the kind-9 volumes (volume_info).
    'ae_stadium_attack': dict(entry=288, tex=(287,), block=0x80C, table=0x4D0, start=0x0, collision='columns',
                              spawn_yaw=180, goal=0x1FAA4, dash=(8, 9)),
}

# The Time Station hub (the dev level notes (private; players: README.md "Levels") "Time Station"). GAME DATA: the EXE load lists at 0x800A7F30 + 0x28 n (RAM
# capture; 8-byte items u16 entry, u16 type, u32 address) load, for each of its areas, sound bundle 310, a TIM stream,
# overlay 426 (at 0x8013D000) and the area's level piece (at 0x80154000). Areas 312 / 314 / 316 hold the camera zones
# "select1_*" / "select3_*" / "select4_*" (the walkable hub rooms); 318-330 ("tuto1".."tuto7") are the training
# courses, not part of the hub (docs). Each area is its own map centred on its own origin: the disc gives no relative
# positions, so the areas are joined by their doorways (GUESS: placement by doorway matching, shown to the user):
# turn = quarter turns about y (PSX RotMatrixY(turn * 1024)), offset = PSX units, both applied as
# hub = RotY(turn) @ area + offset. Each door: (axis, outward sign, plane, floor y) in each area's own frame, GAME DATA
# (the corridor ends: the floor edge vertices lie on that plane). select1's +x corridor shows the green room (314) on
# its end backdrop, the -x corridor the screen room (316) (GAME DATA backdrops; the pairing is read from the pictures).
STATION_AREAS = (
    dict(name='select1', entry=312, tex=(311,), block=0x800, table=0x4D0, start=0x0, turn=0, offset=(0, 0, 0)),
    dict(name='select3', entry=314, tex=(313,), block=0x800, table=0x4D0, start=0x0, turn=1, offset=(7680, 384, 512)),
    dict(name='select4', entry=316, tex=(315,), block=0x800, table=0x4D0, start=0x0, turn=3, offset=(-7168, -128, 512)),
)
STATION_DOORS = (
    dict(a='select1', a_plane=('x', +1, 4096, -128), b='select3', b_plane=('z', -1, -3584, -512)),
    dict(a='select1', a_plane=('x', -1, -4096, -128), b='select4', b_plane=('z', -1, -3072, 0)),
)
LEVELS['ae_time_station'] = dict(areas=STATION_AREAS, doors=STATION_DOORS, start_area='select1')

# EXE: the scenery loop 0x80016F34 dispatches on the model header's low byte (jump table 0x800A4550, 17 entries; bytes
#   above 16 also go to the plain handler).
#   0, 2, 6, 9-15 -> 0x80017180 plain placed model; 8 -> 0x800176FC uses the camera-facing matrix 0x800EBFD0 (billboard:
#   grass, tree trunks); 4/5 -> 0x80017094 translation zeroed = drawn round the camera (type 4 keeps world y 0: the sky
#   dome); 3 -> 0x80017914 posed by its own matrix (record +0x1C -> 0x800E7900 + 0x20 n): the big flat rings round the
#   level, turned by their world hit object (ring_movers). 1 (0x800174E4), 7 (0x80017358) and 16 (0x80017B68) are not
#   decoded: they are read as static with a warning. Names are ours.
KINDS = {0: 'static', 3: 'ring', 4: 'sky', 5: 'sky', 8: 'billboard'}
KINDS.update({k: 'static' for k in (2, 6, 9, 10, 11, 12, 13, 14, 15)})
UNDECODED_KINDS = (1, 7, 16)


def kind_name(k):
    if k in KINDS: return KINDS[k]
    if k in UNDECODED_KINDS:
        warnings.warn('level model kind %d (handler not decoded) read as static' % k)
    return 'static'          # EXE: kinds above 16 take the plain handler 0x80017180


# EXE: ground probe 0x80043400: cell = (coord + n * 256) >> 9 -> 512-unit cells, the grid centred on the origin.
CELL = 512

# EXE: terrain drawer 0x80043A90 (near path 0x80044148..0x80044764). Per drawn cell (cell word bit 0) two textured
# quads through the cell centre: A = (c00, c10, centre, c11) with cell bytes 0-3 as palette indices, B = (c00, centre,
# c01, c11) with bytes 4-7 (bit 1 clear: untextured, drawer 0x80045BE4). Texture page 0x18 (set at 0x80043B8C),
# tile n = (word >> 3) & 15: CLUT ((240 + n) << 6) | 0x37 (VRAM 880, 240 + n), tile origin u = (n % 4) * 64,
# v = (n // 4) * 64 (0x80044444). Orientation a = (word >> 7) & 7 picks the corner UVs from the EXE tables
# 0x800AEFE0 (quad A) / 0x800AF020 (quad B); written out here per corner (c00, c01, c10, c11), centre = (31, 31).
TERRAIN_TPAGE = 0x18
TERRAIN_UV = [((0, 63), (63, 63), (0, 0), (63, 0)), ((63, 63), (63, 0), (0, 63), (0, 0)),
              ((63, 0), (0, 0), (63, 63), (0, 63)), ((0, 0), (0, 63), (63, 0), (63, 63)),
              ((63, 63), (0, 63), (63, 0), (0, 0)), ((0, 63), (0, 0), (63, 63), (63, 0)),
              ((0, 0), (63, 0), (0, 63), (63, 63)), ((63, 0), (63, 63), (0, 0), (0, 63))]


@dataclass
class Mesh:
    verts: np.ndarray                  # (N, 3) PSX units, world position (model vertex + placement), y down
    faces: list                        # builder.rigid.parse_faces dicts + 'vcol': [(r, g, b)] per corner
    model: int = -1                    # index in the level's model bundle
    kind: str = 'static'               # KINDS
    pos: tuple = (0, 0, 0)             # placement (PSX units)
    frames: np.ndarray = None          # (F, N, 3) all vertex frames (world) when the model has more than one
    area: int = 0                      # index in Level.areas (levels with several areas: the Time Station)


@dataclass
class Ground:
    """Ground height map (EXE 0x80043400 reads it; RAM copy of its header at 0x800EBFA0)."""
    w: int
    h: int
    cell: int
    cells: np.ndarray                  # (h, w) u32 cell words (flags: not decoded, GUESS: surface/slope bits)
    corners: np.ndarray                # (h+1, w+1) s16 ground y at the cell corners
    centres: np.ndarray                # (h, w) s16 ground y at the cell centres
    palette: list                      # colours (RGB); use not known
    cellbytes: np.ndarray              # (h, w, 8) u8 palette indices per cell (use not known)

    def height(self, x, z):
        """Ground y at world (x, z). Corners exact (GAME DATA); between them each cell is taken as 4 triangles
        meeting at its centre height (GUESS: the probe's own interpolation is not read yet)."""
        fx = min(max((x + self.w * self.cell / 2) / self.cell, 0.0), float(self.w))     # outside: the edge cells
        fz = min(max((z + self.h * self.cell / 2) / self.cell, 0.0), float(self.h))
        cx, cz = min(int(fx), self.w - 1), min(int(fz), self.h - 1)
        u, v = fx - cx, fz - cz
        c = self.corners; h00, h10, h01, h11 = c[cz, cx], c[cz, cx + 1], c[cz + 1, cx], c[cz + 1, cx + 1]
        hc = self.centres[cz, cx]
        if v <= u and v <= 1 - u: a, b, s, t = h00, h10, u, v          # top triangle (corners 00-10)
        elif v >= u and v >= 1 - u: a, b, s, t = h01, h11, u, 1 - v    # bottom (01-11)
        elif u < v: a, b, s, t = h00, h01, v, u                        # left (00-01)
        else: a, b, s, t = h10, h11, v, 1 - u                          # right (10-11)
        # barycentric over (a at s=0,t=0), (b at s=1,t=0), centre at (0.5, 0.5)
        wc = 2 * t; wb = s - t; wa = 1 - wb - wc
        return float(wa * a + wb * b + wc * hc)


@dataclass
class Level:
    name: str
    meshes: list
    textures: dict                     # (tpage, clut) -> (256, 256, 4) uint8 RGBA, colour 0 transparent
    objects: list = field(default_factory=list)      # SceneObject per placement
    movers: list = field(default_factory=list)       # Mover (SceneObject.mover indexes this)
    texanims: list = field(default_factory=list)     # TexAnim
    ground: Ground = None
    start: tuple = None                # Spike's start position (PSX units)
    areas: list = field(default_factory=list)        # several-area levels: dict(name, entry, turn, offset, ground)
    # s8 (helper/stadium-map), levels with cfg collision='columns' (Stadium Attack):
    solids: list = None                # columns.solids + columns.hit_box_solids prisms (PSX); the models are not solid
    volumes: list = field(default_factory=list)      # volume_info dicts (+ 'index') of the kind-9 hit objects
    course: dict = None                # dict(goal=(x, y, z, hx, hz), dash=[dict(pos, size, index)]) PSX, GAME DATA
    # s10: where a player can be (view_points): (N, 3) PSX points over every vanilla floor column (cell corners, at the
    # floor and VIEW_UP above it). chunks.never_seen drops faces back-facing from all of them. None = not known.
    view_points: np.ndarray = None
    spawn_yaw: float = None            # GMod yaw of the spawns (None: vmf.SPAWN_YAW)
    # s10 (helper/fossil-borders), levels with cfg edges='columns' (Fossil Field): the edge-wall column prisms (PSX),
    # written as invisible clip brushes (vmf.CLIP_MATERIAL); the rest of the level keeps its render-mesh collision
    clips: list = None


@dataclass
class SceneObject:
    """One placed scenery model (one per placement, same order as Level.meshes). model.verts / model.frames are
    model-local (add pos for world), model.pos = pos."""
    model: Mesh
    pos: tuple                         # (x, y, z) PSX units, y down (GAME DATA: placement list)
    rot: tuple                         # (rx, ry, rz) PSX angle units, 4096 = 360 deg, at load
    solid: bool                        # GUESS (the dev level notes (private; players: README.md "Levels") "Scene objects": the game collides with other data)
    mover: int = None                  # index in Level.movers, or None


@dataclass
class Mover:
    kind: str                          # 'rotate' | 'morph' (the dev level notes (private; players: README.md "Levels") "Mover parameters": every value tagged)
    params: dict


@dataclass
class TexAnim:
    key: tuple                         # (tpage, clut) of Level.textures whose faces use the animated rect
    kind: str                          # 'scroll'
    params: dict


# The game ticks scenery once per pass of the level main loop 0x8005C0xx (EXE: frame counter 0x800EC350 += 1 at
# 0x8005C098; movers 0x80088AB8 at 0x8005C228; texture animations 0x800691F8 at 0x8005C28C; scenery 0x80016F34 at
# 0x8005C208). One pass = one 30 Hz logic tick (PUBLIC INFO: Ape recomp README, research/NOTES.md "Playback speed").
TICK_HZ = 30

HIT_SIZE = 0x38                        # EXE: world hit object stride (0x80088670: index * 56)


def parse_hit_objects(d, o):
    """World hit objects (EXE table G+0x20C, loader 0x800320CC): u16 count at o, then count 0x38-byte records.
    Fields read here (the dev level notes (private; players: README.md "Levels") "World hit objects"): +0 s16 x, y, z; +6 s16 size x, y, z; +0xE s16 placement
    (-1 = none); +0x10 u16 (top nibble 3 = turns its placement, EXE 0x8008B098); +0x12 u8 kind (handler table
    0x800B3344); +0x18 u16 flags (low nibble 1 = static, not ticked; 3 = off; EXE 0x80088B48); +0x22 s16 first path
    point; +0x2A/+0x2C/+0x2E s16 turn period about x / y / z (ticks, doubled at init for kinds 2 and 3)."""
    n = struct.unpack_from('<H', d, o)[0]
    out = []
    for k in range(n):
        r = o + 2 + HIT_SIZE * k
        x, y, z, sx, sy, sz, _, place, f10, kind, cls, surface = struct.unpack_from('<3h3hhhHBBH', d, r)
        flags = struct.unpack_from('<H', d, r + 0x18)[0]
        way = struct.unpack_from('<h', d, r + 0x22)[0]
        px, py, pz = struct.unpack_from('<3h', d, r + 0x2A)
        # cls (+0x13) and surface (+0x14): read for kind 9 volumes (volume_info; docs/stadium.md "Water, lava")
        out.append(dict(pos=(x, y, z), size=(sx, sy, sz), place=place, f10=f10, kind=kind, flags=flags,
                        waypoint=way, periods=(px, py, pz), cls=cls & 0xF, surface=surface))
    return out


# docs/stadium.md "Surfaces" (EXE, static disassembly of research/captures/fossil_field_ram1.bin; MEASURED in
# Stadium Attack with the research copy, s8). A surface word reaches Spike through the floor query 0x8004D8C0, which
# writes its result at scratch 0x1F8003F0 (+8 = the surface): a collision column's +0xC, or a floor volume's +0x14.
# Spike's ground code 0x80062430: row = (word >> 1) & 7 -> speed table 0x800AEF60 (16-byte rows); bit 0 = hurts.
#   bit 0, row 0       -> Damage(5) + anim 45 (0x800625F4): the death floor (falls out of the level)
#   bit 0, rows 1-3    -> anim 77 for 15 ticks, Damage(1), rumble (1, 150, 12), effect 0x8006C2E8(row) for 50 ticks,
#                         PlaySe 52 / 51 / 53 (row 1 / 2 / 3), then vy = -128 PSX/tick + anim 43 (0x80067050): the
#                         lava bounce (Stadium lava = surface 5 = row 2, sound 51)
#   no bit 0, rows 6-7 -> limiter(0): no stick control, the slope slides Spike (the slide / the water banks)
#   bit 0x4000         -> no ledge grab on this edge (0x80064114)
def surface_effect(word):
    """What a surface word does to Spike standing on it: 'kill', 'hurt', 'slide' or None (plain ground)."""
    row = (word >> 1) & 7
    if word & 1:
        return 'kill' if row == 0 else ('hurt' if row <= 3 else None)
    return 'slide' if row >= 6 else None


HURT_SOUND = {1: 52, 2: 51, 3: 53}    # EXE 0x800625C4..0x800625E8: PlaySe id by surface row


def volume_info(h):
    """A kind-9 world hit object as a volume (EXE 0x800797F8, Spike's +0x138 = cls << 12 | depth): an axis box
    x +- size x, z +- size z, y from pos.y - size.y (top, PSX y points down) to pos.y (bottom).
    cls 1 = water (Spike swims; 0x80061364), 4 / 5 = a floor at the top whose surface is +0x14 (floor query
    0x8004DD78: classes 0x400 / 0x500). None for other objects."""
    if h['kind'] != 9: return None
    (x, y, z), (sx, sy, sz) = h['pos'], h['size']
    what = {1: 'water', 4: 'floor', 5: 'floor'}.get(h['cls'])
    return dict(what=what, cls=h['cls'], mins=(x - sx, y - sy, z - sz), maxs=(x + sx, y, z + sz), top=y - sy,
                surface=h['surface'] if what == 'floor' else None,
                effect=surface_effect(h['surface']) if what == 'floor' else None)


def ring_movers(hits, kind_of):
    """[(placement, Mover)] for the world hit objects that turn a ring placement (kind_of: placement -> kind name).
    EXE: per tick 0x80088AB8 skips flags & 0xF == 3 and runs only 0x8008B7F8 for == 1; otherwise the kind handler
    (kind 2 = 0x800892C4: path mover) calls 0x8008B060, which, for a kind-3 (ring) placement and +0x10 & 0xF000 ==
    0x3000, sets the ring matrix to RotMatrix(angle) about the first axis with a period: y (+0x2C), x (+0x2A),
    z (+0x2E); angle = (n << 12) / P, negated when P > 0 (x, y) or P < 0 (z); then 0x8008B228 steps n by +1 (P > 0)
    or -1 (P < 0), wrapping at P. The init 0x80088670 doubles the periods for kinds 2 and 3 and zeroes n."""
    out = []
    for h in hits:
        # kinds 2 (path mover 0x800892C4) and 3 (0x800895F0, which also swings the object: mode +0x13, not decoded)
        # both call 0x8008B060 (EXE 0x80089968 for kind 3); Fossil Field has kind 2 only, the Time Station a kind 3
        if h['flags'] & 0xF in (1, 3) or h['kind'] not in (2, 3) or h['place'] < 0: continue
        if kind_of.get(h['place']) != 'ring' or h['f10'] & 0xF000 != 0x3000: continue
        px, py, pz = h['periods']
        for axis, p in (('y', py), ('x', px), ('z', pz)):
            if p:
                P = 2 * p
                sign = (1 if P < 0 else -1) if axis != 'z' else (1 if P > 0 else -1)
                out.append((h['place'], Mover('rotate', dict(axis=axis, period_ticks=abs(P), psx_sign=sign,
                                                             start_tick=0))))
                break
    return out


def rotate_angle(mv, tick):
    """PSX angle (4096 units) of a 'rotate' mover after `tick` ticks, as 0x8008B060 computes it (C division)."""
    P, n = mv.params['period_ticks'], (tick + mv.params['start_tick']) % mv.params['period_ticks']
    return mv.params['psx_sign'] * ((n << 12) // P)


def morph_pose(mv, frames, tick):
    """Vertices of a 'morph' mover's model after `tick` ticks (EXE 0x800168C8, GTE interpolation v0 + (d * t >> 12)).
    frames: (F, N, 3) vertex frames."""
    k = mv.params['keys'][tick % mv.params['period_ticks']]
    i, t = k >> 12, k & 0xFFF
    j = i + 1 if i < len(frames) - 1 else 0
    a = np.asarray(frames[i], np.int64)
    return a + ((np.asarray(frames[j], np.int64) - a) * t >> 12)


def morph_mover(m):
    """'morph' Mover for a vertex-frame model (parse_model 'keys'), or None. The frame counter only moves while the
    model is drawn (EXE: 0x80016E68 is called after the view test in 0x80017180)."""
    if not m.get('keys'): return None
    return Mover('morph', dict(keys=m['keys'], period_ticks=len(m['keys']), vertex_frames=len(m['verts']),
                               start_tick=0))


DECAL_TOL = 8      # GUESS: PSX units; Fossil Field's three ground patches lie within 1 unit of the height map


def is_solid(kind, verts, faces, pos=(0, 0, 0), ground=None):
    """GUESS (the dev level notes (private; players: README.md "Levels") "Scene objects"; the game itself collides with the height map, the wall grid and the
    world hit boxes, not with these models): plain models are solid, except
    - ground decals: every vertex on the terrain (within DECAL_TOL of Ground.height; without a ground: no height),
    - see-through models: every face semi-transparent (command bit 1: the flames on the crashed tower, model 18).
    Billboards (they turn to the camera), the sky and the rings are not solid."""
    if kind != 'static' or all(f['cmd'] & 2 for f in faces): return False
    w = verts + np.asarray(pos)
    if ground is None: return int(np.ptp(w[:, 1])) > 0
    return any(abs(ground.height(x, z) - y) > DECAL_TOL for x, y, z in w)


def scene_objects(models, placements, movers=None, ground=None):
    """One SceneObject per placement. models: parse_model dicts; placements: parse_placements tuples; movers:
    placement index -> Mover index; ground: the level's Ground (decal test of is_solid)."""
    out = []
    for n, (mi, x, y, z) in enumerate(placements):
        m = models[mi & 0xFFFF]
        kind = kind_name(m['kind'])
        hi = struct.unpack('<h', struct.pack('<H', mi >> 16))[0]
        rot = (0, hi, 0) if kind == 'ring' else (0, 0, 0)          # EXE 0x80032660: RotMatrixY(high 16 bits)
        v = turn_verts(m['verts'], placement_quarter(mi, kind))
        mesh = Mesh(verts=v[0], faces=m['faces'], model=mi & 0xFFFF, kind=kind, pos=(x, y, z),
                    frames=v if len(v) > 1 else None)
        out.append(SceneObject(mesh, (x, y, z), rot, is_solid(kind, v[0], m['faces'], (x, y, z), ground),
                               (movers or {}).get(n)))
    return out


def _anim_keys(faces, x, y, w, h):
    """[(key, (u0, v0, uw))] for the (tpage, clut) of `faces` whose UVs overlap the VRAM rect (x, y, w halfwords, h)."""
    out = []
    for f in faces:
        if not f.get('tex'): continue
        tp = f['tpage']
        px, py, per = (tp & 15) * 64, ((tp >> 4) & 1) * 256, (4, 2, 1, 1)[(tp >> 7) & 3]
        if not (px <= x < px + 64 and py <= y < py + 256): continue
        u0, v0, uw = (x - px) * per, y - py, w * per
        us, vs = [p[0] for p in f['uv']], [p[1] for p in f['uv']]
        if max(us) < u0 or min(us) >= u0 + uw or max(vs) < v0 or min(vs) >= v0 + h: continue
        k = (tp, f['clut'])
        if k not in [a for a, _ in out]: out.append((k, (u0, v0, uw)))
    return out


def parse_texanims(d, o, faces):
    """Texture animations (EXE: level block list kind 0x20 -> init 0x800690E8, tick 0x800691F8): 16-byte records
    until a zero type byte. +0 u8 type, +1 u8, +4 u16 x, y = the texture in VRAM, +8 u16 x, y = a spare copy (init:
    MoveImage texture -> spare), +0xC u8 w (halfwords), +0xD u8 h, +0xE u8 direction, +0xF u8 speed.
    Type 2 (scroll), per tick with the frame counter c: s = (c * speed / 4) mod h, s = h - s if direction == 0; the
    spare rows s..h-1 go to the texture top, rows 0..s-1 below them (two MoveImages, 0x8002B380): texture row r shows
    spare row (r + s) mod h.
    Type 1 (flip, the Time Station; EXE 0x800693C8): +4 = a frame (source), +8 = the texture (destination), +0xE u8
    phase, +0xF u8 period. +1 == 1: copied once at load (init 0x80069168, texanim_init_copies), not per tick; +1 == 0:
    each tick, when (c + phase) mod period == 0, MoveImage frame -> texture (0x80028A38). The records with the same
    destination make one 'flip' TexAnim: frames = [(tick mod period at which it is copied, (u, v) of the frame in the
    same texture page)]. Type 3 is not used by the decoded levels: skipped with a warning.
    Returns one TexAnim per (tpage, clut) of `faces` whose UVs overlap the animated rect."""
    out, flips = [], {}
    while d[o]:
        typ, once, _, x, y, bx, by, w, h, dirn, speed = struct.unpack_from('<BBHHHHHBBBB', d, o)
        o += 16
        if typ == 1:
            if not once: flips.setdefault((bx, by, w, h), []).append(((-dirn) % speed, speed, (x, y)))
            continue
        if typ != 2:
            warnings.warn('texture animation type %d not decoded: skipped' % typ)
            continue
        for k, (u0, v0, uw) in _anim_keys(faces, x, y, w, h):
            out.append(TexAnim(k, 'scroll', dict(
                rect=(u0, v0, uw, h),
                v_per_tick=(speed // 4 if speed % 4 == 0 else speed / 4) * (1 if dirn == 0 else -1),
                period_ticks=h * 4 // speed if (h * 4) % speed == 0 else h * 4 / speed, vram=(x, y, w, h),
                start_tick=0)))
    for (bx, by, w, h), frames in flips.items():
        periods = {p for _, p, _ in frames}
        if len(periods) != 1: raise ValueError('flip texture animation with frames of different periods')
        for k, (u0, v0, uw) in _anim_keys(faces, bx, by, w, h):
            per = (4, 2, 1, 1)[(k[0] >> 7) & 3]
            px, py = (k[0] & 15) * 64, ((k[0] >> 4) & 1) * 256
            out.append(TexAnim(k, 'flip', dict(
                rect=(u0, v0, uw, h),
                frames=sorted((t, ((sx - px) * per, sy - py)) for t, _, (sx, sy) in frames),
                period_ticks=frames[0][1], vram=(bx, by, w, h),
                start_tick=0)))
    return out


def texanim_init_copies(d, o):
    """[(src x, y, w, h, dst x, y)] VRAM copies the texture-animation init (EXE 0x800690E8) makes at load: type 1
    records with +1 == 1 (type 2's copy only fills the spare). Apply before sampling the level textures."""
    out = []
    while d[o]:
        typ, once, _, x, y, bx, by, w, h = struct.unpack_from('<BBHHHHHBB', d, o)
        if typ == 1 and once == 1: out.append((x, y, w, h, bx, by))
        o += 16
    return out


def block_list(d, blk, kind):
    """Offset of the block of that kind in the level block's list (+0x34, 8 words: kind byte, offset >> 8 in words;
    EXE loader 0x80031D54), or None."""
    for k in range(8):
        w = words(d, blk + 0x34 + 4 * k, 1)[0]
        if w and w & 0xFF == kind: return blk + 4 * (w >> 8)
    return None


def parse_scenery(d, blk, meshes, ground=None):
    """(objects, movers, texanims) of the level block at blk (needs the full block header: +0x10 world-hit area,
    +0x34 block list). meshes: parse_block's meshes (their faces give the texture keys)."""
    _, _, bw, pw, aw = words(d, blk, 5)
    models = [parse_model(d, h) for h in bundle(d, blk + 4 * bw)]
    places = parse_placements(d, blk + 4 * pw)
    movers, by_place = [], {}
    if aw:
        area = blk + 4 * aw                    # EXE 0x80032008: 5 u32 offsets from here; [2] = world hit objects
        hits = parse_hit_objects(d, area + words(d, area + 8, 1)[0])
        kind_of = {n: kind_name(models[mi & 0xFFFF]['kind']) for n, (mi, *_r) in enumerate(places)}
        for place, mv in ring_movers(hits, kind_of):
            by_place[place] = len(movers); movers.append(mv)
    for n, (mi, *_r) in enumerate(places):
        mv = morph_mover(models[mi & 0xFFFF])
        if mv is not None: by_place[n] = len(movers); movers.append(mv)
    objects = scene_objects(models, places, by_place, ground)
    ta = block_list(d, blk, 0x20)
    texanims = parse_texanims(d, ta, [f for m in meshes for f in m.faces]) if ta is not None else []
    return objects, movers, texanims


def words(d, o, n): return struct.unpack_from('<%dI' % n, d, o)


def bundle(d, o):
    """Model bundle: u32 count, then count u32 offsets in words from the bundle start (as builder.rigid.bundle)."""
    n = words(d, o, 1)[0]
    return [o + 4 * k for k in words(d, o + 4, n)]


def parse_model(d, h):
    """Level model at header offset h (GAME DATA, 0x18-byte header):
    +0 u8 kind (KINDS), +6 u16 vertex frames, +0xE u16 colours, +0x10 u16 colours + 6 (unused here),
    +0x12 u16 vertices, +0x14 u16 first face in words from the header. Then colours (RGBx), frames x vertices (SVECTOR),
    faces (builder.rigid records) up to a word whose command byte is not a polygon (drawer 0x8001A414)."""
    kind = d[h]
    frames = struct.unpack_from('<H', d, h + 6)[0]
    ncol, _, nv, fw = struct.unpack_from('<4H', d, h + 0xE)
    pal = [tuple(d[h + 0x18 + 4 * k:h + 0x18 + 4 * k + 3]) for k in range(ncol)]
    vo = h + 0x18 + 4 * ncol
    v = np.frombuffer(d, '<i2', frames * nv * 4, vo).reshape(frames, nv, 4)[:, :, :3].astype(np.int32)
    faces, o = [], h + 4 * fw
    while 0x20 <= (d[o + 3] & 0xFC) <= 0x3C and d[o + 1]:
        f, o = parse_faces(d, o, 1)
        f = f[0]
        n = len(f['idx'])
        ids = (f['tcol'] if f['tex'] else f['col'])[:n]          # shade bytes = palette indices per corner
        if not f['cmd'] & 0x10: ids = [ids[0]] * n                # flat face: one colour
        f['vcol'] = [pal[i] for i in ids]
        if max(f['idx']) >= nv: raise ValueError('vertex index out of range in level model 0x%x' % h)
        faces.append(f)
    word = words(d, h, 1)[0]
    keys = None
    if frames > 1 and word & 0x200000 and not word & 0x2000:
        # EXE 0x80016E68 / 0x800168C8: a vertex-frame model. u16 +0xC = key table in words from the header: u16 count
        # N, then u16 keys; the record's frame f runs 1..N (+1 per drawn tick, back to 1 after N) and uses key[f + 1]:
        # bits 12-15 = vertex frame i, bits 0-11 = blend to frame i + 1 (to frame 0 after the last). GAME DATA.
        t = h + 4 * struct.unpack_from('<H', d, h + 0xC)[0]
        n = struct.unpack_from('<H', d, t)[0]
        keys = list(struct.unpack_from('<%dH' % n, d, t + 4))
    return dict(kind=kind, pal=pal, verts=v, faces=faces, word=word, keys=keys)


def parse_placements(d, o):
    """u32 count, then 12 B each: u32 model (low 16 bits = index, high 16 = per-placement value), s16 x, y, z, u16 0.
    The high 16 bits (EXE loader 0x80032558): kind 3 (ring) -> the start angle about y (RotMatrixY 0x80030890 on its
    matrix); other kinds -> stored in the RAM record +0x1C = quarter turns about y (placement_quarter; draw 0x80016294)."""
    n = words(d, o, 1)[0]
    return [struct.unpack_from('<IhhhH', d, o + 4 + 12 * k)[:4] for k in range(n)]


def parse_ground(d, o):
    w, h, ncol = struct.unpack_from('<HHI', d, o)
    c = o + 8
    cells = np.frombuffer(d, '<u4', w * h, c).reshape(h, w); c += 4 * w * h
    pal = [tuple(d[c + 4 * k:c + 4 * k + 3]) for k in range(ncol)]; c += 4 * ncol
    cb = np.frombuffer(d, np.uint8, 8 * w * h, c).reshape(h, w, 8); c += 8 * w * h
    corners = np.frombuffer(d, '<i2', (w + 1) * (h + 1), c).reshape(h + 1, w + 1); c += 2 * (w + 1) * (h + 1)
    centres = np.frombuffer(d, '<i2', w * h, c).reshape(h, w)
    return Ground(w, h, CELL, cells.copy(), corners.astype(np.int32), centres.astype(np.int32), pal, cb.copy())


def terrain_mesh(g):
    """The height map as drawn by the terrain drawer (TERRAIN_UV comment). Vertices: the (h+1) x (w+1) corners
    (row-major, x = -w*256 + 512*col, z = -h*256 + 512*row), then the h x w centres."""
    xs = -g.w * g.cell // 2 + g.cell * np.arange(g.w + 1)
    zs = -g.h * g.cell // 2 + g.cell * np.arange(g.h + 1)
    X, Z = np.meshgrid(xs, zs)
    corners = np.stack([X, g.corners, Z], -1).reshape(-1, 3)
    cX, cZ = np.meshgrid(xs[:-1] + g.cell // 2, zs[:-1] + g.cell // 2)
    centres = np.stack([cX, g.centres, cZ], -1).reshape(-1, 3)
    verts = np.concatenate([corners, centres]).astype(np.int32)
    nc, faces = (g.w + 1) * (g.h + 1), []
    for r in range(g.h):
        for c in range(g.w):
            w = int(g.cells[r, c])
            if not w & 1: continue
            c00, c01, c10, c11 = r * (g.w + 1) + c, r * (g.w + 1) + c + 1, (r + 1) * (g.w + 1) + c, (r + 1) * (g.w + 1) + c + 1
            ctr = nc + r * g.w + c
            n, a = (w >> 3) & 15, (w >> 7) & 7
            du, dv = (n % 4) * 64, (n // 4) * 64
            uv = dict(zip(('c00', 'c01', 'c10', 'c11'), TERRAIN_UV[a])); uv['ctr'] = (31, 31)
            cb = g.cellbytes[r, c]
            for names, idx, cols in ((('c00', 'c10', 'ctr', 'c11'), (c00, c10, ctr, c11), cb[:4]),
                                     (('c00', 'ctr', 'c01', 'c11'), (c00, ctr, c01, c11), cb[4:])):
                f = dict(cmd=0x3C if w & 2 else 0x38, idx=idx, tex=bool(w & 2), col=[int(k) for k in cols],
                         vcol=[g.palette[k] for k in cols])
                if w & 2:
                    f.update(uv=[(uv[k][0] + du, uv[k][1] + dv) for k in names], tpage=TERRAIN_TPAGE,
                             clut=((240 + n) << 6) | 0x37)
                faces.append(f)
    return Mesh(verts=verts, faces=faces, kind='terrain')


def placement_quarter(mi, kind):
    """Quarter turns about y of a placement (EXE + GAME DATA, s8 2026-12-12): the loader (0x80032648) stores the
    placement's high 16 bits in RAM record +0x1C for every kind but the ring (3, which takes them as RotMatrixY), and
    the plain model draw 0x80016294 turns each vertex by q = (+0x1C >> 10) & 3: q1 (x, y, z) -> (z, y, -x), q2 (-x, y,
    -z), q3 (-z, y, x) (= place_points' quarter turn). The low 10 bits do not show (Fossil Field 0x17A -> q0)."""
    return 0 if kind == 'ring' else ((mi >> 16) >> 10) & 3


def turn_verts(v, q):
    """v (..., 3) turned q quarters about y (place_points' turn, no offset)."""
    v = np.asarray(v)
    for _ in range(q % 4): v = np.stack([v[..., 2], v[..., 1], -v[..., 0]], -1)
    return v


def parse_block(d, blk):
    """(meshes, ground) of the level block at offset blk: one Mesh per placement, then the terrain Mesh.
    A zero offset means the part is absent."""
    _, hm, bw, pw = words(d, blk, 4)
    models = [parse_model(d, h) for h in bundle(d, blk + 4 * bw)]
    meshes = []
    for mi, x, y, z in parse_placements(d, blk + 4 * pw):
        m = models[mi & 0xFFFF]
        frames = turn_verts(m['verts'], placement_quarter(mi, kind_name(m['kind']))) + np.array([x, y, z], np.int32)
        meshes.append(Mesh(verts=frames[0], faces=m['faces'], model=mi & 0xFFFF, kind=kind_name(m['kind']),
                           pos=(x, y, z), frames=frames if len(frames) > 1 else None))
    # GAME DATA (s8, entry 288 Stadium Attack): a level without a height map keeps a ONE-word ground slot (u16 w, u16 h
    # only) and the bundle starts in the next word; a real ground needs its 2-word header first. Every floor there is
    # a model, like the Time Station rooms.
    ground = parse_ground(d, blk + 4 * hm) if hm and not (hm < bw < hm + 2) else None
    if ground is not None: meshes.append(terrain_mesh(ground))
    return meshes, ground


def read_level(disc, name):
    cfg = LEVELS[name]
    if 'areas' in cfg: return read_areas(disc, name, cfg)
    d = disc.entry(cfg['entry'])
    if words(d, cfg['table'], 1)[0] != cfg['block']: raise ValueError('level block not where expected: wrong disc?')
    meshes, ground = parse_block(d, cfg['block'])
    vram = np.zeros((512, 1024), np.uint16)
    for e in cfg['tex']: tim_stream(disc.entry(e), vram)
    ta = block_list(d, cfg['block'], 0x20)
    for x, y, w, h, bx, by in (texanim_init_copies(d, ta) if ta is not None else []):
        vram[by:by + h, bx:bx + w] = vram[y:y + h, x:x + w].copy()              # EXE 0x80069168: MoveImage at load
    keys = sorted({(f['tpage'], f['clut']) for m in meshes for f in m.faces if f['tex']})
    textures = {k: sample_page(vram, *k) for k in keys}
    start = struct.unpack_from('<3i', d, cfg['start'])
    objects, movers, texanims = parse_scenery(d, cfg['block'], meshes, ground)
    from builder.levels.chunks import frame_key
    for ta in texanims:                       # flip frames in a neighbouring page (chunks.frame_key)
        for _, (fu, _fv) in ta.params.get('frames', ()) if ta.kind == 'flip' else ():
            k2 = frame_key(ta.key, fu)
            if k2 not in textures: textures[k2] = sample_page(vram, *k2)
    level = Level(name=name, meshes=meshes, textures=textures, objects=objects, movers=movers, texanims=texanims,
                  ground=ground, start=start, spawn_yaw=cfg.get('spawn_yaw'))
    if cfg.get('collision') == 'columns': read_columns(d, cfg, level)
    if cfg.get('edges') == 'columns': level.clips = edge_walls(d, cfg['block'])
    level.view_points = view_points(d, cfg['block'], level.start, ground)
    return level


VIEW_UP = 1500    # GUESS-safe: PSX units above a floor the camera may sit (MEASURED follow eye ~1220 above the target)
CLIMB = 1024      # GUESS-safe: the most a player climbs from one cell to the next (Spike's ledge grab: 255, EXE)


def view_points(d, blk, start, ground=None):
    """(N, 3) points a player (and the camera) can be at, PSX: the floors reachable from the start, walking from cell
    to cell (512 PSX, 4 neighbours) up at most CLIMB and down any amount; each reached floor gives its cell's 4
    corners at the floor and VIEW_UP above. Floors = the collision column tops (GAME DATA, the dev level notes (private; players: README.md "Levels") "Collision
    columns") and, with a height map (Fossil Field), the ground at each cell centre unless a column there rises more than
    128 above it (the edge walls: GUESS that no one walks under them). Wall tops are never reached."""
    from builder.levels import columns
    W, H, grid, recs = columns.parse_columns(d, blk)
    if start is None or (not recs and ground is None): return None
    floors = {}                                        # (cx, cz) -> [height above y 0]
    for r in recs: floors.setdefault((r['cx'], r['cz']), []).append(r['layer'] * 512 + r['top'])
    if ground is not None:
        for cx in range(W):
            for cz in range(H):
                x, z = cx * 512 - W * 256 + 256, cz * 512 - H * 256 + 256
                h = -ground.height(x, z)
                if not any(r['layer'] * 512 + r['top'] > h + 128 for r in recs     # a column standing above the
                           if r['cx'] == cx and r['cz'] == cz):                      # ground covers it (walls)
                    floors.setdefault((cx, cz), []).append(h)
    sx, sy, sz = start[:3]
    c0 = ((int(sx) + W * 256) >> 9, (int(sz) + H * 256) >> 9)
    seen = {(c0, h) for h in floors.get(c0, []) if h <= -sy + CLIMB}
    todo = list(seen)
    while todo:
        (cx, cz), h = todo.pop()
        for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            c = (cx + dx, cz + dz)
            for h2 in floors.get(c, []):
                if (c, h2) not in seen and h2 <= h + CLIMB: seen.add((c, h2)); todo.append((c, h2))
    pts = []
    for (cx, cz), h in sorted(seen):
        x, z = cx * 512 - W * 256 + 256, cz * 512 - H * 256 + 256
        for dx in (-256, 256):
            for dz in (-256, 256):
                pts += [(x + dx, -h, z + dz), (x + dx, -h - VIEW_UP, z + dz)]
    return np.array(pts, np.float64) if pts else None


# s10 (helper/fossil-borders; the dev level notes (private; players: README.md "Levels") "Edge walls", research/NOTES.md "Fossil Field edges").
# GAME DATA (entry 91): Fossil Field's layer-0 column records (71, all shape 0, top 5120, surface 0x8000) are the cells
# of one closed ring round the playfield (cols 1 / 19, rows 0-1 / 17, col 18 rows 12-16): walls from y 0 up to
# y -5120, above every terrain point (highest -2898). No other record of the level is in layer 0.
# MEASURED (research copy, slot 9): Spike walking -x on the west hill stops at x -4032 (the col-1 wall face -4096 +
# his 64 radius) and slides along it; on the terrain alone he would walk over the hill and off the grid at -5120.
EDGE_LAYER = 0


def edge_walls(d, blk):
    """Prisms (columns.solids) of the level's edge walls: the column records in layer EDGE_LAYER."""
    from builder.levels import columns
    W, H, grid, recs = columns.parse_columns(d, blk)
    return columns.solids(W, H, grid, recs, keep=lambda r: r['layer'] == EDGE_LAYER)


def read_columns(d, cfg, level):
    """Vanilla collision for a level whose floors are see-through models (Stadium Attack, docs/stadium.md
    "Collision"): level.solids = the column prisms (builder/levels/columns.py, the EXE handlers run and matched) + the
    solid static hit boxes (the race's dash-zone regions are not solid: race overlay 0x80093740 sets their +0x18 bit
    0x8000); every scene object becomes non-solid (the columns ARE the game's floors and walls). Also level.volumes
    (kind-9 water / lava / death volumes) and level.course (goal box + dash zones, GAME DATA)."""
    from builder.levels import columns
    blk = cfg['block']
    W, H, grid, recs = columns.parse_columns(d, blk)
    area = blk + 4 * words(d, blk + 0x10, 1)[0]
    hits = parse_hit_objects(d, area + words(d, area + 8, 1)[0])
    dash = tuple(cfg.get('dash', ()))
    level.solids = columns.solids(W, H, grid, recs) + columns.hit_box_solids(hits, skip=dash)
    level.columns = (W, H, grid, recs)
    for o in level.objects: o.solid = False
    level.volumes = [dict(volume_info(h), index=i) for i, h in enumerate(hits) if volume_info(h)]
    course = dict(dash=[dict(index=i, pos=hits[i]['pos'], size=hits[i]['size']) for i in dash])
    if cfg.get('goal') is not None:
        course['goal'] = struct.unpack_from('<5h', d, cfg['goal'])        # x, y, z, half x, half z
    level.course = course



# ---- levels made of several areas (the Time Station): the dev level notes (private; players: README.md "Levels") "Time Station" ----

def place_points(p, turn, offset):
    """Area -> hub frame: RotY(turn quarters) @ p + offset. A quarter turn is PSX RotMatrixY(1024):
    x' = z, z' = -x (y down, unchanged)."""
    p = np.asarray(p)
    x, y, z = p[..., 0], p[..., 1], p[..., 2]
    for _ in range(turn % 4): x, z = z, -x
    return np.stack([x, y, z], -1) + np.asarray(offset, p.dtype if p.dtype.kind == 'i' else float)


def doorway_edge(meshes, axis, plane, floor):
    """Sorted unique vertices (x, y, z) of drawn faces that lie on the doorway plane (coordinate `axis` == plane) at
    the floor height `floor` (within 1 unit): the doorway's floor edge."""
    k = 'xyz'.index(axis)
    out = set()
    for m in meshes:
        for f in m.faces:
            for v in m.verts[list(f['idx'])]:
                if abs(int(v[k]) - plane) <= 1 and abs(int(v[1]) - floor) <= 1: out.add(tuple(int(c) for c in v))
    return sorted(out)


def _ceilings_at(meshes, area, axis, plane, side, floor):
    """Flat ceiling faces of `area` (hub frame) touching the doorway plane on `side` (+1: beyond it, -1: before it):
    [(mesh index, face index, y)]; ceiling = above the floor by more than Spike (y < floor - 512 PSX)."""
    k = 'xyz'.index(axis)
    out = []
    for mi, m in enumerate(meshes):
        if m.area != area: continue
        for fi, f in enumerate(m.faces):
            P = m.verts[list(f['idx'])]
            if np.ptp(P[:, 1]) or len(f['idx']) != 4 or P[0, 1] > floor - 512: continue
            on = np.abs(P[:, k] - plane) <= 1
            if on.sum() != 2: continue
            if side * (P[~on, k].mean() - plane) <= 0: continue
            out.append((mi, fi, int(P[0, 1])))
    return out


def close_riser(meshes, door, a_idx, b_idx, objects=None):
    """The joined corridors' ceilings meet at different heights (select1's corridor is 896 high, select3's / select4's
    1024: GAME DATA), and no area draws the vertical face between them: a black strip above the doorway (Task 9,
    MEASURED). Add that face, on the higher side's ceiling mesh, one quad per ceiling face of the higher side that
    touches the doorway plane, textured as a strip of that face (its texture, its colours) and facing the higher side.
    Returns the number of quads added (0 when both ceilings are at one height). Hub-frame planes only: area A (select1)
    is not moved, so door['a_plane'] is in the hub frame."""
    axis, sign, plane, _floor = door['a_plane']
    k = 'xyz'.index(axis)
    a = _ceilings_at(meshes, a_idx, axis, plane, -sign, _floor)
    b = _ceilings_at(meshes, b_idx, axis, plane, sign, _floor)
    if not a or not b: return 0
    ya, yb = {y for *_, y in a}, {y for *_, y in b}
    if len(ya) != 1 or len(yb) != 1 or ya == yb: return 0
    ya, yb = ya.pop(), yb.pop()
    hi_faces, lo_y, hi_side = (b, ya, sign) if yb < ya else (a, yb, -sign)    # y down: the smaller y is higher
    added = 0
    for mi, fi, y in hi_faces:
        m = meshes[mi]; f = m.faces[fi]
        idx = list(f['idx']); P = m.verts[idx]
        on = [i for i in range(4) if abs(P[i, k] - plane) <= 1]
        off = [i for i in range(4) if i not in on]
        # pair each plane corner with the far corner along the doorway axis (same other coordinate)
        o = 2 - k if k != 1 else 0
        far = {i: min(off, key=lambda j: abs(P[j, o] - P[i, o])) for i in on}
        depth = abs(P[off[0], k] - plane)
        t = min(1.0, abs(lo_y - y) / depth) if depth else 0.0
        top = [m.verts[idx[i]] for i in on]
        bot = [np.array(v, dtype=m.verts.dtype) for v in top]
        for v in bot: v[1] = lo_y
        uv_top = [f['uv'][i] for i in on]
        uv_bot = [tuple(int(round(f['uv'][i][c] + (f['uv'][far[i]][c] - f['uv'][i][c]) * t)) for c in (0, 1))
                  for i in on]
        quad = [top[0], top[1], bot[0], bot[1]]
        # winding: the face must face the higher side (normal along hi_side * axis); flip as the ceiling faces do
        n = np.cross(np.asarray(quad[1], float) - quad[0], np.asarray(quad[2], float) - quad[0])
        fn = np.cross(np.asarray(P[1], float) - P[0], np.asarray(P[2], float) - P[0])   # ceiling: seen from below
        want_sign = np.sign(fn[1])                 # the ceiling's normal points to its viewer (+y = down) this way
        order = [0, 1, 2, 3] if np.sign(n[k]) == want_sign * hi_side else [1, 0, 3, 2]
        base = len(m.verts)
        m.verts = np.vstack([m.verts, np.array([quad[i] for i in order], dtype=m.verts.dtype)])
        uvs = [uv_top[0], uv_top[1], uv_bot[0], uv_bot[1]]
        cols = [f['vcol'][on[0]], f['vcol'][on[1]], f['vcol'][on[0]], f['vcol'][on[1]]]
        tc = [f['tcol'][on[0]], f['tcol'][on[1]], f['tcol'][on[0]], f['tcol'][on[1]]] if 'tcol' in f else None
        nf = dict(f, idx=tuple(base + i for i in range(4)), uv=[uvs[i] for i in order], vcol=[cols[i] for i in order])
        if tc is not None: nf['tcol'] = [tc[i] for i in order]
        m.faces = m.faces + [nf]
        if m.frames is not None:
            raise ValueError('close_riser: an animated ceiling mesh')
        if objects is not None:            # the placement's object (same order as the placement meshes) gets it too
            ob = objects[mi]
            if tuple(ob.pos) != tuple(m.pos): raise ValueError('close_riser: object / mesh order differs')
            om = ob.model
            om.verts = np.vstack([om.verts, m.verts[base:] - np.array(m.pos, dtype=m.verts.dtype)])
            om.faces = om.faces + [dict(nf, idx=tuple(len(om.verts) - 4 + i for i in range(4)))]
        added += 1
    return added


def cut_beyond(m, axis, sign, plane, pos=(0, 0, 0)):
    """Mesh m without the faces lying entirely on or beyond the doorway plane (sign * coordinate >= sign * plane,
    of verts + pos): the painted backdrop a corridor end shows of the next room (select1) and the flat white wall that
    closes a corridor end (select3 model 35, select4: the light the area change fades into), both replaced by the
    joined room. Unused vertices are dropped (indices remapped); frames follow."""
    k = 'xyz'.index(axis)
    w = m.verts[:, k] + pos[k]
    keep = [f for f in m.faces if not (sign * w[list(f['idx'])] >= sign * plane).all()]
    if len(keep) == len(m.faces): return m
    used = sorted({i for f in keep for i in f['idx']})
    remap = {o: n for n, o in enumerate(used)}
    faces = [dict(f, idx=tuple(remap[i] for i in f['idx'])) for f in keep]
    frames = m.frames[:, used] if m.frames is not None else None
    return Mesh(verts=m.verts[used], faces=faces, model=m.model, kind=m.kind, pos=m.pos, frames=frames, area=m.area)


def _rekey(faces, n):
    """Faces with their CLUT key made unique per area (areas reuse the same VRAM spots): clut | n << 16 for n > 0."""
    if not n: return faces
    return [dict(f, clut=f['clut'] | n << 16) if f.get('tex') else f for f in faces]


def read_areas(disc, name, cfg):
    """A level of several areas (cfg 'areas', 'doors', 'start_area'), each read as a level piece of its own and placed
    in the hub frame (place_points). Backdrops beyond a doorway are cut (cut_beyond); empty terrain meshes (no drawn
    cell: the station's floors are models) are left out. Texture keys of area n > 0: (tpage, clut | n << 16)."""
    meshes, objects, movers, texanims, textures, areas = [], [], [], [], {}, []
    for n, a in enumerate(cfg['areas']):
        d = disc.entry(a['entry'])
        if words(d, a['table'], 1)[0] != a['block']: raise ValueError('level block not where expected: wrong disc?')
        loc, ground = parse_block(d, a['block'])
        objs, mvs, tas = parse_scenery(d, a['block'], loc, ground)
        if not any(m.faces for m in loc if m.kind == 'terrain'):
            # no drawn terrain (the station's floors are models): is_solid's decal test (flat on the terrain) does not
            # apply. GUESS: plain models are solid, except see-through ones (every face semi-transparent) that are not
            # flat: the glass floor strips of select3 (model 36, all faces at one y) are walked on, so they stay solid;
            # the glass doors of select1's corridors (models 22-25) and the doorway panels are not solid
            for o in objs:
                see = all(f['cmd'] & 2 for f in o.model.faces)
                o.solid = o.model.kind == 'static' and (not see or int(np.ptp(o.model.verts[:, 1])) == 0)
        cuts = [door[s + '_plane'] for door in cfg['doors'] for s in ('a', 'b') if door[s] == a['name']]
        for axis, sign, plane, _floor in cuts:
            loc = [cut_beyond(m, axis, sign, plane) for m in loc]
            for o in objs: o.model = cut_beyond(o.model, axis, sign, plane, o.pos)
        vram = np.zeros((512, 1024), np.uint16)
        for e in a['tex']: tim_stream(disc.entry(e), vram)
        ta = block_list(d, a['block'], 0x20)
        for x, y, w, h, bx, by in (texanim_init_copies(d, ta) if ta is not None else []):
            vram[by:by + h, bx:bx + w] = vram[y:y + h, x:x + w].copy()          # EXE 0x80069168: MoveImage at load
        keys = sorted({(f['tpage'], f['clut']) for m in loc for f in m.faces if f['tex']})
        textures.update({(tp, cl | n << 16 if n else cl): sample_page(vram, tp, cl) for tp, cl in keys})
        turn, off = a['turn'], a['offset']
        for m in loc:
            if m.kind == 'terrain' and not m.faces: continue
            meshes.append(Mesh(verts=place_points(m.verts, turn, off), faces=_rekey(m.faces, n), model=m.model,
                               kind=m.kind, pos=tuple(int(c) for c in place_points(np.array(m.pos), turn, off)),
                               frames=place_points(m.frames, turn, off) if m.frames is not None else None, area=n))
        for mv in mvs:
            if mv.kind == 'rotate' and mv.params['axis'] != 'y' and turn % 4:
                raise ValueError('a turned area with an x/z rotate mover: the pre-turned model would be wrong')
        for o in objs:
            pos = tuple(int(c) for c in place_points(np.array(o.pos), turn, off))
            m = o.model
            model = Mesh(verts=place_points(m.verts, turn, (0, 0, 0)), faces=_rekey(m.faces, n), model=m.model,
                         kind=m.kind, pos=pos, area=n,
                         frames=place_points(m.frames, turn, (0, 0, 0)) if m.frames is not None else None)
            # rot stays: a quarter turn about y commutes with the y turns of rings (the station has no x/z movers)
            objects.append(SceneObject(model, pos, o.rot, o.solid, None if o.mover is None else o.mover + len(movers)))
        movers += mvs
        texanims += [TexAnim((ta.key[0], ta.key[1] | n << 16 if n else ta.key[1]), ta.kind, ta.params) for ta in tas]
        start = tuple(int(c) for c in place_points(np.array(struct.unpack_from('<3i', d, a['start'])), turn, off))
        areas.append(dict(name=a['name'], entry=a['entry'], turn=turn, offset=off, ground=ground, start=start))
    names = [x['name'] for x in areas]
    for door in cfg['doors']:
        close_riser(meshes, door, names.index(door['a']), names.index(door['b']), objects)
    first = [x for x in areas if x['name'] == cfg['start_area']][0]
    return Level(name=name, meshes=meshes, textures=textures, objects=objects, movers=movers, texanims=texanims,
                 ground=first['ground'] if not first['turn'] and first['offset'] == (0, 0, 0) else None,
                 start=first['start'], areas=areas)
