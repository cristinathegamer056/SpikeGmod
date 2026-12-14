"""Spike's Stun Club and Monkey Net, decoded from the user's own disc (entry 8), as static props.

Measured 2026-12-09 in the research copy (research/NOTES.md "Gadget models: DECODED"):
- Held-gadget draw: switch at 0x80063CC4 on byte 0x800EC2D2 (0 = club -> 0x8009A800, 1 = net -> 0x80098FEC).
- Club: handle = rigid item 0 of entry 8 block 0x34B0 (header +0x3504, descriptor 0x800EC060), drawn with Spike's
  matrix M[15] = bone 14 (0x800E9E40), i.e. it sits in the hand frame unchanged. Glowing blade = item 9 (header
  +0x5EF8, descriptor 0x800EC0F0) drawn with M[15] * [diag(1, s, 1) | (16, 74, -8)] (0x8009ABF4); s = 0x800/4096 at
  rest (0x800F5148 = 0), measured on the hit matrix 0x800F5124: diag(1, 0.5, 1), t = (15.4, 74.5, -8.6).
- Net: skeletal model at entry 8 +0x82F8 (object 0x800E07D0; zeroing its vertices hides the held net, zeroing the
  rigid copy item 1 does not). Bone 0 = the handle, drawn with Spike's M[15] (copied by 0x80099134). Bones 1 and 2
  (the bag) = hand * [Rz(180 deg) | (24, 184, 0)] and that * [I | (96, 0, 0)] (0x800991A8.., rotation vector at
  0x800A6838), plus a sway term from the hand's motion (0x800F5188..C; net_sway.mdl + core/net_sway.lua, docs/netsway.md). Measured by write
  trace of the net's matrices relative to M[15]: t = (22..24, 181..185, 0), rotation Rz(180 + about 13 deg of sway).
  The rigid item 1 (the gadget menu's net) equals this rest pose within 8 PSX units: a second check.
Coordinates are Spike's hand bone (spike_b14) frame, so in Garry's Mod the gadget is drawn at that bone's position
and angles with no extra offset (see gadget_draw.lua).
"""
import math, os, struct
import numpy as np
from builder.apeexport import C, Model, rz, sample_page, tim_stream, write_tga
from builder.rigid import BLOCKS, RigidModel, bundle

ENTRY = 8
BLADE_SCALE = 0x800 / 4096          # measured: 0x800F5148 = 0 at rest, a2 = that + 0x800
BLADE_T = (16, 74, -8)               # 0x8009AC3C..: sp+0x24/0x28/0x2C
NET_BAG = (24, 184, 0)               # 0x800991B4..: M2 translation
NET_TIP = (96, 0, 0)                 # 0x80099254..: M3 translation
GLOW_MATERIALS = {'club_blade_colours', 'radar_beam_add'}   # build.py adds $selfillum (beam: CHOICE, unlit look)
ADDITIVE_SUFFIX = '_add'                  # build.py adds $additive: PSX semi-transparent faces, tpage mode 1 (B+F)
# Parts whose gouraud faces keep their per-vertex colours (helper/clubglow). The blade's quads are gouraud (cmd 0x38,
# colours [0, 2, 0, 2] / [1, 2, 1, 2]: blue / teal at the ends, white at the middle ring; disc entry 8 +0x5EF8,
# research/NOTES.md "Club glow"). The flat swatch averaged each face to one colour, so the white core was lost (the
# blade read as an even lavender). For these parts each face's colour pair gets a 256-texel gradient row and the
# vertices sit at its ends: the texture interpolation along a triangle is linear, like the PSX gouraud.
GOURAUD_PARTS = {'club_blade'}
# helper/netglow: parts whose TEXTURED faces keep the PSX modulation colours. A textured face record ends with one colour
# index per vertex (gouraud, cmd & 0x10) or one (flat); the GPU draws texel x colour / 128 (0x80 = as is; cmd bit 0 =
# raw texture, none here). The net's semi-transparent mesh (disc entry 8 +0x82F8, tpage 0x3E additive) uses colours
# 22 (128,128,128) / 7 (40,48,72) / 11 (48,80,96) / 2 (16,40,40) / 0 (0,8,8): full at one edge of a strip, dim and
# bluer at the other. The exporter drew every texel as is (a flat, whiter mesh). Each (uv, colours) combination gets its
# own baked copy of the page: inside the face's UV quad the texels are multiplied by the colour, interpolated per GPU
# triangle (v0 v1 v2 / v1 v2 v3; affine in UV like the GPU's gouraud x affine texture), extrapolated to the quad's
# texel border. Materials '<part>_modNN' (+ '_add'); build.py makes them UnlitGeneric: PSX gadget polygons are not lit
# per vertex (0x80017CD4 only tints the palette by the scene light: GUESS neutral).
MODULATE_PARTS = {'net'}
MODULATED_TAG = '_mod'
def is_modulated(material):
    import re
    return re.search(re.escape(MODULATED_TAG) + r'\d\d(_add)?$', material) is not None

def club_parts(d):
    """[(name, RigidModel/Model, verts[n,3] in the hand frame (PSX units))]"""
    h = RigidModel(d, 0x3504); b = RigidModel(d, 0x5EF8)
    S = np.diag([1.0, BLADE_SCALE, 1.0])
    return [('club', h, h.v.copy()), ('club_blade', b, b.v @ S.T + np.array(BLADE_T, float))]

# [helper/clubglow] The held club is drawn as two models so the blade can grow during a swing (core/swing.lua
# bladeStep, EXE 0x8009A800): club_handle = item 0 in the hand frame; club_blade = item 9 UNSCALED in its own frame,
# origin = the blade origin BLADE_T. gadget_draw.lua places it at BLADE_T in the hand frame and scales it by
# s = (min(L, 0x800) + 0x800) / 4096 along the PSX y axis (the model's -Z). club.mdl (handle + rest blade) stays for
# the dropped weapon and the gadget menu (the menu draws s = 0.5: EXE 0x8008085C passes 0x800).
def club_handle_parts(d):
    h = RigidModel(d, 0x3504)
    return [('club', h, h.v.copy())]

def club_blade_parts(d):
    b = RigidModel(d, 0x5EF8)
    return [('club_blade', b, b.v.copy())]

def net_pose():
    """world (hand-frame) transforms of the net's 3 bones at rest (no sway)."""
    R = rz(math.pi); t1 = np.array(NET_BAG, float)
    return [(np.eye(3), np.zeros(3)), (R, t1), (R, R @ np.array(NET_TIP, float) + t1)]

# [helper/netsway] The held net with its 3 bones, so the Lua can sway the bag and the tip like vanilla (core/net_sway.lua,
# docs/netsway.md; EXE 0x80098FEC adds the hand's motion to M2 / M3 every draw). Same mesh, same rest pose as net.mdl:
# every vertex sits where net_pose puts it, skinned to its own model bone (vbone 0 handle, 1 bag, 2 tip). SMD bones
# (local to the parent, SMD axes = C . PSX, units x 0.25): net_handle = the hand frame; net_bag = C . (24, 184, 0) x 0.25
# = (6, 0, -46), turned C . Rz(180) . C^T = diag(-1, 1, -1) = Ry(180); net_tip = C . (96, 0, 0) x 0.25 = (24, 0, 0) in
# the bag's frame. Not a static prop (bones must stay), no collision (only the client draws it).
NET_SWAY = 'net_sway'
def net_bones(scale=0.25):
    bag = (C @ np.array(NET_BAG, float)) * scale; tip = (C @ np.array(NET_TIP, float)) * scale
    return [('net_handle', -1, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0)), ('net_bag', 0, tuple(bag), (0.0, math.pi, 0.0)),
            ('net_tip', 1, tuple(tip), (0.0, 0.0, 0.0))]

def net_vbones(d):
    m = Model(d, hdr=0x82F8, anim=0, keyed=(0, 0))
    return {'net': np.array(m.vbone, int)}

def net_parts(d):
    m = Model(d, hdr=0x82F8, anim=0, keyed=(0, 0))
    W = net_pose()
    v = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
    return [('net', m, v)]

# [helper/capture] The net during a capture (game mode 8, docs/capture.md). EXE 0x8007BD38: vanilla draws the RIGID
# menu net (block-0 item 1, descriptor 0x800EC070) with the hand matrix M[15], no sway, and while C >= 9 moves six of
# its vertices onto the caught monkey's bones (table 0x800B2140: {matrix k = monkey bone k - 1, vertex, offset}; RotTrans
# 0x80031330 into the transformed-vertex buffer): two on its hands, four round its head, so the bag hugs the monkey.
# net_capture.mdl = the skeletal net's faces / materials (same vertex order and faces as item 1, checked) at item 1's
# rest positions, plus one bone per pinned vertex: net_handle (the hand frame) and net_pin1..6 at the rest spot of each
# pinned vertex. The Lua puts the pin bones on the monkey copy's bones (core/capture.lua PINS).
NET_CAPTURE = 'net_capture'
NET_CAPTURE_PINS = (74, 79, 83, 86, 82, 87)   # EXE 0x800B2140 rows 1-6, vertex field (matrix 16, 17, 6, 6, 6, 6)
def net_capture_parts(d):
    m = Model(d, hdr=0x82F8, anim=0, keyed=(0, 0))
    r = RigidModel(d, bundle(d, BLOCKS[0])[1])
    assert m.nv == len(r.v) and all(tuple(a['idx']) == tuple(b['idx']) for a, b in zip(m.faces, r.faces))
    return [('net', m, np.array(r.v, float))]
def net_capture_bones(d, scale=0.25):
    V = net_capture_parts(d)[0][2]
    out = [('net_handle', -1, (0.0, 0.0, 0.0), (0.0, 0.0, 0.0))]
    for i, k in enumerate(NET_CAPTURE_PINS):
        out.append(('net_pin%d' % (i + 1), 0, tuple((C @ V[k]) * scale), (0.0, 0.0, 0.0)))
    return out
def net_capture_vbones(d):
    vb = np.zeros(len(net_capture_parts(d)[0][2]), int)
    for i, k in enumerate(NET_CAPTURE_PINS): vb[k] = i + 1
    return {'net': vb}

# Slingback Shooter (gadget 3; docs/slingback.md). Draw fn 0x8009AD60: Rigid(descriptor 0x800EC090 = block 0 item 3,
# matrix 0x800E9E40 = M[15] = bone 14) with no extra transform (EXE 0x8009AE24..0x8009AE3C): the Y sits in the hand
# frame as stored. The band is not a model: a GPU line drawn each frame (weapons/spike_slingback.lua).
SLING_ITEM = 3
def slingback_parts(d):
    m = RigidModel(d, bundle(d, BLOCKS[0])[SLING_ITEM])
    return [('slingback', m, m.v.copy())]

# Monkey Radar (gadget 2; docs/radar.md). Draw fns 0x8009A4E8 / 0x8009A574: item 2 (the stick) with M[15] as is, so it
# sits in the hand frame as stored. The screens (item 16, drawn twice with a spin), the head (item 15) and the beam
# (item 17, additive, scrolling texture) move on their own: separate models in their own frames, placed by
# weapons/spike_radar.lua (core/radar.lua has the transforms).
RADAR_ITEMS = {'radar': 2, 'radar_screen': 16, 'radar_head': 15, 'radar_beam': 17}
def radar_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[RADAR_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
# The beam's texture is offset each tick (v scroll, u tile by signal): its own material so only it moves.
RADAR_BEAM_MATERIAL = 'radar_beam_add'      # '_add': build.py makes it additive (PSX tpage 0x3D, mode 1)

PARTS = {'club': club_parts, 'net': net_parts, 'slingback': slingback_parts, 'radar': radar_parts('radar'),
         'club_handle': club_handle_parts, 'club_blade': club_blade_parts}   # helper/clubglow: the held club
RADAR = {n: radar_parts(n) for n in ('radar_screen', 'radar_head', 'radar_beam')}

# helper/hoop (begin): Super Hoop (gadget 4; docs/hoop.md). Gadget tick 0x800986E0 / draw 0x80098DD0: NOT in the hand.
# Both items carry header b = 1 (descriptor +4: 0x800EC0A0 -> item 4, 0x800EC120 -> item 12), i.e. Spike's matrix
# M[1] = bone 0 (spike_b00, the hips, 101 PSX above the feet at idle). Charging (state 0): item 4 (the striped hoop,
# radius 85 PSX) = [I | (ox, 0, oz)] (world axes) x bone 0 world matrix (0x800F4730 + 32). Charged (state 1): item 12
# (white additive ring, radius 155 PSX) = bone 0 x RotY(250 x tick) x Scale(1 + counter / 1024) (0x80098E8C..0x80098F44).
# Both are written in their own (bone 0) frame as stored; weapons/spike_hoop.lua places them.
HOOP_ITEMS = {'hoop': 4, 'hoop_ring': 12}
def hoop_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[HOOP_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
HOOP = {n: hoop_parts(n) for n in HOOP_ITEMS}
# helper/hoop (end)

# helper/flyer (begin): Sky Flyer (gadget 6; docs/flyer.md). Tick / draw fn 0x8009B1C0: descriptor 0x800EC0C0 = item 6
# (stick + two semi-transparent green blades) in every anim but 131 / 132, descriptor 0x800EC180 = item 18 (additive
# spinning-blur disc, radius 146 PSX in the hand's y-z plane) in 131 / 132; both drawn by 0x800161C0 with Spike's
# matrix 0x800E9E40 = M[15] (bone 14) and no transform of their own (EXE 0x8009B2F0..0x8009B36C), as the slingback:
# the hand frame as stored. weapons/spike_flyer.lua picks the model (core/flyer.lua model).
FLYER_ITEMS = {'flyer': 6, 'flyer_blur': 18}
def flyer_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[FLYER_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
FLYER = {n: flyer_parts(n) for n in FLYER_ITEMS}
# helper/flyer (end)

# helper/punch (begin): Magic Punch (gadget 5; docs/punch.md). Tick 0x8007A514 calls draw 0x8007CAE0(base, e, 1) with
# base = Spike's bone 0 world matrix (0x800F4750 = M[1], spike_b00; in a crouch posture, +0x70 & 0xF0 = 0x80, base x
# [I | (0, 32, -48)]) and e = the extension (+6 of 0x800F5120; 0x400 at rest, up to 4064). Inside (EXE 0x8007CB00..):
# M = base x [I | PUNCH_T]; spring = item 5 (descriptor 0x800EC0B0, a lazy-tongs strip x +-51, z 0..-512, cut-out
# texture) drawn with M x diag(min(2^24 / e, 4096) / 4096, ?, e / 4096) (ScaleMatrix 0x80030E60; the y factor is
# stack garbage, the strip has y = 0); glove = item 10 (0x800EC100, red, z 0..-99) drawn with [M's rotation | M x
# (0, 0, -430 e / 4096)] x g (RotTrans 0x80031940 writes the tip into the copy's translation), g = clamp(3 e, 4096,
# 8192) / 4096. Glove and spring are written in their own frames (spring unscaled: weapons/spike_punch.lua scales it);
# 'punch' (the menu / dropped model) is the gadget menu's pose: 0x8007CAE0(menu matrix, 0x555, 0) (EXE 0x800809C0):
# spring at e = 0x555, glove at its tip, scale 1, both moved by PUNCH_T, in the frame of the matrix given.
PUNCH_ITEMS = {'punch_glove': 10, 'punch_spring': 5}
PUNCH_T = (0, -16, -64)                # EXE 0x8007CB1C / 0x8007CB24: translation of M (y -0x10, z -0x40)
PUNCH_TIP = 430                        # EXE 0x8007CBD0: RotTrans of (0, 0, -0x1AE)
PUNCH_MENU_E = 0x555                   # EXE 0x800809C0
def punch_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[PUNCH_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
def punch_menu_parts(d):
    b = bundle(d, BLOCKS[0]); e = PUNCH_MENU_E / 4096
    s = RigidModel(d, b[PUNCH_ITEMS['punch_spring']]); g = RigidModel(d, b[PUNCH_ITEMS['punch_glove']])
    t = np.array(PUNCH_T, float)
    return [('punch_spring', s, s.v * np.array([1.0, 1.0, e]) + t),
            ('punch_glove', g, g.v + t + np.array([0.0, 0.0, -PUNCH_TIP * e]))]
PUNCH = {n: punch_parts(n) for n in PUNCH_ITEMS}
# The spring is one flat strip (y = 0) seen from both sides; the PSX draws it without a back-face test (GUESS from
# the item: a single-sided strip would vanish every other half turn). build.py adds $nocull to these materials.
NOCULL_MATERIALS = {'gadget_p003e_c7dbb'}
PUNCH['punch'] = punch_menu_parts
# helper/punch (end)
# helper/rccar (begin): RC Car (gadget 7; docs/rccar.md). The remote: descriptor 0x800EC0C4 (table 0x800EC060[7]) =
# item 7, drawn by 0x80099C44 with Spike's matrix M[15] (bone 14) and no transform of its own: the hand frame as stored
# (as the slingback). The car: item 11 (46 vertices / 44 faces, tpage 0x1E), drawn by 0x80099AE0 with its own matrix
# 0x80014A84(facing +0x60, ground tilt +0x68) at the car's position (origin = the car's bottom, PSX -Z = its nose):
# written in its own frame; entities/spike_rccar_car.lua places it.
RCCAR_ITEMS = {'rccar': 7, 'rccar_car': 11}
def rccar_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[RCCAR_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
RCCAR = {n: rccar_parts(n) for n in RCCAR_ITEMS}
# helper/rccar (end)
# [helper/sounds2] (begin): Water Net (docs/waternet.md). While Spike swims, EXE 0x80063BBC draws descriptor 0x800EC0E0
# (table 0x800EC060[8]) = item 8 with Spike's matrix 0x800E9E40 = M[15] (bone 14, the hand) and no transform of its own:
# the hand frame as stored (as the slingback / RC remote). The studies called item 8 "an unlisted toy hammer"; the swim
# draw shows it is the Water Net. The shot (0x8007C6CC) draws descriptor 0x800EC130 = item 13 (a bowl, the net) in its
# own frame at the net's position: written in its own frame; entities/spike_waternet_net.lua places and scales it.
WATERNET_ITEMS = {'waternet': 8, 'waternet_shot': 13}
def waternet_parts(name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[0])[WATERNET_ITEMS[name]])
        return [(name, m, m.v.copy())]
    return f
WATERNET = {n: waternet_parts(n) for n in WATERNET_ITEMS}
# [helper/sounds2] (end)

# Slingback pellets (not held: drawn by entities/spike_slingback_shot.lua along their velocity). EXE 0x80085D64: item
# = table 0x800B296C[pellet state] of block 0x8E18 (descriptors 0x800F4C30): state 1 normal / 7 ricochet -> item 0,
# 2 explosive -> item 11, 3 homing -> item 1. Object frame as stored (PSX), converted like the gadgets.
SHOT_ITEMS = {'sling_shot': 0, 'sling_shot2': 11, 'sling_shot3': 1}
def shot_parts(item, name):
    def f(d):
        m = RigidModel(d, bundle(d, BLOCKS[1])[item])
        return [(name, m, m.v.copy())]
    return f
SHOTS = {name: shot_parts(i, name) for name, i in SHOT_ITEMS.items()}

def face_rgb(m, f):
    n = len(f['idx']); ids = f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]]
    return tuple(int(round(sum(m.pal[i % len(m.pal)][k] for i in ids) / len(ids))) for k in range(3))

def _swatch(path, cols):
    sw = np.zeros((256, 256, 4), np.uint8)
    for c, i in cols.items(): sw[(i // 16) * 16:(i // 16) * 16 + 16, (i % 16) * 16:(i % 16) * 16 + 16] = (*c, 255)
    write_tga(path, sw)

def tex_rgbs(m, f):
    """per-vertex modulation colours (r, g, b) of a textured face, or None when the record has none."""
    if 'tcol' not in f: return None
    n = len(f['idx']); ids = f['tcol'][:n] if f['cmd'] & 0x10 else [f['tcol'][0]] * n
    return [tuple(m.pal[i % len(m.pal)][:3]) for i in ids]

def modulate(page, uv, rgbs):
    """page (256x256 RGBA) with the texels of one face's UV quad / triangle multiplied by rgb / 128 (clamped 255)."""
    out = page.copy(); uv = np.array(uv, float) + 0.5; C = np.array(rgbs, float)
    tris = [(0, 1, 2)] + ([(1, 2, 3)] if len(uv) == 4 else [])
    lo = np.maximum(np.floor(uv.min(0)).astype(int) - 1, 0); hi = np.minimum(np.ceil(uv.max(0)).astype(int) + 1, 255)
    for y in range(lo[1], hi[1] + 1):
        for x in range(lo[0], hi[0] + 1):
            p = np.array([x + 0.5, y + 0.5]); best = None
            for t in tris:
                a, b, c = uv[list(t)]
                M = np.array([[b[0] - a[0], c[0] - a[0]], [b[1] - a[1], c[1] - a[1]]])
                if abs(np.linalg.det(M)) < 1e-9: continue
                l1, l2 = np.linalg.solve(M, p - a); w = np.array([1 - l1 - l2, l1, l2])
                outside = -min(w.min(), 0)
                if best is None or outside < best[0]: best = (outside, w, t)
            if best is None: continue
            _, w, t = best
            col = w @ C[list(t)]
            out[y, x, :3] = np.clip(np.round(page[y, x, :3] * np.clip(col, 0, 255) / 128.0), 0, 255)
    return out

def face_pair(m, f):
    """(colour a, colour b, per-vertex end 0/1) of a gouraud face with at most two colours, else None."""
    n = len(f['idx'])
    rgb = [tuple(m.pal[i % len(m.pal)][:3]) for i in (f['col'][:n] if f['cmd'] & 0x10 else [f['col'][0]] * n)]
    pair = sorted(set(rgb))
    if len(pair) > 2: return None
    a, b = pair[0], pair[-1]
    return a, b, [0 if c == a else 1 for c in rgb]

def _gradients(path, pairs):
    """one 16-row band per colour pair: texel 0 = a, texel 255 = b, linear between (point sampled: 256 steps)."""
    g = np.zeros((256, 256, 4), np.uint8); t = np.arange(256)[:, None] / 255.0
    for (a, b), i in pairs.items():
        row = np.round(np.array(a, float) * (1 - t) + np.array(b, float) * t)
        g[i * 16:i * 16 + 16, :, :3] = row[None].astype(np.uint8); g[i * 16:i * 16 + 16, :, 3] = 255
    write_tga(path, g)

def hull_boxes(parts):
    """collision: one box per part (bounding box in the hand frame), as (lo, hi) PSX units."""
    return [(v.min(0), v.max(0)) for _, _, v in parts]

def smd_head(skeleton=None):
    """SMD nodes + skeleton: one 'root' bone at the origin, or skeleton = [(name, parent, (x, y, z), (rx, ry, rz))]
    (frame 0, local to the parent, SMD units / radians)."""
    if not skeleton: return ['version 1', 'nodes', '0 "root" -1', 'end', 'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end']
    head = ['version 1', 'nodes'] + ['%d "%s" %d' % (i, b[0], b[1]) for i, b in enumerate(skeleton)] + ['end', 'skeleton', 'time 0']
    head += ['%d %.6f %.6f %.6f %.6f %.6f %.6f' % (i, *b[2], *b[3]) for i, b in enumerate(skeleton)]
    return head + ['end']

def write_gadget(which, parts, vram, out, scale=0.25, turn=np.eye(3), material=None, skeleton=None, vbones=None):
    """SMD with one bone at the hand origin; vertices = turn^-1 . C . v . scale (turn = studiomdl's static prop turn).
    material: one name for every textured face (a model with a single texture that the Lua animates).
    [helper/netsway] skeleton / vbones: several bones (smd_head) and, per part name, each vertex's bone index."""
    mat_dir = os.path.join(out, 'materials'); os.makedirs(mat_dir, exist_ok=True)
    Ti = np.linalg.inv(turn)
    tri = smd_head(skeleton) + ['triangles']
    mats = {}
    vb = None
    def put(p, n, u, v, k=None):
        b = 0 if vb is None or k is None else int(vb[k])
        return '%d %.6f %.6f %.6f %.6f %.6f %.6f %.6f %.6f 1 %d 1.0' % (b, *p, *n, u, v, b)
    for name, m, V in parts:
        vb = (vbones or {}).get(name)
        P = (V @ C.T) * scale @ Ti.T                        # PSX hand frame -> SMD hand frame -> pre-turned
        vn = np.zeros((len(V), 3))
        for f in m.faces:
            ids = list(f['idx'])
            for t in ([0, 1, 2], [1, 3, 2])[:2 if len(ids) == 4 else 1]:
                a, b, c = (V[ids[k]] for k in t); vn[[ids[k] for k in t]] += np.cross(b - a, c - a)
        vn /= -np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)    # PSX winding is clockwise
        N = vn @ C.T @ Ti.T
        cols = {}; grad = name in GOURAUD_PARTS and all(face_pair(m, f) for f in m.faces if not f['tex'])
        for f in m.faces:
            if f['tex']: continue
            if grad: cols.setdefault(face_pair(m, f)[:2], len(cols))
            else: cols.setdefault(face_rgb(m, f), len(cols))
        assert len(cols) <= (16 if grad else 256)
        cname = name + '_colours'
        if cols: (_gradients if grad else _swatch)(os.path.join(mat_dir, cname + '.tga'), cols)
        for f in m.faces:
            ids = list(f['idx'])
            if f['tex']:
                add = bool(f['cmd'] & 2) and (f['tpage'] >> 5) & 3 == 1        # semi-transparent, B+F
                key = (f['tpage'], f['clut'], add)
                rgbs = tex_rgbs(m, f) if name in MODULATE_PARTS and not f['cmd'] & 1 else None
                if rgbs and any(c != (128, 128, 128) for c in rgbs):         # helper/netglow: baked modulation
                    key = key + (tuple(map(tuple, f['uv'])), tuple(rgbs))
                    if key not in mats:
                        n = sum(1 for k in mats if len(k) > 3)
                        mats[key] = f'{name}{MODULATED_TAG}{n:02d}' + (ADDITIVE_SUFFIX if add else '')
                        write_tga(os.path.join(mat_dir, mats[key] + '.tga'),
                                  modulate(sample_page(vram, key[0], key[1]), f['uv'], rgbs))
                elif key not in mats:
                    mats[key] = material or f'gadget_p{key[0]:04x}_c{key[1]:04x}' + (ADDITIVE_SUFFIX if add else '')
                    write_tga(os.path.join(mat_dir, mats[key] + '.tga'), sample_page(vram, key[0], key[1]))
            for t in [[0, 1, 2]] + ([[1, 3, 2]] if len(ids) == 4 else []):
                t = t[::-1]                                      # PSX clockwise -> SMD counter-clockwise
                if f['tex']:
                    tri.append(mats[key])
                    for k in t: tri.append(put(P[ids[k]], N[ids[k]], (f['uv'][k][0] + 0.5) / 256, 1 - (f['uv'][k][1] + 0.5) / 256, ids[k]))
                elif grad:
                    a, b, ends = face_pair(m, f); ci = cols[(a, b)]
                    tri.append(cname)
                    for k in t: tri.append(put(P[ids[k]], N[ids[k]], (0.5 + 255 * ends[k]) / 256, 1 - (ci * 16 + 8) / 256, ids[k]))
                else:
                    tri.append(cname); ci = cols[face_rgb(m, f)]
                    for k in t: tri.append(put(P[ids[k]], N[ids[k]], ((ci % 16) * 16 + 8) / 256, 1 - ((ci // 16) * 16 + 8) / 256, ids[k]))
    tri.append('end')
    with open(os.path.join(out, which + '_ref.smd'), 'w', newline='\n') as f: f.write('\n'.join(tri) + '\n')
    # collision: the parts' bounding boxes (convex), so a dropped or spawned gadget is solid
    from builder.gadgets import box
    phys = ['version 1', 'nodes', '0 "root" -1', 'end', 'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end', 'triangles']
    for lo, hi in hull_boxes(parts):
        corners = np.array([[x, y, z] for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])])
        Q = (corners @ C.T) * scale @ Ti.T
        qlo, qhi = Q.min(0), Q.max(0); size = np.maximum(qhi - qlo, 0.5)
        for pts, n in box((qlo + qhi) / 2, size):
            phys.append('phys')
            for p in pts: phys.append(put(p, n, 0.5, 0.5))
    phys.append('end')
    with open(os.path.join(out, which + '_phys.smd'), 'w', newline='\n') as f: f.write('\n'.join(phys) + '\n')
    return sorted(set(mats.values()))

# studiomdl turns these $staticprop meshes by +90 deg yaw: the compiled .vvd holds the SMD vertices turned (smd x -> vvd y,
# smd y -> vvd -x), and the single 'static_prop' bone is identity (measured 2026-12-09 on club.mdl/net.mdl from
# tools/studiomdl). The SMDs are written pre-turned by -90 so the .vvd is exactly the hand-frame mesh
# (builder/tests/test_gadgetmodels.py checks it, worst 2e-5 units).
STATIC_TURN = np.array([[0, -1, 0], [1, 0, 0], [0, 0, 1]], float)

def export_gadgets(disc, out, prefix='spikegmod', scale=0.25, turn=STATIC_TURN):
    """Write <name>.qc, SMDs and TGAs for PARTS and SHOTS into out from the open Disc. Returns the names."""
    d = disc.entry(ENTRY)
    vram = np.zeros((512, 1024), np.uint16)
    for e in (5, 9): tim_stream(disc.entry(e), vram)     # the net's texture (page 0x3E, CLUT 0x7F3B) is in entry 9
    os.makedirs(out, exist_ok=True)
    for which, fn in list(PARTS.items()) + list(SHOTS.items()) + list(RADAR.items()) + list(HOOP.items()) + list(FLYER.items()) + list(PUNCH.items()) + list(RCCAR.items()) + list(WATERNET.items()):  # helper/rccar, [helper/sounds2]
        write_gadget(which, fn(d), vram, out, scale, turn, RADAR_BEAM_MATERIAL if which == 'radar_beam' else None)
        qc = [f'$modelname "{prefix}/{which}.mdl"', f'$cdmaterials "models/{prefix}/"', '$staticprop', '$surfaceprop "wood"',
              f'$body "body" "{which}_ref.smd"', f'$sequence "idle" "{which}_ref.smd"',
              f'$collisionmodel "{which}_phys.smd"', '{', '  $mass 2.0', '  $maxconvexpieces 16', '}']   # mass GUESS
        with open(os.path.join(out, which + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    # [helper/netsway] the swaying held net (3 bones, not a static prop: written unturned, see net_bones)
    write_gadget(NET_SWAY, net_parts(d), vram, out, scale, np.eye(3), skeleton=net_bones(scale), vbones=net_vbones(d))
    # studiomdl turns a (non-static) sequence's root by +90 yaw (measured on net_sway.mdl: '@idle' root = Rz(90) with
    # the reference SMD as the sequence); the idle SMD's root is written turned -90 so the default pose = the rest pose
    # (the Lua sets every bone itself anyway; this keeps an un-swayed net right if that ever fails).
    idle = [(b[0], b[1], b[2], (0.0, 0.0, -math.pi / 2) if b[1] < 0 else b[3]) for b in net_bones(scale)]
    with open(os.path.join(out, NET_SWAY + '_idle.smd'), 'w', newline='\n') as f: f.write('\n'.join(smd_head(idle)) + '\n')
    qc = [f'$modelname "{prefix}/{NET_SWAY}.mdl"', f'$cdmaterials "models/{prefix}/"', '$surfaceprop "wood"',
          f'$body "body" "{NET_SWAY}_ref.smd"', f'$sequence "idle" "{NET_SWAY}_idle.smd"']
    with open(os.path.join(out, NET_SWAY + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    # [helper/capture] the net drawn during a capture (rigid item 1 + six pin bones), written like net_sway
    bones = net_capture_bones(d, scale)
    write_gadget(NET_CAPTURE, net_capture_parts(d), vram, out, scale, np.eye(3), skeleton=bones, vbones=net_capture_vbones(d))
    idle = [(b[0], b[1], b[2], (0.0, 0.0, -math.pi / 2) if b[1] < 0 else b[3]) for b in bones]
    with open(os.path.join(out, NET_CAPTURE + '_idle.smd'), 'w', newline='\n') as f: f.write('\n'.join(smd_head(idle)) + '\n')
    qc = [f'$modelname "{prefix}/{NET_CAPTURE}.mdl"', f'$cdmaterials "models/{prefix}/"', '$surfaceprop "wood"',
          f'$body "body" "{NET_CAPTURE}_ref.smd"', f'$sequence "idle" "{NET_CAPTURE}_idle.smd"']
    with open(os.path.join(out, NET_CAPTURE + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    return list(PARTS) + list(SHOTS) + list(RADAR) + list(HOOP) + list(FLYER) + list(PUNCH) + list(RCCAR) + list(WATERNET) + [NET_SWAY, NET_CAPTURE]  # helper/rccar, [helper/sounds2], [helper/netsway], [helper/capture]
