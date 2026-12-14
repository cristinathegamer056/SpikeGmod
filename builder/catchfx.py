"""Time Net capture effect textures (and the level-entry warp's, helper/spawnfx), decoded from the user's own disc (nothing here ships game data). research/NOTES.md
"Capture effect"; the Lua is addon/spikegmod/lua/spikegmod/core/catch_fx.lua + effects/spikegmod_catch.lua.

GAME DATA: disc DAT entry 1 is the common effect TIM stream: texture page (768, 256) 4-bit and its CLUT rows at VRAM
(704, 496..511). It matches the live VRAM capture research/captures/gadget_vram.npy word for word.
EXE: the capture effect 0x8006C6D4 draws rings (0x8006FA10, POLY_FT4, tpage 0x3C = additive), sprites (particle VM
0x80069BEC, drawer 0x80069920), streaks (0x8006F3D0, tpage 0x7C = B + F/4, raw texels) and a sphere (0x8006E5B4).
Each rect below is the one those primitives map (u, v, w, h in the page) through the CLUT they set.

Written: materials/spikegmod/fx/catch_<name>.vtf/.vmt, the rect at the top left of a power-of-two square, CLUT colour
0x0000 (index 0) = black (adds nothing). Every CLUT colour of these rows has the STP bit: every texel blends.
"""
import os

import numpy as np

from builder import apeexport, vtf
from builder.disc import open_disc

ENTRY = 1
PAGE = (768, 256)
MAT_DIR = 'materials/spikegmod/fx'
PREFIX = 'catch_'

# name: (u, v, w, h, CLUT (x, y), exported square side)
TEXTURES = {
    'spark': (192, 0, 48, 48, (704, 502), 64),        # particles 0x29 / 0x2A: uv rect 0x00C0 / 0x2F2F, CLUT 6 = 0x7DAC
    'puff': (120, 120, 64, 64, (704, 502), 64),       # particle 0x2B: uv 0x7878 / 0x3F3F, CLUT 0x7DAC
    'streak': (192, 0, 48, 48, (704, 498), 64),       # streak texture entry 0 (0x800B1B78): CLUT 0x7CAC, grey
    'column_a': (40, 120, 32, 24, (704, 507), 32),    # ring 0x800B193C: uv (40, 120) + (31, 23), CLUT 0x7EEC (pink)
    'column_b': (40, 120, 32, 24, (704, 502), 32),    # ring 0x800B1990: uv (40, 120) + (31, 22), CLUT 0x7DAC (blue)
    'burst_blue': (64, 0, 64, 64, (704, 502), 64),    # rings 0x800B1A38 / 0x800B1A8C: uv (64, 0) + 63, CLUT 0x7DAC
    'burst_green': (64, 0, 64, 64, (704, 505), 64),   # ring 0x800B1AE0: CLUT 0x7E6C (green)
    'cloud': (0, 0, 64, 64, (704, 502), 64),          # sphere 0x8006ED78 type 1 (0x800B1B4A): CLUT 0x7DAC, uv 0 + 63
    # [helper/spawnfx] the level-entry warp (core/spawn_fx.lua): its flat glow ring and its bolts
    'glow_disc': (40, 168, 32, 24, (704, 498), 32),   # ring 0x800B1C28: uv (40, 168) + (31, 23), CLUT 0x7CAC
    'bolt': (0, 136, 40, 28, (704, 504), 64),         # bolt streak entry 3 (0x800B1B90): uv (0, 136) + (39, 27), CLUT 0x7E2C
    # [helper/victory] the stage-clear sparkle (effect list 0x119, core/victory.lua): the same spark / puff rects as
    # 0x2A / 0x2B through CLUT 10 (row 506 = 0x7EAC, gold) and CLUT 11 (row 507 = 0x7EEC, pink); op 0x30 n -> row 496 + n
    'spark_gold': (192, 0, 48, 48, (704, 506), 64),   # particle 0x2C: uv 0x00C0 / 0x2F2F, CLUT 10
    'spark_pink': (192, 0, 48, 48, (704, 507), 64),   # particle 0x2E: CLUT 11
    'puff_gold': (120, 120, 64, 64, (704, 506), 64),  # particle 0x2D: uv 0x7878 / 0x3F3F, CLUT 10
    'puff_pink': (120, 120, 64, 64, (704, 507), 64),  # particle 0x2F: CLUT 11
    # [helper/victorysparkle] the victory pose's sparkle bursts (effect list 0x103, every 5th frame of anim 72; EXE
    # 0x800629D4): the twinkling star 0x28 flips between two frames (op 0x1F u += 40 / -40), the B + F/4 smoke 0x03;
    # 0x26's gold streaks use texture entry 4 (0x800B1B98 = the spark rect through CLUT 0x7EAC = spark_gold)
    'star_gold': (128, 56, 40, 40, (704, 506), 64),   # particle 0x28: uv 0x3880 / 0x2727, CLUT 10 (gold)
    'star_gold2': (168, 56, 40, 40, (704, 506), 64),  # particle 0x28 after u += 40
    'smoke': (128, 0, 32, 32, (704, 498), 32),        # particle 0x03: uv 0x0080 / 0x1F1F, CLUT 2 (0x7CAC)
}


# [helper/monkeylamp] The Pipo Monkey helmet lamp flare (EXE 0x8006ABF0, core/monkey_lamp.lua): POLY_FT4, tpage 0x3B =
# 4-bit page (704, 256) additive B + F, uv (0, 0) + 63, CLUT 0x7C2D (a soft glow) or 0x7C6D (a ring, the k = 2 pair).
# GAME DATA: the page and its CLUT rows come from DAT entry 2 (word for word the live VRAM, gadget_vram.npy).
LAMP_ENTRY = 2
LAMP_PAGE = (704, 256)
LAMP_PREFIX = 'monkey_lamp_'
LAMP_TEXTURES = {
    'glow': (0, 0, 64, 64, (720, 496), 64),
    'ring': (0, 0, 64, 64, (720, 497), 64),
}


def load_vram(disc, entry=ENTRY):
    v = np.zeros((512, 1024), np.uint16)
    apeexport.tim_stream(disc.entry(entry), v)
    return v


def rect(vram, u, v, w, h, clut, page=PAGE):
    """RGBA of a 4-bit rect of the effect page: RGB = CLUT colour (5-bit << 3), alpha 0 where the colour is 0x0000."""
    cx, cy = clut
    us = np.arange(u, u + w)
    words = vram[page[1] + v:page[1] + v + h, page[0] + (us >> 2)].astype(np.uint32)
    idx = (words >> ((us & 3) * 4)) & 15
    c = vram[cy, cx + idx].astype(np.uint32)
    rgb = np.stack([(c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3], -1)
    a = np.where(c == 0, 0, 255)[..., None]
    return np.concatenate([rgb, a], -1).astype(np.uint8)


def texture(vram, name, table=None, page=PAGE):
    u, v, w, h, clut, side = (table or TEXTURES)[name]
    out = np.zeros((side, side, 4), np.uint8)
    out[:h, :w] = rect(vram, u, v, w, h, clut, page)
    return out


def lamp_texture(vram, name):
    return texture(vram, name, LAMP_TEXTURES, LAMP_PAGE)


def write_vmt(path, texture_path):
    """World-space additive material (PSX semi-transparency mode 1, B + F): unlit, vertex colour = PSX colour / 128."""
    lines = ['"UnlitGeneric"', '{', '\t"$basetexture" "%s"' % texture_path, '\t"$additive" "1"',
             '\t"$vertexcolor" "1"', '\t"$nocull" "1"', '}']
    with open(path, 'w', newline='\n') as f:
        f.write('\n'.join(lines) + '\n')


def export(disc, addon_base, style='vanilla'):
    """Write materials/spikegmod/fx/catch_*.vtf/.vmt into the addon folder. Returns the list of .vtf paths."""
    vram = load_vram(disc)
    out = os.path.join(addon_base, MAT_DIR)
    os.makedirs(out, exist_ok=True)
    paths = []
    for name in TEXTURES:
        p = os.path.join(out, PREFIX + name + '.vtf')
        vtf.write_vtf(p, texture(vram, name), style)
        write_vmt(os.path.join(out, PREFIX + name + '.vmt'), 'spikegmod/fx/' + PREFIX + name)
        paths.append(p)
    lamp = load_vram(disc, LAMP_ENTRY)   # [helper/monkeylamp]
    for name in LAMP_TEXTURES:
        p = os.path.join(out, LAMP_PREFIX + name + '.vtf')
        vtf.write_vtf(p, lamp_texture(lamp, name), style)
        write_vmt(os.path.join(out, LAMP_PREFIX + name + '.vmt'), 'spikegmod/fx/' + LAMP_PREFIX + name)
        paths.append(p)
    return paths


def export_path(disc_path, addon_base, style='vanilla'):
    with open_disc(disc_path) as disc:
        return export(disc, addon_base, style)
