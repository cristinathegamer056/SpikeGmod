"""Ape Escape music for the player's own build: the level/menu songs (SSsq sequences) rendered offline, and the music
of the FMV movies (STR XA audio), written as OGG Vorbis into the built addon (docs/music.md).

Build time only, from the player's own disc. Nothing decoded here goes into git or the release tree.

Song format (GAME DATA + EXE, docs/music.md section 1):
  A level sound bundle (builder/sounds.bundle_blocks) holds the music bank (SShd header + ADPCM body) and the song
  (block 2). Song = u8 sequence volume (100), u8 0, u16 ppq (480), u16 tempo (BPM), 6 bytes 0, 'SSsq',
  then 16 channel records of 16 bytes (+2 program, +3 volume, +4 pan, +0xC LFO rate), then at 0x110 a MIDI-like
  stream: status (running status kept across FF metas), data, then a MIDI var-length delta in ticks.
  8x/9x note off/on, Bx cc (1 LFO depth, 2 LFO rate, 6 data entry, 7 volume, 10 pan, 64 sustain, 99 NRPN),
  Cx program, Ex pitch bend (ONE data byte, 0x40 centre), FF 51 tempo (2 bytes, BPM in the low byte),
  FF 2F end. NRPN 20 = loop start, data entry = count (127 = forever), NRPN 30 = loop end (EXE 0x8009FF38).
Driver timing (EXE 0x800A01BC): delta frames = delta * 3600 / (tempo * ppq) at the 60 Hz driver tick, remainder
  carried; so every event lands on a 735-sample frame of the 44100 Hz SPU output.
Voice model: reuses builder/sounds.py (ADPCM, envelope, pitch table, Gaussian interpolation, pan table) with the
  music volume law (EXE 0x8009E6B4): ((chan * progvol * velcurve[vel] * tonevol) >> 14) * PAN >> 7 where
  chan = cc7 volume * sequence volume >> 7 (EXE 0x800A2428) and the sequence volume is the game's default music
  volume 75 (EXE 0x80086428). Pan = combine(combine(tone, program), channel) through EXE table 0x800B3D90.
  Tone choice (EXE 0x8009C77C): program head byte 0 = 0xFF -> tone[note - head[6]]; bit 0x80 set -> every tone whose
  key range lo..hi (inclusive, EXE 0x8009E534) holds the note; otherwise only the FIRST such tone.
  Pitch (EXE 0x8009E594, sounds.driver_pitch): at key-on (tone root, note, tone fine, channel bend, range = program
  head[4] if tone flag 0x10 else tone +0xD). A pitch bend event (EXE 0x800A0050) re-pitches the channel's sounding
  voices with the tone's range +0xD. A program change resets the channel bend to 0x40 for later notes (0x8009EBD0).
  LFO (EXE 0x8009CE18), per voice: on at key-on when the tone has flag 0x20 and the channel depth (cc 1) is not 0, or
  when a cc 1 reaches the channel's sounding voices (0x8009EC48). Per tick phase += rate (cc 2, 0x8009EE28: also
  updates sounding voices), at >= 240 phase = rate / 2; wave = bank LFO wave (tone +0xE, or program head[5] with
  tone flag 0x40) [phase >> 2]; lfo = wave * depth / 255 - (depth + 1) / 2 + 0x40. The channel bend is then folded
  into note / fine with the tone range and the LFO goes through the pitch formula with RANGE 1 (EXE 0x8009D0A8 ..
  0x8009D124): at most about +-1 semitone.
"""
import hashlib, math, os, struct
import numpy as np
from builder import sounds as S

MUSIC_DIR = 'sound/spikegmod/music'
LUA_FILE = 'lua/spikegmod/music_data.lua'
RATE = S.SPU_RATE
FRAME = 735                         # samples per 60 Hz driver tick (44100 / 60)
SEQ_VOL = 75                        # EXE 0x80086428: the game's default music volume (SE volume 127)
PAN_MIX = 0x800B3D90                # EXE: 32 x 32 pan combine table
LEVEL_TABLE, LEVEL_COUNT = 0x800A81B0, 106   # EXE: level id -> (u32 load list, s16 stage, s16 world)
VORBIS_QUALITY = 0.5                # CHOICE: libsndfile Vorbis quality 0..1 (0.5 = oggenc q5)
CLIP_WARN = 1e-4                    # warn when more than this share of samples sits at the 16-bit limit
TAIL_S = 3.0                        # one-shot songs: how long after the last event to keep rendering

# ------------------------------------------------------------------------------------------------ song parse
class Song:
    """A parsed SSsq song: header, 16 channel records and the event list [(tick, kind, ch, a, b)]."""
    def __init__(self, blk):
        if blk[12:16] != b'SSsq': raise ValueError('not an SSsq song')
        self.seqvol, self.ppq, self.tempo = blk[0], struct.unpack_from('<H', blk, 2)[0], struct.unpack_from('<H', blk, 4)[0]
        self.chans = [dict(prog=blk[0x10 + 16 * c + 2], vol=blk[0x10 + 16 * c + 3], pan=blk[0x10 + 16 * c + 4],
                           rate=blk[0x10 + 16 * c + 12]) for c in range(16)]
        self.events = parse_events(blk, 0x110)
        self.end = self.events[-1][0]
        ls = [t for t, k, c, a, b in self.events if k == 'cc' and a == 99 and b == 20]
        le = [t for t, k, c, a, b in self.events if k == 'cc' and a == 99 and b == 30]
        self.loop_end = le[-1] if le else None
        self.loop_start = (ls[0] if ls else 0) if le else None   # GUESS: an end with no start loops to the top
        self.hash = hashlib.sha1(bytes(blk[:0x110]) + repr(self.events).encode()).hexdigest()[:12]

def parse_events(b, o):
    t = 0; run = None; ev = []
    while o < len(b):
        st = None
        if b[o] & 0x80:
            st = b[o]; o += 1
            if st != 0xFF: run = st
        if st == 0xFF:
            m = b[o]; o += 1
            if m == 0x2F: ev.append((t, 'end', 0, 0, 0)); return ev
            if m != 0x51: raise ValueError('meta %02x at %x' % (m, o))
            ev.append((t, 'tempo', 0, b[o] | (b[o + 1] << 8), 0)); o += 2
        else:
            if run is None: raise ValueError('no status at %x' % o)
            hi, ch = run & 0xF0, run & 0x0F
            if hi in (0x80, 0x90, 0xB0, 0xA0):
                a, c2 = b[o], b[o + 1]; o += 2
                if hi == 0x90 and c2 == 0: hi = 0x80
                ev.append((t, {0x80: 'off', 0x90: 'on', 0xB0: 'cc', 0xA0: 'at'}[hi], ch, a, c2))
            elif hi in (0xC0, 0xD0, 0xE0):
                ev.append((t, {0xC0: 'prog', 0xD0: 'cp', 0xE0: 'bend'}[hi], ch, b[o], 0)); o += 1
            else: raise ValueError('status %02x at %x' % (run, o))
        d = 0
        for _ in range(4):
            c = b[o]; o += 1; d = (d << 7) | (c & 0x7F)
            if not c & 0x80: break
        t += d
    raise ValueError('song has no end')

def tick_frames(song):
    """-> function tick -> driver frame (exact cumulative time, tempo changes included, rounded like the driver's
    remainder carry)."""
    marks = [(0, 0.0, song.tempo)]           # (tick, frame, tempo from here)
    for t, k, c, a, b in song.events:
        if k == 'tempo' and a:
            t0, f0, tp = marks[-1]
            marks.append((t, f0 + (t - t0) * 3600.0 / (tp * song.ppq), a))
    def f(tick):
        i = len(marks) - 1
        while marks[i][0] > tick: i -= 1
        t0, f0, tp = marks[i]
        return int(math.floor(f0 + (tick - t0) * 3600.0 / (tp * song.ppq) + 0.5))
    return f

# ------------------------------------------------------------------------------------------------ voice pieces
_env_cache = {}

def envelope(adsr1, adsr2, n_on, n_max):
    """SPU ADSR levels per sample (np.int32), key off after n_on samples; ends early when the release reaches 0.
    Same rules as sounds.Env, stepped per level change instead of per sample."""
    key = (adsr1, adsr2, n_on, n_max)
    if key in _env_cache: return _env_cache[key]
    e = S.Env(adsr1, adsr2); out = []; n = 0
    while n < n_max:
        if n == n_on: e.off()
        if e.ph == 'A' and e.lvl == 0x7FFF: e.ph = 'D'
        if e.ph == 'A': inc, dv = S._env_delta(0x7F, e.ar, e.aexp, 0, 0, e.lvl)
        elif e.ph == 'D': inc, dv = S._env_delta(0x7C, e.dr << 2, 1, 1, 1, e.lvl)
        elif e.ph == 'S': inc, dv = S._env_delta(0x7F, e.sr, e.sexp, e.sdec, e.sdec, e.lvl)
        else: inc, dv = S._env_delta(0x7C, e.rr << 2, e.rexp, 1, 1, e.lvl)
        limit = (n_on if n < n_on else n_max) - n
        if dv <= 0: out.append((e.lvl, limit)); n += limit; continue
        k = -(-(0x8000 - e.div) // dv)
        if k > limit: out.append((e.lvl, limit)); e.div += dv * limit; n += limit; continue
        if k > 1: out.append((e.lvl, k - 1))
        prev = e.lvl; ph = e.ph                  # the k-th sample: the update rule of sounds.Env.step
        e.div = 0; e.lvl = (e.lvl + inc) & 0xFFFF
        if ph == 'A':
            if ((prev ^ e.lvl) & e.lvl) & 0x8000: e.lvl = 0x7FFF
        elif e.lvl & 0x8000: e.lvl = 0 if ph in ('D', 'R') or (ph == 'S' and e.sdec) else 0x7FFF
        if ph == 'D' and e.lvl <= ((e.sl + 1) << 11): e.ph = 'S'
        out.append((e.lvl, 1)); n += k
        if e.ph == 'R' and e.lvl == 0: break
        if e.lvl == prev and e.ph == ph and ph in ('S', 'D', 'R'):   # saturated: constant until key off / the end
            rest = (n_on if n < n_on else n_max) - n
            if rest > 0: out.append((e.lvl, rest)); n += rest
    vals = np.repeat(np.array([v for v, c in out], dtype=np.int32), np.array([c for v, c in out], dtype=np.int64))
    res = vals[:n_max]
    if len(_env_cache) > 20000: _env_cache.clear()
    _env_cache[key] = res
    return res

class ToneData:
    """A tone's sample as the SPU reads it (sounds._Stream), extended on demand, as np.int32 with 3 zeros in front
    (the Gaussian filter reads 3 older samples)."""
    def __init__(self, body, tone):
        self.st = S._Stream(body, tone)
        self.arr = None; self.periodic = None
    def get(self, need):
        st = self.st
        if not st.pcm: return None
        if not st.loops or st.lp is None:
            if self.arr is None: self.arr = np.array([0, 0, 0] + st.buf, dtype=np.int32)
            return self.arr
        while len(st.buf) < need + 8:
            if self.periodic is not None:
                reps = (need + 8 - len(st.buf)) // len(self.periodic) + 1
                st.buf.extend(self.periodic * reps); break
            n0 = len(st.buf)
            if not st.extend(): break
            part = st.buf[n0:]
            prev = st.buf[n0 - len(part):n0]
            if len(part) and prev == part: self.periodic = part
        if self.arr is None or len(self.arr) < len(st.buf) + 3: self.arr = np.array([0, 0, 0] + st.buf, dtype=np.int32)
        return self.arr

GAUSS = np.array(S.GAUSS, dtype=np.int64)

class MusicBank:
    def __init__(self, bank, exe):
        self.bank = bank
        t_addr = struct.unpack_from('<I', exe, 0x18)[0]
        o = PAN_MIX - t_addr + 0x800
        self.panmix = exe[o:o + 1024]
        self.reverb = reverb_params(exe)
        self.tones = {}
        h = bank.hdr; s3 = bank.sec[2]
        self.waves = []
        if s3 >= 0:
            last = S.u16(h, s3)
            for i in range(last + 1):
                off = S.u16(h, s3 + 2 + 2 * i)
                self.waves.append(bytes(h[s3 + off:s3 + off + 64]))
    def tone(self, tn):
        k = id(tn)
        if k not in self.tones: self.tones[k] = ToneData(self.bank.body, tn)
        return self.tones[k]
    def pan(self, tone_pan, prog_pan, chan_pan):
        p = self.panmix[(tone_pan >> 2) + 32 * (prog_pan >> 2)]
        return self.panmix[(p >> 2) + 32 * (chan_pan >> 2)]
    def wave(self, i, phase):
        # GUESS: an index past the table (a voice switched on by cc 1 whose tone has no LFO wave: the driver then
        # reads a stale slot value) uses wave 0
        w = self.waves[i] if i is not None and 0 <= i < len(self.waves) else (self.waves[0] if self.waves else None)
        return w[phase >> 2] if w else 128

def music_tones(p, note):
    """EXE 0x8009C77C + 0x8009E534: the tones a music key-on plays."""
    if p.per_note: return p.tones_for(note)
    hit = [t for t in p.tones if t.lo <= note <= t.hi]
    return hit if p.head[0] & 0x80 else hit[:1]

LFO_RATE_QUIRK = 0x78               # EXE 0x8009CF84: at 60 Hz a rate of 0x78 advances on 6 ticks out of 7
VOICE_KEEP = 60 * 60                # frames after key-off a voice still takes bend / cc 1 / cc 2 (GUESS bound; only
                                    # has to outlast the longest release, nothing after the voice's end is used)

def voice_pitches(mb, v, nf):
    """Per-frame SPU pitch words of a voice over nf frames (EXE 0x8009CE18 tick, 0x8009E594 formula)."""
    tn, on = v['tone'], v['on']
    bf = np.array([f for f, _ in v['bend']], np.int64); bv = [b for _, b in v['bend']]
    if not v['lfo'] and len(bv) == 1:
        return np.full(nf, min(S.driver_pitch(tn.root, v['note'], tn.fine, bv[0], v['rng0']), 0x4000), np.int64)
    lf = [f for f, _ in v['lfo']]; rf = [f for f, _ in v['rate']]
    out = np.empty(nf, np.int64)
    bi = li = ri = 0; bb = bv[0]; d = None; rate = v['rate'][0][1]; phase = 0; quirk = 0; rng = v['rng0']
    cache = {}
    for j in range(nf):
        fr = on + j
        while bi + 1 < len(bv) and bf[bi + 1] <= fr: bi += 1; bb = bv[bi]; rng = tn.bend
        while li < len(lf) and lf[li] <= fr: d = v['lfo'][li][1]; li += 1
        while ri + 1 < len(rf) and rf[ri + 1] <= fr: ri += 1; rate = v['rate'][ri][1]; quirk = 0
        if d is None:
            key = (bb, rng, None)
            if key not in cache: cache[key] = min(S.driver_pitch(tn.root, v['note'], tn.fine, bb, rng), 0x4000)
        else:
            r = rate & 0xFFF
            if r == LFO_RATE_QUIRK:
                if quirk: quirk -= 1; phase += r
                else: quirk = 6
            else: phase += r
            if phase >= 0xF0: phase = r >> 1
            a3 = (mb.wave(v['wave'], phase) * d) // 255 - ((d + 1) >> 1) + 0x40
            key = (bb, a3)
            if key not in cache:
                x = (bb - 0x40) * tn.bend                  # channel bend folded into note / fine (EXE 0x8009D0A8)
                n_add = int(x / 64); f_add = int(x / 4) - 16 * n_add
                diff = v['note'] - tn.root
                cache[key] = min(S.driver_pitch(0x78 - diff, 0x78 + n_add, tn.fine + f_add, a3, 1), 0x4000)
        out[j] = cache[key]
    return out

# ------------------------------------------------------------------------------------------------ render
def schedule(song, passes):
    """Events in driver frames: the song from the top, then the loop body repeated (passes - 1) more times.
    -> (events [(frame, kind, ch, a, b)], intro_frames, loop_frames or None, total_frames)."""
    f = tick_frames(song)
    if song.loop_end is None:
        ev = [(f(t), k, c, a, b) for t, k, c, a, b in song.events if k != 'end']
        end = f(song.end)
        return ev, end, None, end + int(TAIL_S * 60)
    ls, le = f(song.loop_start), f(song.loop_end)
    first = [(f(t), k, c, a, b) for t, k, c, a, b in song.events if t < song.loop_end and k != 'end']
    body = [(f(t) - ls, k, c, a, b) for t, k, c, a, b in song.events if song.loop_start <= t < song.loop_end
            and k != 'end']
    ev = list(first); L = le - ls
    for p in range(1, passes): ev += [(ls + p * L + fr, k, c, a, b) for fr, k, c, a, b in body]
    return ev, ls, L, ls + passes * L

# ------------------------------------------------------------------------------------------------ SPU reverb
REVERB_TABLE = 0x800B41D0           # EXE: 33 u16 per mode (work area start, then registers 0x1DC0..0x1DFE), mode - 1
REVERB_MODE = 4                     # EXE 0x800860E4 / 0x80086D38: mode 4 (the "studio large" register set)
REVERB_DEPTH = 10                   # EXE 0x800860EC / 0x80086D40: 0x800A20F4(10, 10) -> reverb out volume 10 << 8
DRY_SONGS = {'jake_race'}           # EXE 0x8008725C (race path, 0x8005CED0) sets reverb depth 0; user decision:
                                    # the Jake Race song renders dry (its Monkey Madness use shares the one file)
REVERB_PRE_S = 4.0                  # seconds of send rendered before a window so its tail is there (GUESS: covers
                                    # the decay, checked: impulse < -80 dB after 4 s)
_RV_NAMES = ('dAPF1 dAPF2 vIIR vCOMB1 vCOMB2 vCOMB3 vCOMB4 vWALL vAPF1 vAPF2 mLSAME mRSAME mLCOMB1 mRCOMB1 mLCOMB2 '
             'mRCOMB2 dLSAME dRSAME mLDIFF mRDIFF mLCOMB3 mRCOMB3 mLCOMB4 mRCOMB4 dLDIFF dRDIFF mLAPF1 mRAPF1 mLAPF2 '
             'mRAPF2 vLIN vRIN').split()
# PUBLIC INFO (psx-spx): 2-to-1 decimation / 1-to-2 interpolation filter of the SPU reverb unit (39 taps, /0x8000)
_RV_FIR = np.array([-1, 0, 2, 0, -10, 0, 35, 0, -103, 0, 266, 0, -616, 0, 1332, 0, -2960, 0, 10246, 16384, 10246, 0,
                    -2960, 0, 1332, 0, -616, 0, 266, 0, -103, 0, 35, 0, -10, 0, 2, 0, -1], dtype=np.float64) / 32768.0

def reverb_params(exe, mode=REVERB_MODE):
    t_addr = struct.unpack_from('<I', exe, 0x18)[0]
    v = struct.unpack_from('<33H', exe, REVERB_TABLE - t_addr + 0x800 + (mode - 1) * 66)
    p = {'start': v[0]}
    for n, x in zip(_RV_NAMES, v[1:]):
        p[n] = (x - 0x10000 if x & 0x8000 else x) / 32768.0 if n.startswith('v') else x * 4   # halfwords
    return p

def spu_reverb(send, p, depth=REVERB_DEPTH):
    """The SPU reverb unit (PUBLIC INFO, psx-spx 'SPU Reverb Formula') on a 44.1 kHz stereo send [n, 2] (float, the
    sum of the voices with their reverb bit) -> the reverb output [n, 2] at the reverb out volume (depth << 8).
    Runs at 22.05 kHz in blocks shorter than the shortest ring-buffer delay; the 1-step IIR of each SAME / DIFF
    write is done exactly as a short filter (its (1 - vIIR)^k tail is below 1e-12 after 24 steps). Float maths:
    the hardware's 16-bit saturation inside the unit is not modelled (GUESS: never reached at this level)."""
    n = len(send)
    if n == 0: return np.zeros((0, 2))
    N = (0x80000 - p['start'] * 8) // 2                      # ring size in halfwords
    x = np.stack([np.convolve(send[:, c], _RV_FIR, mode='same')[::2] for c in range(2)], axis=1)
    lin, rin = x[:, 0] * p['vLIN'], x[:, 1] * p['vRIN']
    T = len(x)
    ring = np.zeros(N)
    writes = {k: p[k] for k in ('mLSAME', 'mRSAME', 'mLDIFF', 'mRDIFF', 'mLAPF1', 'mRAPF1', 'mLAPF2', 'mRAPF2')}
    reads = [p[k] for k in ('dLSAME', 'dRSAME', 'dLDIFF', 'dRDIFF', 'mLCOMB1', 'mRCOMB1', 'mLCOMB2', 'mRCOMB2',
                            'mLCOMB3', 'mRCOMB3', 'mLCOMB4', 'mRCOMB4')]
    reads += [p['mLAPF1'] - p['dAPF1'], p['mRAPF1'] - p['dAPF1'], p['mLAPF2'] - p['dAPF2'], p['mRAPF2'] - p['dAPF2']]
    # every ring read of a block is taken before the block's writes: valid while no read sees a write made less than
    # B steps earlier (no read sees a write of the same step: checked, none for the EXE presets)
    B = min(((w - a) % N) for a in reads for w in writes.values() if (w - a) % N)
    B = max(1, min(B, 512))
    a = p['vIIR']; b = 1.0 - a
    K = 24; ker = a * b ** np.arange(K)
    carry = {k: 0.0 for k in ('mLSAME', 'mRSAME', 'mLDIFF', 'mRDIFF')}
    out = np.zeros((T, 2))
    for t0 in range(0, T, B):
        m = min(B, T - t0); idx = t0 + np.arange(m)
        def rd(off): return ring[(idx + off) % N]
        snap = {off: rd(off) for off in set(reads)}
        L, R = lin[t0:t0 + m], rin[t0:t0 + m]
        pend = []
        for w, inp, rdk in (('mLSAME', L, 'dLSAME'), ('mRSAME', R, 'dRSAME'), ('mLDIFF', L, 'dRDIFF'),
                            ('mRDIFF', R, 'dLDIFF')):
            xx = inp + snap[p[rdk]] * p['vWALL']
            y = np.convolve(xx, ker)[:m] + carry[w] * b ** np.arange(1, m + 1)
            pend.append((p[w], y)); carry[w] = y[-1]
        for side, c in (('L', 0), ('R', 1)):
            o = sum(p['vCOMB%d' % i] * snap[p['m%sCOMB%d' % (side, i)]] for i in (1, 2, 3, 4))
            for k, d, v in (('APF1', 'dAPF1', 'vAPF1'), ('APF2', 'dAPF2', 'vAPF2')):
                mk = p['m%s%s' % (side, k)]
                old = snap[mk - p[d]]
                o = o - p[v] * old; pend.append((mk, o)); o = o * p[v] + old
            out[t0:t0 + m, c] = o
        for off, vals in pend: ring[(idx + off) % N] = vals
    vol = (depth << 8) / 32768.0
    up = np.zeros((T * 2, 2)); up[::2] = out
    res = np.stack([np.convolve(up[:, c], _RV_FIR * 2, mode='same') for c in range(2)], axis=1)[:n]
    return res * vol

SPU_VOICES = 24                     # EXE 0x8009DAB4 searches 24 voices (GUESS: no sound effects hold any meanwhile)

def allocate(voices, n_voices=SPU_VOICES):
    """EXE 0x8009DAB4: give every key-on an SPU voice; when none is free, steal the oldest voice flagged +8
    (stealable), else the oldest of all. A stolen voice is cut at the key-on (v['cut'] in samples).
    Voices whose 'free' frame has passed are free. -> number of voices stolen while still sounding."""
    slots = [None] * n_voices; last = n_voices - 1; stolen = 0; order = 0
    for v in voices:
        if v.get('n', 0) <= 0: continue
        f = v['on']
        pick = None
        for i in range(1, n_voices + 1):             # round robin from the voice after the last one used
            j = (last + i) % n_voices; w = slots[j]
            if w is None or (w['free'] is not None and w['free'] <= f): pick = j; break
        if pick is None:
            cands = [j for j in range(n_voices) if slots[j]['st'] is not None and slots[j]['st'] <= f]
            if not cands: cands = list(range(n_voices))
            pick = min(cands, key=lambda j: slots[j]['rank'])
        w = slots[pick]
        if w is not None:
            cut = (f - w['on']) * FRAME
            if cut < w['n']: w['cut'] = cut; stolen += w['free'] is None or w['free'] > f
        v['rank'] = order; order += 1; slots[pick] = v; last = pick
    return stolen

def render_song(mb, song, windows, total_frames, events):
    """Mix the events into int32 stereo for each sample window [(start, end)] -> list of (L, R) np arrays.
    Voices that do not reach any window are skipped."""
    bank = mb.bank
    rv = getattr(mb, 'reverb', None)
    req = list(windows)
    if rv is not None:                                   # pre-roll so the reverb tail entering a window is there
        windows = [(max(0, s - int(REVERB_PRE_S * RATE)), e) for s, e in req]
    outs = [(np.zeros(e - s, dtype=np.int64), np.zeros(e - s, dtype=np.int64)) for s, e in windows]
    sends = [(np.zeros(e - s, dtype=np.int64), np.zeros(e - s, dtype=np.int64)) for s, e in windows]
    n_total = total_frames * FRAME
    ch = [dict(prog=c['prog'], vol=c['vol'], pan=c['pan'], rate=c['rate'], depth=0, bend=0x40, hold=0)
          for c in song.chans]
    voices = []; held = {}                               # (ch, note) -> [voice]
    live = [[] for _ in range(16)]                       # voices per channel that may still sound
    def sounding(c, fr):
        live[c] = [v for v in live[c] if v['off'] is None or fr - v['off'] < VOICE_KEEP]
        return live[c]
    for fr, k, c, a, b in events:
        if k == 'on':
            p = bank.programs.get(ch[c]['prog'])
            if not p: continue
            for tn in music_tones(p, a):
                lfo_on = bool(tn.flags & 0x20) and ch[c]['depth'] != 0       # EXE 0x8009CAEC
                v = dict(ch=c, note=a, tone=tn, prog=p, on=fr, off=None, vel=bank.velcurve[b],
                         pan=mb.pan(tn.pan, p.pan, ch[c]['pan']), rate=[(fr, ch[c]['rate'])],
                         bend=[(fr, ch[c]['bend'])], lfo=[(fr, ch[c]['depth'])] if lfo_on else [],
                         rng0=p.head[4] if tn.flags & 0x10 else tn.bend,      # EXE 0x8009CBB0
                         wave=(p.head[5] if tn.flags & 0x40 else tn.b14) if tn.flags & 0x20 else None,
                         vols=[(fr, ch[c]['vol'])], pans=[(fr, mb.pan(tn.pan, p.pan, ch[c]['pan']))],
                         # voice +8 (EXE 0x8009C8DC): set at key-on unless tone flag 1 = may be stolen / freed
                         st=None if tn.flags & 1 else fr,
                         x18=bool(tn.flags & 1) and ch[c]['hold'] == 0x7F)   # EXE 0x8009CAC8
                voices.append(v); held.setdefault((c, a), []).append(v); live[c].append(v)
        elif k == 'off':                                 # EXE 0x8009E2DC: always a key-off (no sustain hold)
            for v in held.pop((c, a), []):
                v['off'] = fr
                if v['st'] is None and not v['x18']: v['st'] = fr
                v['x18'] = False
        elif k == 'prog':                                # EXE 0x8009EBD0 also resets bend and cc 64 value to 0x40
            ch[c]['prog'] = a; ch[c]['bend'] = 0x40; ch[c]['hold'] = 0x40
        elif k == 'bend':
            ch[c]['bend'] = a
            for v in sounding(c, fr): v['bend'].append((fr, a))
        elif k == 'cc':
            if a == 7:                                   # EXE 0x8009F3DC: only voices not yet flagged +8 follow
                ch[c]['vol'] = b
                for v in sounding(c, fr):
                    if v['st'] is None: v['vols'].append((fr, b))
            elif a == 10:                                # EXE 0x8009F740: same rule as cc 7 (voices without +8)
                ch[c]['pan'] = b
                for v in sounding(c, fr):
                    if v['st'] is None: v['pans'].append((fr, mb.pan(v['tone'].pan, v['prog'].pan, b)))
            elif a == 1:
                ch[c]['depth'] = b
                for v in sounding(c, fr): v['lfo'].append((fr, b))
            elif a == 2:
                ch[c]['rate'] = 240 // max(1, 60 - (b * 58) // 127)
                for v in sounding(c, fr): v['rate'].append((fr, ch[c]['rate']))
            elif a == 64:                                # EXE 0x8009F8A8: stores the value (chan +0xB); 0 keys off
                ch[c]['hold'] = b                        # the channel's tone-flag-1 voices
                if b == 0:
                    for v in sounding(c, fr):
                        if v['tone'].flags & 1:
                            if v['off'] is None: v['off'] = fr
                            v['st'] = fr if v['st'] is None else v['st']
    wins = list(windows)
    # pass 1: each voice's natural length (envelope, one-shot sample end) and pitch
    for v in voices:
        tn = v['tone']
        s0 = v['on'] * FRAME; v['n'] = 0
        if s0 >= n_total: continue
        n_max = n_total - s0
        n_on = n_max if v['off'] is None else (v['off'] - v['on']) * FRAME
        env = envelope(tn.adsr1, tn.adsr2, n_on, n_max)
        n = len(env)
        if n == 0: continue
        nf = -(-n // FRAME)
        pitches = voice_pitches(mb, v, nf)
        pps = np.repeat(pitches, FRAME)[:n]
        buf = mb.tone(tn).get(int(pps.sum() >> 12) + 4)
        if buf is None: continue
        last = (int(pps.sum() - pps[-1])) >> 12
        if last + 3 >= len(buf):                         # one-shot sample ran out: the SPU stops the voice
            pos = np.cumsum(pps) - pps
            n = int(np.searchsorted(pos >> 12, len(buf) - 3))
        v['n'] = n; v['pitches'] = pitches; v['n_on'] = n_on; v['n_max'] = n_max
        # driver frees the voice (EXE 0x800A0570) on the first tick its envelope is below 0x10 once +8 is set
        k = np.arange(1, -(-n // FRAME) + 1)
        lv = np.where(k * FRAME < n, env[np.minimum(k * FRAME, n - 1)], 0)
        ok = lv < 0x10
        if v['st'] is None: ok[:] = False
        else: ok &= (v['on'] + k) >= v['st']
        idx = np.flatnonzero(ok)
        v['free'] = v['on'] + int(k[idx[0]]) if len(idx) else v['on'] + int(k[-1])
        if v['st'] is None: v['free'] = None             # a protected voice is never freed (until stolen)
    allocate(voices)
    # pass 3: mix
    for v in voices:
        tn, p, c = v['tone'], v['prog'], v['ch']
        n = min(v['n'], v.get('cut', v['n']))
        s0 = v['on'] * FRAME
        if n <= 0: continue
        if not any(s0 < e and s0 + n > s for s, e in wins): continue
        env = envelope(tn.adsr1, tn.adsr2, v['n_on'], v['n_max'])[:n]
        nf = -(-n // FRAME)
        vf = np.array([f for f, _ in v['vols']], np.int64); vv = np.array([x for _, x in v['vols']], np.int64)
        vols = vv[np.searchsorted(vf, v['on'] + np.arange(nf), side='right') - 1]
        pps = np.repeat(v['pitches'][:nf], FRAME)[:n]
        pos = np.cumsum(pps) - pps
        jj = pos >> 12
        buf = mb.tone(tn).get(int(jj[-1]) + 4)
        gi = (pos >> 4) & 0xFF
        smp = (GAUSS[0xFF - gi] * buf[jj] + GAUSS[0x1FF - gi] * buf[jj + 1] + GAUSS[0x100 + gi] * buf[jj + 2]
               + GAUSS[gi] * buf[jj + 3]) >> 15
        sh = (smp * env[:n]) >> 15
        chanv = (vols * SEQ_VOL) >> 7
        base = (chanv * p.vol * v['vel'] * tn.vol) >> 14
        pf = np.array([f for f, _ in v['pans']], np.int64)
        pv = np.array([S.pan_gain(x) for _, x in v['pans']], np.int64)
        pg = pv[np.searchsorted(pf, v['on'] + np.arange(nf), side='right') - 1]
        gl = np.repeat(((base * pg[:, 0]) >> 7) << 1, FRAME)[:n]; gr = np.repeat(((base * pg[:, 1]) >> 7) << 1, FRAME)[:n]
        lo = (sh * gl) >> 15; ro = (sh * gr) >> 15
        wet = rv is not None and tn.flags & 0x80         # tone flag 0x80 = reverb bit (EXE 0x8009CCD8 -> EON)
        for (ws, we), (L, R), (SL, SR) in zip(wins, outs, sends):
            a0 = max(ws, s0); a1 = min(we, s0 + n)
            if a0 >= a1: continue
            L[a0 - ws:a1 - ws] += lo[a0 - s0:a1 - s0]; R[a0 - ws:a1 - ws] += ro[a0 - s0:a1 - s0]
            if wet: SL[a0 - ws:a1 - ws] += lo[a0 - s0:a1 - s0]; SR[a0 - ws:a1 - ws] += ro[a0 - s0:a1 - s0]
    m = (S.MAIN_VOL << 1) / 32768.0 / 32768.0
    res = []
    for (ws, we), (rs, re_), (L, R), (SL, SR) in zip(windows, req, outs, sends):
        mix = np.stack([np.clip(L, -32768, 32767) * m, np.clip(R, -32768, 32767) * m], axis=1)
        if rv is not None and (SL.any() or SR.any()):
            # GUESS: the reverb output is added after the main volume, at its own volume (depth << 8)
            mix = mix + spu_reverb(np.stack([np.clip(SL, -32768, 32767), np.clip(SR, -32768, 32767)], axis=1)
                                   .astype(np.float64), rv) / 32768.0
        res.append(np.clip(mix[rs - ws:re_ - ws], -1.0, 1.0).astype(np.float32))
    return res

def render(mb, song):
    """-> (intro float32 [n,2] or None, loop float32 [n,2] or None). Looping songs: intro = the frames before the
    loop start, loop = the SECOND pass of the loop body (so notes still ringing from the end of the loop sound at its
    start, as in the game). One-shot songs: intro only (plus a short tail)."""
    passes = 2
    events, intro_f, loop_f, total_f = schedule(song, passes)
    if loop_f is None:
        (a,) = render_song(mb, song, [(0, total_f * FRAME)], total_f, events)
        end = len(a)
        while end > 1 and not a[end - 1].any(): end -= 1
        return a[:end], None
    w_intro = (0, intro_f * FRAME); w_loop = ((intro_f + loop_f) * FRAME, (intro_f + 2 * loop_f) * FRAME)
    wins = [w for w in (w_intro, w_loop) if w[1] > w[0]]
    outs = render_song(mb, song, wins, total_f, events)
    if w_intro[1] > w_intro[0]: return outs[0], outs[1]
    return None, outs[0]

# ------------------------------------------------------------------------------------------------ catalogue
STAGE_NAMES = {   # GAME DATA: the in-game level names (KKIIDDZZ.BNS, +0x31 text code) in the order of the EXE stage
    1: 'Fossil Field', 2: 'Primordial Ooze', 3: 'Molten Lava', 4: 'Thick Jungle', 5: 'Dark Ruins',     # field (level
    6: 'Cryptic Relics', 7: 'Stadium Attack', 8: 'Crabby Beach', 9: 'Coral Cave', 10: "Dexter's Island",   # table +4);
    11: 'Snowy Mammoth', 12: 'Frosty Retreat', 13: 'Hot Springs', 14: 'Gladiator Attack', 15: 'Sushi Temple',  # 18, 19,
    16: 'Wabi Sabi Wall', 17: 'Crumbling Castle', 20: 'City Park', 21: "Specter's Factory", 22: 'TV Tower',   # 23 are
    24: 'Monkey Madness', 25: 'Monkey Madness', 26: 'Monkey Madness', 27: 'Monkey Madness', 28: 'Monkey Madness',  # not
    29: 'Monkey Madness', 30: 'Peak Point Matrix', 31: 'Time Station', 32: 'Time Station'}  # levels (GUESS: bosses)
RACE_ENTRY = 27                  # EXE 0x8005C898: level ids 0x13 / 0x24 (the two races) load DAT 27 at 0x80146000
MENU_SONGS = [   # DAT entries loaded by the KKIIDDZZ.BNS menu overlays (load lists found in BNS); names GUESS from
    (29, 'title', 'Title / options menu'),          # the overlay's text: NEW GAME / CONTINUE / OPTION MENU
    (80, 'time_machine', 'Time machine (era select)'),  # era names: The Lost Land ... Dimension X
    (81, 'stage_select', 'Stage select'),           # "Capture monkeys", "This stage has been CLEARED", level names
    (28, 'stage_jingle', 'Stage select jingle'),    # same overlay as 81, a 13-second piece
    (79, 'lab', "Professor's lab / results"),       # gadget-get talk + "Clear Time / Best Time" results overlays
    (76, 'records_1', 'Records 1'),                 # "Monkey / level / Speed / Attack / Alert" + era names
    (78, 'records_2', 'Records 2')]
MOVIES = [   # (STR file, key, name): the movies whose audio is music-led. GUESS: not listened to; see docs/music.md
    ('/DEMO/OP.STR', 'movie_opening', 'Movie: Opening'),
    ('/DEMO/TITLE.STR', 'movie_title', 'Movie: Title'),
    ('/DEMO/INTER.STR', 'movie_intro', 'Movie: Intro'),
    ('/DEMO/TAKEOFF.STR', 'movie_takeoff', 'Movie: Takeoff'),
    ('/DEMO/END1.STR', 'movie_ending_1', 'Movie: Ending 1'),
    ('/DEMO/END2.STR', 'movie_ending_2', 'Movie: Ending 2'),
    ('/DEMO/END3.STR', 'movie_ending_3', 'Movie: Ending 3')]
SKIPPED_MOVIES = ('A_HA_D1', 'A_HA_D2', 'A_NA_D1', 'A_NA_D2', 'A_RAI_D1', 'A_RAI_D2', 'A_SPE_D1', 'BUILDD1',
                  'BUILDD2', 'CASTLE', 'JUNGLE', 'FINAL_D1', 'SFIN_D1', 'SFIN_D2', 'SFIN_D3')   # story scenes (dialogue)

def level_table(exe):
    """EXE 0x800A81B0: level id -> (stage, world, first load-list DAT entry of type 2 = the sound bundle)."""
    t = struct.unpack_from('<I', exe, 0x18)[0]
    def at(a, n): o = a - t + 0x800; return exe[o:o + n]
    res = {}
    for lv in range(LEVEL_COUNT):
        ptr, stage, world = struct.unpack('<Ihh', at(LEVEL_TABLE + 8 * lv, 8))
        if not (t <= ptr < t + len(exe)): continue
        for i in range(16):
            e, ty, addr = struct.unpack('<HHI', at(ptr + 8 * i, 8))
            if e == 0 and ty == 0: break
            if ty == 2: res[lv] = (stage, world, e); break
    return res

def _key(name):
    import re
    return re.sub(r'[^a-z0-9]+', '_', name.lower().replace("'", '')).strip('_')

def catalogue(disc, exe):
    """-> list of dicts (key, name, group, entry) for every distinct song, in game order. Songs that several places
    share are listed once (first place; the others are named in 'also')."""
    out = []; seen = {}
    def add(entry, key, name, group, where):
        try: song = Song(S.bundle_blocks(disc.entry(entry))[2])
        except Exception: return
        if song.hash in seen:
            seen[song.hash]['also'].append(where); return
        d = dict(key=key, name=name, group=group, entry=entry, also=[], hash=song.hash); seen[song.hash] = d
        out.append(d)
    lv = level_table(exe)
    by_stage = {7: [RACE_ENTRY], 14: [RACE_ENTRY]}   # the races load their song separately (RACE_ENTRY)
    for lid in sorted(lv):
        stage, world, e = lv[lid]
        if stage in STAGE_NAMES and stage not in (7, 14): by_stage.setdefault(stage, [])
        if stage in by_stage and e not in by_stage[stage] and stage not in (7, 14): by_stage[stage].append(e)
    names = {}                                      # name -> [(entry, hash)] of songs first heard there
    known = set(); dupes = []
    for stage in sorted(by_stage):
        name = STAGE_NAMES[stage]
        if stage in (7, 14): name = 'Jake Race'   # the races against Jake (Stadium / Gladiator Attack)
        for e in by_stage[stage]:
            h = Song(S.bundle_blocks(disc.entry(e))[2]).hash
            if h in known: dupes.append((h, name)); continue
            known.add(h); names.setdefault(name, []).append((e, h))
    for name, lst in names.items():
        for i, (e, h) in enumerate(lst):
            nm = name if len(lst) == 1 else '%s %d' % (name, i + 1)
            add(e, _key(nm), nm, 'Levels', name)
    for h, name in dupes:
        if name not in seen[h]['also'] and name != seen[h]['name']: seen[h]['also'].append(name)
    for e, key, name in MENU_SONGS: add(e, key, name, 'Menus', name)
    return out

# ------------------------------------------------------------------------------------------------ XA (movie audio)
XA_K0, XA_K1 = (0, 60, 115, 98), (0, 0, -52, -55)    # PUBLIC INFO: XA ADPCM filters (/64)

def xa_sectors(disc, path, file_no=None, channel=None):
    """Raw audio sectors (subheader submode bit 2) of one STR file -> (list of 2324-byte data, coding byte).
    file_no / channel (subheader bytes 0 / 1): only that interleaved stream (None = every audio sector)."""
    lba, n = disc.find(path); out = []; coding = None
    for i in range((n + 2047) // 2048):
        disc.f.seek((lba + i) * 2352 + 16); raw = disc.f.read(2352 - 16)
        sub = raw[:8]
        if sub[2] & 4 and (file_no is None or sub[0] == file_no) and (channel is None or sub[1] == channel):
            out.append(raw[8:8 + 2324]); coding = sub[3]
    return out, coding

def decode_xa(sectors, coding):
    """4-bit XA ADPCM (PUBLIC INFO, psx-spx 'CDROM XA Audio ADPCM') -> (int16 np array [n, channels], rate)."""
    stereo = bool(coding & 1); rate = 18900 if coding & 4 else 37800
    if coding & 0x10: raise ValueError('8-bit XA not supported')
    hist = [[0, 0], [0, 0]]; chans = [[], []]
    for sec in sectors:
        for g in range(18):
            grp = sec[g * 128:(g + 1) * 128]
            for u in range(8):
                prm = grp[4 + u]; shift = prm & 0x0F; f = (prm >> 4) & 3
                k0, k1 = XA_K0[f], XA_K1[f]
                c = (u & 1) if stereo else 0
                h1, h2 = hist[c]; dst = chans[c]; sh = u & 1; bi = 16 + (u >> 1)
                if shift > 12: shift = 9                     # PUBLIC INFO: 13-15 act like 9
                for j in range(28):
                    nib = (grp[bi + 4 * j] >> (4 * sh)) & 0x0F
                    if nib & 8: nib -= 16
                    s = ((nib << 12) >> shift) + ((h1 * k0 + h2 * k1 + 32) >> 6)
                    s = -32768 if s < -32768 else 32767 if s > 32767 else s
                    dst.append(s); h2 = h1; h1 = s
                hist[c] = [h1, h2]
    if stereo:
        n = min(len(chans[0]), len(chans[1]))
        return np.stack([np.array(chans[0][:n], np.int16), np.array(chans[1][:n], np.int16)], axis=1), rate
    return np.array(chans[0], np.int16)[:, None], rate

# ------------------------------------------------------------------------------------------------ jingles (XA)
# [helper/victory] The stage-clear jingle (docs/victory.md). EXE: scene request 0x13 (0x8005D820: game event 9 =
# the victory anim 72, then 0x80011F6C(0x39)) plays CD-XA clip 0x39 from the table at 0x800A8530 (12-byte entries
# {u32 LBA, u32 sectors, u8 file, u8 channel, u8 flags}): entry 57 = LBA 0x9CFB (= /STR/GOV2.STR), 0x4FB sectors, file 1,
# channel 6, flags 5 (bit 1 = repeat is clear: one-shot). GAME DATA: GOV2 channel 6 = 145 audio sectors, 37.8 kHz
# stereo = 7.73 s; sound until 6.88 s (MEASURED on the decode, |s| > 200). Not a sequenced song: played as a sound.
JINGLE_DIR = 'sound/spikegmod/victory'
JINGLES = [('/STR/GOV2.STR', 1, 6, 'stage_clear')]   # (STR file, file no, channel, key)

def export_jingles(disc, base, warn=print):
    """Decode the XA jingles into base/sound/spikegmod/victory/<key>.ogg. Returns [{key, path, len}]. A jingle that
    fails is skipped with a warning (the victory then plays without it)."""
    sf = need_soundfile()
    out_dir = os.path.join(base, *JINGLE_DIR.split('/')); os.makedirs(out_dir, exist_ok=True)
    done = []
    for path, file_no, chan, key in JINGLES:
        try:
            secs, coding = xa_sectors(disc, path, file_no, chan)
            if not secs: raise ValueError('no XA sectors for file %d channel %d' % (file_no, chan))
            pcm, rate = decode_xa(secs, coding)
            fn = os.path.join(out_dir, key + '.ogg'); write_ogg(sf, fn, pcm, rate)
            done.append(dict(key=key, path=JINGLE_DIR + '/' + key + '.ogg', len=len(pcm) / rate))
        except Exception as e: warn('jingle %s skipped: %s: %s' % (key, type(e).__name__, e))
    return done

# ------------------------------------------------------------------------------------------------ export
class MissingDependency(Exception):
    def __init__(self, message): super().__init__(message); self.message = message

def need_soundfile():
    """-> the soundfile module. Raises MissingDependency with a plain message if it (or OGG support) is missing:
    the builder never falls back to WAV (user rule)."""
    try:
        import soundfile
        if 'OGG' not in soundfile.available_formats(): raise ImportError('libsndfile has no OGG support')
        return soundfile
    except (ImportError, OSError) as e:
        raise MissingDependency('The music needs the Python package "soundfile" (libsndfile with OGG Vorbis). '
                                'Install it with: pip install soundfile   (%s: %s)' % (type(e).__name__, e))

def write_ogg(sf, path, data, rate):
    data = np.asarray(data)
    if data.dtype == np.int16: data = data.astype(np.float32) / 32768.0
    # written in blocks: one large write crashes libsndfile 1.2.2's Vorbis encoder (MEASURED, 7 M frames)
    with sf.SoundFile(path, 'w', rate, data.shape[1], format='OGG', subtype='VORBIS',
                      compression_level=1.0 - VORBIS_QUALITY) as f:
        for i in range(0, len(data), 65536): f.write(data[i:i + 65536])

def lua_table(tracks):
    def s(x): return '"%s"' % str(x).replace('\\', '\\\\').replace('"', '\\"')
    L = ['-- Generated by builder/music.py from the player\'s own disc. Never commit or ship this file.',
         'return {', '  tracks = {']
    for i, t in enumerate(tracks, 1):
        L.append('    {id = %d, key = %s, name = %s, group = %s, intro = %s, loop = %s, intro_len = %.3f, '
                 'loop_len = %.3f, duration = %.3f, loops = %s},' % (
                     i, s(t['key']), s(t['name']), s(t['group']), s(t['intro']) if t.get('intro') else 'nil',
                     s(t['loop']) if t.get('loop') else 'nil', t['intro_len'], t['loop_len'], t['duration'],
                     'true' if t['loops'] else 'false'))
    L += ['  },', '}']
    return '\n'.join(L) + '\n'

def export(disc, base, warn=print, movies=True, only=None):
    """Render every song and movie into base/sound/spikegmod/music/*.ogg and write base/lua/spikegmod/music_data.lua.
    Raises RuntimeError if soundfile is missing (no WAV fallback). One song that fails is skipped with a warning.
    only: optional set of keys (tests)."""
    sf = need_soundfile()
    exe = S.exe_bytes(disc); S.load_pitch_table(exe)
    out_dir = os.path.join(base, *MUSIC_DIR.split('/')); os.makedirs(out_dir, exist_ok=True)
    tracks = []
    for c in catalogue(disc, exe):
        if only and c['key'] not in only: continue
        try:
            mus, _ = S.level_banks(disc, c['entry'])
            song = Song(S.bundle_blocks(disc.entry(c['entry']))[2])
            mb = MusicBank(mus, exe)
            if c['key'] in DRY_SONGS: mb.reverb = None
            intro, loop = render(mb, song)
            t = dict(key=c['key'], name=c['name'], group=c['group'], loops=loop is not None, intro=None, loop=None)
            if intro is not None and len(intro):
                fn = c['key'] + ('_intro.ogg' if loop is not None else '.ogg')
                write_ogg(sf, os.path.join(out_dir, fn), intro, RATE); t['intro'] = MUSIC_DIR + '/' + fn
            if loop is not None:
                fn = c['key'] + '_loop.ogg'; write_ogg(sf, os.path.join(out_dir, fn), loop, RATE)
                t['loop'] = MUSIC_DIR + '/' + fn
            t['intro_len'] = 0.0 if intro is None else len(intro) / RATE
            t['loop_len'] = 0.0 if loop is None else len(loop) / RATE
            t['duration'] = t['intro_len'] + t['loop_len']
            t['clipped'] = sum(int((np.abs(x) >= S.OUT_CEILING * 0.999).sum()) for x in (intro, loop) if x is not None)
            n_all = sum(len(x) for x in (intro, loop) if x is not None) * 2
            if t['clipped'] > n_all * CLIP_WARN:   # a few samples at the SPU's own 16-bit limit are the game's sound
                warn('music %s: %d samples at the 16-bit mix limit' % (c['key'], t['clipped']))
            tracks.append(t)
        except Exception as e: warn('music %s (entry %d) skipped: %s: %s' % (c['key'], c['entry'], type(e).__name__, e))
    if movies:
        for path, key, name in MOVIES:
            if only and key not in only: continue
            try:
                secs, coding = xa_sectors(disc, path)
                pcm, rate = decode_xa(secs, coding)
                fn = key + '.ogg'; write_ogg(sf, os.path.join(out_dir, fn), pcm, rate)
                tracks.append(dict(key=key, name=name, group='Movies', loops=False, intro=MUSIC_DIR + '/' + fn,
                                   loop=None, intro_len=len(pcm) / rate, loop_len=0.0, duration=len(pcm) / rate))
            except Exception as e: warn('movie music %s skipped: %s: %s' % (key, type(e).__name__, e))
    lua = os.path.join(base, *LUA_FILE.split('/'))
    os.makedirs(os.path.dirname(lua), exist_ok=True)
    with open(lua, 'w', encoding='utf-8', newline='\n') as f: f.write(lua_table(tracks))
    return tracks
