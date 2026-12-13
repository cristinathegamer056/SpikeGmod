"""Fossil Field's vanilla edge walls (s10, helper/fossil-borders; the dev level notes (private; players: README.md "Levels") "Edge walls").

Stub tests check the column filter and the clip brushes on hand-made data; the disc tests need SPIKE_DISC and check
the GAME DATA numbers in the doc (the layer-0 ring, the class-3 push zones) and that the map source only gains the
clip entity.
"""
import os, re, shutil, struct, tempfile, unittest

DISC = os.environ.get('SPIKE_DISC')
INSIDE_CELLS = 259   # GAME DATA: open cells inside the ring = cols 2-18 x rows 2-16 (255) + row 1 cols 10-18 (9)
                     # - col 18 rows 12-16 (5, wall cells)


def _rec(cx, layer, cz, top, shape=0, surface=6, nxt=-1, hx=256, hz=256):
    return dict(i=0, cx=cx, layer=layer, cz=cz, hx=hx, top=top, hz=hz, surface=surface, next=nxt, shape=shape)


class TestStub(unittest.TestCase):
    def test_keep_filter_skips_before_shape_check(self):
        """columns.solids(keep=...) leaves refused records out before the shape check: an undecoded shape (59) in
        another layer does not stop the edge walls (Fossil Field's tree trunks are shape 59 in layer 3)."""
        from builder.levels import columns as C
        recs = [_rec(0, 0, 0, 5120, surface=0x8000, nxt=1), _rec(0, 3, 0, 1280, shape=59)]
        for i, r in enumerate(recs): r['i'] = i
        grid = [0]
        with self.assertRaises(ValueError): C.solids(1, 1, grid, recs)
        out = C.solids(1, 1, grid, recs, keep=lambda r: r['layer'] == 0)
        self.assertEqual(len(out), 1)
        self.assertEqual((out[0]['bottom'], out[0]['top'], out[0]['surface']), (0, (5120, 0, 0), 0x8000))
        self.assertEqual(out[0]['poly'], [(-256, -256), (256, -256), (256, 256), (-256, 256)])

    def test_vmf_clip_entity(self):
        """Level.clips -> one func_detail whose every face is the clip tool material; nothing else changes."""
        from builder.levels import vmf
        from builder.tests.test_levels_map import stub_level
        lv = stub_level()
        tmp = tempfile.mkdtemp(prefix='spike_clip_')
        try:
            a, b = os.path.join(tmp, 'a.vmf'), os.path.join(tmp, 'b.vmf')
            vmf.write_vmf(a, 'ae_test', [], lv)
            lv.clips = [dict(poly=[(-512, -512), (512, -512), (512, 512), (-512, 512)], bottom=0,
                             top=(5120, 0, 0), surface=0x8000, shape=0, recs=[])]
            vmf.write_vmf(b, 'ae_test', [], lv)
            ta, tb = open(a).read(), open(b).read()
        finally:
            shutil.rmtree(tmp, True)
        self.assertEqual(tb.count('"classname" "func_detail"'), 1)
        self.assertEqual(tb.count('"material" "%s"' % vmf.CLIP_MATERIAL), 6)       # a box: 6 faces
        self.assertNotIn(vmf.NODRAW_MATERIAL, tb)
        self.assertEqual(_strip_ids(_drop_detail(tb)), _strip_ids(ta))

    def test_clip_material_staged(self):
        from builder.levels import mapcompile
        self.assertIn('"%compileclip" 1', mapcompile.CLIP_VMT)


def _drop_detail(t):
    """The VMF text without its func_detail entities."""
    out, lines, i = [], t.split('\n'), 0
    while i < len(lines):
        if lines[i] == 'entity' and '"classname" "func_detail"' in lines[i + 3]:
            depth, i = 0, i + 1
            while True:
                if lines[i].strip() == '{': depth += 1
                elif lines[i].strip() == '}':
                    depth -= 1
                    if depth == 0: break
                i += 1
            i += 1; continue
        out.append(lines[i]); i += 1
    return '\n'.join(out)


def _strip_ids(t): return re.sub(r'"id" "\d+"', '"id" ""', t)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestFossilEdges(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        from builder.levels.leveldata import read_level
        with open_disc(DISC) as disc:
            cls.d = disc.entry(91)
            cls.lv = read_level(disc, 'ae_fossil_field')

    def test_layer0_is_one_closed_ring(self):
        """GAME DATA: the 71 layer-0 records are all shape 0, top 5120, surface 0x8000; their cells enclose the
        playfield (no path of open cells from Spike's start to the grid border) and every terrain cell inside."""
        from builder.levels import columns as C
        W, H, grid, recs = C.parse_columns(self.d, 0x84C)
        ring = [r for r in recs if r['layer'] == 0]
        self.assertEqual(len(ring), 71)
        self.assertEqual({(r['shape'], r['top'], r['surface'], r['hx'], r['hz']) for r in ring},
                         {(0, 5120, 0x8000, 256, 256)})
        wall = {(c, rw) for rw in range(H) for c in range(W)
                if any(r['layer'] == 0 for r in C.cell_records(W, H, grid, recs, c, rw))}
        sx, _, sz = self.lv.start
        start = ((sx + W * 256) >> 9, (sz + H * 256) >> 9)
        seen, todo = {start}, [start]
        while todo:
            c, rw = todo.pop()
            self.assertTrue(0 < c < W - 1 and 0 < rw < H - 1, 'open path from the start to the border at %s' % ((c, rw),))
            for n in ((c + 1, rw), (c - 1, rw), (c, rw + 1), (c, rw - 1)):
                if n not in wall and n not in seen: seen.add(n); todo.append(n)
        self.assertEqual(len(seen), INSIDE_CELLS)
        # the walls stand over every terrain point (top y -5120; the highest terrain point is -2898)
        self.assertGreater(int(self.lv.ground.corners.min()), -5120)
        self.assertGreater(int(self.lv.ground.centres.min()), -5120)

    def test_clips(self):
        """The edge walls as merged prisms: 6 boxes from y 0 up to y -5120 (GMod z 0 .. 1280)."""
        from builder.levels import columns as C
        cl = self.lv.clips
        self.assertEqual(len(cl), 6)
        self.assertTrue(all(C.check_prism(s) for s in cl))
        self.assertEqual({(s['bottom'], s['top'], s['surface']) for s in cl}, {(0, (5120, 0, 0), 0x8000)})
        boxes = sorted((min(x for x, _ in s['poly']), min(z for _, z in s['poly']),
                        max(x for x, _ in s['poly']), max(z for _, z in s['poly'])) for s in cl)
        self.assertEqual(boxes, [(-4608, -4608, 0, -4096), (-4608, -4096, -4096, 4096), (-4096, 3584, 4096, 4096),
                                 (-512, -5120, 5120, -4608), (4096, 1024, 4608, 4096), (4608, -4608, 5120, 2048)])
        # MEASURED (research copy): Spike stopped at x -4032 walking -x at z -2560..-2870 = this west wall's face
        # (-4096) + his radius 64
        west = [b for b in boxes if b[0] == -4608 and b[3] == 4096][0]
        self.assertEqual(west[2] + 64, -4032)

    def test_only_clip_entity_added(self):
        """The public map's source keeps every prop, spawn and light: the only change is the clip func_detail."""
        from builder.levels import vmf
        from builder.levels import chunks
        tmp = tempfile.mkdtemp(prefix='spike_ffclip_')
        try:
            jobs = chunks.export_chunks(self.lv, os.path.join(tmp, 'out'))
            a, b = os.path.join(tmp, 'a.vmf'), os.path.join(tmp, 'b.vmf')
            vmf.write_vmf(b, 'ae_fossil_field', jobs, self.lv)
            clips, self.lv.clips = self.lv.clips, None
            try: vmf.write_vmf(a, 'ae_fossil_field', jobs, self.lv)
            finally: self.lv.clips = clips
            ta, tb = open(a).read(), open(b).read()
        finally:
            shutil.rmtree(tmp, True)
        self.assertEqual(tb.count('"classname" "func_detail"'), 1)
        self.assertEqual(tb.count('"material" "%s"' % vmf.CLIP_MATERIAL), 36)
        self.assertNotIn(vmf.NODRAW_MATERIAL, tb)
        self.assertEqual(_strip_ids(_drop_detail(tb)), _strip_ids(ta))
        self.assertTrue(any(o.solid for o in self.lv.objects))     # the render props keep their collision

    def test_push_zones(self):
        """GAME DATA (the dev level notes (private; players: README.md "Levels") "Edge walls"): kind-9 class-3 hit objects 21-26 push Spike back towards the
        playfield: +0x2A/+0x2C/+0x2E = direction, +0x30 = record of offset 4 whose +4 = speed (+0x1C at run time,
        MEASURED equal); EXE 0x8008A4B0 adds direction * speed to Spike's velocity +0x30/+0x38 each tick inside."""
        from builder.levels.leveldata import parse_hit_objects, words
        blk = 0x84C
        area = blk + 4 * words(self.d, blk + 0x10, 1)[0]
        offs = struct.unpack_from('<5I', self.d, area)
        o = area + offs[2]
        speeds = [struct.unpack_from('<h', self.d, area + offs[4] + 2 + 16 * k + 4)[0] for k in range(6)]
        self.assertEqual(speeds, [64, 64, 12, 12, 8, 12])
        hits = parse_hit_objects(self.d, o)
        got = []
        for i in range(21, 27):
            r = o + 2 + 0x38 * i
            dx, dy, dz, k = struct.unpack_from('<4h', self.d, r + 0x2A)
            self.assertEqual((hits[i]['kind'], hits[i]['cls'], hits[i]['flags']), (9, 3, 0x8002))
            got.append(((dx, dy, dz), speeds[k]))
        self.assertEqual(got, [((-1, 0, 0), 64), ((0, 0, 1), 64), ((-1, 0, 0), 12), ((0, 0, 1), 12),
                               ((0, 0, 1), 8), ((-1, 0, 0), 12)])


if __name__ == '__main__':
    unittest.main()
