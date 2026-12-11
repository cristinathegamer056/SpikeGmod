"""Ape Escape (SCUS-94423) sound banks: decoder and renderer (used by builder/soundexport.py).

Reads the player's own disc. Nothing decoded here may go into git: write output only to a scratch folder.
Format notes and evidence: docs/sounds_study.md and research/NOTES.md "Sounds (vanilla)".

Layout (GAME DATA, checked on every bank of the US disc):
  bank header block = u32 header size, u32 body size, u32 0, "SShd", then s32 section offsets from the block start
    +0x10 [1] music programs   +0x14 [2] u16 + 128-byte velocity curve   +0x18 [3] LFO wave tables
    +0x1C [4] sound-effect (SE) table   +0x20 [5] SE header: 16-byte head, 24 x 16-byte channel records,
    then at [5]+0x190 the SE programs.  -1 = section absent.
  program table = u16 last index, u16 offsets[last+1] (from the table start, 0xFFFF = empty).
  program = 8-byte head (b0 = tone count-1, or 0xFF = "one tone per note", b1 vol, b2 pan, b6..b7 note range
    for 0xFF programs) + 16-byte tones:
    b0 b1 key range, b2 root key, b3 fine tune (s8, 1/16 semitone), u16@4 sample address / 8 in the body,
    u16@6 SPU ADSR1, u16@8 SPU ADSR2, b11 volume, b12 pan, b13 pitch-bend range, b15 flags.
  SE table = u16 last group, u16 group offsets; group = u16 last index, u16 sequence offsets (all from [4]).
  SE sequence: MIDI-like. Event, then a MIDI var-length delta (1/480 s units: EXE 0x800A01BC, tempo 60, 480 ppq,
    60 Hz driver). a0 nn vv pp = key on note nn velocity vv program pp (vv = 0: key off). b0 cc ...: 07 vol slide,
    0A pan slide, 41 pitch slide (5 data bytes: cc time target prog note), 01/02 (4 data bytes), 60 loop
    (cc lo hi count). ff 2f 00 = end.
  Body = PSX SPU ADPCM (16-byte blocks).
Pitch (EXE 0x8009E594): SPU pitch = 0x1000 * 2^((note - root)/12 + fine/192); the SPU plays 0x1000 at 44100 Hz.
"""
import math, struct, wave

SPU_RATE = 44100                      # PUBLIC INFO: PS1 SPU output / pitch 0x1000 rate (psx-spx)
COMMON_HDR, COMMON_BODY = 11, 10      # GAME DATA + MEASURED: entry 11 loaded at 0x80100000 (bank slot 1), body = entry 10
ID_TABLE = 0x800B2D08                 # EXE: game sound id -> (bank key, group, index, last handle), 8 bytes each
ID_COUNT = 198                        # EXE/MEASURED: 172 common (key 0) + 26 level (key 2); entry 198 is padding
BANK_KEY = {0: 'common', 2: 'level_se'}   # MEASURED (RAM 0x800BF670 = 1,0,2: key 0 -> slot 1, key 2 -> slot 2)
FILTERS = ((0, 0), (60, 0), (115, -52), (98, -55), (122, -60))   # PUBLIC INFO: SPU ADPCM filters (/64)
CC_LEN = {0x01: 4, 0x02: 4, 0x07: 5, 0x0A: 5, 0x41: 5, 0x60: 4}  # data bytes after b0 (GAME DATA: all 588 SE parse)

def u16(b, o): return struct.unpack_from('<H', b, o)[0]
def s32(b, o): return struct.unpack_from('<i', b, o)[0]

# ---------------------------------------------------------------- ADPCM
def decode_adpcm(body, start, max_blocks=1 << 16, h1=0, h2=0):
    """Decode one SPU sample from byte offset `start` until the block with the END flag (h1/h2: decoder history,
    0 at a key-on). Returns (pcm list of ints, loop_start sample index or None, loops bool)."""
    out = []; loop_start = None; loops = False
    o = start
    for _ in range(max_blocks):
        if o + 16 > len(body): break
        sf, fl = body[o], body[o + 1]
        shift, filt = sf & 0x0F, min((sf >> 4) & 0x0F, 4)
        if shift > 12: shift = 9                       # PUBLIC INFO: hardware treats 13-15 like 9
        k0, k1 = FILTERS[filt]
        if fl & 4: loop_start = len(out)
        for i in range(28):
            byte = body[o + 2 + i // 2]
            n = (byte >> 4) if i & 1 else (byte & 0x0F)
            if n & 8: n -= 16
            s = ((n << 12) >> shift) + ((h1 * k0 + h2 * k1 + 32) >> 6)
            s = -32768 if s < -32768 else 32767 if s > 32767 else s
            out.append(s); h2, h1 = h1, s
        o += 16
        if fl & 1:
            loops = bool(fl & 2) and loop_start is not None
            break
    return out, loop_start, loops

def encode_block_fixed(pcm28, shift, filt, h1, h2):
    """Re-encode 28 samples with a given shift/filter (inverse of decode_adpcm; used by the round-trip test)."""
    k0, k1 = FILTERS[filt]; nib = []
    for s in pcm28:
        p = (h1 * k0 + h2 * k1 + 32) >> 6
        n = round(((s - p) << shift) / 4096) if shift <= 12 else 0
        n = max(-8, min(7, n)); nib.append(n & 0x0F)
        v = ((((n & 0xF) - 16 if n & 8 else n) << 12) >> shift) + p
        v = max(-32768, min(32767, v)); h2, h1 = h1, v
    data = bytes(nib[i] | (nib[i + 1] << 4) for i in range(0, 28, 2))
    return data, h1, h2

# ---------------------------------------------------------------- bank
class Tone:
    def __init__(self, b, o):
        self.lo, self.hi, self.root = b[o], b[o + 1], b[o + 2]
        self.fine = struct.unpack_from('<b', b, o + 3)[0]
        self.addr = u16(b, o + 4) * 8
        self.adsr1, self.adsr2 = u16(b, o + 6), u16(b, o + 8)
        self.b10, self.vol, self.pan, self.bend, self.b14, self.flags = b[o + 10:o + 16]

class Program:
    def __init__(self, b, o):
        h = b[o:o + 8]
        self.head = h; self.vol, self.pan = h[1], h[2]
        self.per_note = h[0] == 0xFF
        n = (h[7] - h[6] + 1) if self.per_note else (h[0] & 0x7F) + 1
        self.first = h[6]
        self.tones = [Tone(b, o + 8 + 16 * i) for i in range(n)]
    def tones_for(self, note):
        """EXE 0x8009E534: 0xFF programs pick tone[note - first]; others play every tone whose key range holds note."""
        if self.per_note:
            i = note - self.first
            return [self.tones[i]] if 0 <= i < len(self.tones) else []
        return [t for t in self.tones if t.lo <= note <= t.hi]

def _ptable(b, o):
    last = u16(b, o); res = {}
    for i in range(last + 1):
        off = u16(b, o + 2 + 2 * i)
        if off != 0xFFFF: res[i] = Program(b, o + off)
    return res

class Bank:
    def __init__(self, hdr, body):
        if hdr[12:16] != b'SShd': raise ValueError('not an SShd bank header')
        self.hdr, self.body = hdr, body
        self.hdr_size, self.body_size = struct.unpack_from('<II', hdr, 0)
        self.sec = [s32(hdr, 0x10 + 4 * i) for i in range(5)]
        s1, s2, s3, s4, s5 = self.sec
        self.programs = _ptable(hdr, s1) if s1 >= 0 else {}
        self.velcurve = hdr[s2 + 2:s2 + 130] if s2 >= 0 else bytes(range(128))
        self.se_programs = _ptable(hdr, s5 + 0x190) if s5 >= 0 else {}
        self.se = {}                                  # (group, index) -> sequence offset in hdr
        if s4 >= 0:
            for g in range(u16(hdr, s4) + 1):
                go = s4 + u16(hdr, s4 + 2 + 2 * g)
                for i in range(u16(hdr, go) + 1):
                    so = u16(hdr, go + 2 + 2 * i)
                    if so != 0xFFFF: self.se[(g, i)] = s4 + so

    def sample(self, tone):
        return decode_adpcm(self.body, tone.addr)

    def events(self, g, i):
        return parse_seq(self.hdr, self.se[(g, i)])

    def render_se(self, g, i, rate=SPU_RATE, max_s=8.0):
        return render(self, self.events(g, i), rate, max_s)

def parse_seq(b, o, limit=4096):
    """-> list of (time_ticks, kind, args). Ticks are 1/480 s. Raises ValueError on a bad stream."""
    t = 0; run = None; ev = []; start = o
    while o - start < limit:
        if b[o] & 0x80: run = b[o]; o += 1
        if run is None: raise ValueError('no status')
        if run == 0xFF:
            if b[o] == 0x2F: ev.append((t, 'end', ())); return ev
            raise ValueError('meta %02x' % b[o])
        hi = run & 0xF0
        if hi == 0xA0: n = 3
        elif hi == 0xB0: n = CC_LEN.get(b[o])
        elif hi in (0x80, 0x90): n = 2
        elif hi in (0xC0, 0xE0): n = 1
        else: n = None
        if n is None: raise ValueError('event %02x %02x' % (run, b[o]))
        d = tuple(b[o:o + n]); o += n
        ev.append((t, {0xA0: 'key', 0xB0: 'cc', 0x80: 'off', 0x90: 'on', 0xC0: 'prog', 0xE0: 'bend'}[hi], d))
        delta = 0
        for _ in range(4):
            c = b[o]; o += 1; delta = (delta << 7) | (c & 0x7F)
            if not c & 0x80: break
        t += delta
    raise ValueError('sequence too long')

# ---------------------------------------------------------------- envelope (PUBLIC INFO: SPU ADSR as in Mednafen/Beetle
# PSX, matches psx-spx; MEASURED against the research copy's SPU output, docs/sounds_study.md section 5)
def _env_delta(zero_speed, speed, log_mode, dec_mode, inv, cur):
    """One envelope step: (increment, divider increment) for a 7-bit rate `speed` (shift << 2 | step)."""
    inc = 7 - (speed & 3)
    if inv: inc = ~inc
    div = 32768
    if speed < 0x2C:
        sh = (0x2F - speed) >> 2
        inc = inc << sh if inc >= 0 else -((-inc) << sh)
    if speed >= 0x30: div >>= (speed - 0x2C) >> 2
    if log_mode:
        if dec_mode: inc = (cur * inc) >> 15
        elif (cur & 0x7FFF) >= 0x6000:          # exponential attack slows down above 0x6000
            if speed < 0x28: inc >>= 2
            elif speed >= 0x2C: div >>= 2
            else: inc >>= 1; div >>= 1
    if div == 0 and speed < zero_speed: div = 1
    return inc, div

class Env:
    """SPU ADSR envelope, stepped once per output sample (44100 Hz). step() -> level 0..0x7FFF."""
    def __init__(self, adsr1, adsr2):
        r = adsr1 | (adsr2 << 16)
        self.sl, self.dr, self.ar, self.aexp = r & 15, (r >> 4) & 15, (r >> 8) & 0x7F, (r >> 15) & 1
        self.rr, self.rexp, self.sr = (r >> 16) & 31, (r >> 21) & 1, (r >> 22) & 0x7F
        self.sdec, self.sexp = (r >> 30) & 1, (r >> 31) & 1
        self.lvl = 0; self.ph = 'A'; self.div = 0
    def off(self): self.ph = 'R'; self.div = 0
    def step(self):
        if self.ph == 'A' and self.lvl == 0x7FFF: self.ph = 'D'
        if self.ph == 'A': inc, dv = _env_delta(0x7F, self.ar, self.aexp, 0, 0, self.lvl); reset = 0x7FFF
        elif self.ph == 'D': inc, dv = _env_delta(0x7C, self.dr << 2, 1, 1, 1, self.lvl); reset = 0
        elif self.ph == 'S':
            inc, dv = _env_delta(0x7F, self.sr, self.sexp, self.sdec, self.sdec, self.lvl); reset = 0 if self.sdec else 0x7FFF
        else: inc, dv = _env_delta(0x7C, self.rr << 2, self.rexp, 1, 1, self.lvl); reset = 0
        self.div += dv
        if self.div & 0x8000:
            prev = self.lvl; self.div = 0; self.lvl = (self.lvl + inc) & 0xFFFF
            if self.ph == 'A':
                if ((prev ^ self.lvl) & self.lvl) & 0x8000: self.lvl = reset
            elif self.lvl & 0x8000: self.lvl = reset
            if self.ph == 'D' and self.lvl <= ((self.sl + 1) << 11): self.ph = 'S'
        return self.lvl

def adsr_envelope(adsr1, adsr2, n_on, n_total):
    """Per-sample (44100 Hz) envelope 0..1 for a key held n_on samples (key off after), n_total samples long."""
    env = Env(adsr1, adsr2); out = []
    for n in range(n_total):
        if n == n_on: env.off()
        lvl = env.step(); out.append(lvl / 0x7FFF)
        if env.ph == 'R' and lvl == 0: out.extend([0.0] * (n_total - n - 1)); break
    return out

PITCH_TABLE = 0x800B38D0   # EXE: u16 table; entry 0xD0 + k = 0x1000 * 2^(k/192) (a few entries differ, used as is)
_ptab = None

def load_pitch_table(exe):
    """Read the driver's pitch table (and pan table, EXE 0x800B4190) from the EXE so spu_pitch() and driver_volume()
    are bit-exact."""
    global _ptab, _pantab
    t_addr = struct.unpack_from('<I', exe, 0x18)[0]
    _ptab = struct.unpack_from('<600H', exe, PITCH_TABLE - t_addr + 0x800)
    _pantab = bytes(exe[PAN_TABLE - t_addr + 0x800:PAN_TABLE - t_addr + 0x800 + 64])   # also the driver's pan table

def _tab(i):
    if _ptab is not None and 0 <= i < len(_ptab): return _ptab[i]
    return int(0x1000 * 2 ** ((i - 0xD0) / 192))      # formula fallback (table values are within 1 except 3 entries)

def driver_pitch(root, note, fine, bend, rng):
    """EXE 0x8009E594 exactly: (a0 root, a1 note, a2 fine s8, a3 bend, stack range) -> 16-bit pitch word.
    Table 0x800B38D0 index = semitone * 16 + 0xD0 + ((range * (bend - 0x40)) >> 2) + fine, then octave shifts."""
    root &= 0xFF; note &= 0xFF; bend &= 0xFF; rng &= 0xFF
    fine = ((fine & 0xFF) ^ 0x80) - 0x80
    extra = ((rng * (bend - 0x40)) >> 2) + 0xD0 + fine
    if note < root:
        q, r = divmod(root - note, 12)
        return (_tab((12 - r) * 16 + extra) >> (q + 1)) & 0xFFFF
    q, r = divmod(note - root, 12)
    return (_tab(r * 16 + extra) << q) & 0xFFFF

def spu_pitch(note, tone, bend=0x40, bend_range=None, slide16=0):
    """EXE 0x8009E594: the pitch word the driver writes to SPU voice+4 (0x1000 = 44100 Hz).
    bend: channel bend 0..0x7F (0x40 centre); slide16: extra pitch in 1/16 semitones (cc 41 slides, EXE 0x8009D1B0)."""
    rng = tone.bend if bend_range is None else bend_range
    n_add, f_add = divmod(int(slide16), 16)         # the driver moves the note and the fine part (EXE 0x8009D2A8)
    note = max(0x0C, min(0xF3, note + n_add))        # EXE 0x8009D384: slid note clamped to 0x0C..0xF3
    extra = ((rng * (bend - 0x40)) >> 2) + tone.fine + f_add
    root = tone.root
    if note < root:
        diff = root - note; q, r = divmod(diff, 12)
        v = _tab((12 - r) * 16 + 0xD0 + extra) >> (q + 1)
    else:
        diff = note - root; q, r = divmod(diff, 12)
        v = (_tab(r * 16 + 0xD0 + extra) << q) & 0xFFFF
    return v

def pitch_hz(word):
    """PUBLIC INFO: the SPU caps the pitch step at 0x4000 (4x); 0x1000 = 44100 Hz."""
    return SPU_RATE * min(word, 0x4000) / 0x1000

def tone_rate(note, tone):
    return pitch_hz(spu_pitch(note, tone))

# ---------------------------------------------------------------- renderer (driver + SPU model)
# docs/sounds_study.md section 5 (MEASURED in the research copy; prototype wt/soundsresearch-scratch/exact.py).
#  - script events and slides run on the driver tick: 60 Hz = 735 samples, 8 script ticks (1/480 s) per driver tick
#    (EXE 0x800A01BC: tempo 60 x 480 ppq / 60 Hz).
#  - voice volume register (EXE 0x8009E6B4, MEASURED 56/56 key-ons):
#    ((DRV_CHAN * progvol * velcurve[vel] * tonevol) >> 14) * PAN[pan >> 2][side] >> 7, PAN = EXE table 0x800B4190.
#  - SPU (PUBLIC INFO, psx-spx / Mednafen): 12-bit pitch counter (step capped at 0x4000), 4-tap Gaussian
#    interpolation, voice out = (sample * env >> 15) * (vol << 1) >> 15, summed and clipped to 16 bits, then main
#    volume MAIN_VOL. Reverb is not rendered (dry): Source adds its own room.
#  - cc 07 slides the VELOCITY, cc 41 the pitch (1/10 semitone), per driver tick (MEASURED); cc 0A pan like cc 07
#    (GUESS: not seen in a capture); cc 01/02 pitch LFO (square, 7 ticks; depth rule GUESS).
LOOP_PREVIEW_S = 2.0       # GUESS: how long a looped voice with no key-off (a sound the game stops) is held here
DRIVER_HZ = 60             # EXE 0x800A01BC
TICK = SPU_RATE / DRIVER_HZ   # 735 samples
SCRIPT_PER_TICK = 8        # 480 script ticks/s / 60
DRV_CHAN = 99              # MEASURED: channel volume 100 x SE master 127/128 (origin of the 99: GUESS)
MAIN_VOL = 0x3F80          # MEASURED: SPU main volume written by the game
OUT_CEILING = 32767 * (MAIN_VOL << 1) / 32768.0 / 32768.0   # loudest render() value (16-bit mix limit x main)
PAN_TABLE = 0x800B4190     # EXE: 32 (L, R) pairs indexed by pan >> 2
LFO_PERIOD, LFO_HIGH = 7, (0, 2, 4, 6)   # MEASURED on ids 64/120: square, 4 of 7 ticks high (from tick 2)
LFO_FULL16 = 192           # GUESS (fits id 64, no cc 01): +-12 semitones in 1/16 semitone
_pantab = None

def _pan_formula(i):
    """The EXE pan table's shape (linear law, centre 120/120); used only when the EXE table was not loaded."""
    i = max(0, min(31, i))
    if i <= 14: return 128, 8 * i
    if i <= 16: return 120, 120
    return max(0, 128 - 8 * (i - 15)), 128

def pan_gain(pan):
    """(L, R) multipliers /128 for a 0..127 pan (EXE table 0x800B4190)."""
    i = max(0, min(127, pan)) >> 2
    if _pantab is not None: return _pantab[2 * i], _pantab[2 * i + 1]
    return _pan_formula(i)

def driver_volume(progvol, vel, tonevol, pan):
    """EXE 0x8009E6B4: the (left, right) SPU voice volume registers (vel already through the bank's velocity curve)."""
    base = (DRV_CHAN * progvol * max(0, min(127, vel)) * tonevol) >> 14
    l, r = pan_gain(pan)
    return (base * l) >> 7, (base * r) >> 7

def output_gain(volreg):
    """Linear gain (1.0 = full scale) of one voice at volume register `volreg`, through main volume: what a raw
    sample file must be played at to sound like the game (vanilla volume law)."""
    return (volreg << 1) / 32768.0 * (MAIN_VOL << 1) / 32768.0

def _lfo16(k, depth):
    """Pitch offset (1/16 semitone) of the cc 02 LFO at driver tick k after its start. GUESS depth rule: with a cc 01
    depth d the high half is +d*3/2 and the low half 0 (id 120: 0 / +2.81 semitones); without, +-LFO_FULL16 (id 64)."""
    if k < 2 or (k % LFO_PERIOD) not in LFO_HIGH:
        return 0 if depth is not None else -LFO_FULL16
    return depth * 3 // 2 if depth is not None else LFO_FULL16

class _Stream:
    """A tone's sample as the SPU reads it: the loop part is re-decoded each pass with the history the decoder has
    at the end of the previous pass (the SPU decodes ADPCM continuously across the loop jump)."""
    def __init__(self, body, tone):
        self.pcm, self.lp, self.loops = decode_adpcm(body, tone.addr)
        self.body, self.addr = body, tone.addr
        self.buf = list(self.pcm); self.n = len(self.pcm)
    def extend(self):
        if not self.loops or self.lp is None or self.n == self.lp: return False
        h1, h2 = self.buf[-1], self.buf[-2]
        part, _, _ = decode_adpcm(self.body, self.addr + (self.lp // 28) * 16, h1=h1, h2=h2)
        self.buf.extend(part)
        return True

def render(bank, events, rate=SPU_RATE, max_s=8.0, lfo=True):
    """Mix one SE script to stereo float lists (1.0 = 16-bit full scale) at 44100 Hz: the game's own (dry) SPU output
    for this sound, so no normalisation is needed (the SPU itself clips at 16 bits)."""
    if rate != SPU_RATE: raise ValueError('render() runs at the SPU rate (44100 Hz) only')
    n_total = int(max_s * SPU_RATE)
    voices = []
    for t, kind, d in events:
        tick = t // SCRIPT_PER_TICK
        if kind == 'end': break
        if kind == 'key':
            note, vel, prog = d
            if vel == 0:
                for v in voices:
                    if v['note'] == note and v['prog'] == prog and v['off'] is None: v['off'] = tick
                continue
            p = bank.se_programs.get(prog)
            if not p: continue
            for tn in p.tones_for(note):
                voices.append(dict(note=note, prog=prog, p=p, tone=tn, on=tick, off=None, vel=bank.velcurve[vel],
                                   slides=[], lfo=None, depth=None))
        elif kind == 'cc':
            cc = d[0]
            for v in voices:
                if v['off'] is not None: continue
                if cc in (0x07, 0x0A, 0x41) and v['note'] == d[4] and v['prog'] == d[3]:
                    v['slides'].append((cc, tick, max(1, d[1] * 4), d[2]))   # EXE 0x8009F060: dur * 4 driver ticks
                elif cc == 0x02 and v['note'] == d[3] and v['prog'] == d[2]: v['lfo'] = tick
                elif cc == 0x01 and v['note'] == d[3] and v['prog'] == d[2]: v['depth'] = d[1]
    L = [0] * n_total; R = [0] * n_total
    for v in voices:
        tn, p = v['tone'], v['p']
        st = _Stream(bank.body, tn)
        if not st.pcm: continue
        if v['off'] is None and st.loops: v['off'] = v['on'] + int(LOOP_PREVIEW_S * DRIVER_HZ)

        def regs(k, v=v, tn=tn, p=p):
            """Voice registers at driver tick k after the key-on: (pitch, vol L, vol R)."""
            vel = v['vel']; s16 = 0; pan = tn.pan
            for cc, at, N, tg in v['slides']:
                kk = k - (at - v['on'])
                if kk < 0: continue
                if cc == 0x41:                                     # MEASURED 235/237 pitch writes
                    T = tg - 256 if tg & 0x80 else tg
                    s16 += int(T * 16 * min(kk + 1, N) / (N * 10))
                elif cc == 0x07:                                   # MEASURED exact on falling slides (78, 43)
                    vel = (v['vel'] * 65536 + ((tg - v['vel']) * 65536 // N) * min(kk, N)) >> 16
                elif cc == 0x0A:                                   # GUESS
                    pan = (tn.pan * 65536 + ((tg - tn.pan) * 65536 // N) * min(kk, N)) >> 16
            if lfo and v['lfo'] is not None and k >= v['lfo'] - v['on']:
                s16 += _lfo16(k - (v['lfo'] - v['on']), v['depth'])
            vl, vr = driver_volume(p.vol, vel, tn.vol, max(0, min(127, pan)))
            return min(spu_pitch(v['note'], tn, slide16=s16), 0x4000), vl << 1, vr << 1

        env = Env(tn.adsr1, tn.adsr2)
        s0 = int(round(v['on'] * TICK))
        off_s = None if v['off'] is None else int(round(v['off'] * TICK))
        buf = st.buf; j = 0; phase = 0; k = -1; pitch = gl = gr = 0
        next_tick = s0
        for n in range(s0, n_total):
            if n >= next_tick:
                k += 1; next_tick = s0 + int((k + 1) * TICK); pitch, gl, gr = regs(k)
            if n == off_s: env.off()
            while j >= len(buf):
                if not st.extend(): break
                buf = st.buf
            if j >= len(buf): break                               # one-shot sample ended: the SPU stops the voice
            gi = (phase >> 4) & 0xFF
            smp = (GAUSS[0xFF - gi] * (buf[j - 3] if j >= 3 else 0) + GAUSS[0x1FF - gi] * (buf[j - 2] if j >= 2 else 0)
                   + GAUSS[0x100 + gi] * (buf[j - 1] if j >= 1 else 0) + GAUSS[gi] * buf[j]) >> 15
            e = env.step()
            sh = (smp * e) >> 15
            L[n] += (sh * gl) >> 15; R[n] += (sh * gr) >> 15
            if env.ph == 'R' and e == 0: break
            phase += pitch; j += phase >> 12; phase &= 0xFFF
    m = (MAIN_VOL << 1) / 32768.0 / 32768.0
    Lf = [max(-32768, min(32767, x)) * m for x in L]; Rf = [max(-32768, min(32767, x)) * m for x in R]
    end = n_total
    while end > 1 and not L[end - 1] and not R[end - 1]: end -= 1
    return Lf[:end], Rf[:end]

# PUBLIC INFO: SPU Gaussian interpolation table (psx-spx 'SPU Interpolation', Mednafen/Beetle PSX), 512 entries.
GAUSS = (
    -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 3, 3,
    3, 4, 4, 5, 5, 6, 7, 7, 8, 9, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 24, 25, 27, 28, 30, 32, 33, 35, 37,
    39, 41, 44, 46, 48, 51, 53, 56, 58, 61, 64, 67, 70, 73, 77, 80, 84, 87, 91, 95, 99, 103, 107, 111, 116, 120, 125, 130, 135, 140, 145, 150,
    156, 161, 167, 173, 179, 186, 192, 199, 205, 212, 219, 227, 234, 242, 250, 257, 266, 274, 283, 291, 300, 309, 319, 328, 338, 348, 358, 369, 379, 390, 401, 412,
    424, 436, 448, 460, 473, 485, 498, 512, 525, 539, 553, 567, 582, 597, 612, 627, 643, 659, 675, 692, 708, 726, 743, 761, 779, 797, 816, 835, 854, 874, 894, 914,
    935, 956, 977, 999, 1020, 1043, 1066, 1089, 1112, 1136, 1160, 1184, 1209, 1234, 1260, 1286, 1312, 1339, 1366, 1394, 1422, 1450, 1479, 1508, 1537, 1567, 1598, 1628, 1660, 1691, 1723, 1756,
    1789, 1822, 1856, 1890, 1924, 1959, 1995, 2031, 2067, 2104, 2141, 2179, 2217, 2256, 2295, 2334, 2374, 2415, 2456, 2497, 2539, 2582, 2624, 2668, 2712, 2756, 2801, 2846, 2892, 2938, 2985, 3032,
    3079, 3128, 3176, 3225, 3275, 3325, 3376, 3427, 3479, 3531, 3584, 3637, 3691, 3745, 3799, 3855, 3910, 3967, 4023, 4081, 4138, 4197, 4255, 4315, 4374, 4435, 4495, 4557, 4619, 4681, 4744, 4807,
    4871, 4935, 5000, 5065, 5131, 5197, 5264, 5332, 5399, 5468, 5536, 5606, 5676, 5746, 5817, 5888, 5959, 6032, 6104, 6177, 6251, 6325, 6400, 6475, 6550, 6626, 6702, 6779, 6856, 6934, 7012, 7091,
    7170, 7249, 7329, 7409, 7490, 7571, 7653, 7735, 7817, 7900, 7983, 8066, 8150, 8234, 8319, 8404, 8489, 8575, 8661, 8748, 8834, 8922, 9009, 9097, 9185, 9273, 9362, 9451, 9541, 9630, 9720, 9811,
    9901, 9992, 10083, 10174, 10266, 10358, 10450, 10542, 10635, 10727, 10820, 10913, 11007, 11100, 11194, 11288, 11382, 11476, 11571, 11665, 11760, 11855, 11950, 12045, 12140, 12236, 12331, 12427, 12522, 12618, 12714, 12809,
    12905, 13001, 13097, 13193, 13289, 13385, 13481, 13577, 13673, 13769, 13865, 13961, 14056, 14152, 14248, 14343, 14439, 14534, 14630, 14725, 14820, 14915, 15010, 15104, 15199, 15293, 15387, 15481, 15575, 15669, 15762, 15855,
    15948, 16041, 16133, 16226, 16317, 16409, 16500, 16592, 16682, 16773, 16863, 16953, 17042, 17131, 17220, 17308, 17396, 17484, 17571, 17658, 17744, 17830, 17916, 18001, 18086, 18170, 18254, 18337, 18420, 18502, 18584, 18665,
    18746, 18826, 18905, 18985, 19063, 19141, 19219, 19295, 19372, 19447, 19522, 19597, 19671, 19744, 19816, 19888, 19959, 20030, 20100, 20169, 20238, 20306, 20373, 20439, 20505, 20570, 20634, 20698, 20760, 20822, 20884, 20944,
    21004, 21063, 21121, 21178, 21235, 21290, 21345, 21399, 21452, 21505, 21556, 21607, 21657, 21706, 21754, 21801, 21848, 21893, 21938, 21982, 22025, 22066, 22107, 22148, 22187, 22225, 22262, 22299, 22334, 22369, 22402, 22435,
    22467, 22498, 22527, 22556, 22584, 22611, 22637, 22662, 22686, 22709, 22731, 22752, 22772, 22791, 22809, 22826, 22842, 22857, 22872, 22885, 22897, 22908, 22918, 22927, 22935, 22942, 22948, 22953, 22957, 22960, 22962, 22963,)

def write_wav(path, left, right=None, rate=SPU_RATE, normalize=False):
    """16-bit PCM WAV (mono if right is None)."""
    chans = [left] if right is None else [left, right]
    peak = max([abs(x) for c in chans for x in c] or [0]) or 1.0
    g = (0.98 / peak) if normalize else 1.0
    with wave.open(path, 'wb') as w:
        w.setnchannels(len(chans)); w.setsampwidth(2); w.setframerate(int(rate))
        fr = bytearray()
        for i in range(len(left)):
            for c in chans:
                x = c[i] * g if isinstance(c[i], float) else c[i] / 32768.0
                fr += struct.pack('<h', max(-32768, min(32767, int(round(x * 32767)))))
        w.writeframes(bytes(fr))

def sample_wav(path, bank, tone, note):
    """Raw decoded sample at the rate the game plays it for `note` (no resampling: bit-exact ADPCM decode).
    Looped samples get a 'cue ' chunk at the loop start: Source loops a WAV from its first cue point to the end."""
    pcm, lp, loops = bank.sample(tone)
    rate = int(round(tone_rate(note, tone)))
    data = struct.pack('<%dh' % len(pcm), *pcm)
    chunks = b'fmt ' + struct.pack('<IHHIIHH', 16, 1, 1, rate, rate * 2, 2, 16)
    if loops:
        chunks += b'cue ' + struct.pack('<II', 28, 1) + struct.pack('<II4sIII', 1, lp, b'data', 0, 0, lp)
    chunks += b'data' + struct.pack('<I', len(data)) + data
    with open(path, 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', 4 + len(chunks)) + b'WAVE' + chunks)
    return rate, loops, lp, len(pcm)

# ---------------------------------------------------------------- disc access
def bundle_blocks(entry):
    """Level bundle: 5 sizes then 5 offsets (u32). Block 0 music SShd, 1 SE SShd, 2 SSsq, 3 music body, 4 SE body."""
    sizes = struct.unpack_from('<5I', entry, 0); offs = struct.unpack_from('<5I', entry, 20)
    if offs[0] != 40: raise ValueError('not a sound bundle')
    return [entry[o:o + s] for o, s in zip(offs, sizes)]

def common_bank(disc):
    return Bank(disc.entry(COMMON_HDR), disc.entry(COMMON_BODY))

def level_banks(disc, n):
    """-> (music Bank or None, SE Bank or None) of DAT entry n (e.g. 89 = Fossil Field, MEASURED via RAM)."""
    blk = bundle_blocks(disc.entry(n))
    mus = Bank(blk[0], blk[3]) if blk[0][12:16] == b'SShd' else None
    se = Bank(blk[1], blk[4]) if len(blk[1]) > 16 and blk[1][12:16] == b'SShd' else None
    return mus, se

def exe_bytes(disc):
    lba, n = disc.find('/SCUS_944.23'); return disc.read(lba, n)

def sound_ids(exe):
    """EXE table 0x800B2D08 -> {id: (bank key, group, index)}."""
    t_addr = struct.unpack_from('<I', exe, 0x18)[0]
    o = ID_TABLE - t_addr + 0x800
    return {i: struct.unpack_from('<3h', exe, o + 8 * i) for i in range(ID_COUNT)}

# ---------------------------------------------------------------- animation sound events (Spike + gadgets)
# EXE 0x80064454 walks a per-animation event list each frame: records (anim, frame, type, arg), 0xFF ends.
# anim >= 128 = the held gadget's own set (index - 128). type 1 = PlaySe(arg) (2D, 0x800877F8); type 8 = Spike
# voice VOICE[arg] (0x8006896C). Other types (2/3/6 = 16/8/16-byte effect records, 4/5/7 = 4 bytes) are not sound.
# Lists live in DAT entry 8 (loaded verbatim at 0x80103000); offsets MEASURED from the pointer table at RAM
# 0x800F4DE0 + 16*k + 0xC (k = held gadget + 1; k 0 = Spike's main set).
ANIM_EVENT_LISTS = {'spike': 0x279D0, 'club': 0x291BC, 'net': 0x2A14C}
EVENT_LEN = {1: 4, 2: 16, 3: 8, 4: 4, 5: 4, 6: 16, 7: 4, 8: 4}   # GAME DATA: all 10 lists end exactly on 0xFF
VOICE = {0: 134, 2: 132, 3: 133, 4: 134, 5: 132, 7: 135, 8: 136, 9: 137, 10: 138, 11: 139}  # EXE table 0x800A5BA0

def anim_sound_events(entry8, which):
    """-> list of (anim, frame, sound id) for 'spike', 'club' or 'net'."""
    o = ANIM_EVENT_LISTS[which]; out = []
    while entry8[o] != 0xFF:
        a, f, t, x = entry8[o:o + 4]
        if t not in EVENT_LEN: raise ValueError('event type %d at %#x' % (t, o))
        if t == 1: out.append((a, f, x))
        elif t == 8 and x in VOICE: out.append((a, f, VOICE[x]))
        o += EVENT_LEN[t]
    return out
