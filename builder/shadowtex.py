"""Vanilla blob shadow texture, decoded from the user's own disc (nothing here ships game data). docs/shadow.md.

EXE (SCUS-94423) shadow drawer 0x8001F604: two FT4 packets, GP0 0x2F (textured, semi-transparent, raw texture),
tpage 0x4F = VRAM (960, 0), 4-bit, semi-transparency mode 2 (back - texel); CLUT 0x3D3F = VRAM (1008, 244); the square
maps to texels u 0xE0..0xFF, v 0x40..0x5F. Page and CLUT come from DAT entry 9 (packed TIM stream, research/NOTES.md
"Textures"); they match the live VRAM capture research/captures/fossil_field_vram1.bin word for word.

Written here: materials/spikegmod/shadow/blob.vtf (32 x 32, point sampled like the PSX). RGB = the amount subtracted
from the screen (CLUT 5-bit channel << 3, as apeexport.sample_page); CLUT colour 0x0000 (index 15, outside the disc)
subtracts nothing: RGB 0, alpha 0. The Lua draws it with BLENDFUNC_REVERSE_SUBTRACT (spikegmod/shadow.lua).
"""
import os

import numpy as np

from builder import apeexport, vtf
from builder.disc import open_disc

ENTRY = 9
TPAGE_X, TPAGE_Y = 960, 0      # tpage 0x4F (low bits 0x0F)
U, V, SIZE = 0xE0, 0x40, 32
CLUT = (1008, 244)              # 0x3D3F
NAME = 'blob'
MAT_DIR = 'materials/spikegmod/shadow'


def load_vram(disc):
    v = np.zeros((512, 1024), np.uint16)
    apeexport.tim_stream(disc.entry(ENTRY), v)
    return v


def blob(vram):
    """32 x 32 RGBA: RGB = subtracted amount, alpha 0 where the CLUT colour is 0x0000 (PSX transparent)."""
    us = np.arange(U, U + SIZE)
    words = vram[TPAGE_Y + V:TPAGE_Y + V + SIZE, TPAGE_X + (us >> 2)].astype(np.uint32)
    idx = (words >> ((us & 3) * 4)) & 15
    c = vram[CLUT[1], CLUT[0] + idx].astype(np.uint32)
    rgb = np.stack([(c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3], -1)
    a = np.where(c == 0, 0, 255)[..., None]
    return np.concatenate([rgb, a], -1).astype(np.uint8)


def write_vmt(path, texture):
    """World-space quad drawn by the Lua with a blend override (subtract): unlit, no depth write, two-sided."""
    lines = ['"UnlitGeneric"', '{', '\t"$basetexture" "%s"' % texture, '\t"$translucent" "1"', '\t"$nocull" "1"', '}']
    with open(path, 'w', newline='\n') as f:
        f.write('\n'.join(lines) + '\n')


def export(disc, addon_base):
    """Write materials/spikegmod/shadow/blob(.vtf/.vmt) into the addon folder. Returns the .vtf path."""
    out = os.path.join(addon_base, MAT_DIR)
    os.makedirs(out, exist_ok=True)
    p = os.path.join(out, NAME + '.vtf')
    vtf.write_vtf(p, blob(load_vram(disc)), 'vanilla')
    write_vmt(os.path.join(out, NAME + '.vmt'), 'spikegmod/shadow/' + NAME)
    return p


def export_path(disc_path, addon_base):
    with open_disc(disc_path) as disc:
        return export(disc, addon_base)
