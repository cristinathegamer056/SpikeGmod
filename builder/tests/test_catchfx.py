"""Time Net capture effect textures (builder/catchfx.py; research/NOTES.md "Capture effect"). Disc tests need SPIKE_DISC;
the live-VRAM check needs research/captures/gadget_vram.npy (SPIKE_CAPTURES, git-ignored); without them they skip."""
import os, tempfile, unittest
import numpy as np

from builder import catchfx, vtf

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
VRAM_CAP = os.path.join(CAPS, 'gadget_vram.npy')


class RectTests(unittest.TestCase):
    def test_nibbles_clut_and_black(self):
        v = np.zeros((512, 1024), np.uint16)
        v[256 + 5, 768 + 192 // 4] = 0x0F31        # u 192..195 = 1, 3, 0xF, 0 (low nibble first)
        v[502, 704:720] = [0] + [0x8000 | (i * 0x421) for i in range(1, 16)]
        px = catchfx.rect(v, 192, 5, 4, 1, (704, 502))
        self.assertEqual(tuple(px[0, 0]), (8, 8, 8, 255))
        self.assertEqual(tuple(px[0, 1]), (24, 24, 24, 255))
        self.assertEqual(tuple(px[0, 2]), (120, 120, 120, 255))
        self.assertEqual(tuple(px[0, 3]), (0, 0, 0, 0), 'CLUT colour 0x0000: adds nothing')

    def test_texture_squares_pad_the_rect(self):
        v = np.zeros((512, 1024), np.uint16)
        for name, (u, vv, w, h, clut, side) in catchfx.TEXTURES.items():
            self.assertEqual(catchfx.texture(v, name).shape, (side, side, 4), name)
            self.assertTrue(w <= side and h <= side)
            self.assertTrue(u + w <= 256 and vv + h <= 256, 'inside the page')

    def test_vmt_is_additive_unlit(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'x.vmt')
            catchfx.write_vmt(p, 'spikegmod/fx/catch_x')
            s = open(p).read()
        for k in ('"UnlitGeneric"', '"$additive" "1"', '"$vertexcolor" "1"', '"$nocull" "1"', 'spikegmod/fx/catch_x'):
            self.assertIn(k, s)

    def test_lua_names_match(self):
        base = os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua')
        lua = ''.join(open(os.path.join(base, *p.split('/')), encoding='utf-8').read()
                      for p in ('spikegmod/core/catch_fx.lua', 'effects/spikegmod_catch.lua',
                                'spikegmod/fx_draw.lua'))   # [helper/spawnfx] the drawers moved there
        for name in catchfx.TEXTURES:
            self.assertTrue('"%s"' % name in lua, name)
        for name in ('column_a', 'column_b'):
            self.assertTrue('%s = %d' % (name, catchfx.TEXTURES[name][5]) in lua, name)
        self.assertTrue('"spikegmod/fx/" .. "catch_"' in lua.replace('"spikegmod/fx/catch_"', '"spikegmod/fx/" .. "catch_"'))

    def test_lamp_names_match_the_entity(self):   # [helper/monkeylamp]
        base = os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua')
        lua = open(os.path.join(base, 'entities', 'spike_monkey.lua'), encoding='utf-8').read()
        self.assertIn('"spikegmod/fx/%s" .. name' % catchfx.LAMP_PREFIX, lua)
        for name in catchfx.LAMP_TEXTURES:
            self.assertIn('lampMat("%s")' % name, lua)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class DiscTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cls.vram = catchfx.load_vram(d)

    def test_entry_1_holds_the_effect_page_and_cluts(self):
        page = self.vram[256:512, 768:832]
        self.assertTrue(page.any())
        for y in (498, 502, 505, 507):
            row = self.vram[y, 704:720]
            self.assertEqual(int(row[0]), 0, 'index 0 transparent')
            self.assertTrue(all(int(c) & 0x8000 for c in row[1:]), 'every other colour blends (STP)')

    @unittest.skipUnless(os.path.exists(VRAM_CAP), 'no VRAM capture')
    def test_matches_the_live_vram(self):
        cap = np.load(VRAM_CAP)
        self.assertTrue((self.vram[256:512, 768:832] == cap[256:512, 768:832]).all())
        self.assertTrue((self.vram[496:512, 704:720] == cap[496:512, 704:720]).all())

    def test_spark_is_a_round_blue_glow(self):
        px = catchfx.texture(self.vram, 'spark')
        c, edge = px[24, 24], px[24, 1]
        self.assertGreater(int(c[0]), 200)
        self.assertGreater(int(c[:3].sum()), int(edge[:3].sum()))
        self.assertGreaterEqual(int(edge[2]), int(edge[0]), 'blue rim')

    def test_column_textures_differ_by_clut(self):
        a, b = catchfx.texture(self.vram, 'column_a'), catchfx.texture(self.vram, 'column_b')
        self.assertTrue((a[..., 3] == b[..., 3]).all(), 'same texels')
        self.assertFalse((a[..., :3] == b[..., :3]).all(), 'pink vs blue')

    def test_warp_textures_have_texels(self):   # [helper/spawnfx]
        for name in ('glow_disc', 'bolt'):
            px = catchfx.texture(self.vram, name)
            self.assertGreater(int((px[..., 3] > 0).sum()), 50, name)
            self.assertGreater(int(px[..., :3].max()), 100, name + ' is not dark')

    def test_lamp_glow_is_round_and_the_ring_is_hollow(self):   # [helper/monkeylamp]
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            v = catchfx.load_vram(d, catchfx.LAMP_ENTRY)
        g, r = catchfx.lamp_texture(v, 'glow'), catchfx.lamp_texture(v, 'ring')
        self.assertGreater(int(g[32, 32, 0]), 200, 'bright centre')
        self.assertLess(int(g[32, 2, 0]), 64, 'dark rim')
        self.assertLess(int(r[32, 32, 0]), 32, 'ring: dark centre')
        self.assertGreater(int(r[32, 12:20, 0].max()), 120, 'ring: bright band')
        if os.path.exists(VRAM_CAP):
            cap = np.load(VRAM_CAP)
            self.assertTrue((v[256:320, 704:720] == cap[256:320, 704:720]).all(), 'entry 2 = live VRAM page')
            self.assertTrue((v[496:498, 720:736] == cap[496:498, 720:736]).all(), 'entry 2 = live VRAM CLUTs')

    def test_export_writes_vtf_and_vmt(self):
        from builder.disc import open_disc
        with tempfile.TemporaryDirectory() as d, open_disc(DISC) as disc:
            paths = catchfx.export(disc, d)
            self.assertEqual(len(paths), len(catchfx.TEXTURES) + len(catchfx.LAMP_TEXTURES))
            for p in paths:
                self.assertTrue(os.path.exists(p) and os.path.exists(p[:-4] + '.vmt'))
            info = vtf.read_vtf_info(paths[0])
            self.assertEqual((info['width'], info['height']), (64, 64))


if __name__ == '__main__':
    unittest.main()
