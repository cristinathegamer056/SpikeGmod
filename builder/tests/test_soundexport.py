"""Builder step `sounds` (builder/soundexport.py). Disc tests skip without SPIKE_DISC; their WAVs go to a temp folder
that is deleted (no game audio anywhere else)."""
import io, json, os, re, struct, subprocess, tempfile, unittest, wave
from contextlib import redirect_stdout
from builder import soundexport as X
from builder import sounds as S

DISC = os.environ.get('SPIKE_DISC')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


class TestTable(unittest.TestCase):
    def test_one_table_unique_names_files_ids(self):
        names = [r[0] for r in X.SOUNDS]; files = [(r[1], r[2]) for r in X.SOUNDS]; ids = [r[3] for r in X.SOUNDS]
        self.assertEqual(len(names), len(set(names)))
        self.assertEqual(len(files), len(set(files)))
        self.assertEqual(sorted({i for i in ids if ids.count(i) > 1}), sorted(X.SHARED_IDS))   # only declared sharing
        for r in X.SOUNDS:
            self.assertIn(r[1], ('spike', 'club', 'net', 'monkey', 'capture', 'pickup', 'sling', 'radar', 'hoop', 'flyer', 'punch', 'rccar', 'waternet', 'spawn', 'countdown', 'level'))   # [helper/mhsound]   # helper/rccar, [helper/sounds2], [helper/spawnfx], [helper/stadium-spikes]
            self.assertTrue(r[4].startswith('CHAN_'))
            self.assertTrue(r[5])   # every label says where it comes from

    def test_countdown_sounds_exist_in_the_table(self):   # [helper/mhsound] spikegmod/gm/countdown.lua M.CUES
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'gm',
                               'countdown.lua')) as f:
            used = set(re.findall(r'"(countdown_[a-z]+)"', f.read()))
        self.assertEqual(sorted(used), ['countdown_beep', 'countdown_start'])
        ids = {r[0]: r[3] for r in X.SOUNDS}
        self.assertEqual((ids['countdown_beep'], ids['countdown_start']), (6, 7))

    def test_warp_sounds_exist_in_the_table(self):   # [helper/spawnfx] core/spawn_fx.lua M.SOUNDS
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'core', 'spawn_fx.lua')) as f:
            used = set(re.findall(r'"(spawn_[0-9]+)"', f.read()))
        self.assertEqual(sorted(used), ['spawn_10', 'spawn_11', 'spawn_12', 'spawn_8', 'spawn_9'])
        ids = {r[0]: r[3] for r in X.SOUNDS}
        for n in used:
            self.assertEqual(ids[n], int(n.split('_')[1]), n)

    def test_lua_side_names_exist_in_the_table(self):
        names = {r[0] for r in X.SOUNDS}
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'core', 'sound_logic.lua')) as f:
            logic = f.read()
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'sound_events.lua')) as f:
            glue = f.read()
        used = set(re.findall(r'"((?:spike|club|net|monkey|capture)_[a-z0-9_]+)"', logic + glue))
        used -= {'spike_club', 'spike_net', 'spike_monkey', 'spike_sound', 'spike_sound_backend'}   # classes/cvars
        self.assertTrue(used)
        self.assertEqual(sorted(used - names), [])

    def test_gadget_menu_sounds_exported_with_vanilla_ids(self):
        # docs/gadget_menu.md "Sounds": every name gadget_menu.lua plays is in the table, with the EXE's id
        with open(os.path.join(ROOT, 'addon', 'spikegmod', 'lua', 'spikegmod', 'gadget_menu.lua')) as f:
            used = set(re.findall(r'play\("([a-z0-9_]+)"\)', f.read()))
        ids = {r[0]: r[3] for r in X.SOUNDS}
        self.assertEqual(used, {'ui_menu', 'ui_move', 'ui_close', 'ui_denied', 'spike_gadget_switch'})
        self.assertEqual({n: ids[n] for n in used},
                         {'ui_menu': 2, 'ui_move': 0, 'ui_close': 1, 'ui_denied': 0x30, 'spike_gadget_switch': 0x24})

    def test_gadget_anim_names(self):
        self.assertEqual(X.seq_name('club', 133), 'club_swing_1')     # e8_1_05
        self.assertEqual(X.seq_name('net', 128), 'net_swing_start')   # e8_2_00
        self.assertEqual(X.seq_name('spike', 8), 'jump_start')
        self.assertEqual(X.seq_name('club', 52), 'crawl_swing')   # helper/react: main anim 52 named


    def test_gadget_code_names_are_exported(self):
        """[helper/sounds2] export side of tests/lua/test_gadget_sounds.lua: every name a gadget's code plays (call sites
        and core constants, read from the Lua sources) is a SOUNDS row, so the build writes its WAV."""
        names = {r[0] for r in X.SOUNDS}
        L = os.path.join(ROOT, 'addon', 'spikegmod', 'lua')
        files = ['weapons/spike_club.lua', 'weapons/spike_net.lua', 'weapons/spike_radar.lua', 'weapons/spike_slingback.lua',
                 'entities/spike_slingback_shot.lua', 'weapons/spike_hoop.lua', 'weapons/spike_flyer.lua',
                 'weapons/spike_punch.lua', 'weapons/spike_rccar.lua', 'entities/spike_rccar_car.lua',
                 'spikegmod/waternet.lua', 'spikegmod/input_sv.lua', 'spikegmod/core/rccar.lua', 'spikegmod/core/flyer.lua',
                 'spikegmod/core/punch.lua', 'spikegmod/core/radar.lua', 'spikegmod/core/hoop.lua',
                 'spikegmod/core/waternet.lua', 'spikegmod/core/gadget_rules.lua']
        used = set()
        for rel in files:
            with open(os.path.join(L, *rel.split('/')), encoding='utf-8') as f: src = f.read()
            used |= set(re.findall(r'[.:](?:Play|LoopStart)\(\s*"([a-z0-9_]+)"', src))
            for lst in re.findall(r'(?:SendSounds\([^{}\n]*?|[^\w]sounds\(\s*\w+\s*,\s*)\{([^}]*)\}', src):
                used |= set(re.findall(r'"([a-z0-9_]+)"', lst))
            used |= set(re.findall(r'M\.(?:SND_[A-Z]+|SOUND(?:_[A-Z]+)?|HIT_SOUND)\s*=\s*"([a-z0-9_]+)"', src))
            used |= set(re.findall(r'M\.SOUND_SPIN, M\.SOUND_FLY = "([a-z0-9_]+)", "([a-z0-9_]+)"', src)[0]
                        if 'M.SOUND_SPIN, M.SOUND_FLY' in src else ())
            used |= set(re.findall(r'out\.(?:start|stop)(?:\[[^\]]*\])?\s*=\s*"([a-z0-9_]+)"', src))   # radar / hoop audio
            m = re.search(r'M\.LOOP_SOUNDS = \{(.*?)\}\}', src)
            if m: used |= set(re.findall(r'"([a-z0-9_]+)"', m.group(1)))
        sling = re.search(r'M\.SLING_SOUNDS = \{(.*?)\}', open(os.path.join(L, 'spikegmod', 'core', 'gadget_rules.lua'),
                          encoding='utf-8').read(), re.S).group(1)
        used |= set(re.findall(r'"([a-z0-9_]+)"', sling))
        for must in ('radar_idle', 'radar_signal', 'hoop_charged', 'hoop_run', 'hoop_dash', 'flyer_spin', 'flyer_fly',
                     'punch_hit', 'rccar_motor', 'rccar_rev', 'rccar_stop', 'rccar_put', 'rccar_splash', 'rccar_poof',
                     'sling_lock', 'sling_ammo', 'sling_hit', 'waternet_shoot', 'swim_stroke_a', 'swim_fast_b', 'spike_air_warn'):
            self.assertIn(must, used)
        self.assertEqual(sorted(used - names), [])

class TestOffline(unittest.TestCase):
    def test_pcm_wav_native_rate_and_cue(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, 'a.wav')
            X.pcm_wav(p, [0, 100, -100, 32767], 9001, loop_start=2)
            with wave.open(p) as w:
                self.assertEqual((w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()), (1, 2, 9001, 4))
                self.assertEqual(struct.unpack('<4h', w.readframes(4)), (0, 100, -100, 32767))
            with open(p, 'rb') as f: b = f.read()
            i = b.index(b'cue ')
            self.assertEqual(struct.unpack_from('<III', b, i + 4), (28, 1, 1))  # size, count, point id
            self.assertEqual(struct.unpack_from('<I', b, i + 16)[0], 2)         # dwPosition
            self.assertEqual(b[i + 20:i + 24], b'data')
            self.assertEqual(struct.unpack_from('<I', b, i + 32)[0], 2)         # dwSampleOffset
            p2 = os.path.join(td, 'b.wav'); X.pcm_wav(p2, [1, 2], 22050)
            with open(p2, 'rb') as f: self.assertNotIn(b'cue ', f.read())

    def test_classify(self):
        class P:   # one program, one tone for every note
            def __init__(self, n): self.n = n
            def tones_for(self, note): return ['t'] * self.n
        class B: se_programs = {0: P(1), 1: P(2)}
        self.assertEqual(X.classify(B, [(0, 'key', (60, 100, 0)), (0, 'end', ())])[0], 'raw')
        self.assertEqual(X.classify(B, [(0, 'key', (60, 100, 1)), (0, 'end', ())])[0], 'render')        # two tones
        self.assertEqual(X.classify(B, [(0, 'key', (60, 100, 0)), (0, 'cc', (0x41, 1, 2, 0, 60)), (0, 'end', ())])[0], 'render')
        self.assertEqual(X.classify(B, [(0, 'key', (60, 100, 0)), (30, 'key', (61, 100, 0)), (30, 'end', ())])[0], 'render')
        self.assertEqual(X.classify(B, [(0, 'key', (60, 100, 0)), (30, 'key', (60, 0, 0)), (30, 'end', ())])[0], 'render')  # key off

    def test_lua_table_text(self):
        man = [{'name': 'spike_jump', 'file': 'spikegmod/spike/jump.wav', 'volume': 0.31, 'channel': 'CHAN_BODY', 'id': 17, 'kind': 'raw'}]
        ev = {'main': {'jump_start': [(0, 'spike_jump')]}, 'club': {}, 'net': {'net_swing_start': [(5, 'net_swing')]}}
        t = X.lua_table(man, ev)
        self.assertIn('spike_jump = {file = "spikegmod/spike/jump.wav", volume = 0.31, channel = "CHAN_BODY", id = 17, kind = "raw"},', t)
        self.assertIn('["jump_start"] = {{0, "spike_jump"}},', t)
        self.assertIn('["net_swing_start"] = {{5, "net_swing"}},', t)
        self.assertTrue(t.rstrip().endswith('}'))

    def test_build_goes_on_without_sounds(self):
        from builder import build
        with tempfile.TemporaryDirectory() as td:
            base = os.path.join(td, 'spikegmod'); os.makedirs(os.path.join(base, 'sound', 'spikegmod', 'spike'))
            buf = io.StringIO()
            with redirect_stdout(buf): build.export_sounds(os.path.join(td, 'no_such_disc.bin'), base)
            self.assertIn('building without sounds', buf.getvalue())
            self.assertFalse(os.path.exists(os.path.join(base, 'sound', 'spikegmod')))
            self.assertFalse(os.path.exists(os.path.join(base, 'lua', 'spikegmod', 'sound_data.lua')))

    def test_no_audio_in_git(self):
        out = subprocess.run(['git', 'ls-files'], cwd=ROOT, capture_output=True, text=True).stdout.split()
        self.assertEqual([f for f in out if f.lower().endswith(('.wav', '.mp3', '.ogg', '.vag'))], [])
        self.assertNotIn('addon/spikegmod/lua/spikegmod/sound_data.lua', out)


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDisc(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from builder.disc import open_disc
        cls.td = tempfile.TemporaryDirectory(); cls.base = cls.td.name; cls.warn = []
        with open_disc(DISC) as d: cls.man = X.export_sounds(d, cls.base, warn=cls.warn.append)
        cls.by = {m['name']: m for m in cls.man}
    @classmethod
    def tearDownClass(cls): cls.td.cleanup()

    def test_every_sound_written_no_warnings(self):
        self.assertEqual(self.warn, [])
        self.assertEqual(sorted(self.by), sorted(r[0] for r in X.SOUNDS + X.LEVEL_SOUNDS))
        for m in self.man:
            p = os.path.join(self.base, 'sound', *m['file'].split('/'))
            with wave.open(p) as w:
                self.assertEqual((w.getnchannels(), w.getframerate(), w.getnframes()), (m['channels'], m['rate'], m['samples']), m['name'])
            self.assertFalse(m.get('clipped'), m['name'])
            self.assertLessEqual(m['volume'], 1.0)

    def test_raw_sounds_keep_native_rate_bit_exact(self):
        # rates from the decoder (study: footstep 9001 Hz, Spike voices 13006 Hz)
        self.assertEqual(self.by['spike_step_a']['rate'], 9001)
        self.assertEqual(self.by['spike_voice_swing']['rate'], 13006)
        self.assertEqual(self.by['spike_jump']['kind'], 'raw')
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            cb = S.common_bank(d); ids = S.sound_ids(S.exe_bytes(d))
        k, g, i = ids[17]
        note, vel, prog = [e[2] for e in cb.events(g, i) if e[1] == 'key'][0]
        pcm, _, _ = cb.sample(cb.se_programs[prog].tones_for(note)[0])
        with wave.open(os.path.join(self.base, 'sound', 'spikegmod', 'spike', 'jump.wav')) as w:
            self.assertEqual(list(struct.unpack('<%dh' % w.getnframes(), w.readframes(w.getnframes()))), pcm)

    def test_raw_volume_is_the_vanilla_volume_law(self):
        # EXE 0x8009E6B4 + pan table 0x800B4190 + main volume: no MASTER / CENTRE fudge any more
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            exe = S.exe_bytes(d); S.load_pitch_table(exe); cb = S.common_bank(d); ids = S.sound_ids(exe)
        raws = [m['name'] for m in self.man if m['kind'] == 'raw' and 'bank' not in m]   # level bank: test_jake_voice_jump
        self.assertIn('spike_voice_hurt', raws); self.assertIn('spike_jump', raws)
        for name in raws:
            m = self.by[name]
            k, g, i = ids[m['id']]
            ev = cb.events(g, i)
            if name in X.SPLIT: ev = X.split_events(ev, X.SPLIT[name])   # helper/rccar: one key of a two-key script
            note, vel, prog = [e[2] for e in ev if e[1] == 'key'][0]
            p = cb.se_programs[prog]; t = p.tones_for(note)[0]
            vl, vr = S.driver_volume(p.vol, cb.velcurve[vel], t.vol, t.pan)
            self.assertEqual(m['vol_regs'], [vl, vr])
            self.assertAlmostEqual(m['volume'], round(S.output_gain(max(vl, vr)), 4))
        self.assertLessEqual(max(m['volume'] for m in self.man), 1.0)

    def test_renders_are_the_game_level_and_never_clip(self):
        for m in self.man:
            if m['kind'] == 'render':
                self.assertFalse(m['clipped'], m['name']); self.assertLess(m['peak'], S.OUT_CEILING)
                self.assertGreater(m['peak'], 0.01, m['name'])

    def test_new_sounds_exported(self):
        for n in ('spike_hurt', 'spike_voice_hurt', 'spike_land_soft', 'spike_skid', 'monkey_voice_82',
                  'monkey_voice_86', 'pickup_generic', 'pickup_extra_life', 'pickup_specter_coin'):
            self.assertIn(n, self.by)
        self.assertEqual(self.by['monkey_voice_82']['id'], self.by['capture_monkey']['id'])

    def test_punch_events(self):
        # helper/punch: the e8_6 list carries sound 27 on frame 2 of 128 / 129; both go into the 'main' list by name
        from builder.disc import open_disc
        with open_disc(DISC) as d: e8 = d.entry(8)
        self.assertEqual(X.sling_sound_events(e8, X.PUNCH_EVENTS), [(128, 2, 27), (129, 2, 27)])
        ev = X.anim_events(e8)['main']
        self.assertEqual((ev['punch'], ev['punch_crouch']), ([(2, 'punch_swing')], [(2, 'punch_swing')]))
        self.assertEqual((self.by['punch_swing']['id'], self.by['punch_hit']['id']), (27, 28))

    def test_flyer_loops(self):
        # helper/flyer (docs/flyer.md): ids 29 / 30, one key-on each -> raw looped samples with a cue point
        for n, i, rate in (('flyer_spin', 29, 7138), ('flyer_fly', 30, 8021)):
            m = self.by[n]
            self.assertEqual((m['id'], m['kind'], m['loop'], m['rate'], m['channels']), (i, 'raw', True, rate, 1), n)
            self.assertEqual(m['loop_start'], 56, n)

    def test_club_spin_hum(self):
        # helper/clubspin (docs/clubspin.md): SE 61 = one key, one looped tone -> raw looped sample; MEASURED in the
        # research copy: key-on pitch 0x2E6 (= 7989 Hz) and volume registers 0xE54 on both sides
        m = self.by['club_spin']
        self.assertEqual((m['id'], m['kind'], m['loop'], m['channels'], m['rate']), (61, 'raw', True, 1, 7989))
        self.assertEqual(m['vol_regs'], [0xE54, 0xE54])
        self.assertEqual(round(m['rate'] * 4096 / 44100), 0x2E6)
        self.assertTrue(m['loop_file'].endswith('club/spin_loop.wav'))
        # the grunt 132 (pitch 0x4B8 = 13006 Hz, volume 0x2200 MEASURED at the spin start) is the existing row
        v = self.by['spike_voice_132']
        self.assertEqual((v['rate'], v['vol_regs']), (13006, [0x2200, 0x2200]))

    def test_rccar_sounds(self):
        # helper/rccar (docs/rccar.md): the motor 22 is a looped raw sample (pitched by the car's speed), the rest one-shots
        m = self.by['rccar_motor']
        self.assertEqual((m['id'], m['kind'], m['loop'], m['channels']), (22, 'raw', True, 1))
        self.assertEqual((m['loop_start'], m['note']), (112, 65))
        r = self.by['rccar_rev']
        self.assertEqual((r['id'], r['loop']), (22, False))
        self.assertGreater(r['samples'], 0)
        for n, i in (('rccar_stop', 23), ('rccar_put', 46), ('rccar_splash', 114), ('rccar_poof', 121)):
            self.assertEqual(self.by[n]['id'], i, n)
            self.assertGreater(self.by[n]['samples'], 0, n)
        self.assertEqual(self.by['rccar_poof']['id'], self.by['sling_explosive_hit']['id'])

    def test_loop_bodies_written(self):
        """[helper/sounds2] every looped raw sound also has <file>_loop.wav = its samples from the cue point on
        (BASS loops whole files: sound_events.lua LoopStart), at the same native rate, bit-exact."""
        loops = [m for m in self.man if m['loop']]
        self.assertGreaterEqual(len(loops), 11)
        for m in loops:
            self.assertEqual(m['loop_file'], m['file'][:-4] + '_loop.wav')
            full = os.path.join(self.base, 'sound', *m['file'].split('/'))
            body = os.path.join(self.base, 'sound', *m['loop_file'].split('/'))
            with wave.open(full) as a, wave.open(body) as b:
                self.assertEqual(b.getframerate(), a.getframerate())
                fa = a.readframes(a.getnframes()); fb = b.readframes(b.getnframes())
                self.assertEqual(fb, fa[2 * m['loop_start']:], m['name'])
        for m in self.man:
            if not m['loop']: self.assertNotIn('loop_file', m)
        with open(os.path.join(self.base, 'lua', 'spikegmod', 'sound_data.lua')) as f: lua = f.read()
        self.assertIn('loop_file = "spikegmod/radar/idle_loop.wav"', lua)

    def test_waternet_and_swim_sounds(self):
        """[helper/sounds2] docs/waternet.md: 40 shot (2 keys: rendered), 115 / 63 swim loops (two looped keys each:
        one raw looped file per key), 35 air warning (one key: raw)."""
        self.assertEqual((self.by['waternet_shoot']['id'], self.by['waternet_shoot']['kind']), (40, 'render'))
        for n, i, rate in (('swim_stroke_a', 115, 8495), ('swim_stroke_b', 115, 3779), ('swim_fast_a', 63, 10110),
                           ('swim_fast_b', 63, 24042)):
            m = self.by[n]
            self.assertEqual((m['id'], m['kind'], m['loop'], m['rate']), (i, 'raw', True, rate), n)
        self.assertEqual((self.by['spike_air_warn']['id'], self.by['spike_air_warn']['kind']), (35, 'raw'))

    def test_split_events(self):
        # helper/rccar: the motor script's two keys
        ev = [(0, 'key', (64, 117, 0)), (0, 'cc', (65, 2, 30, 0, 64)), (48, 'key', (65, 116, 0)), (48, 'end', ())]
        self.assertEqual(X.split_events(ev, 'last_key'), [(0, 'key', (65, 116, 0)), (0, 'end', ())])
        self.assertEqual(X.split_events(ev, 'first_key'), ev[:2] + [(48, 'end', ())])
        two = [(0, 'key', (61, 127, 2)), (0, 'key', (50, 127, 2)), (0, 'end', ())]   # [helper/sounds2] swim 115
        self.assertEqual(X.split_events(two, 'key0'), [(0, 'key', (61, 127, 2)), (0, 'end', ())])
        self.assertEqual(X.split_events(two, 'key1'), [(0, 'key', (50, 127, 2)), (0, 'end', ())])

    def test_gadget_menu_move_and_close_written(self):
        for n in ('ui_move', 'ui_close'):
            self.assertIn(n, self.by)
            self.assertGreater(self.by[n]['samples'], 0)

    def test_slow_attack_footsteps_get_their_envelope(self):
        self.assertTrue(self.by['spike_step_a']['envelope_baked'])
        self.assertFalse(self.by['spike_jump']['envelope_baked'])

    def test_multi_tone_and_sliding_are_rendered_stereo(self):
        for n in ('club_hit', 'monkey_alert', 'capture_1', 'capture_7', 'capture_monkey'):
            self.assertEqual((self.by[n]['kind'], self.by[n]['channels'], self.by[n]['rate']), ('render', 2, 44100), n)

    def test_jake_voice_jump(self):   # [helper/jakegrunt] SE 177 = DAT 27 SE bank g0 i5, raw, bit exact
        m = self.by['jake_voice_jump']
        self.assertEqual((m['id'], m['se'], m['bank'], m['file'], m['channel']),
                         (177, [0, 5], 27, 'spikegmod/jake/voice_jump.wav', 'CHAN_VOICE'))
        self.assertEqual(m['kind'], 'raw')
        from builder.disc import open_disc
        with open_disc(DISC) as d:
            exe = S.exe_bytes(d); S.load_pitch_table(exe); ids = S.sound_ids(exe); _, se = S.level_banks(d, 27)
        self.assertEqual(ids[177], (2, 0, 5))   # EXE id table: level bank slot, g0 i5
        ev = se.events(0, 5)
        self.assertEqual([e[2] for e in ev if e[1] == 'key'], [(33, 100, 0)])   # docs/jake.md: one note, key 33 vel 100
        t = se.se_programs[0].tones_for(33)[0]
        pcm, _, _ = se.sample(t)
        with wave.open(os.path.join(self.base, 'sound', 'spikegmod', 'jake', 'voice_jump.wav')) as w:
            self.assertEqual(w.getframerate(), m['rate'])
            got = list(struct.unpack('<%dh' % w.getnframes(), w.readframes(w.getnframes())))
        if not m['envelope_baked']: self.assertEqual(got, pcm)
        else: self.assertEqual(len(got), len(pcm))
        self.assertAlmostEqual(m['samples'] / m['rate'], 0.39, delta=0.03)   # 0.39 s (docs/jake.md)
        vl, vr = S.driver_volume(se.se_programs[0].vol, se.velcurve[100], t.vol, t.pan)
        self.assertEqual(m['vol_regs'], [vl, vr])
        with open(os.path.join(self.base, 'lua', 'spikegmod', 'sound_data.lua')) as f: lua = f.read()
        self.assertIn('jake_voice_jump = {file = "spikegmod/jake/voice_jump.wav"', lua)

    def test_manifest_and_lua_events(self):
        with open(os.path.join(self.base, 'sound', 'spikegmod', 'manifest.json')) as f: man = json.load(f)
        self.assertEqual(len(man['sounds']), len(X.SOUNDS) + len(X.LEVEL_SOUNDS))
        ev = man['anim_events']
        self.assertEqual(ev['main']['jump_start'], [[0, 'spike_jump']])
        self.assertEqual(ev['main']['run'], [[4, 'spike_step_a'], [9, 'spike_step_b']])
        self.assertEqual(ev['main']['double_jump_start'], [[0, 'spike_voice_double_jump']])
        self.assertEqual(ev['club']['club_swing_1'], [[0, 'club_swing'], [0, 'spike_voice_swing']])
        self.assertEqual(ev['net']['net_swing_start'], [[5, 'net_swing']])
        with open(os.path.join(self.base, 'lua', 'spikegmod', 'sound_data.lua')) as f: lua = f.read()
        self.assertIn('["club_swing_1"] = {{0, "club_swing"}, {0, "spike_voice_swing"}},', lua)
        self.assertIn('spike_jump = {file = "spikegmod/spike/jump.wav"', lua)


if __name__ == '__main__': unittest.main()
