"""builder/music.py: song parsing, timing, envelope, XA decoding and the Lua table without the disc; with SPIKE_DISC the
song catalogue and a rendered song (length from tempo and event ticks, not silent, no clipping) and an OGG round trip.
Rendered audio goes to a temp folder only (game data, never committed)."""
import os, struct, tempfile, unittest
from unittest import mock
import numpy as np
from builder import music as M, sounds as S

DISC = os.environ.get('SPIKE_DISC')

def song_bytes(stream, tempo=120, ppq=480):
    hdr = bytes([100, 0]) + struct.pack('<HH', ppq, tempo) + bytes(6) + b'SSsq'
    recs = b''.join(bytes([0, c, 0, 100, 64, 0, 0, 0, 0, 0, 0, 0, 16, 0, 100, 0]) for c in range(16))
    return hdr + recs + bytes(stream)

class TestParse(unittest.TestCase):
    def test_events_running_status_tempo_loop(self):
        s = [0xC0, 5, 0,                    # program 5, delta 0
             0x90, 60, 100, 0x83, 0x60,      # note on, delta 480
             60, 0, 0,                       # running status: note on vel 0 = off, delta 0
             0xB0, 99, 20, 0,                # NRPN 20 = loop start
             6, 127, 0,                      # data entry 127 (running status)
             0xFF, 0x51, 0x3C, 0x00, 0,      # tempo 60 (2 bytes), running status stays B0
             0x90, 62, 90, 0x87, 0x40,       # note on, delta 960
             0x80, 62, 64, 0,
             0xB0, 99, 30, 0,                # NRPN 30 = loop end
             0xFF, 0x2F, 0x00]
        song = M.Song(song_bytes(s))
        kinds = [(t, k) for t, k, c, a, b in song.events]
        self.assertEqual(kinds, [(0, 'prog'), (0, 'on'), (480, 'off'), (480, 'cc'), (480, 'cc'), (480, 'tempo'),
                                 (480, 'on'), (1440, 'off'), (1440, 'cc'), (1440, 'end')])
        self.assertEqual((song.ppq, song.tempo, song.seqvol), (480, 120, 100))
        self.assertEqual((song.loop_start, song.loop_end), (480, 1440))
        f = M.tick_frames(song)
        self.assertEqual(f(480), 30)            # 480 ticks at 120 BPM / 480 ppq = 0.5 s = 30 frames
        self.assertEqual(f(1440), 30 + 120)     # then 960 ticks at 60 BPM = 2 s
        ev, intro, loop, total = M.schedule(song, 2)
        self.assertEqual((intro, loop, total), (30, 120, 270))
        self.assertEqual([fr for fr, k, *_ in ev if k == 'on'], [0, 30, 150])   # the loop body again, one pass later

    def test_bad_stream_raises(self):
        with self.assertRaises(ValueError): M.Song(song_bytes([0x90, 60, 100, 0]))          # no end
        with self.assertRaises(ValueError): M.Song(b'x' * 0x120)

class TestEnvelope(unittest.TestCase):
    def test_same_levels_as_the_sample_stepped_env(self):
        for a1, a2, on in ((0x80FF, 0x1FC0, 3000), (0x0F7F, 0x5FC8, 900), (0x8A3F, 0x9FDE, 2000), (0x00FF, 0x0005, 700),
                           (0x003F, 0x1FC2, 50)):
            n = 9000
            ref = S.adsr_envelope(a1, a2, on, n)
            got = M.envelope(a1, a2, on, n) / 0x7FFF
            k = min(len(ref), len(got))
            self.assertTrue(np.allclose(np.array(ref[:k]), got[:k]), (hex(a1), hex(a2)))
            tail = np.array(ref[k:]); self.assertTrue(len(tail) == 0 or not tail.any(), 'only silence after the end')

class TestXA(unittest.TestCase):
    def test_decode_matches_reference(self):
        rnd = np.random.default_rng(5)
        sec = bytearray(rnd.integers(0, 256, 2324, dtype=np.uint8).tobytes())
        for g in range(18):
            for i in range(16): sec[g * 128 + i] = (rnd.integers(0, 4) << 4) | rnd.integers(0, 13)
        pcm, rate = M.decode_xa([bytes(sec)], 0x01)
        self.assertEqual((rate, pcm.shape), (37800, (18 * 4 * 28, 2)))
        # reference: unit 0 of group 0 (left), straight from psx-spx
        prm = sec[4]; sh, f = prm & 15, prm >> 4; h1 = h2 = 0; ref = []
        for j in range(28):
            n = sec[16 + 4 * j] & 15; n = n - 16 if n & 8 else n
            s = ((n << 12) >> sh) + ((h1 * M.XA_K0[f] + h2 * M.XA_K1[f] + 32) >> 6)
            s = max(-32768, min(32767, s)); ref.append(s); h2, h1 = h1, s
        self.assertEqual(list(pcm[:28, 0]), ref)

class TestXAChannel(unittest.TestCase):   # [helper/victory] one interleaved channel of an STR file
    def test_file_and_channel_filter(self):
        import io
        raw = bytearray()
        subs = [(1, 6, 4), (1, 7, 4), (1, 6, 8), (2, 6, 4), (1, 6, 4)]   # (file, channel, submode): 8 = video
        for i, (fn, ch, sm) in enumerate(subs):
            sec = bytearray(2352); sec[16:20] = bytes([fn, ch, sm, 0x01]); sec[24] = i; raw += sec
        class D:
            f = io.BytesIO(bytes(raw))
            def find(self, path): return 0, len(subs) * 2048
        secs, coding = M.xa_sectors(D(), '/X.STR', 1, 6)
        self.assertEqual([x[0] for x in secs], [0, 4])
        self.assertEqual(coding, 0x01)
        self.assertEqual(len(M.xa_sectors(D(), '/X.STR')[0]), 4, 'no filter: every audio sector')

    def test_jingle_table(self):
        self.assertEqual(M.JINGLES, [('/STR/GOV2.STR', 1, 6, 'stage_clear')])   # EXE XA entry 0x39 (0x800A8530)
        with open(os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod', 'lua', 'spikegmod', 'core',
                               'victory.lua'), encoding='utf-8') as f: lua = f.read()
        self.assertIn('"%s/stage_clear.ogg"' % M.JINGLE_DIR, lua)

class TestLuaAndDeps(unittest.TestCase):
    def test_lua_table(self):
        lua = M.lua_table([dict(key='fossil_field', name='Fossil Field', group='Levels', intro='sound/a.ogg',
                                loop='sound/b.ogg', intro_len=1.5, loop_len=100.25, duration=101.75, loops=True),
                           dict(key='t', name='Say "hi"', group='Menus', intro='sound/c.ogg', loop=None, intro_len=3,
                                loop_len=0, duration=3, loops=False)])
        self.assertIn('{id = 1, key = "fossil_field", name = "Fossil Field", group = "Levels", intro = "sound/a.ogg", '
                      'loop = "sound/b.ogg", intro_len = 1.500, loop_len = 100.250, duration = 101.750, loops = true},', lua)
        self.assertIn('name = "Say \\"hi\\""', lua); self.assertIn('loop = nil', lua)
        self.assertTrue(lua.startswith('-- Generated') and lua.rstrip().endswith('}'))

    def test_missing_soundfile_is_a_clear_error_not_wav(self):
        import builtins
        real = builtins.__import__
        def fake(name, *a, **k):
            if name == 'soundfile': raise ImportError('No module named soundfile')
            return real(name, *a, **k)
        with mock.patch('builtins.__import__', fake):
            with self.assertRaises(M.MissingDependency) as cm: M.need_soundfile()
        self.assertIn('pip install soundfile', cm.exception.message)
        with mock.patch('builtins.__import__', fake), tempfile.TemporaryDirectory() as t:
            with self.assertRaises(M.MissingDependency): M.export(None, t)
            self.assertEqual([f for _, _, fs in os.walk(t) for f in fs], [], 'nothing written (no WAV fallback)')

    def test_build_stops_early_without_soundfile(self):
        from builder import build as B
        with mock.patch.object(B.music, 'need_soundfile', side_effect=M.MissingDependency('need soundfile')), \
             mock.patch.object(B, 'open_disc') as od:
            with self.assertRaises(M.MissingDependency): B.build('d.bin', 'out', 'x.exe')
            od.assert_not_called()

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        cls.disc = open_disc(DISC); cls.exe = S.exe_bytes(cls.disc); S.load_pitch_table(cls.exe)
    @classmethod
    def tearDownClass(cls): cls.disc.close()

    def test_catalogue(self):
        cat = M.catalogue(self.disc, self.exe)
        keys = [c['key'] for c in cat]
        self.assertEqual(len(cat), 40)
        self.assertEqual(len(set(keys)), 40)
        self.assertEqual(keys[0], 'fossil_field')
        self.assertIn('jake_race', keys); self.assertIn('time_station', keys); self.assertIn('peak_point_matrix', keys)
        jr = [c for c in cat if c['key'] == 'jake_race'][0]
        self.assertEqual(jr['entry'], M.RACE_ENTRY); self.assertIn('Monkey Madness', jr['also'])
        self.assertEqual(len({c['hash'] for c in cat}), 40, 'every listed song is a different song')

    def test_fossil_field_render(self):
        song = M.Song(S.bundle_blocks(self.disc.entry(89))[2])
        self.assertEqual((song.tempo, song.ppq, song.loop_start, song.loop_end), (165, 480, 1920, 216960))
        mus, _ = S.level_banks(self.disc, 89)
        intro, loop = M.render(M.MusicBank(mus, self.exe), song)
        fr = lambda t: int(t * 3600 / (165 * 480) + 0.5)
        self.assertEqual(len(intro), fr(1920) * M.FRAME)                       # 87 frames
        self.assertEqual(len(loop), (fr(216960) - fr(1920)) * M.FRAME)         # 162.9 s
        for x in (intro, loop):
            self.assertGreater(float(np.sqrt((x.astype(np.float64) ** 2).mean())), 0.01, 'not silent')
            self.assertLessEqual(float(np.abs(x).max()), 1.0)   # dry mix + reverb, clamped like the SPU output
            self.assertLess((np.abs(x) >= S.OUT_CEILING * 0.999).mean(), M.CLIP_WARN, 'no clipping')
        # every quarter of the loop has sound (the whole song is rendered, not just its start)
        q = len(loop) // 4
        for i in range(4): self.assertGreater(float(np.abs(loop[i * q:(i + 1) * q]).max()), 0.05)
        sf = M.need_soundfile()
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'ff.ogg'); M.write_ogg(sf, p, loop[:RATE_10S], M.RATE)
            back, rate = sf.read(p)
            self.assertEqual((rate, back.shape), (M.RATE, (RATE_10S, 2)))

    def test_movie_xa(self):
        secs, coding = M.xa_sectors(self.disc, '/DEMO/TITLE.STR')
        self.assertEqual((len(secs), coding & 0x15), (1032, 0x01))     # stereo, 37.8 kHz, 4-bit
        pcm, rate = M.decode_xa(secs[:100], coding)
        self.assertEqual((rate, pcm.shape[1]), (37800, 2))
        self.assertGreater(int(np.abs(pcm.astype(np.int32)).max()), 1000)

    def test_stage_clear_jingle(self):   # [helper/victory] GOV2 channel 6: 145 sectors, 7.73 s, sound to ~6.88 s
        secs, coding = M.xa_sectors(self.disc, '/STR/GOV2.STR', 1, 6)
        self.assertEqual(len(secs), 145)
        pcm, rate = M.decode_xa(secs, coding)
        self.assertEqual(rate, 37800)
        self.assertAlmostEqual(len(pcm) / rate, 7.73, places=2)
        loud = np.nonzero(np.abs(pcm.astype(np.int32)).max(axis=1) > 200)[0]
        self.assertAlmostEqual(loud[-1] / rate, 6.88, delta=0.05)
        with tempfile.TemporaryDirectory() as t:
            try: done = M.export_jingles(self.disc, t, warn=self.fail)
            except M.MissingDependency: self.skipTest('soundfile missing')
            self.assertEqual([d['key'] for d in done], ['stage_clear'])
            self.assertTrue(os.path.exists(os.path.join(t, 'sound', 'spikegmod', 'victory', 'stage_clear.ogg')))

RATE_10S = 441000

if __name__ == '__main__': unittest.main()

def tone_bytes(lo, hi, root, fine=0, bend=2, flags=0, wave=127):
    # lo, hi, root, fine, addr/8, adsr1, adsr2, +10, vol, pan, bend range, +14 LFO wave, flags
    return bytes([lo, hi, root, fine & 0xFF]) + struct.pack('<HHH', 0, 0x00FF, 0x1FC0) + bytes([0, 127, 64, bend, wave,
                                                                                                flags])

def program(tones, head0=None, head4=12, head5=127):
    b = bytes([len(tones) - 1 if head0 is None else head0, 127, 64, 0, head4, head5, 0, 0]) + b''.join(tones)
    return S.Program(b, 0)

class TestPitch(unittest.TestCase):
    """[helper/musicpitch] EXE 0x8009E594 pitch, 0x8009C77C tone choice, 0x8009CE18 LFO (range 1)."""
    def test_known_notes(self):
        # 0x1000 = 44100 Hz: the root note plays the sample at its own rate; +12 doubles, -12 halves
        self.assertEqual(S.driver_pitch(60, 60, 0, 0x40, 12), 0x1000)
        self.assertEqual(S.driver_pitch(60, 72, 0, 0x40, 12), 0x2000)
        self.assertEqual(S.driver_pitch(60, 48, 0, 0x40, 12), 0x0800)
        self.assertEqual(S.driver_pitch(60, 36, 0, 0x40, 12), 0x0400)
        # A above the root: 2^(9/12) x 44100 = 74163 Hz (word 6889), table rounding within 2
        self.assertAlmostEqual(S.driver_pitch(60, 69, 0, 0x40, 12), 6889, delta=2)
        self.assertAlmostEqual(S.pitch_hz(S.driver_pitch(60, 69, 0, 0x40, 12)), 44100 * 2 ** 0.75, delta=25)
        # fine is 1/16 semitone: 16 fine = 1 semitone
        self.assertEqual(S.driver_pitch(60, 61, 0, 0x40, 12), S.driver_pitch(60, 60, 16, 0x40, 12))
        # bend: range 12, 0x00 = 12 semitones down (64 x 12 / 4 = 192 sixteenths), 0x40 = none
        self.assertEqual(S.driver_pitch(60, 60, 0, 0x00, 12), 0x0800)
        self.assertEqual(S.driver_pitch(60, 60, 0, 0x40, 2), 0x1000)

    def test_tone_choice_at_splits(self):
        lo_t, hi_t = tone_bytes(0, 59, 48), tone_bytes(60, 127, 72)
        p = program([lo_t, hi_t])
        self.assertEqual([t.root for t in M.music_tones(p, 59)], [48])     # lo..hi inclusive
        self.assertEqual([t.root for t in M.music_tones(p, 60)], [72])
        self.assertEqual([t.root for t in M.music_tones(p, 0)], [48])
        self.assertEqual([t.root for t in M.music_tones(p, 127)], [72])
        over = [tone_bytes(40, 70, 50), tone_bytes(60, 80, 70)]
        self.assertEqual([t.root for t in M.music_tones(program(over), 65)], [50])              # first match only
        self.assertEqual([t.root for t in M.music_tones(program(over, head0=0x81), 65)], [50, 70])   # 0x80 = layer
        self.assertEqual(M.music_tones(program(over), 90), [])
        drum = S.Program(bytes([0xFF, 127, 64, 0, 12, 127, 36, 38]) + tone_bytes(0, 127, 60) + tone_bytes(0, 127, 61)
                         + tone_bytes(0, 127, 62), 0)
        self.assertEqual([t.root for t in M.music_tones(drum, 37)], [61])                 # per-note: tone[note - 36]

    class FakeBank:
        def __init__(self, level): self.level = level
        def wave(self, i, phase): return self.level

    def voice(self, tn, depth, bends=((0, 0x40),), rng0=None):
        return dict(tone=tn, note=60, on=0, bend=list(bends), lfo=[(0, depth)] if depth is not None else [],
                    rate=[(0, 16)], rng0=tn.bend if rng0 is None else rng0, wave=0)

    def test_lfo_goes_through_range_1(self):
        tn = S.Tone(tone_bytes(0, 127, 60, bend=12, flags=0x20, wave=0), 0)
        top = M.voice_pitches(self.FakeBank(255), self.voice(tn, 127), 4)
        low = M.voice_pitches(self.FakeBank(0), self.voice(tn, 127), 4)
        # wave 255 x 127 / 255 - 64 + 64 = 127 -> (1 x 63) >> 2 = 15/16 semitone up; wave 0 -> -64 >> 2 = 1 semitone down
        self.assertEqual(int(top[0]), S.driver_pitch(60, 60, 15, 0x40, 12))
        self.assertEqual(int(low[0]), S.driver_pitch(60, 59, 0, 0x40, 12))
        for p in (top, low):        # never near the old +-12 semitones (tone range 12 applied to the LFO)
            self.assertLess(abs(1200 * np.log2(p.astype(float) / 0x1000)).max(), 101)

    def test_bend_with_lfo_folds_into_note(self):
        tn = S.Tone(tone_bytes(0, 127, 60, bend=12, flags=0x20, wave=0), 0)
        mid = M.voice_pitches(self.FakeBank(128), self.voice(tn, 0, bends=((0, 0x00),)), 2)
        self.assertEqual(int(mid[0]), 0x0800)                               # bend 0 range 12 = octave down
        plain = M.voice_pitches(self.FakeBank(128), self.voice(tn, None, bends=((0, 0x40), (1, 0x00))), 2)
        self.assertEqual([int(x) for x in plain], [0x1000, 0x0800])          # bend event re-pitches the voice

    def test_keyon_range_from_program_with_flag_0x10(self):
        tn = S.Tone(tone_bytes(0, 127, 60, bend=12, flags=0x10), 0)
        p = M.voice_pitches(self.FakeBank(128), self.voice(tn, None, bends=((0, 0x00), (2, 0x00)), rng0=2), 3)
        self.assertEqual([int(x) for x in p], [S.driver_pitch(60, 60, 0, 0, 2)] * 2 + [0x0800])

    def test_render_song_voice_state(self):
        """Program change resets the bend for later notes; cc 1 switches the LFO on for sounding voices only;
        tone flag 0x20 + channel depth switches it on at key-on."""
        plain = tone_bytes(0, 127, 60, bend=12); vib = tone_bytes(0, 127, 60, bend=12, flags=0x20, wave=0)
        bank = type('B', (), {})(); bank.programs = {0: program([plain]), 1: program([vib])}
        bank.velcurve = bytes(range(128)); bank.body = b''
        mb = M.MusicBank.__new__(M.MusicBank); mb.bank = bank; mb.waves = [bytes([128] * 64)]
        mb.pan = lambda *a: 64
        mb.tone = lambda tn: type('T', (), {'get': lambda self, n: None})()
        song = M.Song(song_bytes([0xFF, 0x2F, 0]))
        ev = [(0, 'prog', 0, 0, 0), (0, 'bend', 0, 0x10, 0), (0, 'on', 0, 60, 100), (5, 'prog', 0, 0, 0),
              (6, 'on', 0, 62, 100), (8, 'cc', 0, 1, 40), (9, 'prog', 1, 1, 0), (9, 'on', 1, 60, 100),
              (10, 'on', 0, 64, 100), (11, 'cc', 1, 1, 30), (12, 'on', 1, 62, 100), (20, 'off', 0, 60, 0)]
        seen = []
        real = M.voice_pitches
        with mock.patch.object(M, 'voice_pitches', lambda m, v, nf: (seen.append(v), real(m, v, nf))[1]):
            M.render_song(mb, song, [(0, 40 * M.FRAME)], 40, ev)
        by = {(v['ch'], v['note']): v for v in seen}
        self.assertEqual(by[(0, 60)]['bend'][0], (0, 0x10))
        self.assertEqual(by[(0, 62)]['bend'][0], (6, 0x40))                  # reset by the program change
        self.assertEqual(by[(0, 60)]['lfo'], [(8, 40)])                      # cc 1 reaches sounding voices
        self.assertEqual(by[(0, 64)]['lfo'], [])                             # later plain tone: no LFO
        self.assertEqual(by[(1, 60)]['lfo'], [(11, 30)])                     # depth 0 at key-on, then cc 1
        self.assertEqual(by[(1, 62)]['lfo'], [(12, 30)])                     # flag 0x20 + depth: on at key-on
        self.assertEqual(by[(1, 62)]['wave'], 0)

class TestDriverVoices(unittest.TestCase):
    """[helper/musicaudit] voice allocation 0x8009DAB4, note-off 0x8009E2DC, cc 7 0x8009F218, cc 10 0x8009F568,
    cc 64 0x8009F8A8."""
    def mk(self, on, st, free=None, n=10 ** 6):
        return dict(on=on, n=n, st=st, free=free)

    def test_steal_oldest_stealable_then_oldest(self):
        vs = [self.mk(i, i) for i in range(24)] + [self.mk(30, 30)]
        self.assertEqual(M.allocate(vs), 1)
        self.assertEqual(vs[0]['cut'], 30 * M.FRAME)                   # the oldest voice with +8 set
        vs = [self.mk(i, None) for i in range(12)] + [self.mk(i, i) for i in range(12, 24)] + [self.mk(30, 30)]
        M.allocate(vs)
        self.assertNotIn('cut', vs[0]); self.assertEqual(vs[12]['cut'], (30 - 12) * M.FRAME)   # protected kept
        vs = [self.mk(i, None) for i in range(24)] + [self.mk(30, 30)]
        M.allocate(vs)
        self.assertEqual(vs[0]['cut'], 30 * M.FRAME)                   # all protected: the oldest of all
        vs = [self.mk(0, 0, free=5)] + [self.mk(i, i) for i in range(1, 24)] + [self.mk(30, 30)]
        self.assertEqual(M.allocate(vs), 0)                             # a freed voice is reused, nothing stolen
        self.assertEqual(sum('cut' in v for v in vs), 1)
        vs = [self.mk(i, i) for i in range(23)] + [self.mk(30, 30)]
        self.assertEqual(M.allocate(vs), 0)                             # 24 voices: no stealing

    def test_event_rules(self):
        held = tone_bytes(0, 127, 60, flags=0x01); plain = tone_bytes(0, 127, 60)
        bank = type('B', (), {})(); bank.programs = {0: program([held]), 1: program([plain])}
        bank.velcurve = bytes(range(128)); bank.body = b''
        mb = M.MusicBank.__new__(M.MusicBank); mb.bank = bank; mb.waves = []
        mb.pan = lambda t, p, c: c
        mb.tone = lambda tn: type('T', (), {'get': lambda self, n: None})()
        song = M.Song(song_bytes([0xFF, 0x2F, 0]))
        ev = [(0, 'prog', 0, 0, 0), (0, 'prog', 1, 1, 0), (0, 'cc', 0, 64, 127),
              (0, 'on', 0, 60, 100), (0, 'on', 1, 60, 100), (1, 'on', 0, 62, 100),
              (3, 'cc', 0, 7, 50), (3, 'cc', 1, 7, 50), (4, 'cc', 0, 10, 20), (4, 'cc', 1, 10, 20),
              (5, 'off', 0, 60, 0), (5, 'off', 1, 60, 0), (7, 'cc', 0, 64, 0), (9, 'cc', 0, 7, 90)]
        got = []
        with mock.patch.object(M, 'allocate', lambda vs: got.extend(vs)):
            M.render_song(mb, song, [(0, 20 * M.FRAME)], 20, ev)
        by = {(v['ch'], v['note']): v for v in got}
        a, b, c = by[(0, 60)], by[(1, 60)], by[(0, 62)]
        self.assertEqual(a['off'], 5); self.assertEqual(b['off'], 5)   # key-off even with cc 64 = 127
        self.assertEqual(a['st'], 7)        # flag 1 + cc 64 127 at key-on: key-off leaves it protected until cc 64 0
        self.assertEqual(b['st'], 0)                                    # plain tone: +8 from key-on
        self.assertEqual(c['off'], 7); self.assertEqual(c['st'], 7)     # cc 64 = 0 keys off flag-1 voices
        self.assertEqual(a['vols'], [(0, 100), (3, 50)])                # cc 7 reaches voices without +8 only
        self.assertEqual(c['vols'], [(1, 100), (3, 50)])                # ... not after cc 64 0 set +8
        self.assertEqual(b['vols'], [(0, 100)])                         # plain tone: volume fixed at key-on
        self.assertEqual(a['pans'], [(0, 64), (4, 20)]); self.assertEqual(b['pans'], [(0, 64)])

class TestReverb(unittest.TestCase):
    """[helper/musicaudit] the block-vectorised reverb equals a step-by-step psx-spx reference."""
    P = dict(start=0xF000, dAPF1=60, dAPF2=44, vIIR=0.8, vCOMB1=0.6, vCOMB2=-0.5, vCOMB3=0.5, vCOMB4=-0.5,
             vWALL=-0.7, vAPF1=0.6, vAPF2=0.6, mLSAME=3000, mRSAME=2600, mLCOMB1=2900, mRCOMB1=2500, mLCOMB2=2800,
             mRCOMB2=2400, dLSAME=2700, dRSAME=2300, mLDIFF=2200, mRDIFF=1800, mLCOMB3=2100, mRCOMB3=1700,
             mLCOMB4=2000, mRCOMB4=1600, dLDIFF=1500, dRDIFF=1300, mLAPF1=1200, mRAPF1=1000, mLAPF2=800,
             mRAPF2=600, vLIN=-1.0, vRIN=-1.0)

    def ref(self, send, p):
        N = (0x80000 - p['start'] * 8) // 2
        x = np.stack([np.convolve(send[:, c], M._RV_FIR, mode='same')[::2] for c in range(2)], axis=1)
        ring = np.zeros(N); out = np.zeros((len(x), 2))
        for t in range(len(x)):
            L, R = x[t, 0] * p['vLIN'], x[t, 1] * p['vRIN']
            for w, inp, rk in (('mLSAME', L, 'dLSAME'), ('mRSAME', R, 'dRSAME'), ('mLDIFF', L, 'dRDIFF'),
                               ('mRDIFF', R, 'dLDIFF')):
                prev = ring[(t + p[w] - 1) % N]
                ring[(t + p[w]) % N] = (inp + ring[(t + p[rk]) % N] * p['vWALL'] - prev) * p['vIIR'] + prev
            for side, c in (('L', 0), ('R', 1)):
                o = sum(p['vCOMB%d' % i] * ring[(t + p['m%sCOMB%d' % (side, i)]) % N] for i in (1, 2, 3, 4))
                for k, d, v in (('APF1', 'dAPF1', 'vAPF1'), ('APF2', 'dAPF2', 'vAPF2')):
                    mk = p['m%s%s' % (side, k)]; old = ring[(t + mk - p[d]) % N]
                    o = o - p[v] * old; ring[(t + mk) % N] = o; o = o * p[v] + old
                out[t, c] = o
        up = np.zeros((len(x) * 2, 2)); up[::2] = out
        return np.stack([np.convolve(up[:, c], M._RV_FIR * 2, mode='same') for c in range(2)],
                        axis=1)[:len(send)] * (M.REVERB_DEPTH << 8) / 32768

    def test_matches_reference(self):
        send = np.random.default_rng(3).normal(0, 3000, (12000, 2))
        a = M.spu_reverb(send, self.P); b = self.ref(send, self.P)
        self.assertLess(np.abs(a - b).max(), 1e-6 * max(1.0, np.abs(b).max()))
        self.assertGreater(np.abs(b).max(), 1.0)

    def test_jake_race_is_dry(self):      # user decision, EXE 0x8008725C race path: reverb depth 0
        self.assertIn('jake_race', M.DRY_SONGS)
        self.assertNotIn('monkey_madness_1', M.DRY_SONGS)
