"""Spike's animation graph (helper/anims): the evidence behind the sequence names in apeexport.NAMES and the state
mapping in addon/.../core/anim_state.lua. research/NOTES.md "Spike's animation graph".

Disc entry 8 holds, per animation set, a transition table run by 0x800649D8 every tick: 4-byte rows
{u8 current anim, s8 condition (negative = NOT), u8 next anim, u8 action}, sorted by current anim, ended by 0xFF.
Condition 30 = "animation finished". Set table at 0x800F4DE0 (+16 per set: frames, ranges, transitions, next block);
entry 8 is loaded verbatim at 0x80103000, so RAM 0x8012A6CC = entry 8 +0x276CC.
"""
import os, struct, unittest
from builder import apeexport as X

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_CAPTURES', 'research/captures')
E8 = 0x80103000
MAIN_TRANS, MAIN_END = 0x276CC, 0x279D0         # main set (RAM 0x8012A6CC..0x8012A9D0)
CLUB_TRANS, NET_TRANS = 0x29134, 0x2A110         # gadget sets 0 (club, e8_1) and 1 (net, e8_2)
RANGES = 0x2745C                                 # main range table (first, last, u32 flags)
ENDED = 30


def rows(d, off):
    out = []
    while d[off] != 0xFF:
        c, cond, nxt, act = struct.unpack_from('<BbBB', d, off); out.append((c, cond, nxt, act)); off += 4
    return out


class TestNames(unittest.TestCase):
    def test_new_spike_names(self):
        n = X.NAMES['spike']
        want = {'anim_16': 'crouch_start', 'anim_17': 'crouch', 'anim_18': 'crouch_end', 'anim_19': 'crawl',
                'anim_28': 'hurt', 'anim_29': 'knockdown_start', 'anim_30': 'knockdown_air',
                'anim_31': 'knockdown_land', 'anim_32': 'knockdown_lie', 'anim_33': 'knockdown_getup',
                'anim_70': 'swim_idle', 'anim_71': 'swim', 'anim_76': 'swim_hurt'}
        for k, v in want.items(): self.assertEqual(n[k], v, k)
        self.assertEqual(len(set(n.values())), len(n))                       # sequence names stay unique
        for s in ('crouch', 'crawl', 'swim_idle', 'swim', 'climb', 'climb_idle', 'climb_down'): self.assertIn(s, X.LOOPS)
        self.assertEqual([n[f'anim_{i}'] for i in (56, 57, 58, 59, 60)],
                         ['climb_grab', 'climb_idle', 'climb', 'climb_down_start', 'climb_down'])
        for s in ('knockdown_lie', 'crouch_start', 'crouch_end', 'knockdown_getup'): self.assertNotIn(s, X.LOOPS)
        # helper/react
        self.assertEqual([n[f'anim_{i}'] for i in (14, 15, 43, 47, 48, 75)],
                         ['ledge_hang', 'ledge_climb', 'launched', 'trip', 'trip_getup', 'hard_landing'])
        for s in ('launched', 'ledge_hang'): self.assertIn(s, X.LOOPS)
        # helper/death: the dead pairs (land 34 -> 35, water 73 -> 74); the held poses loop, the falls do not
        self.assertEqual([n[f'anim_{i}'] for i in (34, 35, 73, 74)],
                         ['death', 'death_lie', 'death_water', 'death_water_lie'])
        for s in ('death_lie', 'death_water_lie'): self.assertIn(s, X.LOOPS)
        for s in ('death', 'death_water'): self.assertNotIn(s, X.LOOPS)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestGraph(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)
        cls.main = rows(cls.d, MAIN_TRANS)

    def nexts(self, cur, table=None):
        return [(c, n) for a, c, n, _ in (table or self.main) if a == cur]

    def test_main_table_ends_where_the_ram_pointer_says(self):
        self.assertEqual(MAIN_TRANS + 4 * len(self.main), MAIN_END - 4)       # 0xFF row, then the next block

    def test_loops_are_self_rows(self):
        for a in (0, 2, 3, 5, 17, 19, 58, 70, 71):                           # idle walk jog run crouch crawl 58 swim
            self.assertIn((ENDED, a), self.nexts(a), a)
        for a in (16, 18, 29, 31, 32, 33):                                    # one-shots chain on
            self.assertNotIn((ENDED, a), self.nexts(a), a)

    def test_death(self):
        # helper/death: 34 -> 35 and 73 -> 74 when the anim ends, the last pose held; all four in class 0xE (dead)
        self.assertEqual(self.nexts(34), [(ENDED, 35)])
        self.assertEqual(self.nexts(35), [(ENDED, 35)])
        self.assertEqual(self.nexts(73), [(ENDED, 74)])
        self.assertEqual(self.nexts(74), [(ENDED, 74)])
        frames = {}
        for a in (34, 35, 73, 74):
            first, last, flags = struct.unpack_from('<HHI', self.d, RANGES + 8 * a)
            self.assertEqual(flags >> 28, 0xE, a)
            frames[a] = last - first + 1
        self.assertEqual(frames, {34: 50, 35: 1, 73: 69, 74: 1})   # core/death.lua LAND / WATER frames

    def test_swim(self):
        self.assertIn((-64, 71), self.nexts(70))      # tread water -> swim when not idle (cond 64 = no stick/buttons)
        self.assertIn((64, 70), self.nexts(71))
        self.assertIn((ENDED, 71), self.nexts(76))    # hit while swimming -> swim

    def test_crouch_and_crawl(self):
        self.assertIn((11, 16), self.nexts(0))        # idle + crouch button -> crouch_start
        self.assertIn((ENDED, 17), self.nexts(16))
        self.assertIn((-12, 19), self.nexts(17))      # stick -> crawl
        self.assertIn((-11, 18), self.nexts(17))      # release -> crouch_end
        self.assertIn((12, 17), self.nexts(19))       # stop -> crouch
        self.assertIn((ENDED, 0), self.nexts(18))

    def test_knockdown_chain(self):
        self.assertIn((ENDED, 30), self.nexts(29))
        self.assertIn((19, 31), self.nexts(30))       # cond 19 = on the ground
        self.assertIn((ENDED, 32), self.nexts(31))
        self.assertEqual([n for c, n in self.nexts(32)], [33])
        self.assertIn((ENDED, 0), self.nexts(33))
        self.assertIn((ENDED, 0), self.nexts(28))     # light hit -> idle

    def test_reaction_rows_and_ranges(self):
        """helper/react: core/movement.lua M.REACT frame counts, motions and rows (docs/moves_study.md "Reactions")."""
        full = lambda a: [(c, n, act) for cur, c, n, act in self.main if cur == a]
        self.assertEqual(full(32), [(ENDED, 33, 37)])                  # action 37 = 0x80066018 blink
        self.assertEqual(full(33), [(ENDED, 0, 37)])
        self.assertEqual(full(43), [(19, 0, 12), (ENDED, 43, 0)])      # landing action 12 (hard landing check)
        self.assertEqual(full(47), [(49, 8, 1), (32, 48, 0), (ENDED, 47, 0)])
        self.assertEqual(full(48), [(ENDED, 0, 0)])
        self.assertEqual(full(75), [(ENDED, 0, 0)])
        self.assertEqual(full(76), [(ENDED, 71, 0)])
        self.assertEqual(full(27), [(ENDED, 0, 0)])
        for a in (9, 10, 36, 54): self.assertIn(12, [act for c, n, act in full(a) if c == 19], a)
        rng = lambda a: struct.unpack_from('<HHI', self.d, RANGES + 8 * a)
        frames = {a: rng(a)[1] - rng(a)[0] + 1 for a in (27, 28, 47, 48, 75, 76)}
        self.assertEqual(frames, {27: 21, 28: 17, 47: 1, 48: 13, 75: 64, 76: 14})
        motion = lambda a: (rng(a)[2] >> 8) & 0xFF
        self.assertEqual([motion(a) for a in (27, 28, 29, 30, 31, 32, 33, 43, 47, 48, 75)],
                         [1, 1, 1, 1, 6, 0, 0, 7, 6, 0, 0])
        self.assertEqual(rng(47)[2] >> 28, 0xA)                         # trip pose = wall-bump class
        self.assertEqual(rng(75)[2] >> 28, 0xD)                         # hard landing = knocked-down class

    def test_ground_pound_crouch_up_and_hide_rows(self):
        """helper/react (controls TODO): core/movement.lua pound / crouch_up / hide states (docs/moves_study.md)."""
        full = lambda a: [(c, n, act) for cur, c, n, act in self.main if cur == a]
        for a in (8, 9, 10, 12, 13, 25, 26, 54): self.assertIn((11, 21, 0), full(a), a)
        self.assertEqual(full(8)[0], (11, 21, 0))                       # before the end row of jump_start
        for a in (9, 10, 54): self.assertEqual(full(a)[0][0], 19, a)    # landing first, then the pound
        self.assertEqual(full(21), [(ENDED, 22, 0)])
        self.assertEqual(full(22), [(ENDED, 23, 4)])                    # action 4 = the drop
        self.assertEqual(full(23), [(19, 69, 12), (ENDED, 23, 0)])
        self.assertEqual(full(69), [(ENDED, 0, 0)])
        self.assertEqual(full(24), [(ENDED, 0, 0)])
        for a in (17, 19, 20): self.assertIn((26, 68, 0), full(a)); self.assertIn((4, 49, 0), full(a))
        self.assertEqual(full(68), [(ENDED, 0, 0)])
        self.assertEqual(full(49), [(ENDED, 50, 0)])
        self.assertEqual(full(50), [(-4, 51, 0), (ENDED, 50, 0)])
        self.assertEqual(full(51), [(ENDED, 17, 0)])
        rng = lambda a: struct.unpack_from('<HHI', self.d, RANGES + 8 * a)
        frames = {a: rng(a)[1] - rng(a)[0] + 1 for a in (21, 22, 23, 24, 49, 50, 51, 68, 69)}
        self.assertEqual(frames, {21: 4, 22: 5, 23: 1, 24: 54, 49: 10, 50: 29, 51: 10, 68: 16, 69: 21})
        motion = lambda a: (rng(a)[2] >> 8) & 0xFF
        self.assertEqual([motion(a) for a in (21, 22, 23, 24, 49, 50, 51, 68, 69)], [9, 9, 7, 0, 0, 0, 0, 6, 0])
        self.assertEqual([rng(a)[2] >> 28 for a in (21, 22, 23, 49)], [0xB, 0xB, 0xB, 8])

    def test_crawl_swing_52(self):
        """helper/react: club / net rows 17 / 19 cond -8 -> main anim 52 (20 f, class 8) -> 19; the hit events on
        frame 7 (core/swing.lua S.crawl, core/gadget_rules.lua CRAWL_CLUB / CRAWL_NET)."""
        club, net = rows(self.d, CLUB_TRANS), rows(self.d, NET_TRANS)
        for t in (club, net):
            for a in (17, 19): self.assertIn((a, -8, 52, 0), t)
        self.assertIn((52, ENDED, 19, 0), self.main)
        f, l, fl = struct.unpack_from('<HHI', self.d, RANGES + 8 * 52)
        self.assertEqual((l - f + 1, fl >> 28, (fl >> 8) & 0xFF), (20, 8, 0))
        self.assertEqual(self.d[0x2920C + 8:0x2920C + 24].hex(), '3407020000f0e0120000000024000202')   # club
        self.assertIn(bytes.fromhex('34070300' '00f0e012'), self.d[0x2A14C:0x2A14C + 64])                  # net

    def test_posture_classes(self):
        cls = lambda a: struct.unpack_from('<I', self.d, RANGES + 8 * a + 4)[0] >> 28
        for a in (16, 17, 18, 19, 20): self.assertEqual(cls(a), 8, a)          # crouch/crawl
        for a in (70, 71, 76): self.assertEqual(cls(a), 0xC, a)                 # swim
        for a in (29, 30, 31, 32, 33): self.assertEqual(cls(a), 0xD, a)        # knocked down

    def test_frame_counts_used_by_anim_state(self):
        n = lambda a: struct.unpack_from('<HH', self.d, RANGES + 8 * a)
        got = {a: n(a)[1] - n(a)[0] + 1 for a in (16, 18, 29, 30, 31, 32, 33, 58)}
        self.assertEqual(got, {16: 10, 18: 14, 29: 5, 30: 1, 31: 13, 32: 14, 33: 15, 58: 20})

    def test_club_and_net_sets_have_no_locomotion(self):
        """Holding the club or net, Spike walks/idles with the MAIN anims: the gadget sets only hold swing states
        (128+). Every row going to a main anim (< 128) comes from a swing state or the crawl/jump-into-swing rows."""
        for off, starts in ((CLUB_TRANS, {133, 52, 19}), (NET_TRANS, {128, 52})):   # 52 = crawl swing, back to crawl 19
            t = rows(self.d, off)
            from_main = {(c, n) for c, _, n, _ in t if c < 128}
            self.assertTrue(all(n in starts for c, n in from_main), (hex(off), from_main))
            to_main = {n for c, _, n, _ in t if c >= 128 and n < 128}
            self.assertLessEqual(to_main, {0}, hex(off))                       # swings end in idle


class TestExeCalls(unittest.TestCase):
    """The SetAnim (0x80064208, a0 = anim) calls the mapping relies on, read from a RAM capture (main EXE code)."""
    def test_set_anim_calls(self):
        p = os.path.join(CAPS, 'gadget_net_ram.bin')
        if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
        with open(p, 'rb') as f: r = f.read()
        w = lambda a: struct.unpack_from('<I', r, a - 0x80000000)[0]
        jal = lambda t: 0x0C000000 | ((t >> 2) & 0x3FFFFFF)
        li_a0 = lambda v: 0x24040000 | v                                         # addiu $a0, $zero, v
        self.assertEqual(w(0x80062B40), jal(0x800657F0))                         # on the water surface?
        self.assertEqual((w(0x80062B50), w(0x80062B54)), (jal(0x80064208), li_a0(70)))   # -> swim_idle
        self.assertEqual((w(0x800675D8), w(0x800675DC)), (jal(0x80064208), li_a0(76)))   # hit while swimming
        self.assertEqual((w(0x80067640), w(0x80067644)), (jal(0x80064208), li_a0(28)))   # hit types 0/1 -> hurt
        self.assertEqual((w(0x80067650), w(0x80067654)), (jal(0x80064208), li_a0(27)))   # other hits -> hurt_2
        self.assertEqual((w(0x8006790C), w(0x800678F0)), (jal(0x80064208), li_a0(29)))   # knock-down


class TestNetCapture(unittest.TestCase):
    """research/captures/gadget_net_ram.bin: Spike plays MAIN idle (+0x18 = main frames 0x8011335C, +0x5E = 0) while
    holding the net, and the bone-matrix buffer 0x800E9C60 is SHARED by Spike, the net and every monkey (+0x14 of all
    of them), so the 'net arm pose' read from it in s2 was a monkey's pose, not Spike's."""
    def ram(self):
        p = os.path.join(CAPS, 'gadget_net_ram.bin')
        if not os.path.exists(p): raise unittest.SkipTest('capture missing: ' + p)
        with open(p, 'rb') as f: return f.read()

    def test_net_held_plays_main_idle(self):
        r = self.ram(); u32 = lambda a: struct.unpack_from('<I', r, a - 0x80000000)[0]
        self.assertEqual(r[0x800EC2D2 - 0x80000000], 1)                         # net held
        self.assertEqual(u32(0x800EC1E0 + 0x18), 0x8011335C)                     # main set frames
        self.assertEqual(struct.unpack_from('<H', r, 0x800EC1E0 + 0x5E - 0x80000000)[0], 0)   # anim 0 = idle

    def test_matrix_buffer_is_shared(self):
        r = self.ram(); u32 = lambda a: struct.unpack_from('<I', r, a - 0x80000000)[0]
        for obj in (0x800EC1E0, 0x800E07D0, 0x800E5500, 0x800E5750):           # Spike, net, two monkeys
            self.assertEqual(u32(obj + 0x14), 0x800E9C60, hex(obj))

    @unittest.skipUnless(DISC, 'SPIKE_DISC not set')
    def test_buffer_holds_a_monkey_pose(self):
        import numpy as np
        r = self.ram()
        M = [np.array(struct.unpack_from('<9h', r, 0xE9C60 + 32 * i), float).reshape(3, 3) / 4096 for i in range(18)]
        from builder.disc import open_disc
        with open_disc(DISC) as disc: cfg, d = X.char_cfg(disc, 'monkey')
        m = X.Model(d, hdr=cfg['hdrs'][0], **cfg['sets'][0][1])
        cap = [np.linalg.inv(M[p]) @ M[i + 1] for i, (_, _, _, _, _, p) in enumerate(m.bones) if p >= 1]
        loc = [l for l in m.local_from(*m.anim_frames(1)[4]) if l[0] >= 0]       # monkey idle_2, frame 4
        self.assertLess(max(np.abs(a - R).max() for a, (_, R, _) in zip(cap, loc)), 0.002)


if __name__ == '__main__':
    unittest.main()


@unittest.skipUnless(DISC and os.path.exists(DISC), 'SPIKE_DISC not set')
class TestFidgetBanks(unittest.TestCase):
    """helper/react: entry 19 = 8 idle-fidget banks of 0xA000 (loaded at 0x800C1798 by 0x80060820). Each bank: ranges
    (u16 first, u16 last, u32 flags) at T[k] - k * 0xA000 inside the bank, then rows {cur, cond, next, action} (anims
    128+), 0xFF-ended. core/anim_pick.lua FIDGET_BANKS must match: frames per anim, and next per anim (cond 30 =
    ended; cond 63 = LCG coin at the end -> {coin, else})."""
    T = [0x430C, 0xF794, 0x16D64, 0x20A04, 0x2BFF4, 0x35544, 0x3FCDC, 0x4961C]

    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.e = d.entry(19)
        import re
        lua = open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                                'anim_pick.lua'), encoding='utf-8').read()
        cls.lua = {}
        for k, fr, nx in re.findall(r'\[(\d)\] = \{frames = \{([\d, ]+)\}, nxt = \{\[0\] = (.*)\}\},', lua):
            items = re.findall(r'\{\d+, \d+\}|\d+', nx)
            nxt = [tuple(int(v) for v in re.findall(r'\d+', it)) if it.startswith('{') else int(it) for it in items]
            cls.lua[int(k)] = ([int(v) for v in fr.split(',')], nxt)

    def test_frames_and_rows(self):
        self.assertEqual(sorted(self.lua), list(range(8)))
        for k, off in enumerate(self.T):
            frames, nxt = self.lua[k]
            got = []
            for i in range(len(frames)):
                f, l, _ = struct.unpack_from('<HHI', self.e, off + 8 * i)
                got.append(l - f + 1)
            self.assertEqual(got, frames, k)
            o, by = off + 8 * len(frames), {}
            while self.e[o] != 0xFF:
                c, cond, n, _ = struct.unpack_from('<BbBB', self.e, o); o += 4
                by.setdefault(c - 128, []).append((cond, n - 128))
            want = []
            for i in range(len(frames)):
                r = by[i]
                if len(r) == 1:
                    self.assertEqual(r[0][0], ENDED, (k, i)); want.append(r[0][1])
                else:
                    self.assertEqual([c for c, _ in r], [63, ENDED], (k, i)); want.append((r[0][1], r[1][1]))
            self.assertEqual(want, nxt, k)


# helper/hoop: the Super Hoop set e8_5 (RAM 0x8012FBA0 ranges, 0x8012FC10 rows: set table 0x800F4DE0 + 16 * 5)
HOOP_RANGES, HOOP_TRANS = 0x2CBA0, 0x2CC10


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestHoopGraph(unittest.TestCase):
    """The rows and ranges core/hoop.lua and core/movement.lua (hoop block) port (docs/hoop.md)."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)
        cls.rows = rows(cls.d, HOOP_TRANS)

    def test_ranges(self):
        r = [struct.unpack_from('<HHI', self.d, HOOP_RANGES + 8 * i) for i in range(14)]
        self.assertEqual([b - a + 1 for a, b, _ in r], [4, 1, 4, 4, 1, 4, 4, 1, 4, 4, 1, 4, 14, 4])
        for a, b, fl in r[:13]: self.assertEqual(fl, 0x3000002)    # turn type 2, motion 0 (stand), class 0
        self.assertEqual(r[13][2], 0x3001001)                      # 141: turn type 1 (0x71/tick), motion 16

    def test_rows(self):
        R = self.rows
        self.assertEqual(R[:8], [(0, 5, 140, 0), (0, 67, 128, 0), (0, 58, 137, 0), (0, 59, 134, 0), (0, 68, 131, 0),
                                 (2, 66, 141, 0), (3, 66, 141, 0), (5, 66, 141, 0)])
        for s, c in ((128, 67), (131, 68), (134, 59), (137, 58)):
            self.assertIn((s, ENDED, s + 1, 0), R)
            self.assertEqual([x for x in R if x[0] == s + 1], [(s + 1, 5, 140, 0), (s + 1, -c, s + 2, 0), (s + 1, ENDED, s + 1, 0)])
            self.assertIn((s + 2, ENDED, 0, 0), R)
        self.assertEqual([x for x in R if x[0] == 140],
                         [(140, -5, 0, 0), (140, 55, 2, 0), (140, 13, 3, 0), (140, 14, 5, 0), (140, 26, 8, 1), (140, ENDED, 140, 0)])
        self.assertEqual([x for x in R if x[0] == 141], [(141, 26, 8, 1), (141, -66, 5, 0), (141, 24, 36, 0), (141, ENDED, 141, 0)])
        self.assertEqual(HOOP_TRANS + 4 * len(R), 0x2CCAC - 4)    # 0xFF row, then the event list (RAM 0x8012FCAC)


# helper/flyer: the Sky Flyer set e8_7 (RAM 0x801325B8 ranges, 0x801325E8 rows: set table 0x800F4DE0 + 16 * 7)
FLY_RANGES, FLY_TRANS, FLY_EVENTS = 0x2F5B8, 0x2F5E8, 0x2F670


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestFlyerGraph(unittest.TestCase):
    """The rows and ranges core/movement.lua (flyer block) ports (docs/flyer.md)."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)
        cls.rows = rows(cls.d, FLY_TRANS)

    def test_ranges(self):
        r = [struct.unpack_from('<HHI', self.d, FLY_RANGES + 8 * i) for i in range(6)]
        self.assertEqual([b - a + 1 for a, b, _ in r], [7, 16, 10, 5, 20, 11])
        # byte 4 low nibble = turn type, byte 5 = motion type, byte 6 = per-tick action, byte 7 = posture (+0x70)
        self.assertEqual([fl for _, _, fl in r], [0x2000002, 0x22000302, 0x1000402, 0x51070003, 0x51070501, 0x2000003])
        self.assertEqual([(fl >> 16) & 0xFF for _, _, fl in r], [0, 0, 0, 7, 7, 0])      # action 7 in 131 / 132
        self.assertEqual([fl >> 28 for _, _, fl in r], [0, 2, 0, 5, 5, 0])               # class 5 = camera 0x50

    def test_rows(self):
        R = self.rows
        self.assertEqual(R[:8], [(0, 5, 128, 0), (3, 5, 129, 0), (5, 5, 130, 0), (8, 5, 131, 35), (9, 5, 131, 35),
                                 (10, 5, 131, 35), (36, 62, 131, 0), (54, 5, 131, 36)])
        self.assertEqual([x for x in R if x[0] == 128],
                         [(128, -5, 0, 0), (128, ENDED, 128, 0), (128, -5, 0, 0), (128, 34, 131, 6), (128, ENDED, 128, 0)])
        self.assertEqual([x for x in R if x[0] == 129][:5],
                         [(129, -5, 0, 0), (129, ENDED, 129, 0), (129, 12, 128, 0), (129, 15, 130, 0), (129, -5, 3, 0)])
        self.assertEqual([x for x in R if x[0] == 130][:5],
                         [(130, -5, 0, 0), (130, ENDED, 130, 0), (130, 12, 128, 0), (130, 17, 129, 0), (130, -5, 5, 0)])
        self.assertIn((129, 34, 131, 6), R); self.assertIn((130, 34, 131, 6), R)
        self.assertEqual([x for x in R if x[0] == 131], [(131, ENDED, 132, 0)])
        self.assertEqual([x for x in R if x[0] == 132], [(132, -62, 36, 0), (132, 11, 21, 0), (132, 19, 133, 0), (132, ENDED, 132, 0)])
        self.assertEqual([x for x in R if x[0] == 133], [(133, ENDED, 0, 0)])
        self.assertEqual(FLY_TRANS + 4 * len(R), FLY_EVENTS - 4)                 # 0xFF row, then the event list

    def test_no_flyer_events(self):
        # the list holds only the main-set events every gadget set repeats (23 / 24): no sound, voice or hit event
        self.assertEqual(self.d[FLY_EVENTS:FLY_EVENTS + 21].hex(), '170002000000001900000083340702021801040' + '1ff')

    def test_names(self):
        n = X.NAMES['spike']
        self.assertEqual([n['e8_7_%02d' % i] for i in range(6)],
                         ['fly_spin', 'fly_spin_walk', 'fly_spin_run', 'fly_takeoff', 'fly', 'fly_land'])
        for s in ('fly_spin', 'fly_spin_walk', 'fly_spin_run', 'fly'): self.assertIn(s, X.LOOPS)
        for s in ('fly_takeoff', 'fly_land'): self.assertNotIn(s, X.LOOPS)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestMoves2(unittest.TestCase):
    """helper/moves2 (docs/moves2.md): the rows and ranges behind the push / wall stop / ledge / bar states in
    core/movement.lua, read from the disc."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)
        cls.main = rows(cls.d, MAIN_TRANS)

    def r(self, cur): return [(c, n, a) for k, c, n, a in self.main if k == cur]

    def rng(self, i):
        f, l, fl = struct.unpack_from('<HHI', self.d, RANGES + 8 * i)
        return l - f + 1, fl >> 28, fl & 0xF, (fl >> 8) & 0xFF      # frames, class, turn type, motion type

    def test_push_rows(self):
        for cur in (3, 4, 5, 7): self.assertIn((21, 38, 10), self.r(cur))
        self.assertEqual(self.r(38), [(26, 8, 1), (12, 0, 0), (30, 39, 0)])
        self.assertEqual(self.r(39), [(22, 40, 0), (23, 41, 0), (30, 39, 0)])
        self.assertEqual(self.r(40), [(-22, 0, 0), (12, 0, 0), (26, 8, 1), (30, 42, 0)])
        self.assertEqual(self.r(41), [(12, 0, 0), (37, 0, 0), (41, 0, 0), (26, 8, 1), (30, 41, 0)])
        self.assertEqual(self.r(42), [(-22, 0, 0), (12, 0, 0), (41, 0, 0), (37, 0, 0), (26, 8, 1), (30, 42, 0)])
        self.assertEqual([self.rng(i) for i in (38, 39, 40, 41, 42)],
                         [(5, 0, 10, 3), (1, 0, 10, 3), (10, 0, 10, 3), (23, 0, 10, 0), (55, 7, 10, 11)])

    def test_wall_stop_ledge_bar_rows(self):
        self.assertEqual(self.r(66), [(49, 8, 1), (32, 67, 0), (30, 66, 0)])
        self.assertEqual(self.r(67), [(-12, 0, 0), (26, 8, 1), (30, 0, 0)])
        self.assertEqual(self.r(14), [(26, 15, 0), (65, 15, 0), (37, 36, 20), (61, 15, 0), (30, 14, 0)])
        self.assertEqual(self.r(15), [(30, 0, 0)])
        self.assertEqual([self.r(i) for i in (61, 62, 63, 64, 65)],
                         [[(30, 62, 0)], [(30, 62, 0)], [(30, 63, 0)], [(30, 63, 0)], [(30, 62, 0)]])
        self.assertEqual([self.rng(i)[:2] for i in (14, 15, 61, 62, 63, 64, 65, 66, 67)],
                         [(29, 6), (20, 6), (20, 0), (29, 0), (29, 0), (17, 0), (18, 0), (1, 10), (28, 0)])


# helper/punch: the Magic Punch set e8_6 (RAM 0x80131xxx: set table 0x800F4DE0 + 16 * 6) and the main "hold" family
PUNCH_RANGES, PUNCH_TRANS, PUNCH_EVENTS = 0x2E1DC, 0x2E1F4, 0x2E230


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestPunchGraph(unittest.TestCase):
    """The rows and ranges input_sv.lua / core/punch.lua port (docs/punch.md)."""
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        with open_disc(DISC) as d: cls.d = d.entry(8)
        cls.rows = rows(cls.d, PUNCH_TRANS)

    def test_ranges(self):
        r = [struct.unpack_from('<HHI', self.d, PUNCH_RANGES + 8 * i) for i in range(3)]
        self.assertEqual([b - a + 1 for a, b, _ in r], [19, 27, 29])
        self.assertEqual([fl for _, _, fl in r], [0x03000806, 0x83000036, 0x13000006])
        self.assertEqual([fl & 0xF for _, _, fl in r], [6, 6, 6])                   # turn 6: toward the right stick
        self.assertEqual([(fl >> 8) & 0xFF for _, _, fl in r], [8, 0, 0])           # motion 8 (stop, +0xEE cleared) / 0
        self.assertEqual([fl >> 28 for _, _, fl in r], [0, 8, 1])                   # 129 = crouch posture (0x80)

    def test_rows(self):
        # cond 10 = scratch 0x1F800062 & 8 (a flick this tick), 43 = & 0xC (any push), -8 = right stick not idle;
        # action 15 (0x80066198) = face the right stick when m >= 65
        self.assertEqual(self.rows, [(1, 10, 128, 15), (1, 43, 130, 0), (4, 10, 128, 15), (7, 10, 128, 15),
                                     (11, 10, 128, 15), (12, 10, 128, 15), (13, 10, 128, 15), (17, 10, 129, 15),
                                     (20, 10, 129, 15), (54, -8, 128, 15), (128, ENDED, 130, 0), (129, ENDED, 17, 0),
                                     (130, 8, 1, 0), (130, ENDED, 130, 0)])
        self.assertEqual(PUNCH_TRANS + 4 * len(self.rows), PUNCH_EVENTS - 4)

    def test_names(self):
        n = X.NAMES['spike']
        self.assertEqual([n['e8_6_%02d' % i] for i in range(3)], ['punch', 'punch_crouch', 'punch_recover'])
        self.assertEqual([n['anim_%02d' % i] for i in (1, 4, 7, 11, 12, 13, 20)],
                         ['hold_idle', 'hold_jog', 'hold_run', 'hold_jump_start', 'hold_jump', 'hold_fall', 'hold_crawl'])
        for s in ('punch_recover', 'hold_idle', 'hold_jog', 'hold_run', 'hold_fall', 'hold_crawl'): self.assertIn(s, X.LOOPS)
        for s in ('punch', 'punch_crouch', 'hold_jump_start', 'hold_jump'): self.assertNotIn(s, X.LOOPS)

    def test_victory_name(self):   # [helper/victory] anim 72 = the stage-clear pose, row 72 -> 72 (loop)
        self.assertEqual(X.NAMES['spike']['anim_72'], 'victory')
        self.assertEqual(X.NAMES['jake']['anim_72'], 'victory')
        self.assertIn('victory', X.LOOPS)

    def test_hold_family_mirrors_the_main_ranges(self):
        # main ranges (RAM 0x8012A45C = entry 8 +0x2745C): 1 / 4 / 7 / 11-13 / 20 carry the flags of 0 / 3 / 5 / 8-10 / 19
        fl = lambda a: struct.unpack_from('<HHI', self.d, 0x2745C + 8 * a)
        for h, base in ((1, 0), (4, 3), (7, 5), (11, 8), (12, 9), (13, 10), (20, 19)):
            self.assertEqual(fl(h)[2], fl(base)[2], (h, base))
            self.assertEqual(fl(h)[1] - fl(h)[0], fl(base)[1] - fl(base)[0], (h, base))
