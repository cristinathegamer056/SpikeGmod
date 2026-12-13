"""Level decoder (builder/levels/leveldata.py): Fossil Field mesh, textures and ground height map.

The stub test builds a tiny level block by hand (not game data). The disc tests need SPIKE_DISC and check the numbers
written in the dev level notes (private; players: README.md "Levels").
"""
import os, struct, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')


def stub_level():
    """A hand-made level block in the entry-91 layout (the dev level notes (private; players: README.md "Levels")): header of word offsets, a model bundle with
    one model, and a placement list that places it twice."""
    # model: header 0x18 B, 2 colours, 4 verts, a textured quad (7 words), a gouraud triangle (4 words), end word
    cols = [(10, 20, 30), (200, 100, 50)]
    verts = [(0, 0, 0), (100, 0, 0), (0, 0, 100), (100, -50, 100)]
    nv, ncol = len(verts), len(cols)
    fw = (0x18 + 4 * ncol + 8 * nv) // 4
    model = struct.pack('<IHHIHHHHHH', 0x00081000, 1, 1, 1, 0, ncol, ncol + 6, nv, fw, 0)
    model += b''.join(struct.pack('<4B', *c, 0) for c in cols)
    model += b''.join(struct.pack('<3hh', *v, 0) for v in verts)
    quad = bytes([13, 7, 1, 0x3C]) + struct.pack('<4H', 0, 1, 2, 3)
    quad += bytes([1, 2]) + struct.pack('<H', 0x3DA6)          # uv0, CLUT
    quad += bytes([3, 4]) + struct.pack('<H', 0x0089)          # uv1, TPAGE
    quad += bytes([5, 6, 7, 8]) + bytes([0, 1, 1, 0])          # uv2, uv3, shade (palette) indices
    tri = bytes([7, 4, 1, 0x30]) + struct.pack('<4H', 3, 2, 1, 0) + bytes([1, 0, 1, 0])
    model += quad + tri + b'\0\0\0\0'
    # ground: 2 x 1 cells; cell 0 drawn (bit 0) and textured (bit 1), tile 1 (bits 3-6), orientation 0; cell 1 hidden
    gpal = [(1, 2, 3), (4, 5, 6)]
    ground = struct.pack('<HHI', 2, 1, len(gpal)) + struct.pack('<2I', 0x60000 | 0x0B, 0x60000)
    ground += b''.join(struct.pack('<4B', *c, 0) for c in gpal)
    ground += bytes([0, 1, 1, 0, 0, 1, 0, 0]) + bytes(8)                       # colour indices per corner, 2 quads
    ground += struct.pack('<6h', -1536, -1536, -1536, -1600, -1600, -1600) + struct.pack('<2h', -1700, -1536)
    ground += bytes(-len(ground) % 4)
    # block: header (4 words) | ground | bundle | model | placements
    hdr = 0
    gnd = 0x10
    bundle = gnd + len(ground)
    mdl = bundle + 8
    place = mdl + len(model)
    places = struct.pack('<I', 2) + struct.pack('<IhhhH', 0, 512, -1536, -1024, 0) + struct.pack('<IhhhH', 0, 0, 0, 0, 0)
    d = struct.pack('<4I', 0, (gnd - hdr) // 4, (bundle - hdr) // 4, (place - hdr) // 4)
    d += ground + struct.pack('<II', 1, (mdl - bundle) // 4) + model + places
    return d, hdr


class TestStub(unittest.TestCase):
    def test_stub_level_parses(self):
        from builder.levels.leveldata import parse_block
        d, hdr = stub_level()
        meshes, ground = parse_block(d, hdr)
        self.assertEqual(len(meshes), 3)                                   # 2 placements + the terrain
        self.assertEqual(sum(len(m.verts) for m in meshes), 8 + 8)
        self.assertEqual(sum(len(m.faces) for m in meshes), 4 + 2)
        m = meshes[0]
        self.assertEqual(m.verts.shape, (4, 3))
        self.assertEqual(m.verts[3].tolist(), [612, -1586, -924])          # model vertex + placement
        q, t = m.faces
        self.assertEqual(tuple(q['idx']), (0, 1, 2, 3))
        self.assertEqual(q['uv'], [(1, 2), (3, 4), (5, 6), (7, 8)])
        self.assertEqual((q['tpage'], q['clut']), (0x0089, 0x3DA6))
        self.assertEqual(q['vcol'], [(10, 20, 30), (200, 100, 50), (200, 100, 50), (10, 20, 30)])
        self.assertEqual(tuple(t['idx']), (3, 2, 1))
        self.assertEqual(t['vcol'], [(200, 100, 50), (10, 20, 30), (200, 100, 50)])
        self.assertEqual(m.kind, 'static')
        self.assertEqual(meshes[1].verts[1].tolist(), [100, 0, 0])

    def test_stub_terrain(self):
        from builder.levels.leveldata import parse_block
        d, hdr = stub_level()
        meshes, g = parse_block(d, hdr)
        self.assertEqual((g.w, g.h, g.cell), (2, 1, 512))
        t = meshes[2]
        self.assertEqual(t.kind, 'terrain')
        # corners (2 rows x 3) then centres; x = -w*256 + 512*col, z = -h*256 + 512*row (EXE 0x80043400)
        self.assertEqual(t.verts[:6].tolist(), [[-512, -1536, -256], [0, -1536, -256], [512, -1536, -256],
                                                [-512, -1600, 256], [0, -1600, 256], [512, -1600, 256]])
        self.assertEqual(t.verts[6:].tolist(), [[-256, -1700, 0], [256, -1536, 0]])
        a, b = t.faces                                                     # cell 0 only: 2 quads through the centre
        self.assertEqual(tuple(a['idx']), (0, 3, 6, 4))                    # c00, c10, centre, c11
        self.assertEqual(tuple(b['idx']), (0, 6, 1, 4))                    # c00, centre, c01, c11
        self.assertEqual((a['tpage'], a['clut']), (0x18, ((240 + 1) << 6) | 0x37))
        self.assertEqual(a['uv'], [(64, 63), (64, 0), (95, 31), (127, 0)])  # tile 1 = u + 64, orientation 0
        self.assertEqual(b['uv'], [(64, 63), (95, 31), (127, 63), (127, 0)])
        self.assertEqual(a['vcol'], [(1, 2, 3), (4, 5, 6), (4, 5, 6), (1, 2, 3)])
        self.assertEqual(b['vcol'], [(1, 2, 3), (4, 5, 6), (1, 2, 3), (1, 2, 3)])
        self.assertEqual(g.height(-512, -256), -1536)

    def test_stub_no_terrain(self):
        """Stadium Attack (entry 288, GAME DATA s8): the ground slot is ONE word (u16 w, u16 h, the grid size) and the
        bundle follows at once: no height map, every floor is a model. The reader must not read a ground there."""
        from builder.levels.leveldata import parse_block
        d, hdr = stub_level()
        _, gw, bw, pw = struct.unpack_from('<4I', d, 0)
        model_part = d[4 * bw:]                                            # bundle, model, placements
        d2 = struct.pack('<4I', 3, 4, 5, 5 + (pw - bw)) + struct.pack('<HH', 40, 56) + model_part
        meshes, g = parse_block(d2, 0)
        self.assertIsNone(g)
        self.assertEqual(len(meshes), 2)                                   # the 2 placements, no terrain
        self.assertNotIn('terrain', [m.kind for m in meshes])


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestStadiumBlock(unittest.TestCase):
    def test_stadium_block_has_no_ground(self):
        """GAME DATA (docs/stadium.md): entry 288 block 0x80C, 120 models, 137 placements, no height map."""
        from builder.disc import open_disc
        from builder.levels.leveldata import parse_block, words
        with open_disc(DISC) as disc: d = disc.entry(288)
        self.assertEqual(words(d, 0x4D0, 1)[0], 0x80C)
        meshes, g = parse_block(d, 0x80C)
        self.assertIsNone(g)
        self.assertEqual(len(meshes), 137)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestFossilField(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        with open_disc(DISC) as disc: cls.lv = read_level(disc, 'ae_fossil_field')

    def test_fossil_field_counts(self):
        lv = self.lv
        # the dev level notes (private; players: README.md "Levels") "Fossil Field numbers" (GAME DATA, entry 91)
        self.assertEqual(len(lv.meshes), 53)                                # 52 placements + the terrain
        self.assertEqual(sum(len(m.verts) for m in lv.meshes), 1303 + 841)
        self.assertEqual(sum(len(m.faces) for m in lv.meshes), 1064 + 646)
        self.assertEqual(sorted({m.model for m in lv.meshes if m.kind != 'terrain'}), list(range(23)))
        kinds = {}
        for m in lv.meshes: kinds[m.kind] = kinds.get(m.kind, 0) + 1
        self.assertEqual(kinds, {'static': 24, 'billboard': 24, 'ring': 3, 'sky': 1, 'terrain': 1})
        self.assertEqual(len(lv.textures), 39)                              # 34 model + 5 terrain keys
        for m in lv.meshes:
            for f in m.faces:
                self.assertLess(max(f['idx']), len(m.verts))
                self.assertEqual(len(f['vcol']), len(f['idx']))
                if f['tex']:
                    self.assertIn((f['tpage'], f['clut']), lv.textures)
        for t in lv.textures.values():
            self.assertEqual((t.shape, t.dtype), ((256, 256, 4), np.uint8))

    def test_fossil_field_bounds(self):
        # walkable level (static + billboard models), x 0.25 = GMod units: the dev level notes (private; players: README.md "Levels")
        v = np.concatenate([m.verts for m in self.lv.meshes if m.kind in ('static', 'billboard')]) * 0.25
        size = v.max(0) - v.min(0)
        np.testing.assert_allclose(size, [2052, 992, 1991.5], atol=1)
        self.assertEqual(v[:, 1].max(), -1536 * 0.25)       # PSX y points down: the lowest point is the ground plane
        t = [m for m in self.lv.meshes if m.kind == 'terrain'][0].verts * 0.25
        np.testing.assert_allclose(t.max(0) - t.min(0), [2560, 858.25, 2560])   # 20 x 512-unit cells

    def test_fossil_field_ground_and_start(self):
        g = self.lv.ground
        self.assertEqual((g.w, g.h, g.cell), (20, 20, 512))
        self.assertEqual(g.corners.shape, (21, 21)); self.assertEqual(g.centres.shape, (20, 20))
        self.assertEqual(self.lv.start, (1280, -1536, -3072))
        self.assertEqual(g.height(1280, -3072), -1536)       # Spike stands on the ground at the start
