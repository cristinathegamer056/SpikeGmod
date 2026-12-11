"""Vanilla HUD sprites, decoded from the user's own disc (nothing here ships game data).

The in-game monkey row (EXE, SCUS-94423, drawer 0x8005F2E0, see docs/HUD.md):
  SPRT 32x32 (GP0 0x67, raw texture, semi-transparent), texture page 0x0F (VRAM 960,0, 4-bit) = Spike's shared page,
  loaded from DAT entry 9 (packed TIM stream, research/NOTES.md "Textures").
  icon i < caught : u 0x80, CLUT 0x3A3F (VRAM 1008,232)   glass dome  ("caught")
  icon i >= caught: u 0xA0, CLUT 0x3A7F (VRAM 1008,233)   monkey head ("free")
  two frames: v 0x40 (logic tick % 10 >= 6) and v 0x60 (tick % 10 < 6).
  Draw mode E1000 20F: semi-transparency mode 0 = 0.5*back + 0.5*sprite for texels whose CLUT colour has bit 15 (STP).

Atlas written here (64x64): column = frame (0: v 0x40, 1: v 0x60), row 0 = caught (dome), row 1 = free (head).
Alpha: CLUT colour 0x0000 -> 0 (PS1 transparent), STP texels -> 128 (mode 0 is an exact 50 % blend), others 255.
Colour: 5-bit channels << 3, as in apeexport.sample_page.
"""
import os

import numpy as np

from builder import apeexport, vtf
from builder.disc import open_disc

HUD_ENTRY = 9
TPAGE_X, TPAGE_Y = 960, 0          # tpage 0x0F
ICON = 32
ICON_U = {'caught': 0x80, 'free': 0xA0}
ICON_CLUT = {'caught': (1008, 232), 'free': (1008, 233)}
ICON_V = (0x40, 0x60)              # frame 0, frame 1
ATLAS = 'monkey_icons'
MAT_DIR = 'materials/spikegmod/hud'


def load_vram(disc):
    v = np.zeros((512, 1024), np.uint16)
    apeexport.tim_stream(disc.entry(HUD_ENTRY), v)
    return v


def sprite4(vram, tx, ty, u, v, w, h, clut):
    """RGBA of a 4-bit sprite: texture page origin (tx, ty), texel (u, v), size w x h, CLUT at VRAM (cx, cy)."""
    cx, cy = clut
    us = np.arange(u, u + w)
    words = vram[ty + v:ty + v + h, tx + (us >> 2)].astype(np.uint32)
    idx = (words >> ((us & 3) * 4)) & 15
    c = vram[cy, cx + idx].astype(np.uint32)
    a = np.where(c == 0, 0, np.where(c & 0x8000, 128, 255))
    return np.stack([(c & 31) << 3, ((c >> 5) & 31) << 3, ((c >> 10) & 31) << 3, a], -1).astype(np.uint8)


def monkey_atlas(vram):
    out = np.zeros((2 * ICON, 2 * ICON, 4), np.uint8)
    for row, kind in enumerate(('caught', 'free')):
        for col, v in enumerate(ICON_V):
            out[row * ICON:(row + 1) * ICON, col * ICON:(col + 1) * ICON] = sprite4(
                vram, TPAGE_X, TPAGE_Y, ICON_U[kind], v, ICON, ICON, ICON_CLUT[kind])
    return out


# Health HUD (helper/health, docs/health_study.md; EXE drawers 0x8005E4A8 cookies, 0x80095690 lives, 0x8005FD80 chips).
# name: (tpage x, tpage y, u, v, w, h, CLUT (x, y)); all 4-bit, all drawn as GP0 0x67 (raw, semi-transparent STP texels).
HEALTH_PARTS = {
    'flame': (640, 256, 0x80, 0x40, 71, 63, (688, 488)),     # tpage 0x1A, CLUT 0x7A2B  (EXE 0x8005E580)
    'cookie': (960, 0, 0xE0, 0x60, 32, 32, (1008, 217)),     # tpage 0x0F, CLUT 0x367F  (EXE 0x8005E4E4)
    'shirt': (960, 0, 0xC0, 0x60, 32, 32, (1008, 235)),      # tpage 0x0F (mode 2), CLUT 0x3AFF (EXE 0x8005F5FC)
    'digits': (832, 256, 0x00, 0xA0, 72, 96, (880, 496)),    # tpage 0x1D, CLUT 0x7C37, 12 glyphs 24x24: 1-9, 0, x, inf
}
# Atlas positions (x, y) in a 256 x 128 atlas; must match core/hud_layout.lua M.HEALTH_ATLAS.
HEALTH_POS = {'flame': (0, 0), 'cookie': (72, 0), 'shirt': (72, 32), 'digits': (104, 0)}
HEALTH_ATLAS = 'health_icons'
HEALTH_SIZE = (128, 256)    # rows, columns


def health_atlas(vram):
    out = np.zeros(HEALTH_SIZE + (4,), np.uint8)
    for name, (tx, ty, u, v, w, h, clut) in HEALTH_PARTS.items():
        x, y = HEALTH_POS[name]
        out[y:y + h, x:x + w] = sprite4(vram, tx, ty, u, v, w, h, clut)
    return out


# Slingback ammo panel (helper/ammohud, docs/slingback.md "Ammo panel"; EXE drawer 0x800813D8, number drawer
# 0x800819E8, icon table 0x800B2728). All on tpage 0x1A (VRAM 640,256), 4-bit, from DAT entry 9 (pixel-identical to the
# live VRAM capture gadget_vram.npy). name: (u, v, w, h, CLUT (x, y), kind) with kind as in part_rgba:
#   icons + digits: GP0 0x65 (raw, NOT semi-transparent): STP ignored -> 'opaque'
#   hl_semi: GP0 0x67 with draw mode E100021A (semi mode 0): STP texels 50 % -> 'semi'
#   hl_sub:  GP0 0x67 with draw mode E100025A (semi mode 2, B - F; every texel has STP) -> 'sub'
SLING_PAGE = (640, 256)
SLING_PARTS = {
    'icon0': (0xE0, 0x40, 16, 16, (688, 464), 'opaque'),   # table 0x800B2728[0] = uv 0x40E0, CLUT 0x742B (normal)
    'icon1': (0xF0, 0x40, 16, 16, (688, 466), 'opaque'),   # [1] uv 0x40F0, CLUT 0x74AB (explosive)
    'icon2': (0xE0, 0x50, 16, 16, (688, 468), 'opaque'),   # [2] uv 0x50E0, CLUT 0x752B (homing)
    'hl_semi': (0x40, 0xA0, 48, 16, (688, 481), 'semi'),   # 0x80081504: uv 0xA040, CLUT 0x786B, 48 x 16
    'hl_sub': (0x40, 0xB0, 48, 16, (688, 482), 'sub'),     # 0x8008154C: uv 0xB040, CLUT 0x78AB, 48 x 16
    'digits': (0x00, 0x80, 32, 33, (688, 469), 'opaque'),  # 0x800819E8: CLUT 0x756B; digit d 8 x 11 at u (d % 4) * 8,
}                                                          # v 0x80 + (d // 4) * 11; infinity 16 x 11 at u 0x10 v 0x96
# Atlas positions (x, y) in a 128 x 64 atlas; must match core/hud_layout.lua M.SLING_ATLAS.
SLING_POS = {'icon0': (0, 0), 'icon1': (16, 0), 'icon2': (32, 0), 'hl_semi': (0, 16), 'hl_sub': (0, 32),
             'digits': (64, 0)}
SLING_ATLAS = 'sling_ammo'
SLING_SIZE = (64, 128)      # rows, columns


def sling_atlas(vram):
    out = np.zeros(SLING_SIZE + (4,), np.uint8)
    for name, (u, v, w, h, clut, kind) in SLING_PARTS.items():
        x, y = SLING_POS[name]
        out[y:y + h, x:x + w] = part_rgba(texels4(vram, SLING_PAGE[0], SLING_PAGE[1], u, v, w, h, clut), kind)
    return out


# [helper/mhsound] Time Attack countdown sprites (EXE 0x80098330 / drawer 0x800983E8; Monkey Hunt's 3-2-1,
# lua/spikegmod/gm/countdown.lua, used by Monkey Hunt and Spike Race). POLY_FT4 0x2E, tpage 0x3B = page (704, 256) 4-bit, semi mode 1
# (additive, every CLUT colour has STP), CLUT 0x7DAD (VRAM 720, 502), DAT entry 2 (= live VRAM gadget_vram.npy).
# "1" "2" "3" u 0 / 32 / 64 (31 wide), "START!" u 96 (159 wide), v 96, 31 high. Atlas 256 x 32 = page rows 96..127.
COUNT_ENTRY = 2
COUNT_PAGE = (704, 256)
COUNT_CLUT = (720, 502)
COUNT_V = 96
COUNT_ATLAS = 'countdown'


def countdown_atlas(vram):
    px = sprite4(vram, COUNT_PAGE[0], COUNT_PAGE[1], 0, COUNT_V, 256, 32, COUNT_CLUT)
    px[..., 3] = np.where(px[..., :3].any(-1), 255, 0)   # additive: alpha unused, black adds nothing
    return px


def write_vmt_add(path, texture):
    """Screen-space additive sprite (PSX semi-transparency mode 1, B + F), vertex colour = PSX grey / 128."""
    lines = ['"UnlitGeneric"', '{', '\t"$basetexture" "%s"' % texture, '\t"$additive" "1"',
             '\t"$vertexcolor" "1"', '\t"$nocull" "1"', '\t"$ignorez" "1"', '}']
    with open(path, 'w', newline='\n') as f:
        f.write('\n'.join(lines) + '\n')


def write_vmt(path, texture):
    """Screen-space sprite material: unlit, alpha blended (vanilla 50 % STP texels), no fog/depth."""
    lines = ['"UnlitGeneric"', '{', '\t"$basetexture" "%s"' % texture, '\t"$translucent" "1"',
             '\t"$vertexalpha" "1"', '\t"$vertexcolor" "1"', '\t"$nocull" "1"', '\t"$ignorez" "1"', '}']
    with open(path, 'w', newline='\n') as f:
        f.write('\n'.join(lines) + '\n')


def export(disc_path, addon_base):
    """Write materials/spikegmod/hud/monkey_icons, health_icons and sling_ammo (.vtf/.vmt) into the addon folder. Returns the .vtf path.
    HUD sprites are always written in the vanilla style (point sampled, one level): they are drawn 2D and only
    magnified (one PS1 pixel >= one screen pixel from 240p up), so mips would never be used."""
    with open_disc(disc_path) as disc:
        vram = load_vram(disc)
    out = os.path.join(addon_base, MAT_DIR)
    os.makedirs(out, exist_ok=True)
    p = os.path.join(out, ATLAS + '.vtf')
    vtf.write_vtf(p, monkey_atlas(vram), 'vanilla')
    write_vmt(os.path.join(out, ATLAS + '.vmt'), 'spikegmod/hud/' + ATLAS)
    vtf.write_vtf(os.path.join(out, HEALTH_ATLAS + '.vtf'), health_atlas(vram), 'vanilla')
    write_vmt(os.path.join(out, HEALTH_ATLAS + '.vmt'), 'spikegmod/hud/' + HEALTH_ATLAS)
    vtf.write_vtf(os.path.join(out, SLING_ATLAS + '.vtf'), sling_atlas(vram), 'vanilla')   # helper/ammohud
    write_vmt(os.path.join(out, SLING_ATLAS + '.vmt'), 'spikegmod/hud/' + SLING_ATLAS)
    try:   # [helper/mhsound] Monkey Hunt's countdown sprites; the gamemode falls back to text without them
        with open_disc(disc_path) as disc:
            cv = np.zeros((512, 1024), np.uint16)
            apeexport.tim_stream(disc.entry(COUNT_ENTRY), cv)
        vtf.write_vtf(os.path.join(out, COUNT_ATLAS + '.vtf'), countdown_atlas(cv), 'vanilla')
        write_vmt_add(os.path.join(out, COUNT_ATLAS + '.vmt'), 'spikegmod/hud/' + COUNT_ATLAS)
    except Exception as e: print('Countdown sprites could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
    try: export_menu(disc_path, addon_base)   # gadget menu art (helper/menu); the menu falls back to a plain panel
    except Exception as e: print('Gadget menu art could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
    return p


# ============================================================================ gadget menu (helper/menu, docs/gadget_menu.md)
# Vanilla gadget page of the pause menu (EXE: menu loop 0x8007FA4C, state 0xA = jump table 0x800A60F8[9] = 0x8008052C).
# Everything below is read from the player's disc: VRAM from DAT entries 9 (HUD pages), 6 (font page 0x17 + its CLUTs)
# and 3 (CLUTs of the font's button icons); tables and text from the boot EXE SCUS_944.23 (same bytes as the RAM dump,
# builder/tests/test_hudtex.py). Two textures are written:
#   gadget_menu.vtf       512 x 128: sprites (MENU_POS), see the per-part draw modes in MENU_PARTS
#   gadget_menu_text.vtf  1024 x 512: the gadget names / descriptions, 32 rows of 16 px; x 0..511 = opaque layer,
#                         x 512..1023 = subtract layer of the same row (the font's STP texels are drawn in mode 2)
MENU_ENTRIES = (9, 6, 3)
EXE_NAME = '/SCUS_944.23'
EXE_WIDTHS = 0x800B3640        # u8 glyph width per character code (0x8008DE68 / 0x8008D9D0)
EXE_FONT_ICONS = 0x800B3738    # code 0x0A n: 8 bytes {CLUT, uv, w, h} (0x8008DA78)
EXE_TEXT = 0x800B25A0          # 8 gadgets x 5 string pointers: name, 4 description lines (0x800806F0)
EXE_RETURN = 0x800B269C        # "<Start icon>Return" at (276, 138) (0x80080A40)
FONT_PAGE = (448, 256)         # tpage 0x17 (draw mode E1000257: 4-bit, semi-transparency mode 2 = B - F)
FONT_CLUT = (448, 496)         # + (c >> 7): CLUT 0x7C1C / 0x7C5C
MENU_ATLAS = 'gadget_menu'
MENU_TEXT_ATLAS = 'gadget_menu_text'
MENU_SIZE = (128, 512)         # rows, columns
TEXT_SIZE = (512, 1024)
TEXT_ROW = 16                  # one text line per 16 rows: names 0-7 at rows 0-7, gadget g line j at row 8 + 3g + j
TEXT_NAME_X = 256              # names are written centred on x 256 (pen x = 256 - w // 2, EXE 0x80080704..)
PANEL_SHADE = 0x60             # 0x80081F18: SPRT 8x8 colour 0x606060 (texel * 0x60 / 0x80)

# name: (tpage x, tpage y, u, v, w, h, CLUT (x, y), kind). kind: 'opaque' (raw / blended 0x80 sprite, STP ignored),
# 'semi' (mode 0: STP texels 50 %), 'add' (mode 1, all texels STP), 'sub' (mode 2, all texels STP).
MENU_PARTS = {
    'panel': (640, 256, 0x80, 0xA0, 24, 24, (688, 478), 'sub'),     # 0x80081F18: 9-slice of 8x8, tpage 0x1A, CLUT 0x77AB
    'cursor': (832, 256, 0x80, 0x40, 32, 32, (880, 451), 'add'),    # 0x80080634: 4 corners 16x16, tpage 0x1D, CLUT 0x70F7
    'halo': (832, 256, 0xC0, 0x50, 48, 48, (1008, 216), 'add'),     # 0x800818E0: 48x48, tpage 0x1D, CLUT 0x363F
    'title': (640, 256, 0x80, 0x00, 128, 16, (688, 487), 'opaque'), # 0x80081D54: "GADGET" 128x16, tpage 0x1A, CLUT 0x79EB
}
MENU_POS = {'icons': (0, 0), 'buttons': (0, 32), 'cursor': (256, 32), 'halo': (288, 32), 'panel': (336, 32),
            'title': (0, 80), 'return': (128, 80), 'return_sub': (256, 80), 'dial': (384, 0), 'dial_add': (448, 0)}
# In-play air meter (helper/gadgethud, EXE 0x80081180, drawn instead of the gadget cross while Spike swims): the dial
# SPRT 0x67 64 x 64, draw mode E100023A = tpage 0x1A semi mode 1 (add), uv 0x00C0, CLUT 0x766B. Raw + semi: texels
# without STP are opaque, STP texels are ADDED. Written as two layers: 'dial' (the opaque texels, alpha 255) and
# 'dial_add' (the STP texels' colour, drawn with additive blending). Must match core/hud_layout.lua M.MENU_A.
DIAL = (640, 256, 0x00, 0xC0, 64, 64, (688, 473))
RETURN_SIZE = (128, 17)        # the Return line (icon 9 is 19 x 17)
# Button symbols (0x80081800): slot k (0 triangle, 1 square, 2 circle, 3 cross), tpage 0x1D mode 0, CLUT 0x7877 + 0x40k
# (VRAM 880, 481 + k), u = (k % 2) * 64 + 32 * held, v = 0x40 + (k // 2) * 32. Atlas: x = k * 64 + held * 32.
# Gadget icons (0x80081744, table 0x800B2254: u8 u, u8 v, u16 CLUT per gadget 0..9): tpage 0x1E, raw (opaque).
EXE_ICONS = 0x800B2254
ICON_PAGE = (896, 256)


def read_exe(disc):
    """(bytes, load address) of the boot EXE."""
    import struct
    lba, n = disc.find(EXE_NAME)
    exe = disc.read(lba, n)
    return exe, struct.unpack_from('<I', exe, 0x18)[0]


def exe_at(exe, addr, n):
    data, base = exe
    o = addr - base + 0x800
    return data[o:o + n]


def exe_str(exe, addr):
    data, base = exe
    o = addr - base + 0x800
    return data[o:data.index(b'\0', o)]


def load_menu_vram(disc):
    v = np.zeros((512, 1024), np.uint16)
    for e in MENU_ENTRIES:
        apeexport.tim_stream(disc.entry(e), v)
    return v


def texels4(vram, tx, ty, u, v, w, h, clut):
    """15-bit colours of a 4-bit sprite (0 = transparent)."""
    cx, cy = clut
    us = np.arange(u, u + w)
    words = vram[ty + v:ty + v + h, tx + (us >> 2)].astype(np.uint32)
    return vram[cy, cx + ((words >> ((us & 3) * 4)) & 15)].astype(np.uint32)


def rgb8(c, shade=0x80):
    return np.stack([((c & 31) << 3) * shade // 0x80, (((c >> 5) & 31) << 3) * shade // 0x80,
                     (((c >> 10) & 31) << 3) * shade // 0x80], -1)


def part_rgba(c, kind, shade=0x80):
    """RGBA for one draw kind. opaque: alpha 255 on every non-zero texel; semi: STP texels 128; add / sub: the amount
    to add / subtract in RGB, alpha 255 where a texel is drawn (an add / sub texel without STP would be opaque on the
    PS1: none exist in these parts, checked by the tests)."""
    a = np.where(c == 0, 0, 255)
    if kind == 'semi':
        a = np.where(c == 0, 0, np.where(c & 0x8000, 128, 255))
    rgb = rgb8(c, shade) * (a[..., None] > 0)
    return np.concatenate([rgb, a[..., None]], -1).astype(np.uint8)


def icon_table(exe):
    import struct
    raw = exe_at(exe, EXE_ICONS, 40)
    return [(raw[4 * k], raw[4 * k + 1], struct.unpack_from('<H', raw, 4 * k + 2)[0]) for k in range(10)]


def font_tables(exe):
    import struct
    widths = exe_at(exe, EXE_WIDTHS, 512)   # 0x8008DE68 indexes it with code | 0x100 for 0x0A n (bytes past 256)
    raw = exe_at(exe, EXE_FONT_ICONS, 8 * 16)
    icons = [struct.unpack_from('<4H', raw, 8 * k) for k in range(16)]   # CLUT, uv, w, h
    return widths, icons


def text_ops(s, widths, icons, x=0, y=0):
    """The sprites the EXE text printer (0x8008DDC8 -> 0x8008D9D0) adds for string s at pen (x, y), in the order it
    adds them: (x, y, tpage x, tpage y, u, v, w, h, CLUT (x, y), mode) with mode 'sub' (font glyph: raw, mode 2) or
    'opaque' (0x0A n icon: raw, no semi-transparency). Returns (ops, pen x at the end)."""
    ops, i, x0 = [], 0, x
    while i < len(s):
        c = s[i]; i += 1
        if c == 0x0A or c == 0x0B:
            n = s[i]; i += 1
            if c == 0x0B:
                raise ValueError('code 0x0B (digits) not used by the menu')
            clut, uv, w, h = icons[n]
            ops.append((x, y - ((h - 16) >> 1), FONT_PAGE[0], FONT_PAGE[1], uv & 255, uv >> 8, w, h,
                        ((clut & 63) * 16, clut >> 6), 'opaque'))
            x += w + 2
            continue
        if c == 0x0D:
            x, y = x0, y + 18
            continue
        if c < 0x10:
            continue
        w = widths[c]
        for dx in (0, 1):
            ops.append((x + dx, y, FONT_PAGE[0], FONT_PAGE[1], (c & 15) * 16, ((c >> 4) & 7) * 16, w, 16,
                        (FONT_CLUT[0], FONT_CLUT[1] + (c >> 7)), 'font'))
        x += w + (0 if c in (0xCC, 0xCE) else 1)
    return ops, x


def text_width(s, widths):
    """0x8008DE68: sum of widths[code] without the 1-px gaps; 0x0A n / 0x0B n read widths[0x100 / 0x200 | n]."""
    w, i = 0, 0
    while i < len(s):
        c = s[i]; i += 1
        if c in (0x0A, 0x0B):
            c = s[i] | (0x100 if c == 0x0A else 0x200); i += 1
        w += widths[c] if c < len(widths) else 0
    return w


def composite(vram, ops, W, H):
    """Exact result of the ops drawn the PS1 way (all in one ordering-table slot: drawn in REVERSE order of adding) on
    an unknown background B: every pixel ends as either a constant (an opaque write, minus the subtractions after it)
    or B minus the sum of the subtractions. Returns (opaque RGBA, subtract RGBA) of size H x W."""
    C = np.zeros((H, W, 3), np.int32); S = np.zeros((H, W, 3), np.int32); has = np.zeros((H, W), bool)
    for (x, y, tx, ty, u, v, w, h, clut, mode) in reversed(ops):
        c = texels4(vram, tx, ty, u, v, w, h, clut)
        col = rgb8(c).astype(np.int32)
        sl = (slice(y, y + h), slice(x, x + w))
        on = c != 0
        if mode == 'font':
            sub = on & ((c & 0x8000) != 0)
            opq = on & ((c & 0x8000) == 0)
        else:
            sub = np.zeros_like(on); opq = on
        Cs, Ss, hs = C[sl], S[sl], has[sl]
        Ss[sub] += col[sub]
        Cs[opq] = col[opq]; Ss[opq] = 0; hs[opq] = True
    op = np.zeros((H, W, 4), np.uint8); sb = np.zeros((H, W, 4), np.uint8)
    op[..., :3] = np.clip(C - S, 0, 255) * has[..., None]; op[..., 3] = has * 255
    t = ~has & (S.max(-1) > 0)
    sb[..., :3] = np.clip(S, 0, 255) * t[..., None]; sb[..., 3] = t * 255
    return op, sb


def menu_strings(exe):
    """{'names': [8], 'lines': [8][3], 'return': bytes} (EXE table 0x800B25A0; the menu prints lines 1-3 only)."""
    import struct
    ptr = struct.unpack('<40I', exe_at(exe, EXE_TEXT, 160))
    names = [exe_str(exe, ptr[5 * g]) for g in range(8)]
    lines = [[exe_str(exe, ptr[5 * g + j]) for j in (1, 2, 3)] for g in range(8)]
    return {'names': names, 'lines': lines, 'return': exe_str(exe, EXE_RETURN)}


def menu_text_atlas(vram, exe):
    widths, icons = font_tables(exe)
    st = menu_strings(exe)
    out = np.zeros(TEXT_SIZE + (4,), np.uint8)
    rows = [(st['names'][g], TEXT_NAME_X - text_width(st['names'][g], widths) // 2) for g in range(8)]
    rows += [(st['lines'][g][j], 0) for g in range(8) for j in range(3)]
    for r, (s, x) in enumerate(rows):
        op, sb = composite(vram, text_ops(s, widths, icons, x, 0)[0], 512, TEXT_ROW)
        out[r * TEXT_ROW:(r + 1) * TEXT_ROW, :512] = op
        out[r * TEXT_ROW:(r + 1) * TEXT_ROW, 512:] = sb
    return out


def dial_layers(vram):
    """The air dial as (opaque layer, additive layer) RGBA 64 x 64 (see DIAL)."""
    tx, ty, u, v, w, h, clut = DIAL
    c = texels4(vram, tx, ty, u, v, w, h, clut)
    stp = (c & 0x8000) != 0
    opq = np.where(stp, 0, c)
    add = np.where(stp, c, 0)
    return part_rgba(opq, 'opaque'), part_rgba(add, 'add')


def menu_atlas(vram, exe):
    out = np.zeros(MENU_SIZE + (4,), np.uint8)
    for name, (tx, ty, u, v, w, h, clut, kind) in MENU_PARTS.items():
        x, y = MENU_POS[name]
        out[y:y + h, x:x + w] = part_rgba(texels4(vram, tx, ty, u, v, w, h, clut), kind,
                                          PANEL_SHADE if name == 'panel' else 0x80)
    x0, y0 = MENU_POS['icons']
    for k, (u, v, clut) in enumerate(icon_table(exe)):
        c = texels4(vram, ICON_PAGE[0], ICON_PAGE[1], u, v, 32, 32, ((clut & 63) * 16, clut >> 6))
        out[y0:y0 + 32, x0 + 32 * k:x0 + 32 * (k + 1)] = part_rgba(c, 'opaque')
    x0, y0 = MENU_POS['buttons']
    for k in range(4):
        for held in (0, 1):
            c = texels4(vram, 832, 256, (k % 2) * 64 + 32 * held, 0x40 + (k // 2) * 32, 32, 32, (880, 481 + k))
            out[y0:y0 + 32, x0 + 64 * k + 32 * held:x0 + 64 * k + 32 * held + 32] = part_rgba(c, 'semi')
    for key, img in zip(('dial', 'dial_add'), dial_layers(vram)):
        x, y = MENU_POS[key]
        out[y:y + 64, x:x + 64] = img
    widths, icons = font_tables(exe)
    op, sb = composite(vram, text_ops(menu_strings(exe)['return'], widths, icons, 0, 0)[0], *RETURN_SIZE)
    for key, img in (('return', op), ('return_sub', sb)):
        x, y = MENU_POS[key]
        out[y:y + RETURN_SIZE[1], x:x + RETURN_SIZE[0]] = img
    return out


def export_menu(disc_path, addon_base):
    """Write materials/spikegmod/hud/gadget_menu(.vtf/.vmt) and gadget_menu_text(.vtf/.vmt). Returns the two .vtf paths."""
    with open_disc(disc_path) as disc:
        vram = load_menu_vram(disc)
        exe = read_exe(disc)
    out = os.path.join(addon_base, MAT_DIR)
    os.makedirs(out, exist_ok=True)
    paths = []
    for name, img in ((MENU_ATLAS, menu_atlas(vram, exe)), (MENU_TEXT_ATLAS, menu_text_atlas(vram, exe))):
        p = os.path.join(out, name + '.vtf')
        vtf.write_vtf(p, img, 'vanilla')
        write_vmt(os.path.join(out, name + '.vmt'), 'spikegmod/hud/' + name)
        paths.append(p)
    return paths
