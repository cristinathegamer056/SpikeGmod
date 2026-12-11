"""Groundwork for the other gadgets (docs/gadgets_study.md): the existing rigid decoder already reads every item of
entry 8 block 0, and the game's own descriptor table points at those items.

Needs SPIKE_DISC (disc tests) and research/captures/gadget_club_ram.bin + gadget_vram.npy (RAM/VRAM checks; skip without).
"""
import os, struct, unittest
import numpy as np

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
E8 = 0x80103000                      # entry 8 load address (research/NOTES.md "Key finding")
DESC = 0x800EC060                    # rigid descriptors, 16 B each (+0 = item header); EXE 0x80063D00
SET_TABLE = 0x800F4DE0               # Spike anim sets, 16 B each, entry k = held gadget k-1 (EXE 0x80064208)

# held-gadget index -> rigid items the game draws for it (EXE references to DESC + 16k, docs/gadgets_study.md)
ITEMS = {2: (2, 15, 16, 17), 3: (3,), 4: (4,), 5: (5, 10), 6: (6, 18), 7: (7, 11), 8: (8,)}
# held-gadget index -> number of anims in its set (GAME DATA, entry 8 range tables)
SET_SIZES = {0: 14, 1: 4, 2: 0, 3: 8, 4: 14, 5: 3, 6: 6, 7: 0, 8: 8}

def cap(name):
    p = os.path.join(CAPS, name)
    if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
    return p

def read(p):
    with open(p, 'rb') as f: return f.read()

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestItems(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)

    def test_every_block0_rigid_item_decodes(self):
        from builder.rigid import RigidModel, bundle, BLOCKS
        items = bundle(self.d, BLOCKS[0])
        self.assertEqual(len(items), 20)
        for k, h in enumerate(items[:19]):              # item 19 is the skeletal net (builder.apeexport.Model)
            m = RigidModel(self.d, h)
            self.assertGreater(m.nf, 0)
            self.assertEqual(m.end + 4, items[k + 1], 'item %d must end 4 bytes before the next' % k)

    def test_descriptors_point_at_the_items(self):
        from builder.rigid import bundle, BLOCKS
        ram = read(cap('gadget_club_ram.bin'))
        items = bundle(self.d, BLOCKS[0])
        for k in range(19):
            hdr = struct.unpack_from('<I', ram, (DESC + 16 * k) & 0x1FFFFF)[0]
            self.assertEqual(hdr - E8, items[k], 'descriptor %d' % k)
        for g, ks in ITEMS.items():
            for k in ks: self.assertLess(k, 19, 'gadget %d item %d' % (g, k))

    def test_anim_set_sizes(self):
        ram = read(cap('gadget_club_ram.bin'))
        for g, n in SET_SIZES.items():
            frames, ranges, trans, events = struct.unpack_from('<4I', ram, (SET_TABLE + 16 * (g + 1)) & 0x1FFFFF)
            self.assertEqual((trans - ranges) // 8, n, 'gadget %d' % g)

    def test_disc_textures_match_live_vram(self):
        from builder.rigid import RigidModel, bundle, BLOCKS
        from builder.apeexport import tim_stream, sample_page
        live = np.load(cap('gadget_vram.npy'))
        from builder.disc import open_disc
        vram = np.zeros((512, 1024), np.uint16)
        with open_disc(DISC) as d:
            for e in (5, 9): tim_stream(d.entry(e), vram)
        pages = set()
        for h in bundle(self.d, BLOCKS[0])[:19]:
            pages |= {(f['tpage'], f['clut']) for f in RigidModel(self.d, h).faces if f['tex']}
        self.assertGreater(len(pages), 10)
        for tp, cl in pages:
            a, b = sample_page(vram, tp, cl), sample_page(live, tp, cl)
            self.assertTrue((a[..., 3] > 0).any(), 'page %x clut %x empty' % (tp, cl))
            self.assertTrue((a == b).all(), 'page %x clut %x differs from the live VRAM' % (tp, cl))

if __name__ == '__main__':
    unittest.main()
