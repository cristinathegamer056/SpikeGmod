"""Spike (Ape Escape, SCUS-94423) -> Source engine SMD/QC + TGA, read straight from the user's own disc image.

usage: python -m builder.apeexport "<Ape Escape (USA).bin>" <outdir> [--scale S] [--fps F]
Formats: see research/NOTES.md (private research notes). Nothing here ships game data; it all comes from the disc given.
"""
import struct, sys, os, math, zlib, argparse
import numpy as np
from builder.disc import Disc, WrongDisc, open_disc, check_disc

# ---------------- disc ----------------
# ---------------- textures (TIM streams, loader 80068D10) ----------------
def _put(out, n, val):
    o = n // 2
    out[o] = (out[o] & 0x0f) | (val << 4) if n % 2 == 0 else (out[o] & 0xf0) | val
def rle4(src, size):          # 80068FBC
    out = bytearray(size); n = 0; i = 0
    while n // 2 < size:
        b = src[i]; hi, lo = b >> 4, b & 15
        if hi == lo:
            for _ in range(src[i + 1] + 2):
                if n // 2 >= size: break
                _put(out, n, lo); n += 1
            i += 2
        else:
            _put(out, n, hi)
            if (n + 1) // 2 < size: _put(out, n + 1, lo)
            n += 2; i += 1
    return bytes(out)
def rle1(src, size):          # 80068F0C
    out = bytearray(size); n = 0; i = 0
    while n // 2 < size and i < len(src):
        b = src[i]
        for _ in range((b & 15) + 1):
            if n // 2 >= size: break
            _put(out, n, b >> 4); n += 1
        i += 1
    return bytes(out)
def tim_stream(d, vram):
    s = 0
    while s + 8 <= len(d):
        magic = struct.unpack_from('<I', d, s)[0]
        if magic not in (0x10, 0x10010, 0x20010): break
        fl = struct.unpack_from('<I', d, s + 4)[0]; s += 8
        if fl & 8:
            ln, x, y, w, h = struct.unpack_from('<I4H', d, s)
            vram[y:y + h, x:x + w] = np.frombuffer(d[s + 12:s + 12 + w * h * 2], '<u2').reshape(h, w); s += ln & ~3
        ln, x, y, w, h = struct.unpack_from('<I4H', d, s)
        raw = d[s + 12:s + ln]
        data = raw[:w * h * 2] if magic == 0x10 else (rle4 if magic == 0x20010 else rle1)(raw, w * h * 2)
        vram[y:y + h, x:x + w] = np.frombuffer(data, '<u2').reshape(h, w); s += ln & ~3

def sample_page(vram, tpage, clut):
    """256x256 RGBA image of a 4/8-bit texture page through one CLUT (colour 0 = transparent, as on the PSX)."""
    bx, by, mode = (tpage & 15) * 64, ((tpage >> 4) & 1) * 256, (tpage >> 7) & 3
    cx, cy = (clut & 63) * 16, clut >> 6
    u, v = np.meshgrid(np.arange(256), np.arange(256))
    if mode == 0: idx = (vram[by + v, bx + (u >> 2)].astype(np.uint32) >> ((u & 3) * 4)) & 15
    else: idx = (vram[by + v, (bx + (u >> 1)) % 1024].astype(np.uint32) >> ((u & 1) * 8)) & 255
    c = vram[cy, np.minimum(cx + idx, 1023)].astype(np.uint32)
    rgba = np.stack([(c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3, np.where(c == 0, 0, 255)], -1)
    return rgba.astype(np.uint8)

def write_tga(path, rgba):
    h, w, _ = rgba.shape
    hdr = struct.pack('<BBBHHBHHHHBB', 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 8 | 0x20)
    open(path, 'wb').write(hdr + rgba[:, :, [2, 1, 0, 3]].tobytes())

# ---------------- model (entry 8, header at +0xBC) ----------------
class Model:
    """Skeletal model at header offset `hdr` (u16 f0, faces, bones, verts, colours, has_normals)."""
    def __init__(self, d, hdr=0xBC, anim=0x1035C, anims=0x2745C, keyed=None, adata=None):
        self.d = d; self.ad = d if adata is None else adata      # animation data may live in another entry (entry 19 banks)
        _, self.nf, self.nb, self.nv, self.ncol, nrm = struct.unpack_from('<6H', d, hdr)
        colours = hdr + 12; bones = colours + self.ncol * 4; verts = bones + self.nb * 12
        faces = verts + self.nv * 8 * (2 if nrm else 1)
        self.pal = [tuple(d[colours + i * 4:colours + i * 4 + 3]) for i in range(self.ncol)]
        self.bones = [struct.unpack_from('<HHhhhH', d, bones + i * 12) for i in range(self.nb)]
        self.vloc = np.array([struct.unpack_from('<3h', d, verts + k * 8) for k in range(self.nv)], float)
        self.vbone = np.zeros(self.nv, int)
        for i, (c, f, *_r) in enumerate(self.bones): self.vbone[f:f + c] = i
        self.faces = []; o = faces
        for _ in range(self.nf):
            b0, b1, b2, cmd = d[o:o + 4]; quad, tex = bool(cmd & 8), bool(cmd & 4)
            f = dict(cmd=cmd, idx=struct.unpack_from('<4H', d, o + 4)[:4 if quad else 3], tex=tex)
            if tex:
                f['uv'] = [(d[o + 12], d[o + 13]), (d[o + 16], d[o + 17]), (d[o + 20], d[o + 21])] + ([(d[o + 22], d[o + 23])] if quad else [])
                f['clut'] = struct.unpack_from('<H', d, o + 14)[0]; f['tpage'] = struct.unpack_from('<H', d, o + 18)[0]
                f['tcol'] = list(d[o + b1 * 4 - 4:o + b1 * 4])   # helper/netglow: texture modulation colours (last word)
            else:
                f['col'] = list(d[o + 12:o + 16])
            self.faces.append(f); o += b1 * 4
        self.end = o
        self.anim = anim; self.stride = (self.nb + 2) * 4
        self.keyed = keyed
        if keyed is None:      # Spike: one stored frame per game frame (80014D70), ranges = (first, last, ...)
            self.nframes = (anims - anim) // self.stride
            self.ranges = []; o = anims
            while True:
                a, b = struct.unpack_from('<HH', self.ad, o)
                if a > b or b >= self.nframes: break
                self.ranges.append((a, b, d[o + 4:o + 8])); o += 8
        else:                  # keyed (monkeys, 80014E34): list of (first, last, step, first key); n = entry count
            tab, n = keyed
            self.ranges = [struct.unpack_from('<4H', self.ad, tab + i * 8) for i in range(n)]

    def keyframe(self, key):
        base = self.anim + key * self.stride
        root = self._unpack(struct.unpack_from('<I', self.ad, base + 4)[0])
        return root, [tuple(a * 4 for a in self._unpack(struct.unpack_from('<I', self.ad, base + 8 + 4 * i)[0])) for i in range(self.nb)]

    def anim_frames(self, ai):
        """per-frame (root, angles[bone] in 4096 units) for animation ai, exactly as the game builds them."""
        if self.keyed is None:
            a, b, _ = self.ranges[ai]; return [self.keyframe(f) for f in range(a, b + 1)]
        first, last, step, k0 = self.ranges[ai]; out = []
        for f in range(first, last + 1):
            rel = f - first; k = rel // step + k0; t = ((rel << 12) // step) & 0xfff   # 80014E34
            (r0, A), (r1, Bk) = self.keyframe(k), self.keyframe(k + 1)
            ang = []
            for x0, x1 in zip(A, Bk):           # 80014FA0: linear, shortest way round
                c = []
                for p, q in zip(x0, x1):
                    dd = q - p
                    if dd > 0x800: p += 0x1000
                    elif dd < -0x800: q += 0x1000
                    c.append((p * (4096 - t) + q * t) // 4096 if p * (4096 - t) + q * t >= 0 else -((-(p * (4096 - t) + q * t)) // 4096))
                ang.append(tuple(c))
            root = tuple((p * (4096 - t) + q * t) / 4096 for p, q in zip(r0, r1))   # GUESS: root blended linearly
            out.append((root, ang))
        return out

    def local_from(self, root, ang):
        out = []
        for i, (c, f, x, y, z, p) in enumerate(self.bones):
            ax, ay, az = (a * 2 * math.pi / 4096 for a in ang[i])
            R = rz(az) @ ry(ay) @ rx(ax)                       # RotMatrix 8002FCC0 = Rz*Ry*Rx
            t = np.array(root if i == 0 else (x, y, z), float)
            out.append((p - 1, R, t))
        return out

    def frame_local(self, fr):
        return self.local_from(*self.keyframe(fr))

    @staticmethod
    def _unpack(w):   # 80014D70: x s10 bits 0-9, y s12 bits 10-21, z s10 bits 22-31
        sx = lambda v, b: v - (1 << b) if v & (1 << (b - 1)) else v
        return sx(w & 1023, 10), sx((w >> 10) & 4095, 12), sx((w >> 22) & 1023, 10)

class RigOn:
    """A mesh driven by another model's animations: the mesh model's bones 0..src.nb-1 must be the source's bones
    (same parents and offsets); bones from src.nb on keep the fixed angles `extra` in every frame (Jake's hair)."""
    def __init__(self, mesh, src, extra):
        assert mesh.nb == src.nb + len(extra)
        assert [b[2:] for b in mesh.bones[:src.nb]] == [b[2:] for b in src.bones], 'not the same rig'
        for k in ('d', 'nf', 'nb', 'nv', 'ncol', 'pal', 'bones', 'vloc', 'vbone', 'faces', 'end'):
            setattr(self, k, getattr(mesh, k))
        self.src, self.extra = src, [tuple(e) for e in extra]
        self.ranges, self.keyed = src.ranges, src.keyed
    def anim_frames(self, ai):
        return [(root, list(ang) + self.extra) for root, ang in self.src.anim_frames(ai)]
    local_from = Model.local_from

def rx(a): c, s = math.cos(a), math.sin(a); return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
def ry(a): c, s = math.cos(a), math.sin(a); return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
def rz(a): c, s = math.cos(a), math.sin(a); return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])

def world(local):
    W = []
    for p, R, t in local:
        W.append((R, t) if p < 0 else (W[p][0] @ R, W[p][0] @ t + W[p][1]))
    return W

def euler_zyx(M):
    """angles (x, y, z) with M = Rz(z) Ry(y) Rx(x), the order SMD uses."""
    cy = math.hypot(M[0, 0], M[1, 0]); y = math.atan2(-M[2, 0], cy)    # atan2: stays exact near +-90 deg pitch
    if cy > 1e-9: x = math.atan2(M[2, 1], M[2, 2]); z = math.atan2(M[1, 0], M[0, 0])
    else: x = math.atan2(-M[1, 2], M[1, 1]); z = 0.0
    return x, y, z

# PSX model space (x forward, y down, z) -> Source (x forward, y left, z up): (x, y, z) -> (x, z, -y), det +1.
# With this the characters face -Y in the SMD frame. That is what we want: studiomdl turns every SEQUENCE's root by
# +90 deg yaw (its default rotation) but keeps the reference pose and the .vvd vertices as written, so in game a model
# faces (SMD forward) rotated +90 deg: -Y -> +X, Source forward. Measured 2026-12-09 on a compiled monkey.mdl: @ref
# root yaw 180 deg vs bind root yaw 90 deg (builder/mdlread.py, test_compile). The s1 export added its own +90 yaw
# (to face +X in the SMD) and so faced +Y = 90 deg left in game (GLITCHES s2, screenshot test_s2/20_run_yaw0).
C = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], float)

def smd_skeleton(m, local, scale):
    lines = ['skeleton', 'time 0']
    for i, (p, R, t) in enumerate(local):
        Rs = C @ R @ C.T; ts = C @ t * scale
        ex = euler_zyx(Rs)
        lines.append(f'{i} {ts[0]:.6f} {ts[1]:.6f} {ts[2]:.6f} {ex[0]:.6f} {ex[1]:.6f} {ex[2]:.6f}')
    return lines

# Characters whose bones carry another character's names. Jake (helper/jake, docs/jake.md) is built on Spike's rig
# (bones 0-15 identical, GAME DATA) and keeps Spike's bone names (CHOICE): every LookupBone("spike_bNN") in the addon
# (hand spike_b14, hips spike_b00, shadow copies, water net, hoop, punch, slingback) works on him unchanged.
BONE_PREFIX = {'jake': 'spike'}

def nodes(m, who='spike'):
    who = BONE_PREFIX.get(who, who)
    names = [f'{who}_b{i:02d}' for i in range(m.nb)]
    return ['version 1', 'nodes'] + [f'{i} "{names[i]}" {p - 1}' for i, (c, f, x, y, z, p) in enumerate(m.bones)] + ['end']

CHARACTERS = {
    # name: entry, model header(s) (first = full detail, rest = lower LODs), animation sets, texture entries
    # Spike: main set + 7 more sets in entry 8 (e8_1 = stun club, e8_2 = net, confirmed in game) + 8 swappable banks in
    # entry 19 (0xA000 each, loaded at 0x800C1798, played as anim index 128+n; b19_3 = idle fidgets). Sets 3 and 8 are empty.
    'spike':  dict(entry=8, hdrs=[0xBC], tex=[5, 9], sets=[('anim', dict(anim=0x1035C, anims=0x2745C))] +
                   [(f'e8_{k}', dict(anim=f, anims=t)) for k, f, t in ((1, 0x279FC, 0x290C4), (2, 0x292E0, 0x2A0F0), (4, 0x2A18C, 0x2BBB4),
                    (5, 0x2BC70, 0x2CBA0), (6, 0x2CCC4, 0x2E1DC), (7, 0x2E250, 0x2F5B8), (9, 0x2F6A4, 0x30934))] +
                   [(f'b19_{k}', dict(anim=f, anims=t, adata=19)) for k, f, t in ((0, 0x1C, 0x430C), (1, 0xA01C, 0xF794), (2, 0x1401C, 0x16D64),
                    (3, 0x1E01C, 0x20A04), (4, 0x2801C, 0x2BFF4), (5, 0x3201C, 0x35544), (6, 0x3C01C, 0x3FCDC), (7, 0x4601C, 0x4961C))]),
    # Pipo Monkeys: model + 2 LODs, then (after the last LOD) 150 keyed ranges = 45 shared + 105 level-specific,
    # then the shared keys, then the level-specific keys. Offsets worked out by monkey() below.
    'monkey':      ('monkey', 91, [0xD624, 0xEFC8, 0xFF60]),     # common outfit (Fossil Field copy; in 64 level pieces)
    'monkey_snow': ('monkey', 156, [0x3F7E8, 0x41C5C, 0x435D4]),  # red snowsuit (7 level pieces, 156-172)
    'monkey_suit': ('monkey', 268, [0x15548, 0x171C0, 0x18334]),  # grey suit with red stripes (7 level pieces, 268-283)
}
# Jake (helper/jake, docs/jake.md; user 2026-12-10: the blue-haired boy, playable like Spike, NOT VANILLA). Mesh = DAT 72
# +0x29D0 (18 bones: Spike's 16 exactly + a 2-bone hair tail on the head, GAME DATA); animations = ALL of Spike's sets
# (same entries / offsets as 'spike'), the hair held in Jake's own pose (builder/jake.py hair_angles: his entry 38
# anim 0 frame 0; user: fixed pose, no jigglebone). Face plate texture (page 0x2A, CLUT 0x3C2B) = TIM stream DAT 68.
CHARACTERS['jake'] = dict(CHARACTERS['spike'], mesh=(72, 0x29D0), tex=[68])

# Sequence names confirmed in the research copy (Fossil Field, 2026-12-09) by reading Spike's +0x18 set pointer and
# +0x5E anim index while doing each action. Unlisted anims keep their file names.
NAMES = {'spike': {
    'anim_00': 'idle', 'anim_02': 'walk', 'anim_05': 'run', 'anim_08': 'jump_start', 'anim_09': 'jump',
    # helper/movement, EXE: the jog anim = 3 (transition rows: idle/walk + stick class 4 -> 3; run + m 1-123 -> 3)
    'anim_03': 'jog',
    'anim_53': 'double_jump_start', 'anim_54': 'double_jump', 'anim_55': 'double_jump_land',
    'anim_66': 'wall_stop', 'anim_67': 'wall_stop_end',
    'e8_1_05': 'club_swing_1', 'e8_1_06': 'club_swing_2', 'e8_1_07': 'club_swing_3', 'e8_1_01': 'club_swing_4', 'e8_1_02': 'club_swing_5',
    # club spin (helper/input, controls-study traces S_cw/S_ccw: anim 128+10/11 while spinning, 12/13 after)
    'e8_1_10': 'club_spin_cw', 'e8_1_11': 'club_spin_ccw', 'e8_1_12': 'club_spin_end_cw', 'e8_1_13': 'club_spin_end_ccw',
    'e8_2_00': 'net_swing_start', 'e8_2_01': 'net_swing', 'e8_2_03': 'net_swing_end',
    'b19_3_00': 'idle_fidget_1', 'b19_3_01': 'idle_fidget_2', 'b19_3_02': 'idle_fidget_3',
    # helper/anims (2026-12-09), EXE: named from Spike's anim transition table (entry 8 +0x276CC, run by 0x800649D8;
    # rows {current, condition, next, action}) and the SetAnim (0x80064208) call sites; research/NOTES.md "Spike's
    # animation graph". Range flag high nibble = posture class (8 crouch/crawl, C swim, D knocked down).
    'anim_16': 'crouch_start', 'anim_17': 'crouch', 'anim_18': 'crouch_end', 'anim_19': 'crawl',
    'anim_27': 'hurt_2', 'anim_28': 'hurt',
    'anim_29': 'knockdown_start', 'anim_30': 'knockdown_air', 'anim_31': 'knockdown_land',
    'anim_32': 'knockdown_lie', 'anim_33': 'knockdown_getup',
    'anim_70': 'swim_idle', 'anim_71': 'swim', 'anim_76': 'swim_hurt',
    # helper/moves, EXE: climb mode 0x80067CAC (anim switch 0x800A5B70: 57 + stick up -> 58, down -> 59; 58 stops on
    # frame offset 5/15 -> 57; 59 -> 60 held while sliding down; bottom -> idle) and the fall-damage landing (75).
    'anim_56': 'climb_grab', 'anim_57': 'climb_idle', 'anim_58': 'climb', 'anim_59': 'climb_down_start',
    'anim_60': 'climb_down', 'anim_75': 'hard_landing',
    # helper/react, EXE + GAME DATA (rows / SetAnim call sites, docs/moves_study.md "Reactions"; poses checked on strip
    # renders): 43 thrown up by a 0x400 hit (legs pumping, loops until the ground), 47 trip (banana peel 0x800672B0,
    # lying face down; also the slope bump 0x80066910) -> 48 getting up; 14 / 15 climb mode top: hanging by the hands
    # (loop; stick back lets go -> 36) / pulling up -> idle.
    'anim_43': 'launched', 'anim_47': 'trip', 'anim_48': 'trip_getup', 'anim_14': 'ledge_hang', 'anim_15': 'ledge_climb',
    # helper/react (controls TODO), EXE rows + strip renders: L3 in the air = ground pound 21 (tuck) -> 22 (flip) -> 23
    # (curled drop, 1-frame loop) -> 69 (lands on his bottom, gets up) / 24 (after a long drop: sits, rubs, gets up);
    # 68 stand up from lying flat (jump pressed while crouched); 49-51 lying flat, hands over the head (R3 held).
    'anim_21': 'pound_start', 'anim_22': 'pound_flip', 'anim_23': 'pound_fall', 'anim_69': 'pound_land',
    'anim_24': 'pound_land_hurt', 'anim_68': 'crouch_standup',
    'anim_49': 'hide_start', 'anim_50': 'hide', 'anim_51': 'hide_end',
    # crawl swing: club / net rows 17 / 19 cond -8 -> main anim 52 (20 f) -> 19; hit event frame 7 (helper/react)
    'anim_52': 'crawl_swing',
    # helper/death, EXE 0x80062BA8 (HP <= 0: SetAnim(34), in water 0x80066094 SetAnim(73)) + rows 34 -> 35, 35 -> 35,
    # 73 -> 74, 74 -> 74 (cond 30, GAME DATA); range class 0xE (dead). 34 = falls on his back (50 f), 35 = lying (1 f).
    # Water look of 73 / 74 not checked on renders (names by the code path).
    'anim_34': 'death', 'anim_35': 'death_lie', 'anim_73': 'death_water', 'anim_74': 'death_water_lie'},
    # Pipo Monkey, from timelines in Fossil Field: notice -> alert -> flee (2 and 7 alternate) -> after-flee, then idle bursts.
    # Idle bursts were too far away to see: neutral names. Snow/suit outfits share these 45: same names, not checked there.
    # Bursts measured on the exported data (face yaw, hand positions) and viewed as dense strips (previews/monkey_bursts.png,
    # monkey_more.png); 'laugh_bend' is a visual read. 12-14 is also what plays when it first spots Spike.
    'monkey': {'anim_00': 'idle', 'anim_01': 'idle_2',
               'anim_12': 'look_left_start', 'anim_13': 'look_left', 'anim_14': 'look_left_end',
               'anim_15': 'look_right_start', 'anim_16': 'look_right', 'anim_17': 'look_right_end',
               'anim_18': 'look_back_start', 'anim_19': 'look_back', 'anim_20': 'look_back_end',
               'anim_39': 'scratch_head_start', 'anim_40': 'scratch_head', 'anim_41': 'scratch_head_end',
               'anim_06': 'alert', 'anim_02': 'flee', 'anim_07': 'flee_2', 'anim_22': 'flee_stop',
               'anim_21': 'laugh_bend', 'anim_29': 'flip', 'anim_30': 'look_left_2',
               # helper/flinch, EXE: club spin hit (attack type 0x14) -> logical anim 0x40 -> range 43 (0x800420C4,
               # table 0x800AE940); 14 frames.
               'anim_43': 'flinch',
               # helper/monkeys2, EXE: leap edge (flag 0x10000, 0x80036964): state 0x2C range 33 (crouch, 13 f) ->
               # 0x2D range 34 (in the air, 5 f) -> 0x2E range 35 (landing, 9 f); table 0x800AE940, strip renders.
               'anim_33': 'leap_start', 'anim_34': 'leap', 'anim_35': 'leap_land',
               # [helper/monkeyswim] EXE: swim edges (edge flag 0x10, 0x80036CD0) -> states 0x24 / 0x0C -> range 11
               # (table 0x800AE940): entering / leaving splashes (0x80039248: the RC car's water splash 0x100 + sound
               # 114), ripples while in it (0x80041D70), swim speed = calm walk x2 (0x8003BFCC). Not a crawl (the old
               # reading). Body flat, breast-stroke legs, 29 frames; loops like Spike's 'swim' (LOOPS).
               'anim_11': 'swim'}}
NAMES['monkey_snow'] = NAMES['monkey_suit'] = NAMES['monkey']
# [helper/capture] The caught monkey's struggle in the net (game mode 8, docs/capture.md). EXE 0x8007BCB4: the capture
# copy (object 0x800F50B0) takes the level's monkey model (G+0x1A4) and the anim table at entry 8 + 4 x u16 @ +0xB4
# (= +0x30AD8; frames ptr = 4 x u16 @ +0xB8 = +0x30AE0); 0x8007BEE0 plays its range 0 (keyed: first 0, last 8, step 2,
# key 0 = 5 keys, 9 frames) +1 frame per tick, wrapped (MEASURED in the research copy: +0x18 = 0x80133AE0, +0x5E = 0,
# +0x5C 1, 2 .. 8, 0, 1 ..). Not one of the monkey's own ranges (range 25 shares 2 of its keys). Same 17-bone rig for
# every outfit (GUESS for snow / suit: same code path, the level's monkey model).
CAPTURE_ENTRY = 8
CAPTURE_SET = dict(anim=0x30AE0, keyed=(0x30AD8, 1))
NAMES['monkey']['capture_00'] = 'capture_struggle'

LOOPS = {'idle', 'idle_2', 'walk', 'run', 'flee', 'flee_2', 'look_left', 'look_right', 'look_back', 'scratch_head',
         'club_swing_4', 'net_swing'}   # club:1 / net:1 loop while the gadget is held up (MEASURED, controls study); confirmed loops; everything else plays once until confirmed
# Spike loops from the transition table (row "X, cond 30 = anim ended, next X"; helper/anims, EXE).
LOOPS |= {'crouch', 'crawl', 'swim_idle', 'swim', 'jog'}   # jog: row 3 -> 3 (helper/movement)
LOOPS |= {'climb_idle', 'climb', 'climb_down'}   # rows 57 -> 57, 58 -> 58, 60 -> 60 (helper/moves)
LOOPS |= {'launched', 'ledge_hang'}               # rows 43 -> 43, 14 -> 14 (helper/react)
LOOPS |= {'pound_fall', 'hide'}                   # rows 23 -> 23, 50 -> 50 (helper/react)
LOOPS |= {'death_lie', 'death_water_lie'}         # rows 35 -> 35, 74 -> 74 (helper/death)
# entry-19 fidget banks: anims with a row to themselves (helper/react, core/anim_pick.lua FIDGET_BANKS)
LOOPS |= {'b19_0_01', 'b19_1_01', 'b19_2_01', 'idle_fidget_2', 'b19_6_02', 'b19_7_01'}

# helper/sling: Slingback Shooter set e8_4 (gadget 3, anims 128-135), GAME DATA entry 8 ranges +0x2BBB4, transition
# rows +0x2BBD4 (docs/slingback.md, core/swing.lua stepSling). 131 / 134 loop (rows 131 -> 131, 134 -> 134).
NAMES['spike'].update({'e8_4_00': 'sling_pull_start', 'e8_4_01': 'sling_pull', 'e8_4_02': 'sling_stretch',
                       'e8_4_03': 'sling_aim', 'e8_4_04': 'sling_fire', 'e8_4_05': 'sling_crouch_pull',
                       'e8_4_06': 'sling_crouch_aim', 'e8_4_07': 'sling_crouch_fire'})
LOOPS |= {'sling_aim', 'sling_crouch_aim'}

# helper/hoop: Super Hoop set e8_5 (gadget 4, anims 128-141), GAME DATA entry 8 ranges +0x2CBA0, transition rows
# +0x2CC10 (docs/hoop.md, core/hoop.lua). Rows from idle 0: cond 5 (right stick spinning) -> 140; cond 67 / 68 (stick
# within 30 deg of Spike's facing / of its back, 0x80064D7C / 0x80064DAC) -> 128 / 131; cond 59 / 58 (stick within
# 30 deg of his left / right side: cross > 0xDDB / < -0xDDB, 0x80064D4C / 0x80064D18) -> 134 / 137. Each is start
# (4 f) -> hold (1 f, loops while the direction holds) -> end (4 f) -> idle. 140 = spin (14 f loop), 141 = hoop run
# (4 f loop, motion 16) from walk / jog / run with cond 66 (hoop charged, 0x80065B54). left / right: GUESS on the side
# (the cross sign through the PSX -> GMod yaw mapping); check the poses by eye.
NAMES['spike'].update({'e8_5_00': 'hoop_fwd_start', 'e8_5_01': 'hoop_fwd', 'e8_5_02': 'hoop_fwd_end',
                       'e8_5_03': 'hoop_back_start', 'e8_5_04': 'hoop_back', 'e8_5_05': 'hoop_back_end',
                       'e8_5_06': 'hoop_left_start', 'e8_5_07': 'hoop_left', 'e8_5_08': 'hoop_left_end',
                       'e8_5_09': 'hoop_right_start', 'e8_5_10': 'hoop_right', 'e8_5_11': 'hoop_right_end',
                       'e8_5_12': 'hoop_spin', 'e8_5_13': 'hoop_run'})
LOOPS |= {'hoop_fwd', 'hoop_back', 'hoop_left', 'hoop_right', 'hoop_spin', 'hoop_run'}   # rows X -> X (cond 30)

# helper/flyer: Sky Flyer set e8_7 (gadget 6, anims 128-133), GAME DATA entry 8 ranges +0x2F5B8, transition rows
# +0x2F5E8 (docs/flyer.md, core/movement.lua flyer block). 128 spin standing (7 f, from idle 0 with cond 5 = right stick
# spinning), 129 spin walking (16 f, from jog 3), 130 spin running (10 f, from run 5), 131 take-off (5 f; cond 34 =
# fast spin from 128-130, or cond 5 in the air from 8 / 9 / 10 / 54, or cond 62 from the fall 36), 132 flying (20 f),
# 133 landing (11 f). Rows 128 / 129 / 130 / 132 -> themselves on cond 30 (loop).
NAMES['spike'].update({'e8_7_00': 'fly_spin', 'e8_7_01': 'fly_spin_walk', 'e8_7_02': 'fly_spin_run',
                       'e8_7_03': 'fly_takeoff', 'e8_7_04': 'fly', 'e8_7_05': 'fly_land'})
LOOPS |= {'fly_spin', 'fly_spin_walk', 'fly_spin_run', 'fly'}

# helper/moves2 (docs/moves2.md; EXE + GAME DATA rows): push 38 start (5 f, cond 21 from jog / run) -> 39 contact (1 f)
# -> 40 begin (10 f, a movable block, cond 22) -> 42 push (55 f loop, motion 11) or 41 push_wall (23 f loop, cond 23:
# an immovable wall); bars (Spike mode 6, 0x800681E4): 61 grab (20 f) -> 62 hang (loop) -> 64 move (17 f) -> 63 hang_2
# (loop) -> 65 move_2 (18 f) -> 62. 66 / 67 keep their names (wall bump 0x800668A0: 66 when the steep face is behind
# Spike, 67 the 28-frame recovery). Poses not checked on strip renders (names by the code path).
NAMES['spike'].update({'anim_38': 'push_start', 'anim_39': 'push_contact', 'anim_40': 'push_begin',
                       'anim_41': 'push_wall', 'anim_42': 'push',
                       'anim_61': 'bar_grab', 'anim_62': 'bar_hang', 'anim_63': 'bar_hang_2', 'anim_64': 'bar_move',
                       'anim_65': 'bar_move_2'})
LOOPS |= {'push_wall', 'push', 'bar_hang', 'bar_hang_2'}   # rows 41 -> 41, 42 -> 42, 62 -> 62, 63 -> 63

# helper/punch (begin): Magic Punch (docs/punch.md). Set e8_6 (gadget 5, anims 128-130), GAME DATA entry 8 ranges
# +0x2E1DC, transition rows +0x2E1F4: 128 punch (19 f, flags 0x03000806: turn 6, motion 8), 129 crouch punch (27 f,
# 0x83000036: class 8, turn 6), 130 recover (29 f, 0x13000006: class 1, turn 6; row 130:30 -> 130 loops). Main anims
# 1 / 4 / 7 / 11 / 12 / 13 / 20 = the "two-hand hold" family Spike uses while the punch (and the radar / RC car) is
# held: EXE 0x80067A1C on a gadget change (0x80065694: gadget 2, 5 or 7) maps 0 -> 1, 3 -> 4, 5 -> 7, 19 -> 20 and
# back; their rows (main table 0x8012A6CC) mirror 0 / 3 / 5 / 8 / 9 / 10 / 19 without the walk (no cond 55 row from
# 1). Range flags: 1 = 0 (0x13000003), 4 = 3, 7 = 5, 11-13 = 8-10, 20 = 19 (fossil_field_ram1.bin 0x8012A45C).
NAMES['spike'].update({'e8_6_00': 'punch', 'e8_6_01': 'punch_crouch', 'e8_6_02': 'punch_recover',
                       'anim_01': 'hold_idle', 'anim_04': 'hold_jog', 'anim_07': 'hold_run',
                       'anim_11': 'hold_jump_start', 'anim_12': 'hold_jump', 'anim_13': 'hold_fall',
                       'anim_20': 'hold_crawl'})
LOOPS |= {'punch_recover', 'hold_idle', 'hold_jog', 'hold_run', 'hold_fall', 'hold_crawl'}   # rows X:30 -> X
# helper/punch (end)
# [helper/victory] the stage-clear pose (docs/victory.md): game event 9 (0x8007B7EC) SetAnim(0x48) = anim 72, from scene
# request 0x13 (camera script "last_monkey_get" command 22 2, 0x8004BA40): the last monkey of a level and the race
# win. Range 1089..1163 (75 f, class 0xD), row 72 -> 72 on cond 30 (it replays until the request 0x14 idle, 83 ticks
# after it started). Strip render: fist pump, crouch, jump with the fist up, lands (GAME DATA, visual read).
NAMES['spike'].update({'anim_72': 'victory'})
LOOPS |= {'capture_struggle'}   # [helper/capture] EXE 0x8007BFA0: frame + 1 per tick, wrapped to the range
LOOPS |= {'victory'}   # row 72 -> 72 (GAME DATA +0x276CC)
NAMES['jake'] = NAMES['spike']   # helper/jake: Jake plays Spike's animations under the same sequence names

def loop_frames(frames):
    """Frames for a looping $sequence: the anim's own frames plus its first frame again at the end.

    Vanilla plays a range first..last one stored frame per tick and wraps last -> first on the next tick (Spike's run
    anim, motion type 4, EXE 0x80061E1C: +1 frame per tick, wrapped to the range; walk/jog the same at m/128 frames per
    tick, 0x80061DE0), so an n-frame loop lasts n ticks. A Source loop lasts (numframes - 1) / fps and its last frame
    is the cycle's end (shown as the start again): without the extra frame a 10-frame run cycle took 9 ticks (11 %
    too fast) and jumped from frame 9 straight to frame 0."""
    return list(frames) + [frames[0]] if frames else list(frames)

def monkey(d, hdrs):
    m = Model(d, hdr=hdrs[-1], anim=0, keyed=(0, 0)); t = (m.end + 3) & ~3
    if struct.unpack_from('<I', d, t)[0] == 0 and struct.unpack_from('<H', d, t + 4)[0] == 0: t += 4
    R = []
    while True:
        a, b, st, k = struct.unpack_from('<4H', d, t + 8 * len(R))
        if not (1 <= st <= 8 and (a <= b + 1 or b == 65535)): break
        R.append((a, b, st, k))
    assert len(R) == 150, len(R)
    nkeys = lambda rs: max((k + (b - a) // st + 2 for a, b, st, k in rs if a <= b and b != 65535), default=0)
    keys = t + 8 * len(R); stride = (m.nb + 2) * 4
    return dict(entry=None, hdrs=hdrs, tex=[5, 9],
                sets=[('anim', dict(anim=keys, keyed=(t, 45))),
                      ('alt', dict(anim=keys + nkeys(R[:45]) * stride, keyed=(t + 45 * 8, 105)))])

def char_cfg(disc, which):
    c = CHARACTERS[which]
    if isinstance(c, tuple):
        _, e, hdrs = c; d = disc.entry(e); cfg = monkey(d, hdrs); cfg['entry'] = e
        cfg['sets'].append(('capture', dict(CAPTURE_SET, adata=disc.entry(CAPTURE_ENTRY))))   # [helper/capture]
        tex = [5, 9] + [k for k in (e - 2, e - 1, e + 1) if disc.entry(k)[:4] in (b'\x10\0\0\0', b'\x10\0\1\0', b'\x10\0\2\0')]
        cfg['tex'] = tex; return cfg, d
    c = dict(c); c['sets'] = [(pre, dict(kw, adata=disc.entry(kw['adata'])) if isinstance(kw.get('adata'), int) else kw) for pre, kw in c['sets']]
    return c, disc.entry(c['entry'])

# Coplanar decals (Spike's eyes + mouth). Faces 11, 12 and 13 (FT4, tpage 0x0F, CLUT 0x3FBF) use exactly the same 4
# vertices as the skin quads 358, 228 and 359. The PSX puts both in one OT slot (same AVSZ4 depth; face drawer
# 0x800180B8 -> FT4 0x8001A598 / G4 0x80018604) and each packet goes to the slot's head (swl at 0x8001AAD8), so the face
# EARLIER in the list is drawn LAST, on top: the eye plate covers the skin. A z-buffer has no such rule (in GMod the skin
# won: "no eyes", user 2026-12-10). So every face of a coplanar group except the last one is moved out along the
# group's normal (the earliest the furthest): the PSX picture, without z-fighting.
DECAL_OFFSET = 0.5     # PSX units (0.125 GMod units at scale 0.25). CHOICE: invisible, well above depth precision.

def decal_offsets(m, vw):
    """{face index: {vertex: offset}} (PSX units, bind pose world) for the faces drawn over a coplanar face."""
    groups = {}
    for i, f in enumerate(m.faces): groups.setdefault(frozenset(f['idx']), []).append(i)
    rank = {i: len(g) - 1 - k for g in groups.values() if len(g) > 1 for k, i in enumerate(g) if k < len(g) - 1}
    def fnormal(f):
        ids = list(f['idx']); n = np.zeros(3)
        for t in ([0, 1, 2], [1, 3, 2])[:2 if len(ids) == 4 else 1]:
            a, b, c = (vw[ids[k]] for k in t); n -= np.cross(b - a, c - a)    # PSX clockwise -> outward, as vn
        return n / max(np.linalg.norm(n), 1e-9)
    vdir = {}
    for i in rank:   # shared corners of neighbouring decal faces get one direction, so the decal stays closed
        for k in m.faces[i]['idx']: vdir[k] = vdir.get(k, 0) + fnormal(m.faces[i])
    vdir = {k: v / max(np.linalg.norm(v), 1e-9) for k, v in vdir.items()}
    return {i: {k: vdir[k] * DECAL_OFFSET * r for k in m.faces[i]['idx']} for i, r in rank.items()}

# Spike's eye frames (EXE 0x80067AF0, every logic tick, from the main loop 0x8005C238). The face plate material is
# page 0x0F (VRAM 960,0) through CLUT 0x3FBF; texels u 0-63 / v 0-63 hold the eyes + mouth the plates show. The game
# picks frame n and queues a VRAM copy (SetDrawMove 0x8002B380 in 0x80067C08): RECT (0x3D0 + 16n, 0, 16, 64) ->
# (0x3C0, 0), i.e. texels u 64 + 64n are copied over u 0. n = 0 open (u 64 = the same texels as u 0), 1 half-closed
# (u 128), 2 closed (u 192). GMod shows frame n by moving the plates' texture u by (64 + 64n) / 256 (the material is
# used only by the 3 plates). core/eyes.lua has the timing.
EYES = {'spike': dict(tpage=0x0F, clut=0x3FBF, frame_u=(64, 128, 192), w=64, h=64)}

def eye_material(which):
    e = EYES.get(which)
    return e and f'{which}_p{e["tpage"]:04x}_c{e["clut"]:04x}'

def write_ref(m, name, path, mats, scale):
    def face_rgb(f):
        n = len(f['idx']); ids = f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]]
        return tuple(int(round(sum(m.pal[i % len(m.pal)][k] for i in ids) / len(ids))) for k in range(3))
    cols = sorted({face_rgb(f) for f in m.faces if not f['tex']}); assert len(cols) <= 256, len(cols)
    cell = {c: i for i, c in enumerate(cols)}
    sw = np.zeros((256, 256, 4), np.uint8)
    for c, i in cell.items(): sw[(i // 16) * 16:(i // 16) * 16 + 16, (i % 16) * 16:(i % 16) * 16 + 16] = (*c, 255)
    cname = os.path.splitext(os.path.basename(path))[0].replace('_ref', '') + '_colours'
    write_tga(os.path.join(os.path.dirname(path), 'materials', cname + '.tga'), sw)
    first = m.anim_frames(0)[0]; bind = m.local_from(*first); W = world(bind)      # bind pose = first frame of anim 0
    vw = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
    vn = np.zeros((m.nv, 3))
    for f in m.faces:
        ids = list(f['idx'])
        for t in ([0, 1, 2], [1, 3, 2])[:2 if len(ids) == 4 else 1]:
            a, b, c = (vw[ids[k]] for k in t); vn[[ids[k] for k in t]] += np.cross(b - a, c - a)
    vn /= -np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)   # PSX winding is clockwise: flip to outward
    ref = nodes(m, name) + smd_skeleton(m, bind, scale) + ['end', 'triangles']
    decal = decal_offsets(m, vw)
    def vline(k, u, v, off=None):
        p = C @ (vw[k] if off is None else vw[k] + off[k]) * scale; n = C @ vn[k]
        return f'{m.vbone[k]} {p[0]:.6f} {p[1]:.6f} {p[2]:.6f} {n[0]:.6f} {n[1]:.6f} {n[2]:.6f} {u:.6f} {v:.6f} 1 {m.vbone[k]} 1.0'
    for fi, f in enumerate(m.faces):
        ids = list(f['idx']); off = decal.get(fi)
        for t in [[0, 1, 2]] + ([[1, 3, 2]] if len(ids) == 4 else []):
            t = t[::-1]   # PSX clockwise -> SMD counter-clockwise
            if f['tex']:
                ref.append(mats[(f['tpage'], f['clut'])])
                for k in t: ref.append(vline(ids[k], (f['uv'][k][0] + 0.5) / 256, 1 - (f['uv'][k][1] + 0.5) / 256, off))
            else:
                ref.append(cname); ci = cell[face_rgb(f)]
                for k in t: ref.append(vline(ids[k], ((ci % 16) * 16 + 8) / 256, 1 - ((ci // 16) * 16 + 8) / 256, off))
    open(path, 'w').write('\n'.join(ref + ['end']) + '\n')

def export(disc_path, out, scale=0.25, fps=30, which='spike', prefix='spikegmod'):
    with open_disc(disc_path) as disc:
        check_disc(disc)
        return _export(disc, out, scale, fps, which, prefix)

# Monkey colour rows (EXE 0x80019BCC, docs/monkeys_study.md section 4): the draw adds (light state * 7 + type >> 6) to the
# CLUT row of every textured face, so the helmet lamp (CLUT 0x4E37) is blue / yellow / red by alert state (rows 0 / 7 /
# 14) and the pants (0x7337; 0x4837 on snow / suit) take one colour per monkey type (rows 0-6). Each distinct row image
# is written once as <material>_k<row> (the first row with that image; row 0 is the base material). spike_monkey.lua
# picks the row with SetSubMaterial.
CLUT_ROWS = 21
CLUT_ROW_CHARS = {'monkey', 'monkey_snow', 'monkey_suit'}

def write_clut_rows(vram, tpage, clut, folder, name):
    seen = [sample_page(vram, tpage, clut)]
    for k in range(1, CLUT_ROWS):
        img = sample_page(vram, tpage, clut + k * 0x40)
        if any(np.array_equal(img, o) for o in seen): continue
        seen.append(img); write_tga(os.path.join(folder, f'{name}_k{k}.tga'), img)

# Monkey eyes (helper/monkeyeyes). The monkey models have no eyes: the game draws them as a separate rigid model on
# the head after the body (monkey draw 0x80039ED4 -> 0x8003A2A0..0x8003A308; same in the other monkey draw at
# 0x8007C0F4): model = descriptor 0x800F4630 + 16 * EYE_BY_TYPE[type >> 6] (byte table 0x800AEBF8; type = monkey
# record +0x00), drawn by 0x80039E50 with the matrix its header names (u16 +4 = 6 = M[6] = bone 5, the head).
# Descriptors 0x800F4630.. are the items of the bundle G+0x204 = 0x80110788 = entry 8 +0xD788 (loader 0x80032A54;
# entry 8 sits at 0x80103000): items 0-4 = eyes plain, angry, sleepy, 3-D glasses, sunglasses. Not drawn when the
# level mode test 0x800339EC is true (G+0x122 in 3/6/8 or G+0x126 = 0x46) or at LOD 3 (+0xD5 = 3). Nothing changes
# them while a monkey lives (no blink: the table is read only at 0x8003A2EC and 0x8007C0F8).
# GMod: bodygroup "eyes", value = item index; spike_monkey picks it from the type (core/eyes.lua MONKEY_EYES).
# GUESS: snow / suit levels use the same bundle (entry 8 is Spike's own data, loaded in every level; not captured).
EYE_BUNDLE = 0xD788
EYE_ITEMS = 5
EYE_BODYGROUP = 'eyes'

def write_attached_smds(m, which, out, parts, scale):
    """Rigid parts on bones of m (bind pose = first frame of anim 0) as SMDs + one colour atlas. parts: [(name, rigid)].
    Returns the SMD file names."""
    first = m.anim_frames(0)[0]; bind = m.local_from(*first); W = world(bind)
    def face_rgb(f, pal):
        n = len(f['idx']); ids = f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]]
        return tuple(int(round(sum(pal[i % len(pal)][k] for i in ids) / len(ids))) for k in range(3))
    assert all(not f['tex'] for _, r in parts for f in r.faces), 'textured attached parts are not handled'
    cols = sorted({face_rgb(f, r.pal) for _, r in parts for f in r.faces}); assert len(cols) <= 256
    cell = {c: i for i, c in enumerate(cols)}
    sw = np.zeros((256, 256, 4), np.uint8)
    for c, i in cell.items(): sw[(i // 16) * 16:(i // 16) * 16 + 16, (i % 16) * 16:(i % 16) * 16 + 16] = (*c, 255)
    cname = f'{which}_eyes_colours'
    write_tga(os.path.join(out, 'materials', cname + '.tga'), sw)
    names = []
    for name, r in parts:
        bone = r.b - 1                     # header +4 = matrix index; M[i + 1] = bone i
        R, t = W[bone]; vw = np.array([R @ v + t for v in r.v])
        vn = np.zeros((r.nv, 3))
        for f in r.faces:
            ids = list(f['idx'])
            for tt in ([0, 1, 2], [1, 3, 2])[:2 if len(ids) == 4 else 1]:
                a, b, c = (vw[ids[k]] for k in tt); vn[[ids[k] for k in tt]] += np.cross(b - a, c - a)
        vn /= -np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)
        L = nodes(m, which) + smd_skeleton(m, bind, scale) + ['end', 'triangles']
        for f in r.faces:
            ids = list(f['idx']); ci = cell[face_rgb(f, r.pal)]
            u, v = ((ci % 16) * 16 + 8) / 256, 1 - ((ci // 16) * 16 + 8) / 256
            for tt in [[0, 1, 2]] + ([[1, 3, 2]] if len(ids) == 4 else []):
                L.append(cname)
                for k in tt[::-1]:
                    p = C @ vw[ids[k]] * scale; n = C @ vn[ids[k]]
                    L.append(f'{bone} {p[0]:.6f} {p[1]:.6f} {p[2]:.6f} {n[0]:.6f} {n[1]:.6f} {n[2]:.6f} {u:.6f} {v:.6f} 1 {bone} 1.0')
        fn = f'{name}.smd'; open(os.path.join(out, fn), 'w').write('\n'.join(L + ['end']) + '\n'); names.append(fn)
    return names

def monkey_eye_parts(disc):
    from builder.rigid import RigidModel, bundle
    d8 = disc.entry(8)
    return [(f'eyes_{i}', RigidModel(d8, o)) for i, o in enumerate(bundle(d8, EYE_BUNDLE)[:EYE_ITEMS])]

def set_models(disc, cfg, d):
    """[(set prefix, model)] for a character config (char_cfg). With cfg['mesh'] = (entry, header) the sets drive that
    mesh (RigOn; extra bones = Jake's hair pose)."""
    sets = [(pre, Model(d, hdr=cfg['hdrs'][0], **kw)) for pre, kw in cfg['sets']]
    if 'mesh' in cfg:
        from builder import jake as J
        e, o = cfg['mesh']; mesh = Model(disc.entry(e), hdr=o, anim=0, keyed=(0, 0)); extra = J.hair_angles(disc)
        sets = [(pre, RigOn(mesh, m, extra)) for pre, m in sets]
    return sets

def _export(disc, out, scale, fps, which, prefix):
    cfg, d = char_cfg(disc, which)
    os.makedirs(os.path.join(out, 'anims'), exist_ok=True); os.makedirs(os.path.join(out, 'materials'), exist_ok=True)
    vram = np.zeros((512, 1024), np.uint16)
    for e in cfg['tex']: tim_stream(disc.entry(e), vram)
    sets = set_models(disc, cfg, d)
    m = sets[0][1]; mats = {}
    # LOD0 only. The disc's lower LODs (hdrs[1:]) use other materials (their own colour swatches, LOD2 another texture
    # page), and studiomdl drops every LOD face whose material is not used by LOD0: in game LOD1 was legs + helmet and
    # LOD2 empty (GLITCHES s2; measured on the compiled .vvd: 948 / 100 / 0 vertices). The models are ~240 faces, so
    # there is nothing to gain from LODs. hdrs[1:] stay in CHARACTERS: monkey() finds the anim tables after the last one.
    for f in m.faces:
        if f['tex'] and (f['tpage'], f['clut']) not in mats:
            nm = f'{which}_p{f["tpage"]:04x}_c{f["clut"]:04x}'; mats[(f['tpage'], f['clut'])] = nm
            write_tga(os.path.join(out, 'materials', nm + '.tga'), sample_page(vram, f['tpage'], f['clut']))
    if which in CLUT_ROW_CHARS:
        for (tp, cl), nm in mats.items(): write_clut_rows(vram, tp, cl, os.path.join(out, 'materials'), nm)
    refs = [f'{which}_ref.smd']
    write_ref(m, which, os.path.join(out, refs[0]), mats, scale)
    seqs = []; n_anims = 0
    for pre, sm in sets:
        for ai, r in enumerate(sm.ranges):
            if sm.keyed is not None and (r[1] < r[0] or r[1] == 65535): continue
            frames = sm.anim_frames(ai)
            nm = f'{pre}_{ai:02d}'
            seqname = NAMES.get(which, {}).get(nm, nm)
            if seqname in LOOPS: frames = loop_frames(frames)
            L = nodes(sm, which) + ['skeleton']
            for k, (root, ang) in enumerate(frames):
                L.append(f'time {k}'); L += smd_skeleton(sm, sm.local_from(root, ang), scale)[2:]
            open(os.path.join(out, 'anims', nm + '.smd'), 'w').write('\n'.join(L + ['end']) + '\n')
            seqs.append(f'$sequence "{NAMES.get(which, {}).get(nm, nm)}" "anims/{nm}.smd" fps {fps}' + (' loop' if NAMES.get(which, {}).get(nm, nm) in LOOPS else '')); n_anims += 1
    qc = [f'$modelname "{prefix}/{which}.mdl"', f'$cdmaterials "models/{prefix}/"', f'$body "body" "{refs[0]}"', '$surfaceprop "flesh"']
    if which in CLUT_ROW_CHARS:   # monkeys: the eyes the game draws on the head (EYE_BUNDLE above)
        eyes = write_attached_smds(m, which, out, monkey_eye_parts(disc), scale)
        qc += [f'$bodygroup "{EYE_BODYGROUP}"', '{'] + [f'\tstudio "{fn}"' for fn in eyes] + ['}']
    qc += [f'$sequence "ref" "{refs[0]}"'] + seqs
    open(os.path.join(out, f'{which}.qc'), 'w').write('\n'.join(qc) + '\n')
    print(f'{which}: {m.nv} verts, {m.nf} faces, {m.nb} bones, {n_anims} anims, {len(mats)} textures -> {out}')
    return sets

if __name__ == '__main__':
    ap = argparse.ArgumentParser(); ap.add_argument('disc'); ap.add_argument('out')
    ap.add_argument('--char', default='spike', choices=sorted(CHARACTERS))
    ap.add_argument('--scale', type=float, default=0.25); ap.add_argument('--fps', type=float, default=30)
    a = ap.parse_args()
    try: export(a.disc, a.out, a.scale, a.fps, a.char)
    except WrongDisc as e: print(e.message, file=sys.stderr); sys.exit(2)
