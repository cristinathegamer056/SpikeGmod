"""Real club and net models (builder/gadgetmodels.py, builder/rigid.py).

The RAM checks use captures made in the research copy on 2026-12-09 (git-ignored, game data):
research/captures/gadget_club_ram.bin (club held), gadget_net_ram.bin (net held), gadget_vram.npy (live VRAM).
Set SPIKE_CAPTURES to another folder if needed; without them those tests skip.
"""
import math, os, struct, tempfile, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
E8 = 0x80103000          # entry 8 load address (research/NOTES.md "Key finding")

def entry(n):
    from builder.disc import open_disc
    with open_disc(DISC) as d: return d.entry(n)

def cap(name):
    p = os.path.join(CAPS, name)
    if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
    return p

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDecode(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.d = entry(8)

    def test_bundle_items_parse_and_end_at_the_next(self):
        from builder.rigid import BLOCKS, RigidModel, bundle
        items = bundle(self.d, BLOCKS[0]); self.assertEqual(len(items), 20)
        for a, b in zip(items[:18], items[1:19]):          # item 19 (0x82F8) is the skeletal net, not rigid
            m = RigidModel(self.d, a); self.assertEqual(m.end + 4, b, hex(a))
        self.assertEqual(items[0], 0x3504); self.assertEqual(items[9], 0x5EF8); self.assertEqual(items[19], 0x82F8)

    def test_club_and_net_shapes(self):
        from builder import gadgetmodels as G
        club = G.club_parts(self.d); net = G.net_parts(self.d)
        self.assertEqual([(m.nv, m.nf) for _, m, _ in club], [(69, 61), (14, 16)])
        self.assertEqual([(m.nv, m.nf, m.nb) for _, m, _ in net], [(88, 96, 3)])
        blade = club[1][2]                                  # blade = diag(1, .5, 1) . v + (16, 74, -8)
        self.assertTrue(np.allclose(blade, club[1][1].v * [1, 0.5, 1] + [16, 74, -8]))

    def test_net_rest_pose_matches_the_menu_net(self):
        """The skeletal net posed with the draw code's constants equals the rigid net of the gadget menu (item 1)."""
        from builder import gadgetmodels as G
        from builder.rigid import RigidModel
        v = G.net_parts(self.d)[0][2]; r = RigidModel(self.d, 0x3B8C)
        self.assertEqual(r.nv, len(v))
        self.assertLessEqual(np.abs(v - r.v).max(), 8.0)              # PSX units; the net is ~300 long
        self.assertLess(np.abs(v - r.v).mean(), 3.0)                  # the menu copy differs a little (2.3 mean, 8 max)

    def test_net_pose_matches_the_measured_matrices(self):
        """Write trace of the net's bone matrices relative to Spike's matrix 15 (4 frames, idle, sway about 13 deg):
        bag t = (22.3..24.1, 181.3..185.0, -0.6..0.2). Rest pose (no sway) must be inside that, up to the sway."""
        from builder import gadgetmodels as G
        W = G.net_pose()
        self.assertTrue(np.allclose(W[1][1], [24, 184, 0]))
        self.assertTrue(np.allclose(W[1][0], [[-1, 0, 0], [0, -1, 0], [0, 0, 1]]))
        # bone 2 at measured sway angle a reproduces the measured tip: R(a) . (96, 0, 0) + bag
        a = math.radians(180 + 13.4); tip = np.array([96 * math.cos(a), 96 * math.sin(a), 0]) + [22.7, 181.3, -0.6]
        self.assertLess(np.abs(tip - [-71.3, 160.2, -7.7])[:2].max(), 2.0)

    def test_blade_keeps_its_gouraud_colours(self):
        """helper/clubglow: the blade's quads are gouraud blue / teal at the ends and white at the middle ring (cmd 0x38,
        colours [0, 2, 0, 2] / [1, 2, 1, 2]); the export must keep the white core, not average each face."""
        from builder import gadgetmodels as G
        from builder.build import read_tga
        blade = G.club_parts(self.d)[1][1]
        self.assertEqual(blade.pal[:3], [(0, 0, 248), (0, 128, 128), (248, 248, 248)])
        self.assertEqual(sorted({f['cmd'] for f in blade.faces}), [0x30, 0x38])
        self.assertIn('club_blade', G.GOURAUD_PARTS)
        with tempfile.TemporaryDirectory() as t:
            G.write_gadget('club', G.club_parts(self.d), np.zeros((512, 1024), np.uint16), t, 0.25, G.STATIC_TURN)
            tex = read_tga(os.path.join(t, 'materials', 'club_blade_colours.tga'))
            smd = open(os.path.join(t, 'club_ref.smd')).read().split('\n')
        seen = set()
        for i, line in enumerate(smd):
            if line != 'club_blade_colours': continue
            for v in smd[i + 1:i + 4]:
                f = v.split(); z = float(f[3]); u, w = float(f[7]), float(f[8])
                rgb = tuple(int(c) for c in tex[int((1 - w) * 256), int(u * 256), :3])
                # middle ring (PSX y 104 -> z = -(74 + 52) / 4 = -31.5) white; tip / base ends blue or teal
                if abs(z + 31.5) < 0.01: self.assertEqual(rgb, (248, 248, 248)); seen.add('mid')
                else: self.assertIn(rgb, [(0, 0, 248), (0, 128, 128)]); seen.add('end')
        self.assertEqual(seen, {'mid', 'end'})
        # the handle (flat faces) still uses the one-colour swatch
        self.assertNotIn('club', G.GOURAUD_PARTS)

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestAgainstRam(unittest.TestCase):
    """The decoded models are the bytes the game draws, at the addresses its draw code uses."""
    @classmethod
    def setUpClass(cls): cls.d = entry(8)

    def ram(self, name):
        with open(cap(name), 'rb') as f: return f.read()

    def test_club_descriptors_point_at_the_decoded_models(self):
        from builder.rigid import BLOCKS, RigidModel, bundle
        r = self.ram('gadget_club_ram.bin'); w = lambda a: struct.unpack_from('<I', r, a - 0x80000000)[0]
        self.assertEqual(r[0xEC2D2], 0)                                  # held gadget: 0 = club
        items = bundle(self.d, BLOCKS[0])
        for k, h in enumerate(items[:19]):                               # descriptor k at 0x800EC060 + 16k
            m = RigidModel(self.d, h); desc = 0x800EC060 + 16 * k
            self.assertEqual([w(desc + i) for i in (0, 4, 8, 12)],
                             [E8 + h, E8 + h + 12, E8 + m.faces_off, E8 + m.verts_off], hex(desc))
        for h in (0x3504, 0x5EF8):                                       # handle, blade bytes in RAM = disc
            m = RigidModel(self.d, h)
            self.assertEqual(r[E8 + h - 0x80000000:E8 + m.end - 0x80000000], self.d[h:m.end])

    def test_net_object_points_at_the_decoded_model(self):
        from builder.apeexport import Model
        r = self.ram('gadget_net_ram.bin'); w = lambda a: struct.unpack_from('<I', r, a - 0x80000000)[0]
        self.assertEqual(r[0xEC2D2], 1)                                  # held gadget: 1 = net
        m = Model(self.d, hdr=0x82F8, anim=0, keyed=(0, 0))
        cols = 0x82F8 + 12; bones = cols + 4 * m.ncol; verts = bones + 12 * m.nb; faces = verts + 8 * m.nv
        self.assertEqual([w(0x800E07D0 + i) for i in (0, 4, 8, 12, 16)], [E8 + o for o in (0x82F8, cols, faces, bones, verts)])
        self.assertEqual(r[E8 + 0x82F8 - 0x80000000:E8 + m.end - 0x80000000], self.d[0x82F8:m.end])

    def test_net_texture_matches_live_vram(self):
        from builder.apeexport import tim_stream
        from builder import gadgetmodels as G
        live = np.load(cap('gadget_vram.npy'))
        vram = np.zeros((512, 1024), np.uint16)
        for e in (5, 9): tim_stream(entry(e), vram)
        m = G.net_parts(self.d)[0][1]; n = 0
        for f in m.faces:
            if not f['tex']: continue
            tp, cl = f['tpage'], f['clut']; bx, by = (tp & 15) * 64, ((tp >> 4) & 1) * 256
            us = [u for u, _ in f['uv']]; vs = [v for _, v in f['uv']]
            blk = (slice(by + min(vs), by + max(vs) + 1), slice(bx + min(us) // 4, bx + max(us) // 4 + 1))   # 4-bit page
            self.assertTrue((vram[blk] == live[blk]).all()); n += vram[blk].size
            cy, cx = cl >> 6, (cl & 63) * 16
            self.assertTrue((vram[cy, cx:cx + 16] == live[cy, cx:cx + 16]).all())
        self.assertGreater(n, 1000)

@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompileGadgets(unittest.TestCase):
    def test_compiled_vertices_are_the_hand_frame_mesh(self):
        """What the game draws (.vvd, identity static_prop bone) = C . v . 0.25 in Spike's hand frame."""
        from builder import gadgetmodels as G, mdlread as R
        from builder.apeexport import C
        from builder.compile import compile_qc
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as t, open_disc(DISC) as disc:
            src = os.path.join(t, 'src'); names = G.export_gadgets(disc, src); d = disc.entry(8)
            for which in names:
                if which in (G.NET_SWAY, G.NET_CAPTURE): continue   # [helper/netsway] skinned: TestNetSway / TestNetCapture
                res = compile_qc(os.path.join(src, which + '.qc'), STUDIOMDL, os.path.join(t, 'work_' + which))
                mdl = os.path.join(res, which + '.mdl')
                self.assertTrue(os.path.exists(mdl[:-4] + '.phy'), which + ' has no collision model')
                self.assertEqual(R.bone_names(mdl), ['static_prop'])
                with open(mdl, 'rb') as f: hd = f.read()
                bi = struct.unpack_from('<i', hd, 160)[0]
                self.assertEqual(struct.unpack_from('<3f', hd, bi + 60), (0.0, 0.0, 0.0))     # bone rot
                pos, _ = R.vvd_lods(mdl[:-4] + '.vvd')[0]
                want = np.vstack([(v @ C.T) * 0.25 for _, _, v in {**G.PARTS, **G.SHOTS, **G.RADAR, **G.HOOP, **G.FLYER, **G.PUNCH, **G.RCCAR, **G.WATERNET}[which](d)])
                worst = max(np.abs(want - p).max(1).min() for p in pos)
                self.assertLess(worst, 0.001, which)
                if which in ('club', 'net'):
                    head = want[:, 2].min() < -abs(want[:, 2].max())  # head (blade / bag) along -Z
                    self.assertTrue(head, which)

    def test_lua_sizes_match_the_export(self):
        """gadget_draw.lua M.SIZE (reference boxes of the held gadgets) = the exported models' boxes."""
        import re
        from builder import gadgetmodels as G
        from builder.apeexport import C
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod',
                               'gadget_draw.lua')) as f: src = f.read()
        d = entry(8)
        for which in G.PARTS:
            m = re.search(which + r'\s*=\s*\{min = \{([^}]*)\}, max = \{([^}]*)\}\}', src)
            self.assertIsNotNone(m, which)
            lo, hi = (np.array([float(x) for x in g.split(',')]) for g in m.groups())
            v = np.vstack([(p @ C.T) * 0.25 for _, _, p in G.PARTS[which](d)])
            self.assertLess(np.abs(lo - v.min(0)).max(), 0.06, which)
            self.assertLess(np.abs(hi - v.max(0)).max(), 0.06, which)

@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestHeldOnCompiledSpike(unittest.TestCase):
    """The gadget mesh (hand frame) put on the COMPILED spike.mdl hand bone at the idle frame, as Garry's Mod does
    with the bone's matrix: the head (blade / bag) must end up above the hand, along the direction measured in the
    game. Would have caught a wrong axis conversion between the export and the compiled skeleton. (The in-game bug of
    2026-12-09 was not that: the bone-merged weapon ignored the bone; see gadget_draw.lua and its Lua tests.)"""

    @classmethod
    def setUpClass(cls):
        from builder import apeexport as X, mdlread as R
        from builder.compile import compile_qc
        cls.tmp = tempfile.TemporaryDirectory(); t = cls.tmp.name
        out = os.path.join(t, 'src'); X.export(DISC, out, which='spike')
        mdl = os.path.join(compile_qc(os.path.join(out, 'spike.qc'), STUDIOMDL, os.path.join(t, 'work')), 'spike.mdl')
        with open(mdl, 'rb') as f: d = f.read()
        names = R.bone_names(mdl); nb, bi = struct.unpack_from('<ii', d, 156)
        def bind(name):          # bone -> model at the bind pose (= idle frame 0) from mstudiobone_t.poseToBone @96
            P = np.array(struct.unpack_from('<12f', d, bi + names.index(name) * 216 + 96)).reshape(3, 4)
            Rb = P[:, :3].T; return Rb, -Rb @ P[:, 3]
        cls.hand = bind('spike_b14'); cls.root = bind('spike_b00'); cls.turn = R.ref_turn(mdl)

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def test_head_is_above_the_hand_at_idle(self):
        from builder import gadgetmodels as G
        from builder.apeexport import C
        d = entry(8); (Rb, tb), T = self.hand, self.turn
        hand = T @ tb
        for which in ('club', 'net'):      # the long gadgets (the slingback's Y is 15 u: its own test below)
            g = np.vstack([(p @ C.T) * 0.25 for _, _, p in G.PARTS[which](d)])
            w = (g @ Rb.T + tb) @ T.T                                    # as drawn in the model (z up)
            tip = w[g[:, 2].argmin()]
            self.assertGreater(tip[2], hand[2] + 25, which + ': head not above the hand')
            axis = T @ Rb @ [0, 0, -1]
            self.assertGreater(axis[2], 0.7, which + ': head axis not pointing up')

    def test_head_direction_matches_the_game(self):
        """Measured: capture gadget_club_ram.bin (club held, idle: matches anim_00 frame 6 within 0.03). Spike's
        matrices M[k] = bone k-1 at 0x800E9E40 - 15*32 + 32k; hand (bone 14) +Y in the root's frame = the club head."""
        with open(cap('gadget_club_ram.bin'), 'rb') as f: r = f.read()
        g = lambda a: np.array(struct.unpack_from('<9h', r, a - 0x80000000), float).reshape(3, 3) / 4096
        base = 0x800E9E40 - 15 * 32
        game = (np.linalg.inv(g(base + 32)) @ g(base + 15 * 32))[:, 1]
        from builder.apeexport import C
        game = C @ game / np.linalg.norm(game)                            # PSX root frame -> SMD root frame
        (Rh, _), (R0, _) = self.hand, self.root
        ours = R0.T @ Rh @ [0, 0, -1]                                     # gadget head in the root's frame
        self.assertGreater(float(ours @ game), math.cos(math.radians(15)), (ours, game))

class TestFallback(unittest.TestCase):
    def test_stand_ins_when_the_decode_fails(self):
        from builder import build
        with tempfile.TemporaryDirectory() as t:
            names = build.export_gadgets(os.path.join(t, 'no_such_disc.bin'), os.path.join(t, 'g'))
            self.assertEqual(names, ['club', 'net'])

            for n in names: self.assertTrue(os.path.exists(os.path.join(t, 'g', n + '.qc')))

    def test_stand_ins_point_minus_z(self):
        from builder import gadgets
        for boxes in (gadgets.club_boxes(), gadgets.net_boxes()):
            self.assertTrue(all(c[2] < 0 for c, *_ in boxes))

@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestSlingback(unittest.TestCase):
    """The slingback Y (block 0 item 3) and the band's anchor points the Lua draws (weapons/spike_slingback.lua)."""
    def test_item_and_band_points(self):
        import re
        from builder import gadgetmodels as G
        from builder.apeexport import Model
        d = entry(8)
        m = G.slingback_parts(d)[0][1]
        self.assertEqual((m.nv, m.nf), (14, 15))                   # gadgets study: 14 v / 15 f
        self.assertEqual(tuple(m.v[1]), (21, 58, 33))              # EXE 0x8009AE98: vertex 1 = tip A
        self.assertEqual(tuple(m.v[5]), (21, 61, -42))             # EXE 0x8009AEC8: vertex 5 (+0x28) = tip B
        sp = Model(d)
        k = 0xA28 // 8                                              # EXE 0x8009AFB0: Spike vertex data + 0xA28 = vertex 325
        self.assertEqual(sp.vbone[k], 15)                         # bone 15 (matrix 0x800F4930) = the left hand
        self.assertEqual(tuple(sp.vloc[k]), (28, -9, 4))
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'weapons',
                               'spike_slingback.lua')) as f: src = f.read()
        self.assertIn('TIP_A = psx(21, 58, 33)', src)
        self.assertIn('TIP_B = psx(21, 61, -42)', src)
        self.assertIn('LEFT = psx(28, -9, 4)', src)

    def test_pellet_items(self):
        from builder import gadgetmodels as G
        d = entry(8)
        sizes = {n: G.SHOTS[n](d)[0][1].nv for n in G.SHOTS}
        self.assertEqual(sizes, {'sling_shot': 14, 'sling_shot2': 27, 'sling_shot3': 21})

@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestHoop(unittest.TestCase):
    """Super Hoop items (helper/hoop, docs/hoop.md): item 4 = the hoop, item 12 = the charged ring, both on bone 0."""
    def test_items(self):
        from builder import gadgetmodels as G
        from builder.rigid import BLOCKS, bundle
        d = entry(8)
        h = G.HOOP['hoop'](d)[0][1]; r = G.HOOP['hoop_ring'](d)[0][1]
        self.assertEqual((h.nv, h.nf), (32, 32))                     # gadgets study: 32 v / 32 f
        self.assertEqual((r.nv, r.nf), (9, 8))
        self.assertEqual(bundle(d, BLOCKS[0])[4], 0x500C)            # gadgets study table
        self.assertEqual(bundle(d, BLOCKS[0])[12], 0x69A8)
        self.assertEqual((h.v.min(0).tolist(), h.v.max(0).tolist()), ([-85, -10, -85], [85, 10, 85]))   # flat, round
        self.assertEqual((r.v.min(0).tolist(), r.v.max(0).tolist()), ([-155, 0, -155], [155, 0, 155]))
        self.assertTrue(all(f['tex'] and f['cmd'] & 2 and (f['tpage'] >> 5) & 3 == 1 for f in r.faces))   # additive

    def test_header_bone_is_matrix_1(self):
        """Header +4 (the matrix index the draw uses, EXE 0x800988D0 lhu 4(header)) = 1 for both items."""
        from builder.rigid import BLOCKS, bundle
        d = entry(8)
        for item in (4, 12):
            self.assertEqual(struct.unpack_from('<H', d, bundle(d, BLOCKS[0])[item] + 4)[0], 1, item)

@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestFlyer(unittest.TestCase):
    """Sky Flyer items (helper/flyer, docs/flyer.md): item 6 = stick + blades, item 18 = the spinning blur, hand frame."""
    def test_items(self):
        from builder import gadgetmodels as G
        from builder.rigid import BLOCKS, bundle
        d = entry(8)
        f = G.FLYER['flyer'](d)[0][1]; b = G.FLYER['flyer_blur'](d)[0][1]
        self.assertEqual((f.nv, f.nf), (20, 14))                     # gadgets study: 20 v / 14 f
        self.assertEqual((b.nv, b.nf), (7, 8))
        self.assertEqual(bundle(d, BLOCKS[0])[6], 0x5560)
        self.assertEqual(bundle(d, BLOCKS[0])[18], 0x81C4)
        self.assertEqual((f.v.min(0).tolist(), f.v.max(0).tolist()), ([12, -109, -44], [17, 105, 30]))   # blades along y
        self.assertEqual((b.v.min(0).tolist(), b.v.max(0).tolist()), ([17, -146, -146], [17, 146, 146]))  # disc, x = 17
        # blades and blur: semi-transparent, tpage 0x3E (mode 1 = additive) -> '_add' materials
        self.assertTrue(all(fc['cmd'] & 2 and (fc['tpage'] >> 5) & 3 == 1 for fc in f.faces if fc['tex']))
        self.assertTrue(all(fc['tex'] and fc['cmd'] & 2 and (fc['tpage'] >> 5) & 3 == 1 for fc in b.faces))
        self.assertEqual(sum(1 for fc in f.faces if fc['tex']), 8)   # 8 textured blade faces, 6 plain stick faces

    def test_export_writes_both(self):
        import tempfile
        from builder import gadgetmodels as G
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as out:
            with open_disc(DISC) as disc: names = G.export_gadgets(disc, out)
            self.assertIn('flyer', names); self.assertIn('flyer_blur', names)
            for n in ('flyer', 'flyer_blur'):
                with open(os.path.join(out, n + '.qc')) as fh: self.assertIn('$modelname "spikegmod/%s.mdl"' % n, fh.read())
            with open(os.path.join(out, 'flyer_blur_ref.smd')) as fh: smd = fh.read()
            self.assertIn('_add', smd)                                 # additive material (build.py: $additive)


@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestPunch(unittest.TestCase):
    """Magic Punch items (helper/punch, docs/punch.md): item 10 = glove, item 5 = lazy-tongs spring, bone 0 frame."""
    def test_items(self):
        from builder import gadgetmodels as G
        from builder.rigid import BLOCKS, bundle
        d = entry(8)
        g = G.PUNCH['punch_glove'](d)[0][1]; s = G.PUNCH['punch_spring'](d)[0][1]
        self.assertEqual((g.nv, g.nf, s.nv, s.nf), (22, 29, 6, 4))              # gadgets study table
        self.assertEqual((bundle(d, BLOCKS[0])[10], bundle(d, BLOCKS[0])[5]), (0x6084, 0x54A8))
        self.assertEqual((g.v.min(0).tolist(), g.v.max(0).tolist()), ([-49, -42, -99], [49, 41, 0]))   # fist along -z
        self.assertEqual((s.v.min(0).tolist(), s.v.max(0).tolist()), ([-51, 0, -512], [51, 0, 0]))    # strip along -z
        self.assertFalse(any(f['tex'] for f in g.faces))                       # plain colours (red glove)
        self.assertTrue(all(f['tex'] and (f['tpage'], f['clut']) == (0x3E, 0x7DBB) for f in s.faces))

    def test_menu_pose(self):
        # 0x8007CAE0(menu matrix, 0x555, 0): spring z x 1365/4096, glove at z -430 x 1365/4096, both moved by (0, -16, -64)
        from builder import gadgetmodels as G
        parts = dict((n, v) for n, _, v in G.PUNCH['punch'](entry(8)))
        e = 0x555 / 4096
        self.assertAlmostEqual(parts['punch_spring'][:, 2].min(), -64 - 512 * e, 6)
        self.assertAlmostEqual(parts['punch_glove'][:, 2].max(), -64 - 430 * e, 6)
        self.assertAlmostEqual(parts['punch_glove'][:, 2].min(), -64 - 430 * e - 99, 6)
        self.assertEqual(parts['punch_glove'][:, 1].max(), 41 - 16)

    def test_export_writes_all(self):
        from builder import gadgetmodels as G
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as out:
            with open_disc(DISC) as disc: names = G.export_gadgets(disc, out)
            for n in ('punch', 'punch_glove', 'punch_spring'):
                self.assertIn(n, names)
                with open(os.path.join(out, n + '.qc')) as fh: self.assertIn('$modelname "spikegmod/%s.mdl"' % n, fh.read())
            self.assertTrue(os.path.exists(os.path.join(out, 'materials', 'gadget_p003e_c7dbb.tga')))   # cut-out tongs


@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestRCCar(unittest.TestCase):
    """RC Car items (helper/rccar, docs/rccar.md): item 7 = the remote (hand frame), item 11 = the car (its own frame,
    origin at its bottom, PSX -Z = its nose)."""
    def test_items(self):
        from builder import gadgetmodels as G
        d = entry(8)
        r = G.RCCAR['rccar'](d)[0][1]; c = G.RCCAR['rccar_car'](d)[0][1]
        self.assertEqual((c.nv, c.nf), (46, 44))                     # gadgets study: 46 v / 44 f
        self.assertEqual((r.nv, r.nf), (21, 21))
        self.assertEqual((c.v.min(0).tolist(), c.v.max(0).tolist()), ([-40, -58, -71], [40, 1, 65]))   # sits on y = 0
        self.assertEqual((r.v.min(0).tolist(), r.v.max(0).tolist()), ([-7, -18, -71], [22, 132, -2]))
        self.assertEqual({fc['tpage'] for fc in c.faces if fc['tex']}, {0x1E})
        self.assertEqual({fc['clut'] for fc in c.faces if fc['tex']}, {0x7E7B, 0x7F7B})

    def test_export_writes_both(self):
        import tempfile
        from builder import gadgetmodels as G
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as out:
            with open_disc(DISC) as disc: names = G.export_gadgets(disc, out)
            for n in ('rccar', 'rccar_car'):
                self.assertIn(n, names)
                with open(os.path.join(out, n + '.qc')) as fh: self.assertIn('$modelname "spikegmod/%s.mdl"' % n, fh.read())
            with open(os.path.join(out, 'rccar_car_ref.smd')) as fh: smd = fh.read()
            self.assertIn('gadget_p001e_c7f7b', smd)
            self.assertTrue(os.path.exists(os.path.join(out, 'materials', 'gadget_p001e_c7e7b.tga')))


if __name__ == '__main__': unittest.main()


@unittest.skipUnless(DISC, 'SPIKE_DISC unset')
class TestWaterNet(unittest.TestCase):
    """[helper/sounds2] Water Net items (docs/waternet.md): item 8 = the net in Spike's hand while he swims (hand frame,
    EXE 0x80063BBC), item 13 = the flying net (EXE 0x8007C78C)."""
    def test_items(self):
        from builder import gadgetmodels as G
        d = entry(8)
        h = G.WATERNET['waternet'](d)[0][1]; n = G.WATERNET['waternet_shot'](d)[0][1]
        self.assertEqual((h.nv, h.nf), (29, 35))
        self.assertEqual((n.nv, n.nf), (32, 34))
        self.assertEqual((h.v.min(0).tolist(), h.v.max(0).tolist()), ([8, -24, -28], [84, 84, 38]))
        self.assertEqual((n.v.min(0).tolist(), n.v.max(0).tolist()), ([-52, -47, -56], [52, -4, 56]))   # a bowl, rim at y -4
        self.assertEqual({fc['tpage'] for fc in h.faces if fc['tex']} | {fc['tpage'] for fc in n.faces if fc['tex']}, {0x3E})

    def test_export_writes_both(self):
        import tempfile
        from builder import gadgetmodels as G
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as out:
            with open_disc(DISC) as disc: names = G.export_gadgets(disc, out)
            for n in ('waternet', 'waternet_shot'):
                self.assertIn(n, names)
                self.assertTrue(os.path.exists(os.path.join(out, n + '.qc')), n)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestNetModulation(unittest.TestCase):
    """helper/netglow: the net mesh's PSX texture modulation colours (record's last word) are baked, drawn unlit."""
    @classmethod
    def setUpClass(cls):
        from builder.apeexport import tim_stream
        from builder.disc import open_disc
        with open_disc(DISC) as disc:
            cls.d = disc.entry(8); cls.vram = np.zeros((512, 1024), np.uint16)
            for e in (5, 9): tim_stream(disc.entry(e), cls.vram)

    def test_record_colours(self):
        from builder import gadgetmodels as G
        m = G.net_parts(self.d)[0][1]
        tex = [f for f in m.faces if f['tex']]
        self.assertEqual(len(tex), 38)
        pats = {(f['cmd'], tuple(f['tcol'][:4] if f['cmd'] & 0x10 else f['tcol'][:1])) for f in tex}
        self.assertIn((0x3E, (7, 7, 22, 22)), pats); self.assertIn((0x2E, (2,)), pats)
        self.assertEqual(m.pal[22], (128, 128, 128)); self.assertEqual(m.pal[7], (40, 48, 72))
        f = next(f for f in tex if f['tcol'][:4] == [7, 7, 22, 22])
        self.assertEqual(G.tex_rgbs(m, f), [(40, 48, 72)] * 2 + [(128, 128, 128)] * 2)

    def test_bake_at_the_vertices(self):
        from builder import gadgetmodels as G
        from builder.apeexport import sample_page
        page = np.full((256, 256, 4), 200, np.uint8)
        uv = [(190, 60), (190, 0), (128, 60), (128, 0)]
        out = G.modulate(page, uv, [(40, 48, 72), (40, 48, 72), (128, 128, 128), (128, 128, 128)])
        self.assertEqual(tuple(out[30, 128, :3]), (200, 200, 200))              # u 128 edge: colour 22 = as is
        self.assertEqual(tuple(out[30, 190, :3]), tuple(np.round(200 * np.array([40, 48, 72]) / 128).astype(int)))
        mid = out[30, 159, :3].astype(int)
        self.assertTrue(all(100 < c < 200 for c in mid), mid)                    # in between
        self.assertEqual(tuple(out[100, 100, :3]), (200, 200, 200))              # outside the face: untouched
        self.assertEqual(out[30, 150, 3], 200)                                    # alpha kept

    def test_export_uses_baked_unlit_materials(self):
        from builder import gadgetmodels as G
        from builder.build import convert_materials
        with tempfile.TemporaryDirectory() as t:
            mats = G.write_gadget('net', G.net_parts(self.d), self.vram, t, 0.25, G.STATIC_TURN)
            self.assertTrue(mats and all(G.is_modulated(x) and x.endswith('_add') for x in mats), mats)
            smd = open(os.path.join(t, 'net_ref.smd')).read()
            self.assertNotIn('gadget_p003e_c7f3b_add', smd)
            convert_materials(os.path.join(t, 'materials'), os.path.join(t, 'out'))
            vmt = open(os.path.join(t, 'out', mats[0] + '.vmt')).read()
            self.assertIn('"UnlitGeneric"', vmt); self.assertIn('"$additive" "1"', vmt)
            self.assertNotIn('VertexLitGeneric', vmt)
        self.assertFalse(G.is_modulated('gadget_p003e_c7f3b_add')); self.assertFalse(G.is_modulated('club_colours'))
        self.assertEqual(G.MODULATE_PARTS, {'net'})      # other gadgets keep their look (listed in NOTES for later)


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestNetSway(unittest.TestCase):
    """[helper/netsway] net_sway.mdl = the held net with 3 bones (handle, bag, tip) so the Lua can sway the bag
    (core/net_sway.lua, vanilla EXE 0x80098FEC). Its rest pose must be today's net exactly."""
    @classmethod
    def setUpClass(cls):
        from builder import gadgetmodels as G
        from builder.compile import compile_qc
        from builder.disc import open_disc
        cls.tmp = tempfile.TemporaryDirectory(); t = cls.tmp.name
        with open_disc(DISC) as disc:
            cls.names = G.export_gadgets(disc, os.path.join(t, 'src')); cls.d = disc.entry(8)
        cls.mdl = {w: os.path.join(compile_qc(os.path.join(t, 'src', w + '.qc'), STUDIOMDL, os.path.join(t, 'work_' + w)),
                                   w + '.mdl') for w in (G.NET_SWAY, 'net')}

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def bones(self):
        with open(self.mdl['net_sway'], 'rb') as f: hd = f.read()
        nb, bi = struct.unpack_from('<ii', hd, 156); out = []
        for i in range(nb):
            o = bi + i * 216
            P = np.array(struct.unpack_from('<12f', hd, o + 96)).reshape(3, 4)       # poseToBone
            Rb = P[:, :3].T; out.append((struct.unpack_from('<i', hd, o + 4)[0], Rb, -Rb @ P[:, 3]))
        return out

    def test_three_bones_at_the_vanilla_offsets(self):
        from builder import gadgetmodels as G, mdlread as R
        from builder.apeexport import C
        self.assertIn(G.NET_SWAY, self.names)
        self.assertEqual(R.bone_names(self.mdl['net_sway']), ['net_handle', 'net_bag', 'net_tip'])
        (p0, R0, t0), (p1, R1, t1), (p2, R2, t2) = self.bones()
        self.assertEqual((p0, p1, p2), (-1, 0, 1))
        self.assertTrue(np.allclose(R0, np.eye(3), atol=1e-5) and np.allclose(t0, 0, atol=1e-5))
        # bag = C . [Rz(180) | (24, 184, 0)] . C^T x 0.25, tip = bag . [I | (96, 0, 0)] (EXE 0x800991A8.., 0x80099254..)
        W = G.net_pose()
        for (Rw, tw), Rb, tb in ((W[1], R1, t1), (W[2], R2, t2)):
            self.assertTrue(np.allclose(Rb, C @ Rw @ C.T, atol=1e-5), Rb)
            self.assertTrue(np.allclose(tb, C @ tw * 0.25, atol=1e-4), tb)
        self.assertTrue(np.allclose(t1, [6, 0, -46], atol=1e-4) and np.allclose(t2, [-18, 0, -46], atol=1e-4))

    def test_lua_core_uses_the_same_offsets(self):
        import re
        from builder import gadgetmodels as G
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                               'net_sway.lua')) as f: src = f.read()
        for name, want in (('BAG', G.NET_BAG), ('TIP', G.NET_TIP)):
            m = re.search(r'M\.' + name + r' = \{([^}]*)\}', src)
            self.assertEqual(tuple(int(x) for x in m.group(1).split(',')), tuple(want), name)

    def test_rest_pose_is_todays_net(self):
        """Every vertex where net.mdl has it (the hand-frame mesh C . v . 0.25), skinned to its own bone."""
        from builder import gadgetmodels as G, mdlread as R
        from builder.apeexport import C
        pos, bone = R.vvd_lods(self.mdl['net_sway'][:-4] + '.vvd')[0]
        old, _ = R.vvd_lods(self.mdl['net'][:-4] + '.vvd')[0]
        want = (G.net_parts(self.d)[0][2] @ C.T) * 0.25
        vb = G.net_vbones(self.d)['net']
        self.assertLess(max(np.abs(want - p).max(1).min() for p in pos), 0.001)
        self.assertLess(max(np.abs(pos - w).max(1).min() for w in want), 0.001)   # every source vertex is there
        for p, b in zip(pos, bone):          # its bone = the source vertex's (any of them where several coincide)
            same = np.abs(want - p).max(1) < 0.001
            self.assertIn(b, set(vb[same].tolist()), p)
        self.assertEqual(sorted(set(vb.tolist())), [0, 1, 2])
        # same point set as the static net.mdl (today's held net)
        self.assertLess(max(np.abs(old - p).max(1).min() for p in pos), 0.001)
        self.assertLess(max(np.abs(pos - p).max(1).min() for p in old), 0.001)

    def test_idle_sequence_is_the_bind_pose(self):
        """studiomdl turns a sequence's root +90 yaw; the idle SMD pre-turns it back, so no bone moves in '@idle'
        (the default pose, before the Lua sets the bones, is the rest pose)."""
        with open(self.mdl['net_sway'], 'rb') as f: d = f.read()
        nanim, ai = struct.unpack_from('<ii', d, 180)
        self.assertEqual(nanim, 1)
        p = ai + struct.unpack_from('<i', d, ai + 56)[0]
        self.assertEqual(struct.unpack_from('<B', d, p)[0], 255)                 # no animated bone at all


@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestNetCapture(unittest.TestCase):
    """[helper/capture] net_capture.mdl = the rigid menu net (EXE 0x8007BD38 draws item 1 during a capture) with a bone
    per pinned vertex (table 0x800B2140), so the Lua can pin the bag onto the struggling monkey."""
    @classmethod
    def setUpClass(cls):
        from builder import gadgetmodels as G
        from builder.compile import compile_qc
        from builder.disc import open_disc
        cls.tmp = tempfile.TemporaryDirectory(); t = cls.tmp.name
        with open_disc(DISC) as disc:
            cls.names = G.export_gadgets(disc, os.path.join(t, 'src')); cls.d = disc.entry(8)
        cls.mdl = os.path.join(compile_qc(os.path.join(t, 'src', G.NET_CAPTURE + '.qc'), STUDIOMDL,
                                          os.path.join(t, 'work')), G.NET_CAPTURE + '.mdl')

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def test_bones_and_pin_vertices(self):
        from builder import gadgetmodels as G, mdlread as R
        from builder.apeexport import C
        self.assertIn(G.NET_CAPTURE, self.names)
        self.assertEqual(R.bone_names(self.mdl), ['net_handle'] + ['net_pin%d' % i for i in range(1, 7)])
        pos, bone = R.vvd_lods(self.mdl[:-4] + '.vvd')[0]
        V = (G.net_capture_parts(self.d)[0][2] @ C.T) * 0.25
        self.assertLess(max(np.abs(V - p).max(1).min() for p in pos), 0.001)      # item 1's rest positions
        for i, k in enumerate(G.NET_CAPTURE_PINS):                                  # each pin vertex on its own bone
            on = [b for p, b in zip(pos, bone) if np.abs(p - V[k]).max() < 0.001]
            self.assertTrue(on and all(b == i + 1 for b in on), (k, on))
        self.assertEqual(sum(1 for b in bone if b != 0), sum(1 for p in pos if any(np.abs(p - V[k]).max() < 0.001 for k in G.NET_CAPTURE_PINS)))

    def test_lua_core_has_the_same_pins(self):
        import re
        from builder import gadgetmodels as G
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                               'capture.lua')) as f: src = f.read()
        got = tuple(int(v) for v in re.findall(r'\{bone = \d+, vert = (\d+)', src))
        self.assertEqual(got, G.NET_CAPTURE_PINS)
