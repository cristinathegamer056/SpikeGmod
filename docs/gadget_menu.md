# Gadget menu (Select): vanilla study and the redraw (helper/menu, 2026-12-10)

User decision (2026-12-10): the gadget menu must look like vanilla Ape Escape's own gadget menu.
Sources. EXE = static disassembly of the boot EXE in research/captures/fossil_field_ram1.bin (helper scratch
wt/menu-scratch/menu.asm, helpers.asm: not in git); tables and text also read from SCUS_944.23 on the disc (same
bytes, builder/tests/test_hudtex.py). GAME DATA = DAT entries 9, 6, 3 (VRAM; equal to the live capture
gadget_vram.npy). Reference shots: build/gadget_previews/more/ingame/msheet.png, nsheet.png (recomp shots: its
widescreen fix squashes 2-D toward three anchors and widens the 3-D view, so they are 0.75x narrower around the
anchors; the EXE positions below agree with them after that squash: e.g. cursor columns 64/112/160/208 -> 48/84/168/204).
No research-copy run. Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE.

## 1. What Select does (EXE)
- Play: Select pressed (0x8005C31C, not in game modes 7 / 0xE) -> 0x8007292C (stops two looping sounds) ->
  0x8007F56C(0xA) sets the "open on the gadget page" flag -> sound 2. The menu is a page of the PAUSE MENU: its loop
  0x8007FA4C freezes the game, keeps the last frame (StoreImage 384 x 240) and blurs it 4 lines per frame from the
  bottom (0x8007F9D0 / 0x8007F848: about 2 s until the whole frame is soft). Each loop frame adds 1 to the logic tick.
- Page state 0xA (jump table 0x800A60F8[9] = 0x8008052C), cursor = cell 0 on every opening (0x8007FCA0: s4 = 0).
- D-pad (0x80080A6C): one direction per sample, left > right > up > down, sound 0 on any D-pad press; wrap in the row
  / column (core/controls.lua menuMove). A D-pad sample reads no face button.
- Face buttons (0x80080AFC): triangle, square, circle, cross, the FIRST pressed wins. Gate 0x80066F50 (no change while
  swimming) and the unlock bit 0x800F51C4 bit k, else sound 0x30. Else: if the held gadget is the slot's, Spike takes
  the new one (0x8007AC64); swap 0x80081144; slot = cell; sound 0x24.
- Start: back to the pause menu's main page (state 2), sound 1. Select: close (state 3: the pause ring flies out for
  16 frames, then play resumes), sound 1.
- The in-play HUD (cookies, lives, monkey row) is not drawn on this page (0x80080EDC: states 0xA-0xC skip it); the
  button cross is (0x80081664).

## 2. Layout (PS1 pixels of the 384 x 240 picture; EXE)
Draw order: all 2-D prims are linked into ONE ordering-table slot, so the PS1 draws them in reverse order of adding;
the 3-D gadgets sort in front of that slot.

| Element | Where | Art | Mode | Source |
|---|---|---|---|---|
| Panels | (8, 56) 256 x 104 and (8, 162) 368 x 64, 8x8 tiles | 9-slice 24x24, tpage 0x1A u 0x80-0x97 v 0xA0-0xB7, CLUT 0x77AB | mode 2 (background minus texel x 0x60/0x80) | 0x80081F18 |
| Title "GADGET" | glides from (128, 60) to (120, 30): cur = trunc((2 cur + target) / 3) per frame; kept between openings | 128 x 16, tpage 0x1A u 0x80 v 0x00, CLUT 0x79EB (sheet: GADGET / OPTION / STATUS / EXIT) | opaque | 0x80081D54, table 0x800B264C, targets 0x80081C4C |
| Button cross | triangle (312, 40), square (286, 56), circle (338, 56), cross (312, 72) | symbol 32x32 at (x-16, y-16): tpage 0x1D, u (k % 2) 64 + 32 held, v 0x40 + (k / 2) 32, CLUT 0x7877 + 0x40 k; gadget icon 32x32 at (x-16, y-17), 3 px lower (y-14) on the held one: tpage 0x1E, table 0x800B2254 | symbol mode 0, icon opaque | 0x80081664 |
| Halo | 48 x 48 at the held button (x-24, y-23), eased pos = (pos + target) >> 1 per frame | tpage 0x1D u 0xC0 v 0x50, CLUT 0x363F | mode 1 (add) | 0x800818E0 |
| Cursor | box origin (48 col + 48, 48 row + 64); 4 corners 16x16 at origin - p + (i, j)(2p + 16); p = pulse | tpage 0x1D u 0x80 / 0x90 v 0x40 / 0x50, CLUT 0x70F7 | mode 1 | 0x800805CC |
| Pulse | p = (a < 8 ? a : (a - 8) xor 7) >> 1, a = tick & 15 (0 0 1 1 2 2 3 3 3 3 2 2 1 1 0 0) | | | 0x800805D8 |
| Name | centred under the cursor: x = box x + 16 - width / 2, y = box y + 32 | font | | 0x800806F0 |
| Description | lines 1-3 of the gadget's text at (16, 168 / 184 / 200) | font | | 0x8008073C |
| Return | (276, 138): Start icon (font icon 9, 19 x 17) + "Return" | font | | 0x80080A40, string 0x800B269C |
| Gadgets | 3-D, 2 rows of 4 (below) | gadget models | | 0x80080550 |
Name and description are drawn only for an unlocked gadget.

### 3-D cells (EXE 0x80080550..0x80080A38)
matrix = diag(1, 3040/4096, 1) (0x800AF0A0) x RotY((tick + cell) x 32) x RotZ(0x8C8 = 197.6 deg) x scale (1 for the
cursor's cell, 0x800/4096 = 0.5 for the others), translation (96 col - 256, 96 row - 64, 0x290); GTE H = 0x148,
screen offset (192, 120) (0x800829D8 restores it). RotZ / RotY order: 0x800306F0 mixes rows 0 / 1 (Z), 0x80030890
rows 0 / 2 (Y), both left-multiply. So every gadget leans 17.6 deg, turns about the screen's vertical axis at 32 / 4096
of a turn per frame (one turn in 128 frames, 4.3 s at 30 Hz) and the cells are a phase step apart. Cell origins on
the picture: (64 + 48 col, 88 + 48 row). Draw: 0 club 0x8009ABF4 (blade s 0.5, = our club.mdl), 1 net item 1 (the
rest pose of net.mdl), 2 radar 0x8009A574 (animated head), 3 slingback item 3, 4 hoop item 4, 5 punch 0x8007CAE0,
6 flyer item 6, 7 RC car item 7 + item 11. Locked: item 0 through 0x8001C918 (look not decoded).

### Font (EXE 0x8008DDC8 -> 0x8008D9D0, GAME DATA entry 6)
Page tpage 0x17 (VRAM 448, 256), 4-bit, cell 16x16: u = (c & 15) x 16, v = (c >> 4 & 7) x 16; two fonts share the
page through two CLUTs: (448, 496) for c < 0x80, (448, 497) for c >= 0x80 (each CLUT only sees 2 of the 4 bits).
Width table 0x800B3640; a glyph is drawn TWICE (x and x + 1, bold) as SPRT code 0x67 with draw mode 0xE1000257: STP
texels (0xB16B, the outline) SUBTRACT from the background, the body (0x73DF, 0x56D7) is opaque; pen + width + 1 (not
after 0xCC / 0xCE). 0x0A n = icon n of table 0x800B3738 (CLUT, uv, w, h; raw, y - (h - 16) / 2, pen + w + 2);
0x0B n = digits; 0x0D = new line (+18). Strings use the game's own encoding (A = 0x10, a = 0x30, space = 0xFF).
Text table 0x800B25A0: 5 pointers per gadget (name, 4 lines; the menu prints lines 1-3).

### Sounds (EXE)
| When | Id | Exported as |
|---|---|---|
| open (Select in play) | 2 | ui_menu |
| D-pad move | 0 | ui_move (helper/polish) |
| assign | 0x24 | spike_gadget_switch |
| locked / no change | 0x30 | ui_denied |
| close (Select) / back (Start) | 1 | ui_close (helper/polish) |

## 3. Our redraw (spikegmod/gadget_menu.lua, builder/hudtex.py export_menu)
- Builder: `gadget_menu.vtf` 512 x 128 (icons 0-9, button symbols plain / held, cursor, halo, panel, title, Return
  line) and `gadget_menu_text.vtf` 1024 x 512 (names rows 0-7, descriptions 8 + 3g + j; x 0-511 opaque layer,
  512-1023 subtract layer). The text is composited at build time the PS1 way: replaying the sprites in reverse order
  gives, per pixel, either a constant (opaque, minus later subtractions) or background minus a sum, so two layers
  are exact on any background. Pixel-identical to the live VRAM capture (test_hudtex DiscMenuTests). Point sampled,
  one mip. No game data in git: the art and the text are written into the build from the player's disc.
- Lua: `M.layout` returns the vanilla draw list (tested); the HUD paints it through `M.mapper`: the page in the
  centred 4:3 picture (core/hud_layout.lua frame_tl), the button cross at the top-right corner (`spike_hud_anchor`
  edge = screen edge, 43 = picture edge); both edges of every sprite are rounded (no seams between the 8x8 tiles).
  Blend modes: mode 2 = `render.OverrideBlend` REVERSE_SUBTRACT (dst - src), mode 1 = ADD, mode 0 = alpha 128.
- 3-D cells: ClientsideModel of the gadget weapon's WorldModel drawn in `cam.Start3D` over the 4:3 picture with
  fov 2 atan(160 / 328) = 52.0 deg and a RenderMultiply matrix = the EXE matrix (with psx = 4 C^T q, the exporter's
  frame, and the PS1 pixel aspect 320/384 on the horizontal); test_model_matrix_matches_gte checks it projects
  exactly where the GTE would. Engine lighting off (the PS1 gadgets are unlit).
- Title glide, halo ease, pulse and spin run on a 30 Hz tick while the menu is open.

### CHOICE / GUESS
- CHOICE: no pause, no frozen / blurred background (GMod multiplayer); no closing ring animation; Start in the menu
  is not the pause page (GMod's own menu as before).
- CHOICE: gadgets without a GMod model (radar until helper/radar's model exists, hoop, punch, flyer, RC car) show
  their vanilla HUD icon at the cell (32 px selected, 16 px others: GUESS size); gadgets with no GMod weapon are
  locked: greyed icon (draw colour 80/255: GUESS), no text, sound 0x30 (vanilla's locked rule).
- CHOICE: 3-D gadgets are GMod's models at screen resolution (not 240p), z-buffered (vanilla: ordering table).
- GUESS: 30 Hz menu loop (0x8002E520(2) read as VSync(2)). The halo position is shared with the in-play gadget
  cross (one variable 0x800F51B4, helper/gadgethud): it snaps only when it has none yet (first draw / respawn).
- The radar's class `spike_radar` is in core/controls.lua MENU_GADGETS[2] (helper/polish; the menu's own fill-in is gone).
- The in-play HUD (cookies, lives, monkey row, chips, the radar's L2 chip) is hidden while the menu is open, as
  vanilla (hud.lua `SpikeGmod.HudHidden`, helper/polish). CHOICE: its timers keep running (no pause).

## 4. Check by hand (user's eyes)
1. Open the menu (Select / B): dark panels, GADGET title glides up on the first opening, the cross top right with
   the club on triangle and the orange halo, cursor corners breathing on Stun Club, name under it, two description
   lines in the lower panel, "Return" with the grey Start arrow.
2. The club, net and slingback turn slowly, leaning; the selected one is twice as big.
3. Move with the D-pad / arrows: name and description follow; locked cells (hoop, punch, flyer, car) show a grey
   icon and no text; a face button there gives the denied sound.
4. Assign the slingback to triangle while holding the club: Spike takes the slingback, the cross icon moves and the
   halo glides; the held icon sits 3 px lower.
5. Resolutions: 16:9, 4:3, 21:9 (GMod restart each): page centred and crisp, no seams in the panels, cross at the
   right edge (spike_hud_anchor edge) or inside the picture (43).
6. Panel darkness and text outline (subtract blending): compare with the vanilla shot.
