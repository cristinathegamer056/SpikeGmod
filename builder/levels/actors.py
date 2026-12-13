"""Level actors of the ".ZED" table (Stadium Attack's swinging spike balls and lava fireballs; docs/stadium.md
"Spike balls", "Lava fireballs").

Everything here is read from the player's own disc at build time; nothing decoded goes into the repo.

GAME DATA (entry 288 = Stadium Attack's level piece, loaded at 0x80154000):
  +0x4CC offset table word 5 = 0x1FB94 -> the ".ZED" actor table (EXE 0x800506DC checks the magic; G+0x8244 holds its
  address). Header: u32 '.ZED', u16 count, u16 ?, u32 records offset (0x10), u32 data offset (0x130). Records (32 B,
  EXE create 0x800508B8): u8 type (+0x7E), s16 x, y, z (+0x24 / +0x28 / +0x2C as s32), u16 p8 (+0xA4), u16 pA
  (+0xA6), u16 -1, u16 -1, u32 0x14000000, u32 0, u32 offA (model header, from the table start), u32 offB (channel-list
  animation, builder/jake.py ChanAnim). Stadium Attack: 9 records, types 0x2F x 4 (lava fireballs, end of
  this file), 0x5C x 3, 0x59 x 2.
Spike balls (types 0x5C / 0x59; per-type update table 0x800AF350 -> 0x80054B38 -> for stage 7 / 14 the race overlay's
handler 0x8013D770; DAT 425 at 0x8013D000):
  - model: 5 bones / 168 verts / 95 faces (offA 0x3A4 and 0x23C8 hold byte-identical copies): bone 0 the post (a
    double cone 420 tall), bone 1 the chain (along +x, 63..703), bones 3 / 4 the ball (spikes + body, r ~170), at 784
    from the post. Textures tpage 0x2E, CLUTs 0x3638 / 0x3678 (DAT 287). One 100-frame animation (frames 0..99): the
    chain and ball go once round the post (+x toward +z, PSX) with a small bob; identical in both copies.
  - EXE 0x8013D7D0: position y = record y - 215 (MEASURED -2263 for y -2048); 0x8013D7FC: types 0x59..0x5B play the
    animation backwards (flag 0x80000; frame - 2 then the common + 1 = -1 per tick, wrapped in 0..99, 0x8013D8DC).
  - EXE 0x8013D930..0x8013DA38: each tick an attack sphere (kind 6, 0x80058220 -> 0x8005813C), r 120, damage word 1,
    knock code 0x203, at (x + 797 cos a, y, z + 797 sin a), a = 4096 * frame / 100 + 0x5FA (cos 0x8002FC20, sin
    0x8002FB50); a shadow (0x8001F604, size 100) under it. Registered only while Spike is within r + 512 of it
    (0x8005654C -> 0x800570F4).
  - EXE 0x8013D880..0x8013D8C0: every 23 ticks (+0xC9 count, reset 22 by 0x8005588C(obj, 0x16)) PlaySe 0x81 at the
    object when Spike is within 0x400 (x / z) of the post.
  - MEASURED (research copy, spikes_log.json, 167 samples): all 0x5C objects show the same frame, all 0x59 the same
    frame, and frame(0x59) = (47 - frame(0x5C)) mod 100 at every sample.
"""
import math, os, struct

import numpy as np

ZED_MAGIC = b'.ZED'
STADIUM_ZED = 0x1FB94          # GAME DATA: entry 288 +0x4CC word 5
ZED_TABLES = {'ae_stadium_attack': STADIUM_ZED}   # level -> .ZED table offset in its level piece
BALL_TYPES = {0x5C: 1, 0x59: -1}          # type -> animation direction (EXE 0x8013D7FC: 0x59..0x5B backwards)
BALL_Y_LIFT = 215              # EXE 0x8013D7D0: y = record y - 0xD7 (PSX y is down)
FRAMES = 100                   # GAME DATA: the range list (0, 99)
PHASE_SUM = 47                 # MEASURED: frame(0x59) = (47 - frame(0x5C)) mod 100 (EXE init: 0 and (0+99)>>1 = 49)
HIT_RADIUS = 797               # EXE 0x8013D9B0: 797 * cos / sin >> 12
HIT_PHASE = 0x5FA              # EXE 0x8013D988
ATTACK_R = 120                 # EXE 0x8013D9DC: attack sphere radius
ATTACK_DAMAGE = 1              # EXE 0x8013D9EC: +0x24 = 1 (Damage(1); MEASURED HP 5 -> 4 by the conductor, once)
ATTACK_KNOCK = 0x203           # EXE 0x8013D9F4: +0x26 = knock code 0x203 (table 0x800B0250[3] = 56 PSX/tick, 568)
SOUND_ID = 0x81                # EXE 0x8013D8BC: PlaySe 129 (3-D, at the object)
SOUND_TICKS = 23               # EXE 0x8013D880..0x8013D8A0: +0xC9 counts 22..0, MEASURED 23-tick period
SOUND_RANGE = 0x400            # EXE 0x8013D8AC: 0x800570F4(x, z, 0x400)
MODEL_NAME = 'spikeball'
COMMON_TEX = 4                 # GAME DATA: the ball's page (VRAM 896,0, u 192..255 v 96..127) and its CLUT rows 216 /
                               # 217 are in TIM stream entry 4, not in the level's 287 (GUESS: 4 stays loaded from boot)


def read_zed(d, off=STADIUM_ZED):
    """[{type, pos (x, y, z PSX), p8, pA, offA, offB (absolute offsets in d)}] of the .ZED table at off."""
    if d[off:off + 4] != ZED_MAGIC: raise ValueError('no .ZED table at 0x%X' % off)
    n = struct.unpack_from('<H', d, off + 4)[0]
    first = struct.unpack_from('<I', d, off + 8)[0]
    out = []
    for i in range(n):
        o = off + first + 32 * i
        t, x, y, z, p8, pa = struct.unpack_from('<H3h2H', d, o)
        offa, offb = struct.unpack_from('<2I', d, o + 24)
        out.append(dict(type=t & 0xFF, pos=(x, y, z), p8=p8, pA=pa, offA=off + offa, offB=off + offb))
    return out


def ball_records(d, off=STADIUM_ZED):
    return [r for r in read_zed(d, off) if r['type'] in BALL_TYPES]


def start_frame(kind):
    """Frame shown when the forward (0x5C) objects show frame 0 (MEASURED relation, PHASE_SUM)."""
    return 0 if BALL_TYPES[kind] > 0 else PHASE_SUM % FRAMES


def hit_offset(frame):
    """(dx, dz) PSX of the attack sphere from the post at this frame (EXE 0x8013D930..0x8013DA2C, exact integers)."""
    t = (frame << 12) // FRAMES                 # (frame - first) << 12 / (last - first + 1)
    a = (t + HIT_PHASE) & 4095
    c = int(round(4096 * math.cos(a * 2 * math.pi / 4096)))
    s = int(round(4096 * math.sin(a * 2 * math.pi / 4096)))
    return (HIT_RADIUS * c) >> 12, (HIT_RADIUS * s) >> 12


def _g(x, y, z): return dict(x=x / 4, y=z / 4, z=-y / 4)      # PSX -> GMod (chunks.gm)


def level_balls(d, model_path, off=STADIUM_ZED):
    """The level data file's `spikeballs` list (GMod units; docs/stadium.md "Spike balls")."""
    out = []
    for r in ball_records(d, off):
        x, y, z = r['pos']
        out.append(dict(pos=_g(x, y - BALL_Y_LIFT, z), dir=BALL_TYPES[r['type']], frame0=start_frame(r['type']),
                        type=r['type'], model=model_path))
    return out


# ---------------------------------------------------------------- the model (SMD + QC; compiled by the caller)
def ball_model(d, rec):
    from builder import apeexport as A
    from builder.jake import ChanAnim
    m = A.Model(d, hdr=rec['offA'], anim=0, keyed=(0, 0))
    ca = ChanAnim(d, rec['offB'])
    return m, ca


def _psx_rgb(m, f):
    n = len(f['idx']); ids = f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]]
    return tuple(int(round(sum(m.pal[i % len(m.pal)][k] for i in ids) / len(ids))) for k in range(3))


def write_ball_source(d, vram, out, map_name, scale=0.25, off=STADIUM_ZED):
    """SMDs, TGAs and the QC of the spike ball (first ball record's model). -> qc path.
    Model space: the SMD frame of apeexport (PSX x, y, z -> x, z, -y). The animation = the 100 frames + frame 0 again
    (apeexport.loop_frames: a Source loop of n + 1 frames lasts n ticks at 30 fps)."""
    from builder import apeexport as A
    rec = ball_records(d, off)[0]
    m, ca = ball_model(d, rec)
    os.makedirs(os.path.join(out, 'materials'), exist_ok=True)
    mats = {}
    for f in m.faces:
        if f['tex'] and (f['tpage'], f['clut']) not in mats:
            nm = '%s_p%04x_c%04x' % (MODEL_NAME, f['tpage'], f['clut']); mats[(f['tpage'], f['clut'])] = nm
            A.write_tga(os.path.join(out, 'materials', nm + '.tga'), A.sample_page(vram, f['tpage'], f['clut']))
    cols = sorted({_psx_rgb(m, f) for f in m.faces if not f['tex']})
    cname = MODEL_NAME + '_colours'
    if cols:
        assert len(cols) <= 16, len(cols)
        sw = np.zeros((16, 256, 4), np.uint8)
        for i, c in enumerate(cols): sw[:, 16 * i:16 * i + 16] = (*c, 255)
        A.write_tga(os.path.join(out, 'materials', cname + '.tga'), sw)
    names = ['%s_b%d' % (MODEL_NAME, i) for i in range(m.nb)]
    node = ['version 1', 'nodes'] + ['%d "%s" %d' % (i, names[i], b[5] - 1) for i, b in enumerate(m.bones)] + ['end']
    bind = ca.local(m, 0); W = A.world(bind)
    vw = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
    vn = np.zeros((m.nv, 3))
    for f in m.faces:
        ids = list(f['idx'])
        for t in ([0, 1, 2], [1, 3, 2])[:2 if len(ids) == 4 else 1]:
            a, b, c = (vw[ids[k]] for k in t); vn[[ids[k] for k in t]] += np.cross(b - a, c - a)
    vn /= -np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)
    ref = node + A.smd_skeleton(m, bind, scale) + ['end', 'triangles']
    for f in m.faces:
        ids = list(f['idx'])
        for t in [[0, 1, 2]] + ([[1, 3, 2]] if len(ids) == 4 else []):
            for k in [None] + t[::-1]:
                if k is None:
                    ref.append(mats[(f['tpage'], f['clut'])] if f['tex'] else cname); continue
                if f['tex']: u, v = (f['uv'][k][0] + 0.5) / 256, 1 - (f['uv'][k][1] + 0.5) / 256
                else:
                    ci = cols.index(_psx_rgb(m, f)); u, v = (16 * ci + 8) / 256, 0.5
                p = A.C @ vw[ids[k]] * scale; n = A.C @ vn[ids[k]]
                bi = m.vbone[ids[k]]
                ref.append('%d %.6f %.6f %.6f %.6f %.6f %.6f %.6f %.6f 1 %d 1.0' % (bi, *p, *n, u, v, bi))
    ref.append('end')
    with open(os.path.join(out, MODEL_NAME + '_ref.smd'), 'w', newline='\n') as fh: fh.write('\n'.join(ref) + '\n')
    frames = list(range(ca.nframes)) + [0]                   # loop_frames: frame 0 again at the end
    L = node + ['skeleton']
    for k, fr in enumerate(frames):
        L.append('time %d' % k); L += A.smd_skeleton(m, ca.local(m, fr), scale)[2:]
    L.append('end')
    with open(os.path.join(out, MODEL_NAME + '_spin.smd'), 'w', newline='\n') as fh: fh.write('\n'.join(L) + '\n')
    qc = ['$modelname "ae/%s/%s.mdl"' % (map_name, MODEL_NAME), '$cdmaterials "ae/%s/"' % map_name,
          '$surfaceprop "metal"', '$body "body" "%s_ref.smd"' % MODEL_NAME,
          '$sequence "spin" "%s_spin.smd" fps 30 loop' % MODEL_NAME,
          '$sequence "ref" "%s_ref.smd"' % MODEL_NAME]       # the bind pose: lets the tests read studiomdl's turn
    qcp = os.path.join(out, MODEL_NAME + '.qc')
    with open(qcp, 'w', newline='\n') as fh: fh.write('\n'.join(qc) + '\n')
    return qcp, sorted(mats.values()) + ([cname] if cols else [])


def level_vram(disc, cfg):
    """The level's VRAM as read_level builds it (TIM streams + the load-time copies; leveldata.read_level)."""
    from builder.apeexport import tim_stream
    from builder.levels.leveldata import block_list, texanim_init_copies
    d = disc.entry(cfg['entry'])
    vram = np.zeros((512, 1024), np.uint16)
    for e in (COMMON_TEX,) + tuple(cfg['tex']): tim_stream(disc.entry(e), vram)
    ta = block_list(d, cfg['block'], 0x20)
    for x, y, w, h, bx, by in (texanim_init_copies(d, ta) if ta is not None else []):
        vram[by:by + h, bx:bx + w] = vram[y:y + h, x:x + w].copy()
    return d, vram


def export_balls(disc, name, game_dir, studiomdl, work, tex_style='vanilla'):
    """Compile the spike ball into game_dir/models/ae/<name>/ and its materials into game_dir/materials/ae/<name>/.
    Returns the level data list (level_balls) or [] when the level has no ball actors."""
    from builder.levels.leveldata import LEVELS
    from builder.compile import compile_qc
    from builder import vtf
    from builder.build import read_tga
    if name not in ZED_TABLES: return []
    d, vram = level_vram(disc, LEVELS[name])
    if not ball_records(d, ZED_TABLES[name]): return []
    src = os.path.join(work, 'spikeball_src')
    qcp, mats = write_ball_source(d, vram, src, name, off=ZED_TABLES[name])
    built = compile_qc(qcp, studiomdl, os.path.join(work, 'spikeball_mdl'))
    mdl_dst = os.path.join(game_dir, 'models', 'ae', name)
    os.makedirs(mdl_dst, exist_ok=True)
    for f in os.listdir(built):
        if f.startswith(MODEL_NAME + '.'):
            with open(os.path.join(built, f), 'rb') as a, open(os.path.join(mdl_dst, f), 'wb') as b: b.write(a.read())
    mat_dst = os.path.join(game_dir, 'materials', 'ae', name)
    os.makedirs(mat_dst, exist_ok=True)
    for m in mats:
        rgba = read_tga(os.path.join(src, 'materials', m + '.tga'))
        vtf.write_vtf(os.path.join(mat_dst, m + '.vtf'), rgba, tex_style)
        vtf.write_vmt(os.path.join(mat_dst, m + '.vmt'), 'ae/%s/%s' % (name, m), bool((rgba[..., 3] == 0).any()))
    return level_balls(d, 'models/ae/%s/%s.mdl' % (name, MODEL_NAME), ZED_TABLES[name])


# ================================================================ lava fireballs (type 0x2F; docs/stadium.md "Lava fireballs")
# EXE = overlay 425 handler 0x8013DAEC (per-type table 0x800AF350 -> 0x80054C5C -> stage 7 / 14) + the EXE helpers
# named below; MEASURED = research copy (helper/stadium-fireballs, wt/stadium-fireballs-scratch/flog.py, hitprobe2.py).
#   init (once, +0xE0 bit 3): +0x44 = 100, +0x46 = 1, +0x48 = 0x201, +0x4A = 0x8202, +0xA0 = 50, +0xB0 = 0x5B;
#     0x80056CE0(obj, 100) = a random point at r 100 round the record (x + r rsin a, record y, z + r rcos a; a = rng
#     0x800AE8F0 high byte * 4096 / 255); vy (+0x96) = -120 - (5 * (rng 0x800AE8F2 high byte) >> 5) = -120..-159;
#     y += 100 (PSX y down: under the lava).
#   each tick: vy += 4, pos += velocity (0x800554F0; +0x94 / +0x98 stay 0: straight up and down). Unless +0xE0 bit 2
#     (= not on screen, 0x80051574: RotTransPers outside x -100..484 / y -100..340): attack sphere r 100 at the ball
#     (0x80058220: kind 6, words 0x201 / 0x8202), particle scripts 0xC8 twice and 0xC9 when (rng >> 8) & 7 == 0
#     (0x800696EC, table 0x8013DF28 in the overlay). Then +0xC9 > 0: -1; else if y > record y: splash (0x80070284 x 2
#     at the record height, 16 x script 0xCA), 0x80056CE0(obj, 300), new vy, +0xC9 = 30, and PlaySe 0x94 then 0x43 3-D
#     at the ball when Spike is within 0xA00 (circle on x / z, 0x800570F4) of it (0x8013DAA0).
#   MEASURED (410 samples, 4 balls, 12 launches): y = y0 + n vy0 + 2 n (n + 1) exactly, +0xC9 = 30 - n, launch points
#     on the r 300 circle, vy0 in -120..-155 seen.
FIREBALL_TYPE = 0x2F
FB_MODEL = 'fireball'
FB_START_DROP = 100            # EXE 0x8013DB98: y = record y + 100 at init
FB_START_R = 100               # EXE 0x8013DB18 / 0x8013DB44: 0x80056CE0(obj, 100) at init
FB_LAUNCH_R = 300              # EXE 0x8013DD40: 0x80056CE0(obj, 300) at every relaunch
FB_VY_BASE = -120              # EXE 0x8013DB7C / 0x8013DD88
FB_GRAVITY = 4                 # EXE 0x8013DBB8: +0x96 += 4 per tick
FB_REARM = 30                  # EXE 0x8013DD54: 0x8005588C(obj, 30): no relaunch test for 30 ticks
FB_ATTACK_R = 100              # EXE 0x8013DC20 (a1 = 0x64)
FB_DAMAGE_WORD = 0x201         # EXE 0x8013DB2C (+0x48): Damage(word & 0xF = 1); high byte 0x200 = the burn hit
FB_KNOCK_WORD = 0x8202         # EXE 0x8013DB34 (+0x4A); the contact handler uses & 0x3FFF = 0x202 = knock row 2
FB_SOUNDS = (0x94, 0x43)       # EXE 0x8013DD98 / 0x8013DDA4: PlaySe 148 then 67, 3-D at the ball, at a relaunch
FB_SOUND_RANGE = 0xA00         # EXE 0x8013DAC4: 0x800570F4(x, z, 0xA00) = dx^2 + dz^2 < 0xA00^2


def fireball_records(d, off=STADIUM_ZED):
    return [r for r in read_zed(d, off) if r['type'] == FIREBALL_TYPE]


def level_fireballs(d, model_path, off=STADIUM_ZED):
    """The level data file's `fireballs` list (GMod units; lua/spikegmod/levels/fireballs.lua): the record = the
    centre of the launch circle at the lava floor height (record y, PSX -3072 in Stadium Attack)."""
    return [dict(pos=_g(*r['pos']), type=r['type'], model=model_path) for r in fireball_records(d, off)]


def gouraud_atlas(m, cell=32, size=256):
    """Untextured Gouraud faces -> (RGBA atlas, per-face corner UVs). Each face gets its own cell, painted with the
    PSX colour interpolation (triangle 0-1-2 linear; a quad = triangles 0-1-2 and 1-3-2, as the GPU draws it).
    Corner layout of a cell: v0 (0, 0), v1 (1, 0), v2 (0, 1), v3 (1, 1)."""
    per = size // cell
    assert len(m.faces) <= per * per, len(m.faces)
    img = np.zeros((size, size, 4), np.uint8)
    uvs = []
    s = (np.arange(cell) + 0.5) / cell
    U, V = np.meshgrid(s, s)                              # U along x (to v1), V along y (to v2)
    for fi, f in enumerate(m.faces):
        n = len(f['idx'])
        ids = f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]] * n
        c = [np.array(m.pal[i % len(m.pal)], float) for i in ids]
        if n == 3:
            col = c[0][None, None] * (1 - U - V)[..., None] + c[1] * U[..., None] + c[2] * V[..., None]
        else:   # upper-left half: triangle (0, 1, 2); lower-right half: triangle (1, 3, 2)
            lo = (U + V) <= 1
            a = c[0][None, None] * (1 - U - V)[..., None] + c[1] * U[..., None] + c[2] * V[..., None]
            b = c[3][None, None] * (U + V - 1)[..., None] + c[1] * (1 - V)[..., None] + c[2] * (1 - U)[..., None]
            col = np.where(lo[..., None], a, b)
        gx, gy = (fi % per) * cell, (fi // per) * cell
        img[gy:gy + cell, gx:gx + cell, :3] = np.clip(np.round(col), 0, 255).astype(np.uint8)
        img[gy:gy + cell, gx:gx + cell, 3] = 255
        k = 0.5 / cell                                    # keep the UVs half a texel inside the cell
        corners = [(0, 0), (1, 0), (0, 1), (1, 1)][:n]
        uvs.append([((gx + cell * (k + (1 - 2 * k) * cu)) / size, (gy + cell * (k + (1 - 2 * k) * cv)) / size)
                    for cu, cv in corners])
    return img, uvs


def write_fireball_source(d, out, map_name, scale=0.25, off=STADIUM_ZED):
    """SMD + TGA + QC of the fireball (one bone, no animation: the record's channel list holds one still pose).
    Untextured Gouraud faces -> a colour atlas (gouraud_atlas). -> (qc path, [material names])."""
    from builder import apeexport as A
    rec = fireball_records(d, off)[0]
    m, ca = ball_model(d, rec)
    os.makedirs(os.path.join(out, 'materials'), exist_ok=True)
    atlas, uvs = gouraud_atlas(m)
    mat = FB_MODEL + '_colours'
    A.write_tga(os.path.join(out, 'materials', mat + '.tga'), atlas)
    names = ['%s_b%d' % (FB_MODEL, i) for i in range(m.nb)]
    node = ['version 1', 'nodes'] + ['%d "%s" %d' % (i, names[i], b[5] - 1) for i, b in enumerate(m.bones)] + ['end']
    bind = ca.local(m, 0); W = A.world(bind)
    vw = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
    ref = node + A.smd_skeleton(m, bind, scale) + ['end', 'triangles']
    for f, uv in zip(m.faces, uvs):
        ids = list(f['idx'])
        for t in [[0, 1, 2]] + ([[1, 3, 2]] if len(ids) == 4 else []):
            a, b, c = (vw[ids[k]] for k in t)
            nrm = -np.cross(b - a, c - a); nrm /= max(np.linalg.norm(nrm), 1e-9)    # flat normal (as the ball's sign)
            ref.append(mat)
            for k in t[::-1]:
                p = A.C @ vw[ids[k]] * scale; n = A.C @ nrm
                u, v = uv[k]
                ref.append('%d %.6f %.6f %.6f %.6f %.6f %.6f %.6f %.6f 1 %d 1.0'
                           % (m.vbone[ids[k]], *p, *n, u, 1 - v, m.vbone[ids[k]]))
    ref.append('end')
    with open(os.path.join(out, FB_MODEL + '_ref.smd'), 'w', newline='\n') as fh: fh.write('\n'.join(ref) + '\n')
    qc = ['$modelname "ae/%s/%s.mdl"' % (map_name, FB_MODEL), '$cdmaterials "ae/%s/"' % map_name,
          '$surfaceprop "rock"', '$body "body" "%s_ref.smd"' % FB_MODEL,
          '$sequence "ref" "%s_ref.smd"' % FB_MODEL]
    qcp = os.path.join(out, FB_MODEL + '.qc')
    with open(qcp, 'w', newline='\n') as fh: fh.write('\n'.join(qc) + '\n')
    return qcp, [mat]


def write_unlit_vmt(path, texture):
    """UnlitGeneric: the PSX draws these Gouraud colours as they are (GUESS: no scene lighting on the fireball)."""
    with open(path, 'w', newline='\n') as fh:
        fh.write('"UnlitGeneric"\n{\n\t"$basetexture" "%s"\n\t"$model" "1"\n}\n' % texture)


def export_fireballs(disc, name, game_dir, studiomdl, work, tex_style='vanilla'):
    """Compile the fireball into game_dir/models/ae/<name>/ (+ its material). -> level_fireballs list, or []."""
    from builder.levels.leveldata import LEVELS
    from builder.compile import compile_qc
    from builder import vtf
    from builder.build import read_tga
    if name not in ZED_TABLES: return []
    d = disc.entry(LEVELS[name]['entry'])
    if not fireball_records(d, ZED_TABLES[name]): return []
    src = os.path.join(work, 'fireball_src')
    qcp, mats = write_fireball_source(d, src, name, off=ZED_TABLES[name])
    built = compile_qc(qcp, studiomdl, os.path.join(work, 'fireball_mdl'))
    mdl_dst = os.path.join(game_dir, 'models', 'ae', name)
    os.makedirs(mdl_dst, exist_ok=True)
    for f in os.listdir(built):
        if f.startswith(FB_MODEL + '.'):
            with open(os.path.join(built, f), 'rb') as a, open(os.path.join(mdl_dst, f), 'wb') as b: b.write(a.read())
    mat_dst = os.path.join(game_dir, 'materials', 'ae', name)
    os.makedirs(mat_dst, exist_ok=True)
    for m in mats:
        rgba = read_tga(os.path.join(src, 'materials', m + '.tga'))
        vtf.write_vtf(os.path.join(mat_dst, m + '.vtf'), rgba, tex_style)
        write_unlit_vmt(os.path.join(mat_dst, m + '.vmt'), 'ae/%s/%s' % (name, m))
    return level_fireballs(d, 'models/ae/%s/%s.mdl' % (name, FB_MODEL), ZED_TABLES[name])
