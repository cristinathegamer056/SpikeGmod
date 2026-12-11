"""builder/sounds.render() against the game's own SPU output (dry captures from the research copy).

Captures: <SPIKE_SOUND_CAPS>/id<N>.wav (44100 Hz stereo, tap 0, reverb sends cleared) + id<N>.json (SPU register
writes), made by helper/soundsresearch (docs/sounds_study.md section 5). Default folder:
research/sound_caps. Not in git (game audio). Skips without the captures or SPIKE_DISC.

Per id: peak level render/game (dB, 10 ms RMS envelope, the capture's ambient power removed) and the waveform
correlation over the first 50 ms after the key-on (the sample-exact check). Same measure as the research tool
audiocmp.py. Run as a script for the full table:  python -m builder.tests.test_sounds_vs_game
"""
import json, os, unittest, wave
import numpy as np
from builder import sounds as S

DISC = os.environ.get('SPIKE_DISC')
CAPS = os.environ.get('SPIKE_SOUND_CAPS', 'research/sound_caps')

# MEASURED (exact.py, docs/sounds_study.md section 5): these match the game at peak +-0.1 dB (54: -0.12 dB, the
# same in exact.py; PEAK_TOL), waveform corr >= 0.99 at lag 0.
MATCH = [2, 14, 15, 17, 20, 43, 46, 54, 57, 67, 68, 69, 73, 78, 83, 86, 95, 97, 122, 133, 135, 136, 137, 138, 139]
# Compared but not expected to match (see the notes in REASON).
OTHER = [9, 12, 13, 22, 26, 39, 49, 64, 66, 71, 80, 93, 120]
REASON = {
    9: 'capture contaminated: a looped sound of an earlier capture still plays (voices 11/18 updated, no key-on)',
    12: 'capture contaminated (as 9)', 39: 'capture contaminated (voice 11 LFO still running)',
    80: 'capture contaminated (voice 11) + script loop cc 60 not rendered', 120: 'capture contaminated (voice 11)',
    64: 'ambient at -25 dB before the key-on; LFO depth GUESS',
    22: 'looped, no key-off: held LOOP_PREVIEW_S here, stopped by the game in the capture',
    93: 'looped, no key-off (as 22)', 13: 'two-tone 1-up: -1.1 dB, cause not found',
    71: 'capture timing (the monkey cry overlaps the trigger)', 26: 'extra game sound after ~0.3 s in the capture',
    49: 'extra game sound in the capture (footstep L/R -3 dB)', 66: '+0.6 dB, wave corr 0.96, cause not found',
}
PEAK_TOL = 0.15          # dB
REG_KON = (0x1F801D88, 0x1F801D8A)
BODY_END = 0x41810        # common bank body end in SPU RAM (start 0x1010)
SKIP_START = (0x66C0, 0x1010)   # voices that are not the tested SE (research setup)


def wav(path):
    with wave.open(path) as w:
        a = np.frombuffer(w.readframes(w.getnframes()), np.int16).reshape(-1, 2)
    return a.astype(float) / 32768


def env(x, win=441):
    n = len(x) // win
    return np.sqrt((x[:n * win].reshape(n, win, -1) ** 2).mean(axis=1))


def onset(path):
    """Sample (from the capture start) of the first key-on of a common-bank SE voice."""
    with open(path) as f: d = json.load(f)
    t0 = d['t0']; start = {}
    for e in d['audio_events']:
        if e['kind'] != 'REG': continue
        a = int(e['a'], 16); b = int(e['b'], 16); s = e['smp'] - t0
        if 0x1F801C00 <= a < 0x1F801D80 and (a - 0x1F801C00) % 16 == 6:
            start[(a - 0x1F801C00) // 16] = b * 8
        elif a in REG_KON and s >= 0:
            base = 16 if a == 0x1F801D8A else 0
            for k in range(16):
                st = start.get(base + k)
                if b >> k & 1 and st is not None and st < BODY_END and st not in SKIP_START: return s
    return None


class Comparer:
    def __init__(self, disc_path, caps=CAPS):
        from builder.disc import open_disc
        with open_disc(disc_path) as d:
            exe = S.exe_bytes(d); S.load_pitch_table(exe); self.bank = S.common_bank(d); self.ids = S.sound_ids(exe)
        self.caps = caps
        self.bpow = (env(wav(os.path.join(caps, 'id19.wav'))) ** 2).mean(axis=0)   # id 19 silenced = ambient only

    def compare(self, i, render=None):
        k, g, x = self.ids[i]
        gw = wav(os.path.join(self.caps, 'id%d.wav' % i)); on = onset(os.path.join(self.caps, 'id%d.json' % i))
        if on is None: return None
        L, R = S.render(self.bank, self.bank.events(g, x), max_s=2.4) if render is None else render(g, x)
        r = np.stack([np.array(L), np.array(R)], 1)
        n = min(len(gw) - on, len(r) + 44100 // 2)
        gseg = gw[on:on + n]; rr = np.zeros((n, 2)); rr[:min(n, len(r))] = r[:n]
        gm = np.sqrt(np.maximum(env(gseg) ** 2 - self.bpow, 0)).mean(axis=1); rm = env(rr).mean(axis=1)
        db = 20 * np.log10(rm.max() / gm.max()) if gm.max() > 0 else float('nan')
        a = gseg[:2205].mean(1); b = rr[:2205].mean(1)
        xc = np.correlate(a - a.mean(), b - b.mean(), 'full')
        wcorr = xc.max() / (np.linalg.norm(a - a.mean()) * np.linalg.norm(b - b.mean()) + 1e-9)
        pre = env(gw[:on]).mean(axis=1) if on >= 441 else np.zeros(1)
        return dict(id=i, db=float(db), corr=float(wcorr), lag=int(xc.argmax() - (len(b) - 1)),
                    pre_db=float(20 * np.log10(pre.max() + 1e-9)))


def _have():
    return bool(DISC) and os.path.exists(os.path.join(CAPS, 'id19.wav'))


@unittest.skipUnless(_have(), 'needs SPIKE_DISC and the research captures (SPIKE_SOUND_CAPS)')
class TestRenderVsGame(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.c = Comparer(DISC)

    def test_matched_ids_peak_and_waveform(self):
        bad = []
        for i in MATCH:
            r = self.c.compare(i)
            print('id %3d  peak %+5.2f dB  corr %.3f  lag %d' % (i, r['db'], r['corr'], r['lag']))
            if not (abs(r['db']) <= PEAK_TOL and r['corr'] >= 0.99 and r['lag'] == 0): bad.append(r)
        self.assertEqual(bad, [])

    def test_contaminated_captures_have_sound_before_the_key_on(self):
        # the cause of the old 'unmatched' ids 9/12/39/80/120: the capture is loud before the SE starts
        for i in (9, 12, 39, 80, 120):
            self.assertGreater(self.c.compare(i)['pre_db'], -30, i)
        for i in (17, 78, 137):
            self.assertLess(self.c.compare(i)['pre_db'], -60, i)


if __name__ == '__main__':
    import sys
    c = Comparer(DISC or '<your Ape Escape (USA).bin>')
    for i in MATCH + OTHER:
        r = c.compare(i)
        if r is None: print('id %3d  no key-on found' % i); continue
        print('id %3d  peak %+6.2f dB  corr %.3f  lag %4d  before key-on %6.1f dB  %s' % (
            i, r['db'], r['corr'], r['lag'], r['pre_db'], '' if i in MATCH else REASON.get(i, '')))
