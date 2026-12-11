"""Sound bank decoder prototype (builder/sounds.py). Disc tests skip without SPIKE_DISC.
No game audio is written by these tests (WAVs go to a temp folder that is deleted)."""
import os, struct, tempfile, unittest, wave
from builder import sounds as S

DISC = os.environ.get('SPIKE_DISC')

def block(shift, filt, nibbles, flags=0):
    data = bytes((nibbles[i] & 15) | ((nibbles[i + 1] & 15) << 4) for i in range(0, 28, 2))
    return bytes([(filt << 4) | shift, flags]) + data

class TestOffline(unittest.TestCase):
    def test_adpcm_basic(self):
        # one block, filter 0, shift 12: sample = nibble (signed), END flag stops
        nib = [1, -1, 7, -8] + [0] * 24
        pcm, lp, loops = S.decode_adpcm(block(12, 0, nib, flags=1) + block(12, 0, [5] * 28), 0)
        self.assertEqual(pcm[:4], [1, -1, 7, -8]); self.assertEqual(len(pcm), 28); self.assertFalse(loops)

    def test_adpcm_loop_flags(self):
        body = block(0, 0, [0] * 28, flags=4) + block(0, 0, [0] * 28, flags=3)
        pcm, lp, loops = S.decode_adpcm(body, 0)
        self.assertEqual((len(pcm), lp, loops), (56, 0, True))

    def test_roundtrip_synthetic(self):
        import random
        rnd = random.Random(1); body = b''
        for k in range(50):
            body += block(rnd.randrange(0, 13), rnd.randrange(0, 5), [rnd.randrange(-8, 8) for _ in range(28)])
        pcm, _, _ = S.decode_adpcm(body + block(0, 0, [0] * 28, 1), 0)
        h1 = h2 = 0
        for k in range(50):
            sf = body[16 * k]
            data, _, _ = S.encode_block_fixed(pcm[28 * k:28 * k + 28], sf & 15, sf >> 4, h1, h2)
            if pcm[28 * k:28 * k + 28].count(32767) + pcm[28 * k:28 * k + 28].count(-32768) == 0:
                self.assertEqual(data, body[16 * k + 2:16 * k + 16], k)
            h1, h2 = pcm[28 * k + 27], pcm[28 * k + 26]

    def test_parse_seq_grammar(self):
        # synthetic stream in the SE grammar: key on, pitch slide, key off, end
        seq = bytes.fromhex('a0 50 64 00 80 00 b0 41 02 46 00 50 80 30 a0 50 00 00 80 00 ff 2f 00')
        ev = S.parse_seq(seq, 0)
        self.assertEqual([k for _, k, _ in ev], ['key', 'cc', 'key', 'end'])
        self.assertEqual(ev[2][0], 0x30); self.assertEqual(ev[1][2], (0x41, 2, 0x46, 0, 0x50))

    def test_pitch_formula(self):
        S._ptab = None
        t = S.Tone(bytes([0, 127, 60, 0, 0, 0, 0xFF, 0x80, 0xC0, 0x5F, 0, 100, 64, 12, 127, 0]), 0)
        self.assertEqual(S.spu_pitch(60, t), 0x1000)
        self.assertEqual(S.spu_pitch(72, t), 0x2000)
        self.assertEqual(S.spu_pitch(48, t), 0x800)
        self.assertAlmostEqual(S.tone_rate(72, t), 88200)

    def test_envelope_ends_after_release(self):
        env = S.adsr_envelope(0x80FF, 0x5FC0, 200, 2000)
        self.assertGreater(max(env), 0.5); self.assertEqual(len(env), 2000)

    def test_driver_volume_matches_measured_registers(self):
        # MEASURED key-on volume registers in the research copy (cap/id13.json, id12.json, id66.json): pan 64 = centre
        S._pantab = None
        self.assertEqual(S.driver_volume(127, 127, 127, 64), (0x2D53, 0x2D53))    # id 13 voice 10
        self.assertEqual(S.driver_volume(127, 50, 100, 64), (0x0E0C, 0x0E0C))     # id 13 voice 11
        self.assertEqual(S.driver_volume(127, 61, 100, 64), (0x1124, 0x1124))     # id 12
        self.assertEqual(S.driver_volume(127, 90, 100, 64), (0x194A, 0x194A))     # id 66 voice 7
        l, r = S.driver_volume(127, 127, 127, 0); self.assertEqual(r, 0); self.assertGreater(l, 0x2D53)   # linear law

    def test_lfo_square_7_ticks(self):
        hi = [S._lfo16(k, 30) for k in range(2, 9)]
        self.assertEqual(sorted(hi), [0, 0, 0, 45, 45, 45, 45])                    # 4 of 7 high, +2.81 semitones
        self.assertEqual({S._lfo16(k, None) for k in range(2, 9)}, {192, -192})    # no cc 01: +-12 semitones (GUESS)

    def test_envelope_attack_and_release_per_sample(self):
        env = S.Env(0x80FF, 0x5FC0)        # fastest linear attack
        lv = [env.step() for _ in range(100)]
        self.assertEqual(max(lv), 0x7FFF); self.assertLess(lv.index(0x7FFF), 20)
        env.off(); rel = [env.step() for _ in range(44100)]
        self.assertEqual(rel[-1], 0)

    def test_render_needs_44100(self):
        with self.assertRaises(ValueError): S.render(None, [], rate=22050)

    def test_wav_writer(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, 'x.wav'); S.write_wav(p, [0.0, 0.5, -0.5], [0.0, 0.25, 0.0])
            with wave.open(p) as w:
                self.assertEqual((w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()), (2, 2, 44100, 3))

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        cls.d = open_disc(DISC); cls.exe = S.exe_bytes(cls.d)
        S.load_pitch_table(cls.exe); cls.cb = S.common_bank(cls.d)
    @classmethod
    def tearDownClass(cls): cls.d.close()

    def test_common_bank_layout(self):
        cb = self.cb
        self.assertEqual(cb.sec, [-1, 0x80, 0x1F96, 0x102, 0xDB8])
        self.assertEqual(len(cb.se), 172); self.assertEqual(sorted(cb.se_programs), [0, 1, 2, 3, 4, 5])
        self.assertEqual(cb.body_size, 0x3F680)

    def test_every_tone_starts_on_a_sample_boundary(self):
        body = self.cb.body; starts = {0, 16} | {o + 16 for o in range(0, len(body), 16) if body[o + 1] & 1}
        for p in self.cb.se_programs.values():
            for t in p.tones: self.assertIn(t.addr, starts, hex(t.addr))

    def test_adpcm_roundtrip_all_common_samples(self):
        body = self.cb.body; n = 0
        for o in sorted({t.addr for p in self.cb.se_programs.values() for t in p.tones}):
            pcm, _, _ = S.decode_adpcm(body, o); h1 = h2 = 0
            for k in range(len(pcm) // 28):
                sf = body[o + 16 * k]
                if (sf & 15) <= 12 and (sf >> 4) <= 4:
                    data, _, _ = S.encode_block_fixed(pcm[28 * k:28 * k + 28], sf & 15, sf >> 4, h1, h2)
                    self.assertEqual(data, body[o + 16 * k + 2:o + 16 * k + 16]); n += 1
                h1, h2 = pcm[28 * k + 27], pcm[28 * k + 26]
        self.assertGreater(n, 10000)

    def test_all_se_sequences_on_disc_parse(self):
        count = 0
        for i, (lba, size) in enumerate(self.d.dat_entries()):
            b = self.d.read(lba, size); p = b.find(b'SShd')
            while p >= 0:
                o = p - 12; s4 = struct.unpack_from('<i', b, o + 0x1C)[0]
                if s4 >= 0:
                    bank = S.Bank(b[o:o + struct.unpack_from('<I', b, o)[0]], b'')
                    for k in bank.se:
                        S.parse_seq(bank.hdr, bank.se[k]); count += 1
                p = b.find(b'SShd', p + 4)
        self.assertEqual(count, 588)

    def test_sound_id_table(self):
        ids = S.sound_ids(self.exe)
        self.assertEqual(len(ids), 198)
        self.assertEqual(sum(1 for v in ids.values() if v[0] == 0), 172)
        self.assertEqual(ids[0], (0, 0, 0)); self.assertEqual(ids[171], (0, 7, 19)); self.assertEqual(ids[172], (2, 0, 0))
        for k, g, i in ids.values():
            if k == 0: self.assertIn((g, i), self.cb.se)

    def test_pitch_table_matches_formula(self):
        t = S.Tone(bytes([0, 127, 60, 0, 0, 0, 0, 0, 0, 0, 0, 100, 64, 12, 127, 0]), 0)
        for n in range(30, 100):
            want = 0x1000 * 2 ** ((n - 60) / 12)
            if want < 0x10000: self.assertLessEqual(abs(S.spu_pitch(n, t) - want), max(2, want / 500), n)

    def test_pan_table_from_the_exe_is_the_linear_law(self):
        self.assertIsNotNone(S._pantab)
        for i in range(32): self.assertEqual((S._pantab[2 * i], S._pantab[2 * i + 1]), S._pan_formula(i), i)

    def test_level_bundle_fossil_field(self):
        mus, se = S.level_banks(self.d, 89)
        self.assertEqual(len(se.se), 2); self.assertTrue(mus.programs)

    def test_render_one_se(self):
        L, R = self.cb.render_se(0, 0)
        self.assertGreater(len(L), 1000); self.assertGreater(max(abs(x) for x in L), 0.01)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestAnimEvents(unittest.TestCase):
    def test_spike_club_net_events(self):
        from builder.disc import open_disc
        with open_disc(DISC) as d: e8 = d.entry(8)
        sp = S.anim_sound_events(e8, 'spike')
        self.assertIn((8, 0, 17), sp); self.assertIn((5, 4, 49), sp); self.assertIn((5, 9, 50), sp); self.assertIn((53, 0, 133), sp)
        self.assertIn((133, 0, 20), S.anim_sound_events(e8, 'club')); self.assertIn((133, 0, 134), S.anim_sound_events(e8, 'club'))
        self.assertEqual(S.anim_sound_events(e8, 'net'), [(128, 5, 26), (52, 5, 26)])

if __name__ == '__main__': unittest.main()
