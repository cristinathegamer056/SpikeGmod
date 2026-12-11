"""Monkey Radar 2-D content from the user's own disc (nothing here ships game data; docs/radar.md).

1. Sprite atlas materials/spikegmod/hud/radar_icons(.vtf/.vmt) + radar_icons_semi: the radar's screen sprites, in two
   layers. PSX sprites drawn semi-transparent blend only their STP texels (CLUT colour bit 15) with the tpage's mode
   (0 average, 1 add, 2 subtract); the other texels are opaque. Layer 1 = the opaque texels, layer 2 = the STP texels
   (the Lua draws it with the sprite's blend). Positions: ATLAS here = core/radar.lua M.ATLAS (tests check).
   - blink: the monkey sprite over Spike's head while there is a signal. EXE 0x80099D70: GP0 0x67, tpage 0x3D (mode 1),
     uv (0xA0, 0x40), 32 x 32, CLUT 0x7137.
   - cam0 / cam1: the close-up's blinking camera icon. EXE 0x800605C8: GP0 0x67, tpage 0x3A (mode 1), uv (0 / 0x18,
     0xA8), 24 x 24, CLUT 0x75EB.
   - tiles: the close-up panel frame, 3 x 3 tiles of 8 x 8. EXE 0x80060334: GP0 0x77 (8 x 8, raw, semi), uv
     (0x80..0x97, 0xA0..0xB7), CLUT 0x77AB, draw mode E1 0x25A (tpage 0x1A, mode 2 subtract).
   - pip1..3: the stat pips. EXE 0x80060224: GP0 0x64 (opaque, modulated 0x808080 lit / 0x101010 dim), uv (0x98,
     0xA0), 8 x 16, CLUT 0x796B / 0x792B / 0x79AB by stat. Tpage: not set by that fn; GUESS 0x1A (the panel's E1
     0x25A, drawn just before them in the same OT slot).
   - chip0..7: the L2 chip sprites (EXE 0x80046BC4, table 0x800AF0E0: u, v, w, h, CLUT, tpage).
   VRAM: disc entries 3, 5 and 9 (TIM streams). Checked against the live VRAM capture (research/captures).
2. lua/spikegmod/radar_data.lua: the Fossil Field monkey records shown in the close-up (name +0x5E, line +0x6A, stats
   +0x1C), from disc entry 91 (loaded at 0x80154000 in Fossil Field; the record table pointer *(0x800B4CF0) =
   0x801611E2 = entry 91 + 0xD1E2, stride 0x88; MEASURED gadget_club_ram.bin). Profiles fossil_0..3 of
   core/monkey_brain.lua are records 0..3. The game's text encoding: 0x10.. = 'A'.., 0x30.. = 'a'.., 0xFF = space.
"""
import os
import numpy as np

from builder import apeexport, vtf
from builder.hudtex import MAT_DIR, write_vmt

VRAM_ENTRIES = (3, 5, 9)
ATLAS = 'radar_icons'
ATLAS_SEMI = 'radar_icons_semi'
ATLAS_W, ATLAS_H = 256, 64
# name: (tpage, u, v, w, h, clut), atlas (x, y). Must match core/radar.lua M.ATLAS.
SPRITES = {
    'blink': (0x3D, 0xA0, 0x40, 32, 32, 0x7137, (0, 0)),
    'cam0': (0x3A, 0x00, 0xA8, 24, 24, 0x75EB, (32, 0)),
    'cam1': (0x3A, 0x18, 0xA8, 24, 24, 0x75EB, (56, 0)),
    'tiles': (0x1A, 0x80, 0xA0, 24, 24, 0x77AB, (80, 0)),
    'pip1': (0x1A, 0x98, 0xA0, 8, 16, 0x796B, (104, 0)),
    'pip2': (0x1A, 0x98, 0xA0, 8, 16, 0x792B, (112, 0)),
    'pip3': (0x1A, 0x98, 0xA0, 8, 16, 0x79AB, (120, 0)),
    'chip0': (0x37, 216, 144, 24, 22, 0x7CDD, (128, 0)),
    'chip1': (0x17, 24, 176, 22, 16, 0x7C5D, (152, 0)),
    'chip2': (0x17, 24, 176, 22, 16, 0x7C9D, (176, 0)),
    'chip3': (0x17, 120, 152, 16, 16, 0x7E1D, (200, 0)),
    'chip4': (0x17, 96, 128, 18, 16, 0x7E1D, (216, 0)),
    'chip5': (0x17, 176, 128, 18, 16, 0x7C5D, (128, 24)),
    'chip6': (0x17, 136, 128, 16, 16, 0x7E1D, (152, 24)),
    'chip7': (0x17, 152, 128, 17, 16, 0x7E5D, (176, 24)),
}
CHIP_TABLE = 0x800AF0E0   # EXE: 8 entries of (u8 u, u8 v, u8 w, u8 h, u16 CLUT, u16 tpage)

PROFILE_ENTRY, PROFILE_OFF, PROFILE_STRIDE = 91, 0xD1E2, 0x88
PROFILES = {'fossil_0': 0, 'fossil_1': 1, 'fossil_2': 2, 'fossil_3': 3}
LUA_FILE = 'lua/spikegmod/radar_data.lua'


def load_vram(disc):
    v = np.zeros((512, 1024), np.uint16)
    for e in VRAM_ENTRIES: apeexport.tim_stream(disc.entry(e), v)
    return v


def tpage_mode(tp): return (tp >> 5) & 3


def sprite(vram, tp, u, v, w, h, clut):
    """RGBA of a 4-bit sprite; alpha 0 transparent, 128 STP (semi-transparent), 255 opaque (as hudtex.sprite4)."""
    from builder.hudtex import sprite4
    return sprite4(vram, (tp & 15) * 64, ((tp >> 4) & 1) * 256, u, v, w, h, ((clut & 63) * 16, clut >> 6))


def atlases(vram):
    """(opaque layer, semi layer) RGBA arrays [ATLAS_H, ATLAS_W, 4]."""
    op = np.zeros((ATLAS_H, ATLAS_W, 4), np.uint8); se = op.copy()
    for name, (tp, u, v, w, h, clut, (x, y)) in SPRITES.items():
        s = sprite(vram, tp, u, v, w, h, clut)
        o = s.copy(); o[..., 3] = np.where(s[..., 3] == 255, 255, 0); o[o[..., 3] == 0] = 0
        m = s.copy(); m[..., 3] = np.where(s[..., 3] == 128, 255, 0); m[m[..., 3] == 0] = 0
        op[y:y + h, x:x + w] = o; se[y:y + h, x:x + w] = m
    return op, se


def decode_text(b):
    out = []
    for c in b:
        if c == 0: break
        if c == 0xFF: out.append(' ')
        elif 0x10 <= c < 0x2A: out.append(chr(c - 0x10 + 65))
        elif 0x30 <= c < 0x4A: out.append(chr(c - 0x30 + 97))
        else: out.append('?')
    return ''.join(out).strip()


def profiles(disc):
    """{profile: (name, line, stats)} from the disc."""
    import struct
    d = disc.entry(PROFILE_ENTRY); out = {}
    for prof, i in PROFILES.items():
        r = d[PROFILE_OFF + PROFILE_STRIDE * i:PROFILE_OFF + PROFILE_STRIDE * (i + 1)]
        out[prof] = (decode_text(r[0x5E:0x6A]), decode_text(r[0x6A:0x88]), struct.unpack_from('<h', r, 0x1C)[0])
    return out


def lua_str(s): return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def write_lua(path, profs):
    lines = ['-- Generated by builder/radar.py from your own disc (Monkey Radar close-up panel). Not in git.',
             'return {', '  profiles = {']
    for k in sorted(profs):
        n, l, s = profs[k]
        lines.append('    %s = {name = %s, line = %s, stats = %d},' % (k, lua_str(n), lua_str(l), s))
    lines += ['  },', '}']
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', newline='\n') as f: f.write('\n'.join(lines) + '\n')


def export(disc, addon_base):
    """Write the two atlases and radar_data.lua into the built addon. Returns the paths written."""
    vram = load_vram(disc)
    out = os.path.join(addon_base, MAT_DIR); os.makedirs(out, exist_ok=True)
    op, se = atlases(vram)
    paths = []
    for name, img in ((ATLAS, op), (ATLAS_SEMI, se)):
        p = os.path.join(out, name + '.vtf')
        vtf.write_vtf(p, img, 'vanilla')
        write_vmt(os.path.join(out, name + '.vmt'), 'spikegmod/hud/' + name)
        paths.append(p)
    lp = os.path.join(addon_base, *LUA_FILE.split('/'))
    write_lua(lp, profiles(disc))
    paths.append(lp)
    return paths
