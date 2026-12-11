"""HUD sprite decode (builder/hudtex.py). Disc tests need SPIKE_DISC; the live-VRAM check needs the research capture
gadget_vram.npy (SPIKE_CAPTURES, git-ignored); without them those tests skip."""
import os, tempfile, unittest
import numpy as np

from builder import hudtex, vtf
from builder.build import convert_materials
from builder.apeexport import write_tga

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
VRAM_CAP = os.path.join(CAPS, 'gadget_vram.npy')


class Sprite4Tests(unittest.TestCase):
    def test_nibbles_clut_alpha(self):
        v = np.zeros((512, 1024), np.uint16)
        v[0, 0] = 0x3210          # texels u0..3 = 0,1,2,3 (low nibble first)
        v[10, 16:20] = [0x0000, 0x801F, 0x03E0, 0x7C00]   # transparent, red + STP, green, blue
        px = hudtex.sprite4(v, 0, 0, 0, 0, 4, 1, (16, 10))
        self.assertEqual(px.shape, (1, 4, 4))
        self.assertEqual(px[0, 0, 3], 0)
        self.assertEqual(tuple(px[0, 1]), (248, 0, 0, 128))   # STP texel: 50 % (mode 0)
        self.assertEqual(tuple(px[0, 2]), (0, 248, 0, 255))
        self.assertEqual(tuple(px[0, 3]), (0, 0, 248, 255))

    def test_offset_u(self):
        v = np.zeros((512, 1024), np.uint16)
        v[5, 960 + 0x80 // 4] = 0x0001     # u = 0x80 -> word 960 + 32, nibble 0
        v[232, 1008 + 1] = 0x7FFF
        px = hudtex.sprite4(v, 960, 0, 0x80, 5, 4, 1, (1008, 232))
        self.assertEqual(tuple(px[0, 0]), (248, 248, 248, 255))


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class DiscHudTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cls.vram = hudtex.load_vram(d)
        cls.atlas = hudtex.monkey_atlas(cls.vram)

    def test_atlas_shape_and_alpha(self):
        a = self.atlas
        self.assertEqual(a.shape, (64, 64, 4))
        self.assertTrue(set(np.unique(a[..., 3])) <= {0, 128, 255})
        for r in range(2):
            for c in range(2):
                cell = a[r * 32:(r + 1) * 32, c * 32:(c + 1) * 32]
                self.assertGreater((cell[..., 3] > 0).sum(), 200, (r, c))   # every icon has a body
                self.assertEqual(cell[0, 0, 3], 0)                          # corners are transparent

    def test_frames_differ(self):
        a = self.atlas
        self.assertFalse(np.array_equal(a[:32, :32], a[:32, 32:]))
        self.assertFalse(np.array_equal(a[32:, :32], a[32:, 32:]))

    @unittest.skipUnless(os.path.isfile(VRAM_CAP), 'no live VRAM capture')
    def test_matches_live_vram(self):
        live = np.load(VRAM_CAP).astype(np.uint16).reshape(512, 1024)
        self.assertTrue(np.array_equal(hudtex.monkey_atlas(live), self.atlas))

    def test_export_vtf_vanilla(self):
        with tempfile.TemporaryDirectory() as t:
            p = hudtex.export(DISC, t)
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['height'], info['mips']), (64, 64, 1))
            self.assertTrue(info['flags'] & vtf.FLAG_POINTSAMPLE and info['flags'] & vtf.FLAG_NOMIP)
            self.assertTrue(info['flags'] & vtf.FLAG_EIGHTBITALPHA)          # 50 % STP texels
            self.assertTrue(np.array_equal(vtf.read_vtf(p), self.atlas))      # pixel identical
            with open(p[:-4] + '.vmt') as f:
                vmt = f.read()
            self.assertIn('UnlitGeneric', vmt)
            self.assertIn('"spikegmod/hud/monkey_icons"', vmt)

    # ---- health HUD (helper/health): cookie, flame, shirt, digits
    def test_health_atlas_parts(self):
        a = hudtex.health_atlas(self.vram)
        self.assertEqual(a.shape, (128, 256, 4))
        self.assertTrue(set(np.unique(a[..., 3])) <= {0, 128, 255})
        for name, (x, y) in hudtex.HEALTH_POS.items():
            w, h = hudtex.HEALTH_PARTS[name][4:6]
            self.assertLessEqual(x + w, 256); self.assertLessEqual(y + h, 128)
            self.assertGreater((a[y:y + h, x:x + w, 3] > 0).sum(), 300, name)
        d = hudtex.HEALTH_POS['digits']
        for g in range(12):   # 1-9, 0, x, infinity: every glyph cell has a body
            cx, cy = d[0] + (g % 3) * 24, d[1] + (g // 3) * 24
            self.assertGreater((a[cy:cy + 24, cx:cx + 24, 3] > 0).sum(), 50, g)

    def test_health_parts_do_not_overlap(self):
        boxes = [(x, y, x + hudtex.HEALTH_PARTS[n][4], y + hudtex.HEALTH_PARTS[n][5]) for n, (x, y) in hudtex.HEALTH_POS.items()]
        for i in range(len(boxes)):
            for j in range(i + 1, len(boxes)):
                a, b = boxes[i], boxes[j]
                self.assertFalse(a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3], (i, j))

    @unittest.skipUnless(os.path.isfile(VRAM_CAP), 'no live VRAM capture')
    def test_health_matches_live_vram(self):
        live = np.load(VRAM_CAP).astype(np.uint16).reshape(512, 1024)
        self.assertTrue(np.array_equal(hudtex.health_atlas(live), hudtex.health_atlas(self.vram)))

    def test_export_writes_health_atlas(self):
        with tempfile.TemporaryDirectory() as t:
            hudtex.export(DISC, t)
            p = os.path.join(t, hudtex.MAT_DIR, hudtex.HEALTH_ATLAS + '.vtf')
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['height'], info['mips']), (256, 128, 1))
            self.assertTrue(np.array_equal(vtf.read_vtf(p), hudtex.health_atlas(self.vram)))
            self.assertTrue(os.path.isfile(p[:-4] + '.vmt'))

    # ---- slingback ammo panel (helper/ammohud): icons, bar layers, small digits
    def test_sling_atlas_parts(self):
        a = hudtex.sling_atlas(self.vram)
        self.assertEqual(a.shape, (64, 128, 4))
        boxes = []
        for name, (x, y) in hudtex.SLING_POS.items():
            u, v, w, h, clut, kind = hudtex.SLING_PARTS[name]
            self.assertLessEqual(x + w, 128); self.assertLessEqual(y + h, 64)
            self.assertGreater((a[y:y + h, x:x + w, 3] > 0).sum(), 70, name)
            boxes.append((x, y, x + w, y + h))
        for i in range(len(boxes)):
            for j in range(i + 1, len(boxes)):
                p, q = boxes[i], boxes[j]
                self.assertFalse(p[0] < q[2] and q[0] < p[2] and p[1] < q[3] and q[1] < p[3], (i, j))
        # draw kinds: icons / digits opaque (GP0 0x65), bar semi (50 % STP texels), subtract layer all drawn
        self.assertTrue(set(np.unique(a[0:16, 0:48, 3])) <= {0, 255})
        self.assertIn(128, set(np.unique(a[16:32, 0:48, 3])))
        self.assertIn(255, set(np.unique(a[16:32, 0:48, 3])))          # the bar's opaque rim
        dx, dy = hudtex.SLING_POS['digits']
        for d in range(10):        # every digit cell (8 x 11) has a body; infinity 16 x 11 at (16, 22)
            cx, cy = dx + (d % 4) * 8, dy + (d // 4) * 11
            self.assertGreater((a[cy:cy + 11, cx:cx + 8, 3] > 0).sum(), 15, d)
        self.assertGreater((a[dy + 22:dy + 33, dx + 16:dx + 32, 3] > 0).sum(), 30)

    @unittest.skipUnless(os.path.isfile(VRAM_CAP), 'no live VRAM capture')
    def test_sling_matches_live_vram(self):
        live = np.load(VRAM_CAP).astype(np.uint16).reshape(512, 1024)
        self.assertTrue(np.array_equal(hudtex.sling_atlas(live), hudtex.sling_atlas(self.vram)))

    def test_sling_icon_table_from_exe(self):
        """EXE table 0x800B2728 (u8 u, u8 v, u16 CLUT per ammo type) = the icon parts used here."""
        import struct
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            exe = hudtex.read_exe(d)
        raw = hudtex.exe_at(exe, 0x800B2728, 12)
        for k in range(3):
            u, v, clut = raw[4 * k], raw[4 * k + 1], struct.unpack_from('<H', raw, 4 * k + 2)[0]
            pu, pv, w, h, (cx, cy), kind = hudtex.SLING_PARTS['icon%d' % k]
            self.assertEqual((u, v, ((clut & 63) * 16, clut >> 6)), (pu, pv, (cx, cy)), k)

    def test_sling_atlas_matches_lua_layout(self):
        import re
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                               'hud_layout.lua'), encoding='utf-8') as f:
            src = f.read()
        m = re.search(r'M\.SLING_ATLAS = \{icon = \{(\d+), (\d+)\}, hl_semi = \{(\d+), (\d+), 48, 16\}, '
                      r'hl_sub = \{(\d+), (\d+), 48, 16\}, digits = \{(\d+), (\d+)\}', src)
        self.assertIsNotNone(m)
        P = hudtex.SLING_POS
        self.assertEqual(tuple(int(g) for g in m.groups()),
                         P['icon0'] + P['hl_semi'] + P['hl_sub'] + P['digits'])
        self.assertIn('M.SLING_ATLAS_W, M.SLING_ATLAS_H = %d, %d' % (hudtex.SLING_SIZE[1], hudtex.SLING_SIZE[0]), src)

    def test_export_writes_sling_atlas(self):
        with tempfile.TemporaryDirectory() as t:
            hudtex.export(DISC, t)
            p = os.path.join(t, hudtex.MAT_DIR, hudtex.SLING_ATLAS + '.vtf')
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['height'], info['mips']), (128, 64, 1))
            self.assertTrue(np.array_equal(vtf.read_vtf(p), hudtex.sling_atlas(self.vram)))
            self.assertTrue(os.path.isfile(p[:-4] + '.vmt'))

    def test_countdown_atlas(self):   # [helper/mhsound] Time Attack "1 2 3 START!" (EXE 0x80098330)
        from builder.disc import open_disc
        from builder import apeexport
        cv = np.zeros((512, 1024), np.uint16)
        with open_disc(DISC) as d:
            apeexport.tim_stream(d.entry(hudtex.COUNT_ENTRY), cv)
        a = hudtex.countdown_atlas(cv)
        self.assertEqual(a.shape, (32, 256, 4))
        for u, w in ((0, 31), (32, 31), (64, 31), (96, 159)):   # every sprite has texels; the gaps are empty
            self.assertGreater(int((a[:, u:u + w, 3] > 0).sum()), 150, u)
        self.assertEqual(int(a[:, 255, 3].sum()), 0)
        if os.path.exists(VRAM_CAP):
            cap = np.load(VRAM_CAP)
            self.assertTrue((cv[256 + 96:256 + 128, 704:768] == cap[256 + 96:256 + 128, 704:768]).all())
            self.assertTrue((cv[502, 720:736] == cap[502, 720:736]).all())
        with tempfile.TemporaryDirectory() as t:
            hudtex.export(DISC, t)
            p = os.path.join(t, hudtex.MAT_DIR, hudtex.COUNT_ATLAS + '.vtf')
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['height']), (256, 32))
            self.assertIn('$additive', open(p[:-4] + '.vmt').read())

    def test_countdown_layout_matches_lua(self):
        src = open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod',
                                'gm', 'countdown.lua'), encoding='utf-8').read()
        self.assertIn('M.ATLAS_V = %d' % hudtex.COUNT_V, src)
        self.assertIn('[0] = {u = 96, w = 159}', src)


class MenuTextTests(unittest.TestCase):
    """The EXE text printer emulation (no disc needed)."""
    def test_ops_two_copies_and_advance(self):
        widths = bytearray(512); widths[0x30] = 9; widths[0x31] = 9; widths[0xCC] = 5
        ops, x = hudtex.text_ops(bytes([0x30, 0x31, 0xCC, 0xFF]), widths, [], 10, 20)
        self.assertEqual([(o[0], o[1]) for o in ops], [(10, 20), (11, 20), (20, 20), (21, 20), (30, 20), (31, 20), (35, 20), (36, 20)])
        self.assertEqual(x, 35 + widths[0xFF] + 1)         # 0xCC adds no 1-px gap
        self.assertEqual(ops[0][4:6], (0, 0x30))           # u = (c & 15) * 16, v = (c >> 4 & 7) * 16
        self.assertEqual(ops[-1][8], (448, 497))           # codes >= 0x80 use the second CLUT row
        icons = [(0, 0, 0, 0)] * 9 + [(0x7C5D, 0x9800, 19, 17)]
        ops, x = hudtex.text_ops(bytes([0x0A, 9]), widths, icons, 0, 0)
        self.assertEqual(ops, [(0, 0, 448, 256, 0x00, 0x98, 19, 17, (464, 497), 'opaque')])
        self.assertEqual(x, 21)

    def test_composite_reverse_order(self):
        v = np.zeros((512, 1024), np.uint16)
        v[0, 0] = 0x0021                     # texels 1, 2
        v[10, 0:3] = [0, 0x7C00, 0x8000 | 0x001F]   # 1: opaque blue, 2: STP red (subtract)
        A = (0, 0, 0, 0, 0, 0, 1, 1, (0, 10), 'font')   # texel 1 (opaque)
        B = (0, 0, 0, 0, 1, 0, 1, 1, (0, 10), 'font')   # texel 2 (subtract), added after A -> drawn BEFORE A
        op, sb = hudtex.composite(v, [A, B], 2, 1)
        self.assertEqual(tuple(op[0, 0]), (0, 0, 248, 255))    # A drawn last: opaque blue wins
        op, sb = hudtex.composite(v, [B, A], 2, 1)
        self.assertEqual(tuple(op[0, 0]), (0, 0, 248, 255))    # 248 - 248 red = 0 in red, blue stays
        B2 = (0, 0, 0, 0, 1, 0, 1, 1, (0, 10), 'font')
        op, sb = hudtex.composite(v, [B2], 2, 1)
        self.assertEqual(op[0, 0, 3], 0)
        self.assertEqual(tuple(sb[0, 0]), (248, 0, 0, 255))    # no opaque write: background minus red


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class DiscMenuTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cls.vram = hudtex.load_menu_vram(d)
            cls.exe = hudtex.read_exe(d)
        cls.atlas = hudtex.menu_atlas(cls.vram, cls.exe)
        cls.text = hudtex.menu_text_atlas(cls.vram, cls.exe)

    def test_shapes_and_parts(self):
        self.assertEqual(self.atlas.shape, (128, 512, 4))
        self.assertEqual(self.text.shape, (512, 1024, 4))
        for name, (tx, ty, u, v, w, h, clut, kind) in hudtex.MENU_PARTS.items():
            x, y = hudtex.MENU_POS[name]
            self.assertGreater((self.atlas[y:y + h, x:x + w, 3] > 0).sum(), 100, name)
            if kind in ('add', 'sub'):     # every drawn texel is semi-transparent (else the PS1 would draw it opaque)
                c = hudtex.texels4(self.vram, tx, ty, u, v, w, h, clut)
                self.assertTrue(np.all((c == 0) | ((c & 0x8000) != 0)), name)
        for k in range(10):                # gadget icons 0-9
            self.assertGreater((self.atlas[0:32, 32 * k:32 * k + 32, 3] > 0).sum(), 30, k)

    def test_strings_and_text_rows(self):
        st = hudtex.menu_strings(self.exe)
        self.assertEqual(len(st['names']), 8)
        self.assertTrue(st['return'].startswith(b'\x0a\x09'))   # the Start icon, then "Return"
        for r in range(8 + 8 * 3):
            row = self.text[r * 16:(r + 1) * 16]
            line = (st['names'] + [l for g in st['lines'] for l in g])[r]
            self.assertEqual((row[..., 3] > 0).any(), len(line) > 0, r)
        w = hudtex.text_width(st['names'][0], hudtex.font_tables(self.exe)[0])
        self.assertTrue(40 < w < 120, w)

    def test_exe_tables_match_ram(self):
        ram = os.path.join(CAPS, 'fossil_field_ram1.bin')
        if not os.path.isfile(ram): self.skipTest('no RAM capture')
        with open(ram, 'rb') as f: r = f.read()
        for addr, n in ((hudtex.EXE_WIDTHS, 256), (hudtex.EXE_FONT_ICONS, 128), (hudtex.EXE_TEXT, 160),
                        (hudtex.EXE_ICONS, 40), (hudtex.EXE_RETURN, 9)):
            self.assertEqual(hudtex.exe_at(self.exe, addr, n), r[addr - 0x80000000:addr - 0x80000000 + n], hex(addr))

    @unittest.skipUnless(os.path.isfile(VRAM_CAP), 'no live VRAM capture')
    def test_matches_live_vram(self):
        live = np.load(VRAM_CAP).astype(np.uint16).reshape(512, 1024)
        self.assertTrue(np.array_equal(hudtex.menu_atlas(live, self.exe), self.atlas))
        self.assertTrue(np.array_equal(hudtex.menu_text_atlas(live, self.exe), self.text))

    def test_export_menu(self):
        with tempfile.TemporaryDirectory() as t:
            p, q = hudtex.export_menu(DISC, t)
            for path, img, size in ((p, self.atlas, (512, 128)), (q, self.text, (1024, 512))):
                info = vtf.read_vtf_info(path)
                self.assertEqual((info['width'], info['height'], info['mips']), size + (1,))
                self.assertTrue(info['flags'] & vtf.FLAG_POINTSAMPLE and info['flags'] & vtf.FLAG_NOMIP)
                self.assertTrue(np.array_equal(vtf.read_vtf(path), img))
                self.assertTrue(os.path.isfile(path[:-4] + '.vmt'))
            hudtex.export(DISC, t)          # the HUD export writes the menu too
            self.assertTrue(os.path.isfile(os.path.join(t, hudtex.MAT_DIR, hudtex.MENU_ATLAS + '.vtf')))


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class DiscGadgetHudTests(unittest.TestCase):
    """helper/gadgethud: the in-play gadget cross (EXE 0x80081664) reuses the menu atlas; the air meter's dial
    (0x80081180) is added to it as two layers. Constants read back from the boot EXE on the disc."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cls.vram = hudtex.load_menu_vram(d)
            cls.exe = hudtex.read_exe(d)
        cls.atlas = hudtex.menu_atlas(cls.vram, cls.exe)

    def word(self, addr):
        import struct
        return struct.unpack('<I', hudtex.exe_at(self.exe, addr, 4))[0]

    def test_dial_layers(self):
        tx, ty, u, v, w, h, clut = hudtex.DIAL
        c = hudtex.texels4(self.vram, tx, ty, u, v, w, h, clut)
        x, y = hudtex.MENU_POS['dial']
        ax, ay = hudtex.MENU_POS['dial_add']
        opq = self.atlas[y:y + 64, x:x + 64]
        add = self.atlas[ay:ay + 64, ax:ax + 64]
        stp = (c & 0x8000) != 0
        self.assertTrue(set(np.unique(opq[..., 3])) <= {0, 255} and set(np.unique(add[..., 3])) <= {0, 255})
        self.assertTrue(np.array_equal(opq[..., 3] > 0, (c != 0) & ~stp))
        self.assertTrue(np.array_equal(add[..., 3] > 0, stp))
        self.assertGreater(int(stp.sum()), 300)              # the green outline (additive)
        self.assertGreater(int(((c != 0) & ~stp).sum()), 300)  # the air bottle (opaque)
        # nothing else of the atlas is under the dial (free space next to the icons row)
        for name, (px, py) in hudtex.MENU_POS.items():
            if name in ('dial', 'dial_add'): continue
            self.assertFalse(px < x + 128 and py < 64 and px + 32 * (10 if name == 'icons' else 1) > x, name)

    def test_dial_constants_from_exe(self):
        tx, ty, u, v, w, h, (cx, cy) = hudtex.DIAL
        self.assertEqual(self.word(0x80081188), 0x34A5023A)     # ori a1, a1, 0x23A: tpage 0x1A, semi mode 1
        self.assertEqual(self.word(0x800811D8), 0x24020118)     # x 280
        self.assertEqual(self.word(0x800811E0), 0x2402001C)     # y 28
        self.assertEqual(self.word(0x800811E8), 0x240200C0)     # v 0xC0 (u = 0: sb zero)
        self.assertEqual(self.word(0x800811F0), 0x24020040)     # w = h = 64
        self.assertEqual(self.word(0x800811FC), 0x2402766B)     # CLUT 0x766B
        self.assertEqual(((0x766B & 63) * 16, 0x766B >> 6), (cx, cy))
        self.assertEqual((tx, ty, u, v, w, h), (640, 256, 0, 0xC0, 64, 64))

    def test_cross_constants_from_exe(self):
        import re, struct
        raw = hudtex.exe_at(self.exe, 0x800B2234, 16)
        cross = [struct.unpack_from('<hh', raw, 4 * k) for k in range(4)]
        self.assertEqual(cross, [(312, 40), (286, 56), (338, 56), (312, 72)])
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                               'hud_layout.lua'), encoding='utf-8') as f:
            src = f.read()
        m = re.search(r'M\.CROSS = \{\[0\] = \{(\d+), (\d+)\}, \{(\d+), (\d+)\}, \{(\d+), (\d+)\}, \{(\d+), (\d+)\}\}', src)
        self.assertEqual([int(g) for g in m.groups()], [n for p in cross for n in p])
        self.assertEqual(self.word(0x80081790), 0x2403FFEF)     # icon y - 17
        self.assertEqual(self.word(0x80081794), 0x2403FFF2)     # held icon y - 14
        self.assertEqual(self.word(0x800818B0), 0x244BFFE8)     # halo x - 24
        self.assertEqual(self.word(0x800818B4), 0x246AFFE9)     # halo y - 23
        self.assertEqual(self.word(0x8008190C), 0x240250C0)     # halo uv
        self.assertEqual(self.word(0x80081938), 0x2402363F)     # halo CLUT
        self.assertEqual(self.word(0x800816E4), 0x1082009E)     # held == 9 -> nothing (beq a0, v0)
        self.assertEqual(self.word(0x8005E330), 0x0C020599)     # HUD dispatcher calls 0x80081664 (flag 0x20)

    def test_sine_table_is_rounded_sine(self):
        """rsin / rcos (0x8002FB50 / 0x8002FC20) read table 0x800A9DB0: hud_layout.lua computes round(4096 sin)."""
        import math, struct
        raw = hudtex.exe_at(self.exe, 0x800A9DB0, 2 * 1025)
        t = struct.unpack('<1025h', raw)
        self.assertEqual(list(t), [round(4096 * math.sin(i * math.pi / 2048)) for i in range(1025)])


class ConvertMaterialsTests(unittest.TestCase):
    def test_mip0_pixel_identical_and_flags(self):
        rng = np.random.default_rng(3)
        img = rng.integers(0, 256, (256, 256, 4), dtype=np.uint8)
        img[..., 3] = np.where(rng.random((256, 256)) < 0.1, 0, 255)
        with tempfile.TemporaryDirectory() as t:
            src, out = os.path.join(t, 'src'), os.path.join(t, 'out')
            os.makedirs(src)
            write_tga(os.path.join(src, 'x.tga'), img)
            convert_materials(src, out)
            p = os.path.join(out, 'x.vtf')
            self.assertTrue(np.array_equal(vtf.read_vtf(p), img))
            info = vtf.read_vtf_info(p)
            self.assertEqual(info['mips'], 1)
            want = vtf.FLAG_POINTSAMPLE | vtf.FLAG_NOMIP | vtf.FLAG_NOLOD | vtf.FLAG_ONEBITALPHA
            self.assertEqual(info['flags'] & want, want)
            convert_materials(src, out, 'smooth')
            info = vtf.read_vtf_info(p)
            self.assertEqual((info['width'], info['mips']), (256 * vtf.SMOOTH_STEP, 11))


if __name__ == '__main__':
    unittest.main()
