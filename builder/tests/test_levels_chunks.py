"""Task 3 of the levels plan: Level -> chunked static models (SMD + QC + collision). Stub levels only, except
DiscChunkTests (needs SPIKE_DISC; the studiomdl compile also needs tools/studiomdl).

The SMDs are read back and turned by STATIC_TURN (what studiomdl does to a $staticprop) so every check is on GMod
coordinates."""
import os, re, shutil, struct, tempfile, unittest
import numpy as np

from builder.levels import chunks
from builder.levels.leveldata import Level, Mesh, SceneObject, Mover, TexAnim
from builder.apeexport import C
from builder.gadgetmodels import STATIC_TURN
from builder.build import read_tga

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
STUDIOMDL = os.path.join(ROOT, 'tools', 'studiomdl', 'studiomdl.exe')
if not os.path.isfile(STUDIOMDL):                     # worktrees: the copy lives in the main checkout
    STUDIOMDL = os.path.join(os.path.dirname(os.path.dirname(ROOT)), 'tools', 'studiomdl', 'studiomdl.exe')
KEY = (0x08, 0x1000)
ANIM_KEY = (0x09, 0x1001)


def page(val=128):
    t = np.zeros((256, 256, 4), np.uint8); t[..., :3] = val; t[..., 3] = 255
    return t


def face(idx, uv=None, vcol=None, key=KEY, cmd=None):
    n = len(idx)
    f = dict(idx=tuple(idx), tex=uv is not None, vcol=vcol or [(128, 128, 128)] * n)
    f['cmd'] = cmd if cmd is not None else ((0x3C if n == 4 else 0x34) if uv is not None else (0x38 if n == 4 else 0x30))
    if uv is not None: f.update(uv=list(uv), tpage=key[0], clut=key[1])
    return f


def terrain(nx, nz, cell=512, height=lambda x, z: -1536, centre_dy=0):
    """Stub terrain like leveldata.terrain_mesh: per cell two quads through the centre (A = c00 c10 ctr c11,
    B = c00 ctr c01 c11)."""
    xs = -nx * cell // 2 + cell * np.arange(nx + 1); zs = -nz * cell // 2 + cell * np.arange(nz + 1)
    verts = [(x, height(x, z), z) for z in zs for x in xs]
    nc = len(verts)
    verts += [(x + cell // 2, height(x + cell // 2, z + cell // 2) + centre_dy, z + cell // 2) for z in zs[:-1] for x in xs[:-1]]
    faces = []
    for r in range(nz):
        for c in range(nx):
            c00, c01 = r * (nx + 1) + c, r * (nx + 1) + c + 1
            c10, c11 = (r + 1) * (nx + 1) + c, (r + 1) * (nx + 1) + c + 1
            ctr = nc + r * nx + c
            faces.append(face((c00, c10, ctr, c11), [(0, 0), (0, 63), (31, 31), (63, 63)]))
            faces.append(face((c00, ctr, c01, c11), [(0, 0), (31, 31), (63, 0), (63, 63)]))
    return Mesh(verts=np.array(verts, np.int32), faces=faces, kind='terrain')


def obj(verts, faces, pos, kind='static', solid=True, mover=None, rot=(0, 0, 0)):
    m = Mesh(verts=np.array(verts, np.int32), faces=faces, model=len(verts) * 1000 + len(faces), kind=kind, pos=pos)
    return SceneObject(m, pos, rot, solid, mover)


def level(meshes=(), objects=(), movers=(), texanims=(), textures=None):
    return Level(name='ae_test', meshes=list(meshes), textures=textures or {KEY: page(), ANIM_KEY: page(200)},
                 objects=list(objects), movers=list(movers), texanims=list(texanims))


def read_smd(path):
    """[(material, [(pos, normal, uv)] * 3)] with pos / normal turned back by STATIC_TURN (= GMod model space)."""
    lines = open(path).read().splitlines()
    i = lines.index('triangles') + 1; out = []
    while lines[i] != 'end':
        mat = lines[i]; corners = []
        for l in lines[i + 1:i + 4]:
            v = [float(x) for x in l.split()[1:9]]
            corners.append((tuple(STATIC_TURN @ v[0:3]), tuple(STATIC_TURN @ v[3:6]), (v[6], v[7])))
        out.append((mat, corners)); i += 4
    return out


def raw_positions(path):
    """SMD vertex position strings as written (no float round trip)."""
    lines = open(path).read().splitlines()
    i = lines.index('triangles') + 1; out = []
    while lines[i] != 'end':
        out += [' '.join(l.split()[1:4]) for l in lines[i + 1:i + 4]]; i += 4
    return out


def gm(p): return tuple(C @ np.asarray(p, float) * 0.25)


class ChunkTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='spike_chunks_')
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def export(self, lv, **kw):
        return chunks.export_chunks(lv, self.tmp, **kw)


class ScaleAxesTests(ChunkTestCase):
    def test_scale_axes(self):
        # PSX (400,0,0), (0,-400,0), (0,0,400) -> GMod x 0.25 through C = [[1,0,0],[0,0,1],[0,-1,0]]:
        # (100,0,0), (0,0,100), (0,100,0). (The plan wrote (0,-100,0) for the last one; C gives +100: PSX +z = GMod +y.)
        o = obj([(400, 0, 0), (0, -400, 0), (0, 0, 400)], [face((0, 1, 2), [(0, 0), (63, 0), (0, 63)])], (0, 0, 0))
        jobs = self.export(level(objects=[o]))
        world = [j for j in jobs if j.kind == 'world']
        self.assertEqual(len(world), 1)
        self.assertEqual(world[0].origin, (0, 0, 0)); self.assertEqual(world[0].angles, (0, 0, 0))
        tris = read_smd(os.path.join(os.path.dirname(world[0].qc), world[0].name + '_ref.smd'))
        self.assertEqual(len(tris), 1)
        pts = {tuple(round(c, 6) for c in p) for p, _, _ in tris[0][1]}
        self.assertEqual(pts, {(100.0, 0.0, 0.0), (0.0, 0.0, 100.0), (0.0, 100.0, 0.0)})
        # outward: PSX winding is clockwise, so the PSX normal is -cross(b - a, c - a) = (1, -1, 1); in GMod C n
        want = C @ np.array([1.0, -1.0, 1.0]); want /= np.linalg.norm(want)
        P = [np.array(p) for p, _, _ in tris[0][1]]
        for _, n, _ in tris[0][1]: np.testing.assert_allclose(n, want, atol=1e-5)
        self.assertGreater(np.dot(np.cross(P[1] - P[0], P[2] - P[0]), want), 0, 'SMD triangle must be CCW from outside')


class LimitTests(ChunkTestCase):
    def test_chunk_limits(self):
        t = terrain(24, 24, height=lambda x, z: -1536 - ((x * 7 + z * 3) % 64))   # 12288 units wide: > CHUNK
        old = chunks.MAX_TRIS, chunks.MAX_CONVEX
        chunks.MAX_TRIS, chunks.MAX_CONVEX = 300, 120
        try: jobs = self.export(level(meshes=[t]))
        finally: chunks.MAX_TRIS, chunks.MAX_CONVEX = old
        world = [j for j in jobs if j.kind == 'world']
        self.assertGreater(len(world), 4)
        got = []
        for j in world:
            src = os.path.dirname(j.qc)
            tris = read_smd(os.path.join(src, j.name + '_ref.smd'))
            self.assertLessEqual(len(tris), 300); self.assertEqual(len(tris), j.tris)
            normals = {n for _, c in read_smd(os.path.join(src, j.name + '_phys.smd')) for _, n, _ in c}
            self.assertEqual(len(normals), j.convex)          # one normal per convex piece (chunks.py: piece_normal)
            self.assertLessEqual(j.convex, 120)
            self.assertIn('$maxconvexpieces 120', open(j.qc).read())
            got += [tuple(sorted(tuple(round(x, 4) for x in p) for p, _, _ in c)) for _, c in tris]
        want = []
        for f in t.faces:
            for tri in ((0, 1, 2), (1, 3, 2)):
                want.append(tuple(sorted(tuple(round(x, 4) for x in gm(t.verts[f['idx'][k]])) for k in tri)))
        self.assertEqual(sorted(got), sorted(want))          # union of the chunks = every input face, once

    def test_limits_declared(self):
        # MEASURED with tools/studiomdl (the dev level notes (private; players: README.md "Levels") "Chunks"): 65536 vertices, 64 materials, 40 convex pieces
        # without $maxconvexpieces (more = one single convex hull!), 2000 pieces compiled with it.
        self.assertLessEqual(3 * chunks.MAX_TRIS, 65536)
        self.assertLessEqual(chunks.MAX_MATERIALS, 64)
        self.assertLessEqual(chunks.MAX_CONVEX, 2000)


class SeamTests(ChunkTestCase):
    def test_seam_no_gap(self):
        t = terrain(20, 4, height=lambda x, z: -1536 - (x * 5 + z * 11) % 97)
        jobs = [j for j in self.export(level(meshes=[t])) if j.kind == 'world']
        self.assertGreater(len(jobs), 1)
        sets = [set(raw_positions(os.path.join(os.path.dirname(j.qc), j.name + '_ref.smd'))) for j in jobs]
        shared = 0
        for a in range(len(sets)):
            for b in range(a + 1, len(sets)):
                fa = {s: np.array(s.split(), float) for s in sets[a]}
                for s in sets[b]:
                    p = np.array(s.split(), float)
                    near = [k for k, q in fa.items() if np.abs(q - p).max() < 0.01]
                    for k in near: self.assertEqual(k, s, 'seam vertex written differently'); shared += 1
        self.assertGreater(shared, 0)

    def test_terrain_collision_follows_dips(self):
        # one cell, centre 100 units BELOW its corners (y down: +100): the convex hull of the whole cell would fill the
        # dip, so the cell is cut into its 4 triangles; a bump stays one piece per quad
        dip = [j for j in self.export(level(meshes=[terrain(1, 1, centre_dy=100)])) if j.kind == 'world'][0]
        self.assertEqual(dip.convex, 4)
        shutil.rmtree(self.tmp); os.makedirs(self.tmp)
        bump = [j for j in self.export(level(meshes=[terrain(1, 1, centre_dy=-100)])) if j.kind == 'world'][0]
        self.assertEqual(bump.convex, 2)
        # every piece's top is the surface: no phys vertex above the ground (GMod z up)
        tris = read_smd(os.path.join(os.path.dirname(bump.qc), bump.name + '_phys.smd'))
        top = max(p[2] for _, c in tris for p, _, _ in c)
        self.assertAlmostEqual(top, 1536 * 0.25 + 25, places=4)


class QcTests(ChunkTestCase):
    def test_qc_static(self):
        jobs = self.export(level(meshes=[terrain(2, 2)]))
        qc = open(jobs[0].qc).read()
        self.assertIn('$staticprop', qc)
        self.assertIn('$modelname "ae/ae_test/%s.mdl"' % jobs[0].name, qc)
        self.assertIn('$cdmaterials "ae/ae_test/"', qc)
        m = re.search(r'\$collisionmodel "[^"]+"\s*\{([^}]*)\}', qc)
        self.assertIsNotNone(m); self.assertIn('$concave', m.group(1))
        self.assertEqual(re.findall(r'\$sequence\s+"?(\w+)', qc), ['idle'])
        self.assertEqual(jobs[0].model, 'ae/ae_test/%s.mdl' % jobs[0].name)

    def test_nonsolid_no_collision(self):
        decal = obj([(0, -1536, 0), (512, -1536, 0), (0, -1536, 512)], [face((0, 1, 2), [(0, 0), (9, 0), (0, 9)])],
                    (0, 0, 0), solid=False)
        jobs = self.export(level(objects=[decal]))
        self.assertEqual(len(jobs), 1)
        self.assertEqual(jobs[0].convex, 0)
        self.assertNotIn('$collisionmodel', open(jobs[0].qc).read())

    def test_ground_patch_fills_hole(self):
        # a ground patch (every vertex on the height map, solid=False from Task 2) fills a hole in the terrain: it is
        # not lifted and it gets ground collision (chunks.GROUND_PATCH_SOLID)
        from builder.levels.leveldata import Ground
        g = Ground(1, 1, 512, np.array([[0]], np.uint32), np.full((2, 2), -1536), np.full((1, 1), -1536), [], None)
        patch = obj([(-256, 0, -256), (256, 0, -256), (-256, 0, 256), (256, 0, 256)],
                    [face((0, 1, 2, 3), [(0, 0), (63, 0), (0, 63), (63, 63)])], (0, -1536, 0), solid=False)
        lv = level(objects=[patch]); lv.ground = g
        jobs = self.export(lv)
        self.assertEqual(jobs[0].convex, 1)
        pts = {tuple(round(x, 4) for x in p) for _, c in read_smd(os.path.join(os.path.dirname(jobs[0].qc), 'w00_ref.smd'))
               for p, _, _ in c}
        self.assertEqual({p[2] for p in pts}, {384.0})            # exactly at the ground: no lift

    def test_mover_is_own_object(self):
        cube = [(-64, -64, -64), (64, -64, -64), (-64, 64, -64), (64, 64, -64)]
        uv = [(0, 0), (63, 0), (0, 63), (63, 63)]
        ring = obj(cube, [face((0, 1, 2, 3), uv)], (1000, -2000, 3000), kind='ring', solid=False, mover=0,
                   rot=(0, 1024, 0))
        crown = obj(cube, [face((0, 1, 2, 3), uv)], (-400, -800, 1200), solid=True, mover=1)
        rock = obj(cube, [face((0, 1, 2, 3), uv)], (0, -1536, 0), solid=True)
        movers = [Mover('rotate', dict(axis='y', period_ticks=2160, psx_sign=-1, start_tick=0)),
                  Mover('morph', dict(keys=[0], period_ticks=1, vertex_frames=1, start_tick=0))]
        jobs = self.export(level(objects=[ring, crown, rock], movers=movers))
        objs = {j.placement: j for j in jobs if j.kind == 'object'}
        self.assertEqual(sorted(objs), [0, 1])                 # the rock (no mover) is world
        self.assertEqual(objs[0].origin, gm((1000, -2000, 3000))); self.assertEqual(objs[0].angles, (0, -90.0, 0))
        self.assertEqual(objs[0].mover, 0); self.assertFalse(objs[0].solid)
        self.assertEqual(objs[1].mover, 1); self.assertTrue(objs[1].solid); self.assertGreater(objs[1].convex, 0)
        self.assertNotIn('$collisionmodel', open(objs[0].qc).read())
        # model-local vertices: the pivot (placement) is the model origin
        tris = read_smd(os.path.join(os.path.dirname(objs[1].qc), os.path.basename(objs[1].qc)[:-3] + '_ref.smd'))
        pts = {tuple(round(x, 4) for x in p) for _, c in tris for p, _, _ in c}
        self.assertEqual(pts, {tuple(round(x, 4) for x in gm(v)) for v in cube})


def corner_texels(img, uvs):
    """The texel just inside the face at each corner (UV_EDGE: a corner sits on texel edges)."""
    h, w = img.shape[:2]
    P = np.array([(u * w, (1 - v) * h) for u, v in uvs]); c = P.mean(0)
    out = []
    for p in P:
        q = p + (c - p) / np.linalg.norm(c - p)            # one texel toward the middle
        out.append(img[int(q[1]), int(q[0])])
    return out


def vmt(tmp, name):
    return open(os.path.join(tmp, 'materials', 'ae', 'ae_test', name + '.vmt')).read()


class ShadingTests(ChunkTestCase):
    COLS = [(255, 0, 0), (0, 255, 0), (0, 0, 255)]

    def stub(self):
        return obj([(0, -1536, 0), (512, -1536, 0), (0, -1536, 512)],
                   [face((0, 1, 2), [(0, 0), (63, 0), (0, 63)], vcol=list(self.COLS))], (0, 0, 0))

    def test_shading_carried(self):
        # baked (the dev level notes (private; players: README.md "Levels") "Shading"): texel x vertex colour / 128 in the chunk's atlas; the texture is 128 grey,
        # so the texel under each corner is that corner's colour
        jobs = self.export(level(objects=[self.stub()]), shading='baked')
        src = os.path.dirname(jobs[0].qc)
        tris = read_smd(os.path.join(src, jobs[0].name + '_ref.smd'))
        mat, corners = tris[0]
        img = read_tga(os.path.join(src, 'materials', mat + '.tga'))
        # the corner texels carry the corner colours (one texel in: 4 / 255 per texel of gradient, so <= 12 off)
        want = {(0, 0, 384): (255, 0, 0), (128, 0, 384): (0, 255, 0), (0, 128, 384): (0, 0, 255)}
        got = corner_texels(img, [uv for _, _, uv in corners])
        for (p, _, _), t in zip(corners, got):
            w = want[tuple(int(round(x)) for x in p)]
            self.assertLessEqual(np.abs(np.array(t[:3], int) - w).max(), 12, (p, t, w))
        self.assertIn('UnlitGeneric', vmt(self.tmp, mat))
        self.assertTrue(os.path.isfile(os.path.join(self.tmp, 'materials', 'ae', 'ae_test', mat + '.vtf')))

    def test_shading_tint(self):
        # the other method behind the switch: one material per texture, tinted by the mean vertex colour
        jobs = self.export(level(objects=[self.stub()]), shading='tint')
        mat = read_smd(os.path.join(os.path.dirname(jobs[0].qc), jobs[0].name + '_ref.smd'))[0][0]
        m = re.search(r'"\$color2" "\[([\d. ]+)\]"', vmt(self.tmp, mat))
        np.testing.assert_allclose([float(x) for x in m.group(1).split()], [85 / 128] * 3, atol=0.01)

    def test_anim_ramp_follows_v(self):
        # flames (GAME DATA shape): colour 108 at the rect's bottom row (v 255), 0 at its top (v 192)
        f = chunks.Face(np.zeros((4, 3)), [(255, 255), (192, 255), (241, 192), (205, 192)], ANIM_KEY,
                        [(108,) * 3, (108,) * 3, (0,) * 3, (0,) * 3], 'add', False, False, False, False, 0)
        r = chunks.anim_ramp([f], (192, 192, 64, 64), 64)
        self.assertEqual(r.shape, (64, chunks.RAMP_W, 4))
        self.assertLess(r[0, 0, 0], 2)                                   # tip: dark (additive: invisible)
        self.assertAlmostEqual(r[63, 0, 0], 108 / 256 * 255 * 63.5 / 64, delta=1.5)
        self.assertTrue(np.all(np.diff(r[:, 0, 0].astype(int)) >= 0))  # a ramp

    def test_shading_switch(self):
        self.assertIn(chunks.SHADING, chunks.SHADINGS)
        with self.assertRaises(ValueError): self.export(level(objects=[self.stub()]), shading='nope')

    def test_texanim_own_material(self):
        quad = [(0, -1536, 0), (512, -1536, 0), (0, -1024, 0), (512, -1024, 0)]
        flame = obj(quad, [face((0, 1, 2, 3), [(192, 192), (255, 192), (192, 255), (255, 255)], key=ANIM_KEY,
                                vcol=[(64, 64, 64)] * 4)], (0, 0, 0), solid=False)
        rock = obj(quad, [face((0, 1, 2, 3), [(0, 0), (63, 0), (0, 63), (63, 63)])], (1000, 0, 0))
        ta = TexAnim(ANIM_KEY, 'scroll', dict(rect=(192, 192, 64, 64), v_per_tick=-4, period_ticks=16,
                                              vram=(624, 448, 16, 64), start_tick=0))
        jobs = self.export(level(objects=[flame, rock], texanims=[ta]))
        names = jobs[0].texanims[0]
        self.assertEqual(len(names), 1)
        mat = names[0].split('/')[-1]
        src = os.path.dirname(jobs[0].qc)
        tris = read_smd(os.path.join(src, jobs[0].name + '_ref.smd'))
        self.assertEqual(sum(m == mat for m, _ in tris), 2)       # only the animated quad uses it
        img = read_tga(os.path.join(src, 'materials', mat + '.tga'))
        self.assertEqual(img.shape[:2], (64, 64))                 # the animated rect alone: a v scroll wraps in it
        uvs = [uv for m, c in tris if m == mat for _, _, uv in c]
        self.assertAlmostEqual(min(u for u, v in uvs), 0.0, 5); self.assertAlmostEqual(max(u for u, v in uvs), 63 / 64, 5)
        # the colour (64 = 0.5) is the $detail ramp (mod2x: texel 64 / 256), not $color2 (levels Task 7)
        t = vmt(self.tmp, mat)
        self.assertNotIn('$color2', t)
        self.assertIn('"$detail" "ae/ae_test/%s_g"' % mat, t)
        self.assertIn('"$detailblendmode" "0"', t)
        self.assertIn('$detailtexturetransform', t)       # the base scroll must not move the ramp
        from builder import vtf as _v
        g = _v.read_vtf(os.path.join(self.tmp, 'materials', 'ae', 'ae_test', mat + '_g.vtf'))
        g = g[0] if isinstance(g, (list, tuple)) else g
        np.testing.assert_allclose(np.asarray(g)[..., :3], 64 / 256 * 255, atol=1.0)
        # the scrolling material repeats (no clamp), so the v scroll wraps; the others stay clamped
        from builder import vtf
        clamp = vtf.FLAG_CLAMPS | vtf.FLAG_CLAMPT
        d = os.path.join(self.tmp, 'materials', 'ae', 'ae_test')
        self.assertEqual(vtf.read_vtf_info(os.path.join(d, mat + '.vtf'))['flags'] & clamp, 0)
        other = [m for m, _ in tris if m != mat][0]
        self.assertEqual(vtf.read_vtf_info(os.path.join(d, other + '.vtf'))['flags'] & clamp, clamp)

    def test_flip_own_material(self):
        # a 'flip' TexAnim (Time Station): its faces get a material whose texture is the frames stacked down
        # (frame k at rows k*h), UVs on frame 0
        page2 = page(0); page2[64:128, 0:64, :3] = 50; page2[128:192, 0:64, :3] = 200
        quad = [(0, -1536, 0), (512, -1536, 0), (0, -1024, 0), (512, -1024, 0)]
        sign = obj(quad, [face((0, 1, 2, 3), [(0, 0), (63, 0), (0, 63), (63, 63)], key=ANIM_KEY)], (0, 0, 0),
                   solid=False)
        ta = TexAnim(ANIM_KEY, 'flip', dict(rect=(0, 0, 64, 64), frames=[(0, (0, 64)), (20, (0, 128))],
                                            period_ticks=40, vram=(512, 256, 32, 64), start_tick=0))
        jobs = self.export(level(objects=[sign], texanims=[ta], textures={ANIM_KEY: page2}))
        mat = jobs[0].texanims[0][0].split('/')[-1]
        src = os.path.dirname(jobs[0].qc)
        img = read_tga(os.path.join(src, 'materials', mat + '.tga'))
        self.assertEqual(img.shape[:2], (128, 64))
        self.assertEqual(int(img[10, 10, 0]), 50); self.assertEqual(int(img[64 + 10, 10, 0]), 200)
        vs = [uv[1] for m, c in read_smd(os.path.join(src, jobs[0].name + '_ref.smd')) for _, _, uv in c]
        self.assertAlmostEqual(min(vs), 1 - 63 / 128, 5); self.assertAlmostEqual(max(vs), 1.0, 5)

    def test_wide_clut_keys(self):
        # Time Station keys: clut | area << 16 (> 0xFFFF); two areas with the same 16-bit CLUT must stay apart
        k1, k2 = (0x0A, 0x033AF), (0x0A, 0x133AF)
        tex = {k1: page(100), k2: page(200)}
        tri = lambda k: face((0, 1, 2), [(0, 0), (63, 0), (0, 63)], key=k)
        a = obj([(0, -1536, 0), (512, -1536, 0), (0, -1536, 512)], [tri(k1)], (0, 0, 0))
        b = obj([(0, -1536, 0), (512, -1536, 0), (0, -1536, 512)], [tri(k2)], (600, 0, 0))
        for shading in chunks.SHADINGS:
            shutil.rmtree(self.tmp); os.makedirs(self.tmp)
            jobs = self.export(level(objects=[a, b], textures=tex), shading=shading)
            src = os.path.dirname(jobs[0].qc)
            seen = {}
            for m, c in read_smd(os.path.join(src, jobs[0].name + '_ref.smd')):
                img = read_tga(os.path.join(src, 'materials', m + '.tga'))
                h, w = img.shape[:2]
                u, v = np.mean([uv for _, _, uv in c], 0)
                seen[round(c[0][0][0])] = int(img[int((1 - v) * h), int(u * w), 0])
            self.assertEqual(seen, {0: 100, 150: 200}, shading)


DISC = os.environ.get('SPIKE_DISC')


class SkyCullTests(unittest.TestCase):
    """Vanilla's back-face test on sky models (chunks.sky_hidden, EXE 0x800191D8): synthetic quads round the eye."""
    # A quad on the +z side, wound so the eye at the origin sees its front (v0 v1 v2 and v3 v1 v2 as the drawer).
    FRONT = [(-100, -100, 1000), (100, -100, 1000), (-100, 100, 1000), (100, 100, 1000)]

    def test_front_kept_back_dropped(self):
        f = np.array(self.FRONT, float)
        front = chunks.sky_hidden(f, (-500, 500, 0)); back = chunks.sky_hidden(f[[1, 0, 3, 2]], (-500, 500, 0))
        self.assertNotEqual(front, back)
        self.assertTrue(back or front)

    def test_any_eye_seeing_front_keeps_it(self):
        f = np.array(self.FRONT, float)
        hid = f if chunks.sky_hidden(f, (0,)) else f[[1, 0, 3, 2]]   # the back-facing winding
        # a plane through y = 0 tilted: seen from below the front, from above the back -> kept if any eye sees it
        tilt = np.array([(-100, 0, 1000), (100, 0, 1000), (-100, 200, 600), (100, 200, 600)], float)
        a, b = chunks.sky_hidden(tilt, (-2000,)), chunks.sky_hidden(tilt, (2000,))
        self.assertNotEqual(a, b)
        self.assertFalse(chunks.sky_hidden(tilt, (-2000, 2000)))
        self.assertTrue(chunks.sky_hidden(hid, (-500, 500, 0)))

    def test_hidden_sky_face_not_exported(self):
        f = np.array(self.FRONT, float)
        vis, hid = (f, f[[1, 0, 3, 2]]) if not chunks.sky_hidden(f, (0,)) else (f[[1, 0, 3, 2]], f)
        sky = obj(np.vstack([vis, hid]), [face((0, 1, 2, 3)), face((4, 5, 6, 7))], (0, 0, 0), kind='sky', solid=False)
        only_hidden = obj(hid, [face((0, 1, 2, 3))], (0, 0, 0), kind='sky', solid=False)
        lv = level(objects=[sky, only_hidden])
        d = tempfile.mkdtemp()
        try:
            jobs = chunks.export_chunks(lv, d)
            objs = [j for j in jobs if j.role == 'sky']
            self.assertEqual(len(objs), 1)                  # model 8 had only a hidden face: no job at all
            self.assertEqual(objs[0].tris, 2)               # model 7 keeps its front quad only
        finally: shutil.rmtree(d, ignore_errors=True)


class RingCullTests(unittest.TestCase):
    """chunks.never_seen on a y-turning ring backdrop (s10, Fossil Field model 8's blue panels): a face whose front
    looks out of the ring is back-facing from every view point inside it at every turn angle -> not exported."""
    R = 1000

    def ring(self, outward):
        # one upright panel at x = R facing +x (outward) or -x (inward); quad v0 v1 v2 / v3 v1 v2
        R = self.R
        q = [(R, 0, -100), (R, 0, 100), (R, -200, -100), (R, -200, 100)]
        if chunks.back_from_all(np.array(q, float), np.array([[0.0, -100.0, 0.0]])) == outward: pass
        else: q = [q[1], q[0], q[3], q[2]]
        return obj(q, [face((0, 1, 2, 3))], (0, 0, 0), kind='ring', solid=False, mover=0)

    def lv(self, o):
        L = level(objects=[o], movers=[Mover('rotate', dict(axis='y', period_ticks=2160, psx_sign=-1, start_tick=0))])
        t = np.linspace(0, 2 * np.pi, 16, endpoint=False)
        L.view_points = np.array([(r * np.cos(a), y, r * np.sin(a)) for r in (0, 400, 800) for a in t
                                  for y in (0, -300)] + [(1300, -100, 1300)])    # last: a corner outside the ring
        return L

    def test_outward_panel_dropped_inward_kept(self):
        out, inn = self.ring(True), self.ring(False)
        self.assertEqual(chunks.never_seen(self.lv(out), out), {0})
        self.assertEqual(chunks.never_seen(self.lv(inn), inn), set())

    def test_no_view_points_or_not_ring_keeps_all(self):
        o = self.ring(True)
        L = self.lv(o); L.view_points = None
        self.assertEqual(chunks.never_seen(L, o), set())
        st = self.ring(True); st.model.kind = 'static'
        self.assertEqual(chunks.never_seen(self.lv(st), st), set())

    def test_dropped_ring_face_not_exported(self):
        o = self.ring(True)
        d = tempfile.mkdtemp()
        try: self.assertEqual([j for j in chunks.export_chunks(self.lv(o), d) if j.role == 'ring'], [])
        finally: shutil.rmtree(d, ignore_errors=True)


@unittest.skipUnless(DISC and os.path.isfile(DISC), 'needs SPIKE_DISC')
class DiscChunkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        with open_disc(DISC) as disc: cls.level = read_level(disc, 'ae_fossil_field')
        cls.tmp = tempfile.mkdtemp(prefix='spike_chunks_disc_')
        cls.jobs = chunks.export_chunks(cls.level, cls.tmp)

    @classmethod
    def tearDownClass(cls): shutil.rmtree(cls.tmp, True)

    def test_every_face_once(self):
        lv = self.level
        world = [j for j in self.jobs if j.kind == 'world']
        objs = [j for j in self.jobs if j.kind == 'object']
        n_world = sum(len(f['idx']) - 2 for m in lv.meshes if m.kind == 'terrain' for f in m.faces)
        n_world += sum(len(f['idx']) - 2 for o in lv.objects if chunks.role(o) == 'world' for f in o.model.faces)
        self.assertEqual(sum(j.tris for j in world), n_world)
        # objects: every mover, billboard, ring and the sky are their own jobs, one per placement
        want = [n for n, o in enumerate(lv.objects) if chunks.role(o) != 'world']
        self.assertEqual(sorted(j.placement for j in objs), want)
        for n, o in enumerate(lv.objects):
            if o.mover is not None: self.assertIn(n, want)
        for j in world + objs:
            self.assertLessEqual(j.tris, chunks.MAX_TRIS); self.assertLessEqual(j.convex, chunks.MAX_CONVEX)
            self.assertLessEqual(len(j.materials), chunks.MAX_MATERIALS)
        self.assertEqual({k for j in self.jobs for k in j.texanims}, set(range(len(lv.texanims))))

    @unittest.skipUnless(os.path.isfile(STUDIOMDL), 'needs tools/studiomdl')
    def test_compile(self):
        res = chunks.compile_chunks(self.jobs, STUDIOMDL, os.path.join(self.tmp, 'work'))
        self.assertEqual(set(res), {j.model for j in self.jobs})
        for model, folder in res.items():
            base = os.path.join(folder, os.path.basename(model)[:-4])
            for ext in ('.mdl', '.vvd', '.dx90.vtx'): self.assertTrue(os.path.isfile(base + ext), base + ext)
            solid = any(j.convex for j in self.jobs if j.model == model)
            self.assertEqual(os.path.isfile(base + '.phy'), solid, model)


if __name__ == '__main__':
    unittest.main()
