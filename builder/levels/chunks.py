"""Ape Escape level -> chunked static models for Garry's Mod (Task 3 of the levels plan; the dev level notes (private; players: README.md "Levels") "Chunks").

export_chunks(level, out_dir) writes, from a decoded Level (builder/levels/leveldata.py):
    out_dir/src/<model>.qc, <model>_ref.smd, <model>_phys.smd (collision, solid models only), src/materials/*.tga
    out_dir/materials/ae/<map>/<mat>.vtf + .vmt (build.convert_materials, VMTs then rewritten for levels)
and returns one ChunkJob per prop to place: 'world' chunks (terrain + the non-moving scenery, origin 0, in world
coordinates) and 'object' jobs (one per placement that moves, turns to the camera or is the sky; origin = placement,
model-local vertices, several jobs may share one model). Models are named ae/<map>/<model>.mdl, materials
ae/<map>/<mat>. compile_chunks() runs studiomdl on them (a temp / work folder, never the GMod install).

Conventions (builder/apeexport.py write_ref): GMod = C . PSX x SCALE with C = [[1,0,0],[0,0,1],[0,-1,0]]; PSX winding
is clockwise, SMD counter-clockwise; studiomdl turns a $staticprop by +90 deg yaw, so the SMDs are written pre-turned by
STATIC_TURN^-1 (builder/gadgetmodels.py, MEASURED 2026-12-09) and the compiled model holds the GMod coordinates.
Every number below carries its origin tag (MEASURED = tools/studiomdl runs 2026-12-11, the dev level notes (private; players: README.md "Levels") "Chunks").
"""
import math, os, warnings
from dataclasses import dataclass, field
import numpy as np

from builder.apeexport import C, write_tga
from builder.gadgetmodels import STATIC_TURN
from builder.levels.leveldata import DECAL_TOL

SCALE = 0.25                 # PSX units -> GMod units (project convention, builder/apeexport.py export(scale=0.25))
TI = np.round(np.linalg.inv(STATIC_TURN))

# How the PS1 per-vertex shading is carried (the dev level notes (private; players: README.md "Levels") "Shading": PROVISIONAL, the user to confirm):
#   'baked': every face gets its own patch in the model's atlas: texel x vertex colour / 128 (the PSX GPU
#            modulation), interpolated across the face like the PSX gouraud; drawn UnlitGeneric.
#   'tint':  one material per texture, tinted by the mean vertex colour of all its faces ($color2); no gradients.
SHADINGS = ('baked', 'tint')
SHADING = 'baked'

# Limits. MEASURED with tools/studiomdl (2026-12-11, scratch tests): "Too many verts in model (90000 verts,
# MAXSTUDIOVERTS==65536)"; "Too many materials used, max 64"; without $maxconvexpieces more than 40 convex pieces give
# "COSTLY COLLISION MODEL!!!! (100 parts - 40 allowed)" and ONE convex hull of everything; with $maxconvexpieces 4000
# a 2000-piece model compiled. The values below keep a margin (CHOICE).
MAX_TRIS = 10000             # 3 SMD vertices per triangle at worst: 30000 < 65536
MAX_MATERIALS = 32           # < 64
MAX_CONVEX = 1024            # < 2000; written as $maxconvexpieces
CHUNK = 4096                 # PSX units per world-chunk grid square (1024 GMod units = vbsp's default -blocksize,
                             # PUBLIC INFO vbsp help text). CHOICE; a square over the limits is cut further.
ATLAS = 1024                 # largest atlas side (CHOICE; Source textures go to 4096, PUBLIC INFO)

# Collision (GUESS: the game collides with its height map / wall grid, not these meshes: the dev level notes (private; players: README.md "Levels") "Scene
# objects"). Every convex piece is written with its own normal: studiomdl joins triangles that share a position AND
# normal into one convex piece (MEASURED: two boxes sharing a face = 1 piece; with different normals = 2).
FLAT_TOL = 0.25              # GMod units (1 PSX unit): a face is one piece if its hull leaves the surface by <= this
TERRAIN_DEPTH = 64.0         # GMod units the terrain pieces reach below their lowest point (GUESS)
SLAB = 4.0                   # GMod units thickness of a scenery face's piece, inward (GUESS)
EPS_AREA = 1e-3              # GMod units^2: smaller faces get no piece

# Ground patches (leveldata.is_solid's "decals": every vertex on the height map; Fossil Field placements 34, 35, 51,
# the dinosaur footprints) are NOT drawn over the terrain: the terrain has holes there (cell word bit 0 clear under
# each of them, GAME DATA) and the patch fills the hole. So they are not lifted (MEASURED in the shading preview: a lift
# showed the sky through the hole's edge) and, with GROUND_PATCH_SOLID, they get ground collision like the terrain
# (else Spike would fall through the hole), although Task 2 marks them solid=False.
GROUND_PATCH_SOLID = True
UNTEX = 32                   # texels between the corners of an untextured gouraud face (GUESS; 8 showed bands on
                             # the sky dome in the shading preview)
TINT_STEP = 8                # tint colours rounded to this (CHOICE: fewer materials for scrolling textures)
NOCULL = True                # GUESS: the preview draws both sides and matches the research copy; the level face
                             # drawer's back-face test (NCLIP at 0x8001A65C, EXE) is not traced
SURFACEPROP = 'dirt'         # GUESS
# UV convention (UV_EDGE): a corner's PSX texel coordinate u is the texel's EDGE (SMD u = u / width), not its centre
# as in apeexport.write_ref (+0.5). The PSX GPU interpolates u from the corner values and reads texel floor(u), and does
# not draw a polygon's right / bottom edge (PUBLIC INFO, PSX GPU docs), so a face over u 0..63 shows texels 0..62; with
# point sampling Source then reads the same texels. This matters on a level, where neighbouring faces tile one texture
# (terrain tiles, the footprint patches); the reference preview (levelpreview) uses the same convention.
CLASS_TAG = {'opaque': 'o', 'add': 'a', 'half': 'h', 'sub': 's'}


@dataclass
class ChunkJob:
    name: str                          # unique per job ('w00'.., 'obj_p47')
    qc: str                            # path of the QC (shared by object jobs of the same model)
    kind: str                          # 'world' | 'object'
    origin: tuple                      # GMod units
    angles: tuple                      # (pitch, yaw, roll) degrees
    model: str = ''                    # 'ae/<map>/<model>.mdl'
    role: str = 'world'                # 'world', or the object's kind: 'static' (with a mover), 'billboard', 'ring', 'sky'
    placement: int = None              # Level.objects index (objects)
    mover: int = None                  # Level.movers index
    solid: bool = False                # has a collision model
    tris: int = 0
    convex: int = 0                    # convex collision pieces
    materials: list = field(default_factory=list)       # 'ae/<map>/<mat>'
    texanims: dict = field(default_factory=dict)        # Level.texanims index -> ['ae/<map>/<mat>'] (Task 5 scrolls)


@dataclass
class Face:
    p: np.ndarray                      # (n, 3) GMod units, model space
    uv: list                           # PSX texel coords per corner, or None (untextured)
    key: tuple                         # (tpage, clut) or None
    vcol: list                         # (r, g, b) per corner (GAME DATA, leveldata 'vcol')
    cls: str                           # 'opaque' | 'add' | 'half' | 'sub'
    quarter: bool                      # PSX mode 3: B + F / 4
    raw: bool                          # command bit 0: texture drawn as is
    terrain: bool
    solid: bool
    anim: int = None                   # Level.texanims index
    anchor: tuple = (0.0, 0.0)         # PSX (x, z) centre of the face's box: places it in a chunk (both quads of a
                                       # terrain cell have the cell's box, so a cell stays in one chunk)


def tris_of(n): return [(0, 1, 2)] + ([(1, 3, 2)] if n == 4 else [])
def ring_of(n): return [0, 1, 3, 2] if n == 4 else [0, 1, 2]


def gm(v):
    """PSX units (..., 3) -> GMod units: C . v x SCALE (exact: C is a signed permutation, SCALE a power of two)."""
    return (np.asarray(v, np.float64) @ C.T) * SCALE


def blend_of(f):
    """(class, quarter) of a face. PSX semi-transparency (command bit 1) mode = tpage bits 5-6: 0 = B/2 + F/2,
    1 = B + F, 2 = B - F, 3 = B + F/4 (PUBLIC INFO, PSX GPU docs). Untextured semi faces: mode 0 (GUESS)."""
    if not f['cmd'] & 2: return 'opaque', False
    mode = (f['tpage'] >> 5) & 3 if f['tex'] else 0
    return {0: 'half', 1: 'add', 2: 'sub', 3: 'add'}[mode], mode == 3


def role(o):
    """'world' for scenery merged into the world chunks, else the object's kind (it gets its own 'object' job)."""
    k = o.model.kind
    if o.mover is not None or k in ('billboard', 'ring', 'sky'): return k
    return 'world'


def sky_hidden(P, eye_ys):
    """True when vanilla never draws this sky face. The level drawers split a quad into (v0 v1 v2) and (v3 v1 v2),
    NCLIP each and skip the face when both are back-facing (EXE: 0x800191D8, state 3 at 0x8001948C -> 0x800197B8).
    A sky model is drawn round the camera (kinds 4 / 5, EXE 0x80017094: x / z of the eye = the placement's; kind 4
    keeps world y), so the eye is (0, y, 0) in model space; the test is linear in y, so a face back-facing from every
    y in eye_ys (the level's lowest / highest points and 0) is hidden from every eye. Stadium Attack model 110 (a
    grey additive quad, b2 0x0C = abr 1) is such a face: MEASURED absent in the research copy (s10, camera turned to
    +z), while GMod drew it ($nocull) as the grey noise panel."""
    P = np.asarray(P, np.float64)                      # the face's corners, model space
    tris = [((0, 1, 2), 1)] + ([((3, 1, 2), -1)] if len(P) == 4 else [])
    for y in eye_ys:
        eye = np.array([0.0, y, 0.0])
        for (a, b, c), s in tris:
            if s * np.dot(np.cross(P[b] - P[a], P[c] - P[a]), P[a] - eye) > 0: return False
    return True


def level_eye_ys(level):
    """(lowest y, highest y, 0) of the level's own geometry (terrain + non-sky placements), PSX units."""
    ys = [0.0]
    for m in level.meshes:
        v = np.asarray(m.verts)
        if m.kind == 'terrain' and len(v): ys += [float(v[:, 1].min()), float(v[:, 1].max())]
    for o in level.objects:
        if o.model.kind != 'sky' and len(o.model.verts):
            v = np.asarray(o.model.verts)[:, 1] + o.pos[1]; ys += [float(v.min()), float(v.max())]
    return (min(ys), max(ys), 0.0)


def back_from_all(P, eyes):
    """True when the face P (corners, PSX) is back-facing from every point of eyes (N, 3) by the drawers' NCLIP rule
    (both halves of a quad, as sky_hidden)."""
    P = np.asarray(P, np.float64)
    tris = [((0, 1, 2), 1)] + ([((3, 1, 2), -1)] if len(P) == 4 else [])
    for (a, b, c), s in tris:
        if (s * ((P[a] - eyes) @ np.cross(P[b] - P[a], P[c] - P[a])) > 0).any(): return False
    return True


TURN_STEPS = 24   # a y-turning mover is checked at this many angles (CHOICE)


def never_seen(level, o):
    """Indices of o's faces vanilla never draws for a player in the level: back-facing (every level face drawer
    NCLIPs and skips back faces, EXE 0x8001A414's 8 handlers) from every level.view_points point, at every angle of a
    y-turning mover. Other movers keep every face.
    s10: Fossil Field's turning ring (model 8) has 5 see-through blue panels facing the level's outside: GMod drew
    their backs ($nocull) as blue blocks in the sky (user screenshots ae_fossil_field0000/0001)."""
    eyes = getattr(level, 'view_points', None)
    k = o.model.kind
    # CHOICE (s10): only turning backdrops (kind 'ring') for now. The same test would also drop Stadium faces
    # (placements 120/121 model 112 faces 7 13 15, 125 model 114 and 130 model 117 faces 8 9): not checked in vanilla.
    if eyes is None or o.solid or k != 'ring': return set()   # solid: the faces are its collision too
    V = np.asarray(o.model.verts, np.float64)
    pos = np.asarray(o.pos, np.float64)
    if o.mover is None: angles = [0.0]
    else:
        mv = level.movers[o.mover]
        if mv.kind != 'rotate' or mv.params.get('axis') != 'y': return set()
        angles = [2 * math.pi * i / TURN_STEPS for i in range(TURN_STEPS)]
        # A y-turning backdrop that rings the level (Fossil Field model 8, inner radius 6877): players stay inside
        # it, so only the view points inside its inner circle count (the floor walk leaks over the rim walls to the
        # level's corners, radius 7240, where the panels' fronts would show).
        r_in = float(np.min(np.hypot(V[:, 0], V[:, 2])))
        inside = np.hypot(eyes[:, 0] - pos[0], eyes[:, 2] - pos[2]) < r_in
        if inside.mean() > 0.5: eyes = eyes[inside]
    out = set(range(len(o.model.faces)))
    for a in angles:
        c, sn = math.cos(a), math.sin(a)
        W = V @ np.array([[c, 0, sn], [0, 1, 0], [-sn, 0, c]]).T + pos
        out = {i for i in out if back_from_all(W[list(o.model.faces[i]['idx'])], eyes)}
        if not out: break
    return out


def is_ground_patch(o, ground):
    if o.solid or o.model.kind != 'static' or ground is None: return False
    w = o.model.verts + np.asarray(o.pos)
    return all(abs(ground.height(x, z) - y) <= DECAL_TOL for x, y, z in w)


def make_faces(verts, faces, anims, terrain=False, solid=False, rects=None):
    out = []
    for f in faces:
        P = np.asarray(verts)[list(f['idx'])]
        cls, quarter = blend_of(f)
        key = (f['tpage'], f['clut']) if f['tex'] else None
        anim = anims.get(key) if key else None
        if anim is not None:
            u0, v0, w, h = rects[anim]
            us, vs = [p[0] for p in f['uv']], [p[1] for p in f['uv']]
            if min(us) >= u0 + w or max(us) < u0 or min(vs) >= v0 + h or max(vs) < v0: anim = None    # other area
            elif min(us) < u0 or max(us) >= u0 + w or min(vs) < v0 or max(vs) >= v0 + h:
                warnings.warn('face crosses the edge of scrolling texture %d: clamped to it' % anim)
        out.append(Face(gm(P), list(f['uv']) if f['tex'] else None, key, [tuple(c[:3]) for c in f['vcol']], cls,
                        quarter, bool(f['cmd'] & 1) and f['tex'], terrain, solid, anim,
                        ((float(P[:, 0].min()) + float(P[:, 0].max())) / 2, (float(P[:, 2].min()) + float(P[:, 2].max())) / 2)))
    return out


# ---------------- collision ----------------
def _area(P):
    return sum(np.linalg.norm(np.cross(P[b] - P[a], P[c] - P[a])) / 2 for a, b, c in tris_of(len(P)))


def _cap_ok(P):
    """True when the hull of the face's points has the face itself as its top (z up): every point lies on or below
    the plane of each of its triangles (within FLAT_TOL)."""
    for t in tris_of(len(P)):
        a, b, c = P[list(t)]
        n = np.cross(b - a, c - a)
        if abs(n[2]) < 1e-9: return False
        for q in P:   # height of q above the plane at q's x, y
            if q[2] - (a[2] - (n[0] * (q[0] - a[0]) + n[1] * (q[1] - a[1])) / n[2]) > FLAT_TOL: return False
    return True


def _planar_convex(P, n):
    if abs(np.dot(P[3] - P[0], n)) > FLAT_TOL: return False
    R = P[ring_of(4)]
    s = [np.dot(np.cross(R[(k + 1) % 4] - R[k], R[(k + 2) % 4] - R[(k + 1) % 4]), n) for k in range(4)]
    return all(x > 0 for x in s) or all(x < 0 for x in s)


def _tri_normal(P, t):
    a, b, c = P[list(t)]
    n = -np.cross(b - a, c - a)               # PSX winding is clockwise: outward = -(b - a) x (c - a) (C keeps it)
    return n / max(np.linalg.norm(n), 1e-12)


def pieces(f):
    """Convex collision pieces of a face: [(top points, bottom points)] GMod units. Terrain: prisms straight down;
    scenery: slabs SLAB thick, inward."""
    if not f.solid: return []
    P = f.p
    if _area(P) < EPS_AREA: return []
    if f.terrain:
        parts = [P] if len(P) == 3 or _cap_ok(P) else [P[list(t)] for t in tris_of(len(P))]
        out = []
        for Q in parts:
            if abs(np.cross(Q[1] - Q[0], Q[2] - Q[0])[2]) < 1e-6: continue      # vertical: no area seen from above
            B = Q.copy(); B[:, 2] = Q[:, 2].min() - TERRAIN_DEPTH
            out.append((Q, B))
        return out
    n = sum(_tri_normal(P, t) for t in tris_of(len(P))); n /= max(np.linalg.norm(n), 1e-12)
    if len(P) == 4 and _planar_convex(P, n): return [(P, P - n * SLAB)]
    return [(P[list(t)], P[list(t)] - _tri_normal(P, t) * SLAB) for t in tris_of(len(P))
            if _area(P[list(t)]) >= EPS_AREA]


def piece_normal(i):
    """Unit normal no other piece of the model has (a Fibonacci sphere of 4096 points, ~3 deg apart)."""
    if i >= 4096: raise ValueError('more than 4096 collision pieces in one model')
    z = 1 - (2 * i + 1) / 4096; r = math.sqrt(1 - z * z); a = i * math.pi * (3 - math.sqrt(5))
    return np.array([r * math.cos(a), r * math.sin(a), z])


# ---------------- materials ----------------
class Registry:
    """Level-wide materials (tints, scrolling textures, swatches) + the per-model atlases, written once at the end."""
    def __init__(self, level, shading):
        self.level, self.shading, self.mats = level, shading, {}
        self.tints, self.anim_groups, self.swatch = {}, {}, {}
        self.anim_faces = {}           # (anim, cls, quarter, quant colour) -> faces (the gradient ramp, anim_ramp)

    def prepare(self, faces):
        acc = {}
        for f in faces:
            if f.anim is not None:
                q = quant(face_mean(f))
                g = self.anim_groups.setdefault((f.anim, f.cls, f.quarter), [])
                if q not in g: g.append(q)
                self.anim_faces.setdefault((f.anim, f.cls, f.quarter, q), []).append(f)
            elif f.key is not None:
                a = acc.setdefault((f.key, f.cls, f.quarter), []); a += [(128, 128, 128)] * len(f.vcol) if f.raw else f.vcol
            else:
                s = self.swatch.setdefault((f.cls, f.quarter), [])
                c = tuple(int(round(x)) for x in face_mean(f))
                if c not in s: s.append(c)
        self.tints = {k: tuple(np.mean(v, 0)) for k, v in acc.items()}
        for k, s in self.swatch.items():
            if len(s) > 256: raise ValueError('more than 256 untextured colours')


def face_mean(f):
    return np.mean([(128, 128, 128)] * len(f.vcol) if f.raw else f.vcol, 0)


def quant(c): return tuple(int(TINT_STEP * round(x / TINT_STEP)) for x in c)


def pow2(n):
    p = 1
    while p < n: p *= 2
    return p


def adjust(rgba, cls, quarter):
    """Semi-transparency carried into the texture (PSX GPU modes, PUBLIC INFO): add = $additive (mode 3: texel / 4);
    half = $translucent at alpha 128; sub (B - F) = black at alpha = brightest channel, $translucent (GUESS: the
    closest standard blend; Source has no subtract)."""
    out = rgba.copy()
    seen = rgba[..., 3] > 0
    if cls == 'add' and quarter: out[..., :3] = (rgba[..., :3].astype(np.int32) // 4).astype(np.uint8)
    if cls == 'half': out[..., 3] = np.where(seen, 128, 0)
    if cls == 'sub':
        out[..., 3] = np.where(seen, rgba[..., :3].max(-1), 0); out[..., :3] = 0
    return out


def bake(base, origin, luv, vcol, raw):
    """base (h, w, 4) texels whose [0, 0] is local texel `origin`; corners at local texel coords luv with colours vcol.
    Returns texel x colour / 128 (clamped), the colour interpolated in texture space per PSX triangle (v0 v1 v2 /
    v1 v3 v2), extrapolated outside it like builder/gadgetmodels.modulate; raw faces keep the texels."""
    if raw: return base.copy()
    cols = np.asarray(vcol, float)
    h, w = base.shape[:2]
    if (cols == cols[0]).all(): shade = np.broadcast_to(cols[0], (h, w, 3))
    else:
        gy, gx = np.mgrid[0:h, 0:w]
        p = np.stack([gx + origin[0] + 0.5, gy + origin[1] + 0.5], -1).reshape(-1, 2)
        V = np.asarray(luv, float)                     # corners on texel EDGES (UV_EDGE), texels at centres
        best = np.full(len(p), np.inf); shade = np.tile(cols.mean(0), (len(p), 1))
        for t in tris_of(len(V)):
            a, b, c = V[list(t)]
            M = np.array([[b[0] - a[0], c[0] - a[0]], [b[1] - a[1], c[1] - a[1]]])
            if abs(np.linalg.det(M)) < 1e-9: continue
            l = (p - a) @ np.linalg.inv(M).T
            wts = np.stack([1 - l[:, 0] - l[:, 1], l[:, 0], l[:, 1]], 1)
            out = -np.minimum(wts.min(1), 0)
            better = out < best
            shade[better] = wts[better] @ cols[list(t)]; best[better] = out[better]
        shade = shade.reshape(h, w, 3)
    res = base.copy()
    res[..., :3] = np.clip(np.round(base[..., :3] * np.clip(shade, 0, 255) / 128.0), 0, 255).astype(np.uint8)
    return res


def patch_of(f):
    """(local corner uv, origin, size w x h) of a face's atlas patch: its UV box + 1 border texel."""
    if f.uv is not None: luv = [tuple(x) for x in f.uv]
    else:
        s = 1 if len(set(f.vcol)) == 1 else UNTEX + 1    # UNTEX texels between the corners (UV_EDGE)
        luv = [(0, 0), (s - 1, 0), (0, s - 1), (s - 1, s - 1)][:len(f.vcol)]
    us, vs = [x[0] for x in luv], [x[1] for x in luv]
    return luv, (min(us) - 1, min(vs) - 1), (max(us) - min(us) + 3, max(vs) - min(vs) + 3)


def pack(sizes):
    """Shelf packing, tallest first (ties: input order). -> ([(page, x, y)], [(W, H)] per page)."""
    if not sizes: return [], []
    area = sum(w * h for w, h in sizes)
    W = min(ATLAS, max(pow2(max(w for w, _ in sizes)), pow2(int(math.sqrt(area * 1.3)) + 1)))
    order = sorted(range(len(sizes)), key=lambda i: (-sizes[i][1], i))
    pos, pages = [None] * len(sizes), []
    page, x, y, shelf = 0, 0, 0, 0
    used = [0]
    for i in order:
        w, h = sizes[i]
        if x + w > W: x, y, shelf = 0, y + shelf, 0
        if y + h > ATLAS: page, x, y, shelf = page + 1, 0, 0, 0; used.append(0)
        pos[i] = (page, x, y); x += w; shelf = max(shelf, h); used[page] = max(used[page], y + h)
    return pos, [(W, pow2(u)) for u in used]


def layout(faces, name, reg):
    """Material + SMD uvs for every face of one model. -> (per face (material, [(u, v)] per corner), {mat: spec})."""
    lv, mp = reg.level, reg.level.name
    out, specs = [None] * len(faces), {}
    baked = []
    for i, f in enumerate(faces):
        if f.anim is not None:
            q = quant(face_mean(f)); k = (f.anim, f.cls, f.quarter)
            m = 'anim%d_%s%d' % (f.anim, CLASS_TAG[f.cls], reg.anim_groups[k].index(q))
            ta = lv.texanims[f.anim]
            u0, v0, w, h = ta.params['rect']
            # scroll: the rect alone (a v scroll wraps in it). flip: the frames stacked down in tick order, frame k at
            # rows k*h..; the faces map onto frame 0 and Lua moves v by k*h/H (the dev level notes (private; players: README.md "Levels") "Texture animations
            # in GMod").
            frames = [fr for _, fr in ta.params['frames']] if ta.kind == 'flip' else None
            W, H = pow2(w), pow2(h * len(frames) if frames else h)
            if ta.kind != 'flip' and (W, H) != (w, h):
                warnings.warn('scrolling texture %d is %dx%d: padded, its wrap will show' % (f.anim, w, h))
            uv = [((min(max(u, u0), u0 + w) - u0) / W, 1 - (min(max(v, v0), v0 + h) - v0) / H) for u, v in f.uv]
            specs[m] = dict(kind='rect', key=f.key, rect=(u0, v0, w, h), size=(W, H), cls=f.cls, quarter=f.quarter,
                            color=q, anim=f.anim, frames=frames, anim_kind=ta.kind)
            out[i] = (m, uv)
        elif reg.shading == 'tint' and f.key is not None:
            m = 't%02x_%04x_%s' % (f.key[0], f.key[1], CLASS_TAG[f.cls] + ('q' if f.quarter else ''))
            specs[m] = dict(kind='page', key=f.key, cls=f.cls, quarter=f.quarter,
                            color=reg.tints[(f.key, f.cls, f.quarter)])
            out[i] = (m, [(u / 256, 1 - v / 256) for u, v in f.uv])
        elif reg.shading == 'tint':
            m = 'swatch_%s' % (CLASS_TAG[f.cls] + ('q' if f.quarter else ''))
            cells = reg.swatch[(f.cls, f.quarter)]
            ci = cells.index(tuple(int(round(x)) for x in face_mean(f)))
            specs[m] = dict(kind='swatch', cells=cells, cls=f.cls, quarter=f.quarter)
            out[i] = (m, [(((ci % 16) * 16 + 8) / 256, 1 - ((ci // 16) * 16 + 8) / 256)] * len(f.vcol))
        else: baked.append(i)
    # baked: one atlas set per blend class; identical patches (same texture, uvs, colours) are stored once
    for cls in ('opaque', 'add', 'half', 'sub'):
        idx = [i for i in baked if faces[i].cls == cls]
        uniq, which = {}, []
        for i in idx:
            f = faces[i]
            k = (f.key, tuple(map(tuple, f.uv)) if f.uv else len(f.vcol), tuple(f.vcol), f.raw, f.quarter)
            which.append(uniq.setdefault(k, len(uniq)))
        reps = {}
        for i, u in zip(idx, which): reps.setdefault(u, i)
        P = {u: patch_of(faces[i]) for u, i in reps.items()}
        pos, pages = pack([P[u][2] for u in range(len(uniq))])
        for pg, (W, H) in enumerate(pages):
            m = '%s_%s%d' % (name, CLASS_TAG[cls], pg)
            specs[m] = dict(kind='atlas', size=(W, H), cls=cls, patches=[])
        for u in range(len(uniq)):
            pg, x, y = pos[u]
            f = faces[reps[u]]
            specs['%s_%s%d' % (name, CLASS_TAG[cls], pg)]['patches'].append((f, P[u], x, y))
        for i, u in zip(idx, which):
            pg, x, y = pos[u]
            m = '%s_%s%d' % (name, CLASS_TAG[cls], pg); W, H = pages[pg]
            luv, org, _ = P[u]
            # this face's own corners (a shared patch has the same uvs, so the same texel positions)
            luv = patch_of(faces[i])[0]
            out[i] = (m, [((x + lu - org[0]) / W, 1 - (y + lv_ - org[1]) / H) for lu, lv_ in luv])
    return out, specs


def frame_key(key, fu):
    """Texture key holding a flip frame at page u `fu`: a frame left / right of the page (u < 0 or >= 256: Stadium
    Attack's water, GAME DATA) lies in the neighbouring texture page (4-bit page = 64 VRAM halfwords = 256 texels;
    leveldata.read_level samples those pages too)."""
    tp, clut = key
    off = fu // 256
    return key if off == 0 else ((tp & ~15) | ((tp + off) & 15), clut)


def render_spec(spec, textures):
    """The RGBA image of a material spec."""
    k = spec['kind']
    if k == 'page': img = textures[spec['key']]
    elif k == 'rect':
        u0, v0, w, h = spec['rect']; W, H = spec['size']
        img = np.zeros((H, W, 4), np.uint8)
        for k, (fu, fv) in enumerate(spec.get('frames') or [(u0, v0)]):
            img[k * h:(k + 1) * h, :w] = textures[frame_key(spec['key'], fu)][fv:fv + h, fu % 256:fu % 256 + w]
    elif k == 'swatch':
        img = np.zeros((256, 256, 4), np.uint8)
        for i, c in enumerate(spec['cells']): img[(i // 16) * 16:(i // 16) * 16 + 16, (i % 16) * 16:(i % 16) * 16 + 16] = (*c, 255)
        return adjust(img, spec['cls'], spec['quarter'])
    else:
        W, H = spec['size']
        img = np.zeros((H, W, 4), np.uint8)
        for f, (luv, org, (w, h)), x, y in spec['patches']:
            if f.uv is not None:
                src = textures[f.key]
                # the border repeats the face's own edge texels (a zero-width UV still finds its texel)
                us, vs = [q[0] for q in luv], [q[1] for q in luv]
                rows = np.clip(np.arange(org[1], org[1] + h), min(vs), max(vs))
                cols = np.clip(np.arange(org[0], org[0] + w), min(us), max(us))
                base = src[rows][:, cols]
            else:
                base = np.zeros((h, w, 4), np.uint8); base[..., :3] = 128; base[..., 3] = 255
            img[y:y + h, x:x + w] = adjust(bake(base, org, luv, f.vcol, f.raw), f.cls, f.quarter)
        return img
    return adjust(img, spec['cls'], spec['quarter'])


# Texture animations keep the PS1 gouraud shading along v (levels Task 7, MEASURED in game 2026-12-11: with only the
# faces' mean colour as $color2 the tower flames, 108 -> 0 from base to tip, showed as a dim pink cone and the smoke
# lost its fade). The faces' vertex colours run along the texture's v (flames: v 255 -> 108, v 192 -> 0, GAME DATA),
# so a ramp texture over the rect's rows, mapped with the faces' own UVs and NOT scrolled, carries them:
# UnlitGeneric $detail, $detailblendmode 0 (mod2x: base x detail x 2), so a ramp texel = colour / 256 (PSX colour /
# 128, halved). $detailtexturetransform is set so the scroll ($basetexturetransform) does not move it (Source 2013
# vertexlitgeneric_dx9_helper: without it the detail follows the base transform; PUBLIC INFO). GUESS: the colour
# varies only with v (true for Fossil Field's flames and smoke; a face whose colours vary along u gets their mean).
ANIM_RAMP = True
RAMP_W = 4


def anim_ramp(faces, rect, H):
    """(H, RAMP_W, 4) uint8 ramp for one texture-animation material: row r = the mean over its faces of the vertex
    colour interpolated at rect row r (corner rows from the faces' PSX uvs), / 256 for mod2x."""
    u0, v0, w, h = rect
    rows = np.arange(h, dtype=np.float64) + 0.5
    acc = np.zeros((h, 3))
    for f in faces:
        cols = [(128, 128, 128)] * len(f.vcol) if f.raw else f.vcol
        vs = {}
        for (u, v), c in zip(f.uv, cols): vs.setdefault(min(max(v - v0, 0), h), []).append(c)
        ks = sorted(vs)
        cs = np.array([np.mean(vs[k], 0) for k in ks], np.float64)
        acc += np.stack([np.interp(rows, ks, cs[:, i]) for i in range(3)], 1)
    acc /= max(1, len(faces))
    img = np.zeros((H, RAMP_W, 4), np.uint8); img[..., 3] = 255
    img[:h, :, :3] = np.clip(np.round(acc / 256.0 * 255.0), 0, 255).astype(np.uint8)[:, None, :]
    img[h:, :, :3] = img[h - 1, :, :3]
    return img


def write_vmt(path, mp, name, spec, img, ramp=None):
    """UnlitGeneric: the PS1 colours are already in the texture (or $color2); Source lighting would change them.
    ramp: the name of a texture-animation material's gradient (anim_ramp): $detail instead of $color2."""
    L = ['"UnlitGeneric"', '{', '\t"$basetexture" "ae/%s/%s"' % (mp, name)]
    if NOCULL: L.append('\t"$nocull" "1"')
    if spec['cls'] == 'opaque' and (img[..., 3] == 0).any(): L.append('\t"$alphatest" "1"')
    if spec['cls'] == 'add': L.append('\t"$additive" "1"')
    if spec['cls'] in ('half', 'sub'): L.append('\t"$translucent" "1"')
    if ramp:
        L += ['\t"$detail" "ae/%s/%s"' % (mp, ramp), '\t"$detailscale" "1"', '\t"$detailblendmode" "0"',
              '\t"$detailtexturetransform" "center 0 0 scale 1 1 rotate 0 translate 0 0"']
    elif 'color' in spec and spec['kind'] in ('page', 'rect'):
        # PSX modulation: colour / 128 (0x80 = as is). $color2 = the model tint (GUESS: values above 1 brighten)
        L.append('\t"$color2" "[%s]"' % ' '.join('%.4f' % (c / 128.0) for c in spec['color']))
    L.append('}')
    with open(path, 'w', newline='\n') as fh: fh.write('\n'.join(L) + '\n')


# ---------------- models ----------------
def smd_line(p, n, u, v):
    p = TI @ p + 0.0; n = TI @ n + 0.0                   # + 0.0: no '-0.000000'
    return '0 %.6f %.6f %.6f %.6f %.6f %.6f %.6f %.6f 1 0 1.0' % (p[0], p[1], p[2], n[0], n[1], n[2], u, v)


SMD_HEAD = ['version 1', 'nodes', '0 "static_prop" -1', 'end', 'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end', 'triangles']


def count_pieces(faces): return sum(len(pieces(f)) for f in faces)


def write_model(name, faces, src, reg):
    """SMDs + QC of one model. -> (qc path, tris, convex pieces, materials, texanims {index: [materials]})."""
    mp = reg.level.name
    mats, specs = layout(faces, name, reg)
    ref = list(SMD_HEAD); ntri = 0
    for f, (m, uv) in zip(faces, mats):
        for t in tris_of(len(f.p)):
            n = _tri_normal(f.p, t)
            ref.append(m); ntri += 1
            for k in t[::-1]:                              # PSX clockwise -> SMD counter-clockwise
                ref.append(smd_line(f.p[k], n, *uv[k]))
    ref.append('end')
    with open(os.path.join(src, name + '_ref.smd'), 'w', newline='\n') as fh: fh.write('\n'.join(ref) + '\n')
    phys, npc = list(SMD_HEAD), 0
    for f in faces:
        for top, bot in pieces(f):
            n = piece_normal(npc); npc += 1
            k = len(top); R = ring_of(k) if k == 4 else [0, 1, 2]
            T, B = top[R], bot[R]
            tri = [(T[0], T[i], T[i + 1]) for i in range(1, k - 1)] + [(B[0], B[i + 1], B[i]) for i in range(1, k - 1)]
            for i in range(k):
                j = (i + 1) % k; tri += [(T[i], B[i], B[j]), (T[i], B[j], T[j])]
            for a in tri:
                phys.append('phys'); phys += [smd_line(q, n, 0, 0) for q in a]
    phys.append('end')
    if npc > MAX_CONVEX: raise ValueError('%s: %d collision pieces > MAX_CONVEX' % (name, npc))
    used = sorted({m for m, _ in mats})
    if len(used) > MAX_MATERIALS: raise ValueError('%s: %d materials > MAX_MATERIALS' % (name, len(used)))
    qc = ['$modelname "ae/%s/%s.mdl"' % (mp, name), '$cdmaterials "ae/%s/"' % mp, '$staticprop',
          '$surfaceprop "%s"' % SURFACEPROP, '$body "body" "%s_ref.smd"' % name, '$sequence "idle" "%s_ref.smd"' % name]
    if any(specs[m]['cls'] != 'opaque' for m in used) and any(specs[m]['cls'] == 'opaque' for m in used):
        qc.append('$mostlyopaque')     # opaque parts drawn in the opaque pass (PUBLIC INFO: Valve QC docs)
    if npc:
        with open(os.path.join(src, name + '_phys.smd'), 'w', newline='\n') as fh: fh.write('\n'.join(phys) + '\n')
        qc += ['$collisionmodel "%s_phys.smd"' % name, '{', '\t$concave', '\t$maxconvexpieces %d' % MAX_CONVEX, '}']
    qcp = os.path.join(src, name + '.qc')
    with open(qcp, 'w', newline='\n') as fh: fh.write('\n'.join(qc) + '\n')
    for m in used: reg.mats.setdefault(m, specs[m])
    anims = {}
    for m in used:
        if specs[m].get('anim') is not None: anims.setdefault(specs[m]['anim'], []).append('ae/%s/%s' % (mp, m))
    return qcp, ntri, npc, ['ae/%s/%s' % (mp, m) for m in used], anims


def material_count(faces, reg):
    return len({m for m, _ in layout(faces, '_', reg)[0]})


def fits(faces, reg):
    return (sum(len(f.p) - 2 for f in faces) <= MAX_TRIS and count_pieces(faces) <= MAX_CONVEX
            and material_count(faces, reg) <= MAX_MATERIALS)


def cut(faces, reg):
    """A chunk over a limit is halved at the median of its longer side (face anchors), again until it fits."""
    if fits(faces, reg): return [faces]
    A = np.array([f.anchor for f in faces])
    ax = int(np.ptp(A[:, 1]) > np.ptp(A[:, 0]))
    order = sorted(range(len(faces)), key=lambda i: (A[i, ax], A[i, 1 - ax], i))
    if len(order) < 2: raise ValueError('one face is over the chunk limits')
    h = len(order) // 2
    return cut([faces[i] for i in order[:h]], reg) + cut([faces[i] for i in order[h:]], reg)


def export_chunks(level, out_dir, tex_style='vanilla', shading=None):
    """Write the level's models (module docstring) and return [ChunkJob]: world chunks first (sorted by grid square,
    z then x), then one object job per moving / camera-facing / sky placement in placement order."""
    from builder.build import convert_materials        # (build imports the exporters; import late)
    shading = SHADING if shading is None else shading
    if shading not in SHADINGS: raise ValueError('unknown shading %r (use %s)' % (shading, ', '.join(SHADINGS)))
    src = os.path.join(out_dir, 'src'); os.makedirs(os.path.join(src, 'materials'), exist_ok=True)
    anims = {ta.key: k for k, ta in enumerate(level.texanims)}
    rects = [ta.params['rect'] for ta in level.texanims]
    world, objs = [], []
    for m in level.meshes:
        if m.kind == 'terrain': world += make_faces(m.verts, m.faces, anims, terrain=True, solid=True, rects=rects)
    for n, o in enumerate(level.objects):
        hidden = never_seen(level, o)
        seen = [f for i, f in enumerate(o.model.faces) if i not in hidden]
        if role(o) == 'world':
            v = o.model.verts + np.asarray(o.pos)
            if GROUND_PATCH_SOLID and is_ground_patch(o, level.ground):
                world += make_faces(v, seen, anims, terrain=True, solid=True, rects=rects)
            elif seen: world += make_faces(v, seen, anims, solid=o.solid, rects=rects)
        else:
            fs = seen
            if not fs: continue
            if o.model.kind == 'sky':      # drop the faces vanilla's back-face test never draws (sky_hidden)
                V, eys = np.asarray(o.model.verts), level_eye_ys(level)
                fs = [f for f in fs if not sky_hidden(V[list(f['idx'])], eys)]
                if not fs: continue
            objs.append((n, o, make_faces(o.model.verts, fs, anims, solid=o.solid, rects=rects)))
    reg = Registry(level, shading); reg.prepare(world + [f for _, _, fs in objs for f in fs])
    squares = {}
    x0 = min((f.anchor[0] for f in world), default=0); z0 = min((f.anchor[1] for f in world), default=0)
    for f in world:      # grid from the level's own corner (Fossil Field: 4096 + 4096 + 2048 per side)
        squares.setdefault((math.floor((f.anchor[1] - z0) / CHUNK), math.floor((f.anchor[0] - x0) / CHUNK)), []).append(f)
    groups = [g for k in sorted(squares) for g in cut(squares[k], reg)]
    jobs = []
    for i, g in enumerate(groups):
        name = 'w%02d' % i
        qc, nt, npc, mats, ta = write_model(name, g, src, reg)
        jobs.append(ChunkJob(name, qc, 'world', (0, 0, 0), (0, 0, 0), 'ae/%s/%s.mdl' % (level.name, name), 'world',
                             tris=nt, convex=npc, solid=npc > 0, materials=mats, texanims=ta))
    models = {}
    for n, o, faces in objs:
        mk = (o.model.model, o.solid)
        if mk not in models:
            name = 'obj_m%02d%s' % (o.model.model, 's' if o.solid else '')
            models[mk] = (name,) + write_model(name, faces, src, reg)
        name, qc, nt, npc, mats, ta = models[mk]
        yaw = -o.rot[1] * 360.0 / 4096 if o.rot[1] else 0      # PSX turn a about y = GMod yaw -a (the dev level notes (private; players: README.md "Levels"))
        jobs.append(ChunkJob('obj_p%02d' % n, qc, 'object', tuple(float(x) for x in gm(o.pos)), (0, yaw, 0),
                             'ae/%s/%s.mdl' % (level.name, name), o.model.kind, n, o.mover, npc > 0, nt, npc, mats, ta))
    mat_src = os.path.join(src, 'materials')
    images = {}
    for m, spec in reg.mats.items():
        images[m] = render_spec(spec, level.textures); write_tga(os.path.join(mat_src, m + '.tga'), images[m])
    mat_out = os.path.join(out_dir, 'materials', 'ae', level.name)
    convert_materials(mat_src, mat_out, tex_style, vmt_dir='ae/' + level.name)
    for m, spec in reg.mats.items():
        ramp = None
        if spec.get('anim') is not None and ANIM_RAMP:
            from builder import vtf
            ramp = m + '_g'
            fs = reg.anim_faces[(spec['anim'], spec['cls'], spec['quarter'], spec['color'])]
            vtf.write_vtf(os.path.join(mat_out, ramp + '.vtf'), anim_ramp(fs, spec['rect'], spec['size'][1]))
            unpoint_vtf(os.path.join(mat_out, ramp + '.vtf'))
        write_vmt(os.path.join(mat_out, m + '.vmt'), level.name, m, spec, images[m], ramp)
        if spec.get('anim') is not None: wrap_vtf(os.path.join(mat_out, m + '.vtf'))
    return jobs


def wrap_vtf(path):
    """Clear CLAMPS / CLAMPT in a VTF written by vtf.write_vtf (flags = u32 at header +20): the texture-animation
    materials repeat, so a v scroll (texture transform) wraps inside the animated rect. Only these materials."""
    from builder import vtf
    with open(path, 'r+b') as fh:
        fh.seek(20); flags = int.from_bytes(fh.read(4), 'little')
        fh.seek(20); fh.write((flags & ~(vtf.FLAG_CLAMPS | vtf.FLAG_CLAMPT)).to_bytes(4, 'little'))


def unpoint_vtf(path):
    """Clear POINTSAMPLE in a VTF written by vtf.write_vtf: a gouraud ramp is filtered (smooth like the PS1's)."""
    from builder import vtf
    with open(path, 'r+b') as fh:
        fh.seek(20); flags = int.from_bytes(fh.read(4), 'little')
        fh.seek(20); fh.write((flags & ~vtf.FLAG_POINTSAMPLE).to_bytes(4, 'little'))


def compile_chunks(jobs, studiomdl, work, timeout=600):
    """studiomdl every distinct QC of jobs into work/<model name>/ -> {job.model: folder holding the .mdl}."""
    from builder.compile import compile_qc
    res = {}
    for j in jobs:
        if j.model in res: continue
        res[j.model] = compile_qc(j.qc, studiomdl, os.path.join(work, os.path.basename(j.qc)[:-3]), timeout)
    return res
