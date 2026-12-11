# HUD: Ape Escape's in-game HUD and our monkey row (helper/texhud, 2026-12-09)

Sources: EXE = disassembly of a Fossil Field RAM dump (research/captures/fossil_field_ram1.bin; code is the same in
gadget_club_ram.bin); GAME DATA = disc entry 9 decoded with builder/hudtex.py (equals the live VRAM capture
gadget_vram.npy, test_hudtex.test_matches_live_vram); screenshots = the Ape project's recomp shots
(<Ape Escape recompilation project> ...\20261206-s3\sweep-states\shots\city_park_k9.png,
n2.png). Those shots were taken with the recomp's widescreen HUD correction on (UI squashed 0.75 toward its anchor),
which is why their HUD sits narrower than the coordinates below; the coordinates are from the EXE.

## The vanilla in-game HUD
PS1 picture 384 x 240 (framebuffer in the VRAM captures is 384 wide), shown 4:3. HUD struct at 0x800F4DB0,
flags word +0x20 (bit 1 = lives, 4 = monkey row, 8 = lives drawer active, 0x10 = cookies ...), dispatcher 0x8005E2F8.

| Element | Where (PS1 px) | Look | Behaviour | Source |
|---|---|---|---|---|
| Gadget cross (4 face buttons) | top right: triangle (312,40), square (286,56), circle (338,56), cross (312,72) | PS button symbols + gadget icons, halo on the held one | always shown in play; air meter instead while swimming (implemented, below) | 0x80081664, table 0x800B2234 |
| Cookie stack (health, 5) | top left, from x 7 | 3D cookie models + flame | shows/hides (seen both ways in shots) | 0x80063628 path; shots |
| L2 chip (look mode) | bottom left | SPRT "L2" + Spike/binocular icon | lifts 20-28 px while lives show | 0x800691F8; 0x800958A0 |
| Lives | shirt (20,192), "x" (52,200), number (76,200) | big bubbly digits 24x24 (page 0x1D u0..71 v160..255, CLUT 880,496) | slide in/hold/out like the monkey row; on +1 life the OLD number shows, blinks 2-on/2-off, then the new number with a 1-px jitter (counter 52, blink < 26, new < 9) | 0x80095690, 0x80095600, 0x8005F770, 0x8005F87C |
| Monkey row | rightmost icon at (310,192), icons go LEFT | 32x32 sprites: glass dome / monkey head, 2 frames | slide in/hold/out (below) | 0x8009529C, 0x8005F2E0 |
| Energy chips | pause menu only (166/186, y slides) | big digits | pause | 0x8005FD80 |
| Time attack clock | (0xA0,0x20) | small digits (CLUT 880,497), clocks, medals | time attack | 0x8005F978, 0x8005F68C |

### Monkey row (implemented)
- Count: icons = level goal (+0x188 of 0x800F4350; Fossil Field 3, matches the "Capture 3 monkeys" screen), drawn only
  if the level has monkeys (+0x186 > 0). Icon i (0 = rightmost) uses the **glass dome** (u 0x80, CLUT 1008,232) if
  i < caught (+0x166, +1 per catch at 0x8005D7C4), else the **monkey head** (u 0xA0, CLUT 1008,233). (EXE)
  Reading "dome = caught" is the plain reading of that rule; s1_c6 (a cleared Primordial Ooze) shows only domes.
- Spacing: step = min(200 / n, 32) PS1 px (integer division). Sprite 32x32, texture page 0x0F (Spike's shared page),
  GP0 0x67 (raw, semi-transparent; mode 0 = 50 % for STP texels). (EXE)
- Animation: frame v 0x60 when tick % 10 < 6, else v 0x40 (6 ticks / 4 ticks). (EXE, tick 0x800EC350)
- Show/hide (0x8009529C, state +0xA, timer +8; one step per 30 Hz tick):
  start at 40 px below, slide up 2 px/tick (21 ticks), hold 41 ticks, slide down 2 px/tick (21 ticks), hidden.
  84 visible ticks = 2.8 s. Trigger 0x80095244(0) when Spike returns to normal play after a catch (0x8007BB94) and at
  0x80079C84 (context not traced; level start is a GUESS); 0x80095244(1) = visible at once (pause, 0x8007FB68). (EXE; "per tick" = per call, and the
  HUD runs once per 30 Hz logic tick: GUESS that it is never called twice in a tick)

## Our HUD (addon/spikegmod/lua/spikegmod/hud.lua + core/hud_layout.lua)
- Only the monkey row: the one element with a meaning in the sandbox. Icons = monkeys this player caught (domes,
  right) + free monkeys on the map (heads), capped at 20 icons (GUESS; free monkeys always keep their icons). Vanilla
  counts a fixed level goal; the sandbox has none, so this mapping is ours (GUESS).
- Shows on each catch (NWInt MonkeyCatches rises) and on (re)spawn (vanilla: after the catch / at level start), with
  the vanilla slide/hold/slide timing at 30 Hz. Console: `spike_hud_show`.
- Sprites: materials/spikegmod/hud/monkey_icons.vtf (64x64 atlas), written by the builder from the player's disc
  (builder/hudtex.py, vanilla point sampled, STP texels at alpha 128 = the exact 50 % blend). Drawn with point
  filtering. Without the build the old text counter ("Monkeys: N") is drawn bottom right.
- Dropped: the "Players: N" line (player catches have no vanilla HUD element).
- Not done (future, no sandbox mechanic yet or other helpers' area): cookie stack (could map to GMod health: 5 cookies
  = 100 HP, GUESS; needs the 3D cookie model), lives, energy chips (all done since by helper/health), L2 chip (with the
  camera's look mode), time attack. The gadget cross: helper/gadgethud (below).

### Scaling and aspect (choice)
- Height: one PS1 pixel = ScrH/240 (the 4:3 picture height; screens narrower than 4:3, e.g. 5:4, letterbox it).
  Width: one PS1 pixel = that x 320/384 (the PS1 pixel aspect on a 4:3 TV). 32x32 icons -> 120x144 at 1080p.
- Anchor `spike_hud_anchor edge` (default): the row keeps its vanilla distance from the RIGHT screen edge and the
  bottom (as the recomp's widescreen HUD and most widescreen HUD fixes do), so on 16:9 / 21:9 it sits in the corner
  instead of floating inside an invisible 4:3 box. `spike_hud_anchor 43` keeps it inside a centred 4:3 picture.
- `spike_hud_scale` (default 1 = vanilla size, NOT vanilla otherwise), `spike_hud 0` hides it.
- Tested layouts (tests/lua/test_hud_layout.lua): 1280x720, 1920x1080, 2560x1440, 1024x768, 2560x1080 (21:9), 1280x1024.

### Kill feed overlap (fixed by moving our HUD)
GMod's kill feed is top right; our old text counter was top right too. The vanilla row lives bottom right, so moving
to the vanilla place removes the overlap without touching GMod's kill feed (least vanilla-breaking: nothing of ours
is off its vanilla spot, and GMod's own HUD is unchanged). GMod's ammo panel is bottom right as well: while the
active weapon shows ammo (not our gadgets, they have none), the row is lifted by 12 % of the screen height (GUESS).

## Needs eyes (GMod restart per resolution)
- Bridge step 17 (tools/gmod_testplan.py): EYES shot 17_hud, plus state checks (hold, 4 icons, 3 caught, hidden after
  ~2.8 s). Resolution changes need a GMod restart: check at least 1920x1080 (16:9), 1280x1024 or 1024x768 (4:3/5:4) and
  2560x1080 (21:9) if the monitor allows. Look for: crisp pixels, no seams between atlas cells, row bottom right, no
  overlap with the kill feed or (with a gun) the ammo panel.
- Previews (not in git): build\hud_previews\.

## Gadget cross and air meter (helper/gadgethud, 2026-12-10)
User request: "in the vanilla ape escape, you had the gadgets / button layout on the top left of the screen". The EXE and
every capture put it at the TOP RIGHT (the top left holds the cookie stack); ported where vanilla draws it.
Sources: EXE = static disassembly of research/captures/fossil_field_ram1.bin (scripts in wt/gadgethud-scratch, not in
git); tables / instruction words read back from SCUS_944.23 on the disc in builder/tests/test_hudtex.py
DiscGadgetHudTests. Reference shot: research/captures/fossil_field_ram1.png (recomp, 2-D squashed 0.75 toward the right
edge: the port's draw list with the same squash lands on it, wt/gadgethud-scratch/preview_vanilla_vs_port.png).

### Vanilla (EXE)
- Drawn by 0x80081664 from the HUD dispatcher 0x8005E2F8 when HUD flag 0x20 is set; the flag is set (with 0x10 and 2)
  at level start (0x80031CEC, 0x8009B9A8) and cleared only with every flag at scene changes. No slide, no fade, no
  timer: always on screen in play. The same function draws the cross on the gadget menu page (0x80080CB0).
- Gates in order: Spike swimming (0x80068B7C: anims 70 / 71 / 73 / 74 / 76) -> the AIR METER 0x80081180 instead;
  0x80066F50 false (Spike mode G+0x150 = 1, 2, 3 (level vehicles, set from the gadget state bits 4 / 8 at 0x80060F50),
  9 or 11 (scene events)) -> nothing; held gadget (Spike +0xF2) = 9 (none; set at level init 0x8007B310) -> nothing;
  held = 3 -> the slingback ammo panel too (slingback.md). Death on land (anims 34 / 35) is none of these: the cross stays.
- Per slot k (0 triangle, 1 square, 2 circle, 3 cross; slots 0x800F51A8, centres table 0x800B2234): icon (if the slot
  is not 0xFF) SPRT 0x65 raw opaque 32 x 32 at (x - 16, y - 17), y - 14 when it is the held gadget, tpage 0x1E, uv and
  CLUT from table 0x800B2254; button symbol (always) SPRT 0x67 semi mode 0, 32 x 32 at (x - 16, y - 16), tpage 0x1D,
  u = (k % 2) 64 + 32 when the slot holds the held gadget (the lit symbol), v = 0x40 + (k / 2) 32, CLUT 0x7877 + 0x40 k.
- Halo (only if the held gadget is in a slot): 48 x 48, tpage 0x1D mode 1 (add), uv 0x50C0, CLUT 0x363F, position
  0x800F51B4 = (pos + target) >> 1 per call, target (x - 24, y - 23). One variable for the play HUD and the menu page;
  snapped at level init (0x8008197C from 0x8007B33C). The shift stops 1 px short going down (17 -> 48, not 49).
- One ordering-table slot: drawn halo, button 3, icon 3, ..., button 0, icon 0 (icons over buttons over halo).
- Air meter 0x80081180: dial 64 x 64 at (280, 28), tpage 0x1A mode 1 (raw: opaque texels + additive STP texels: the
  green outline), uv 0x00C0, CLUT 0x766B; under it one flat opaque quad (POLY_F4) per 15 air (HUD +0x18 = 0x800F4DC8,
  600 max = 20 s): ring radius 12..28 around (312, 60) from angle -0x800 (left) in 0x40 steps (40 segments = 225 deg,
  ending up right); rsin / rcos table 0x800A9DB0 = round(4096 sin) (checked on the disc). Colour: air < 150 red,
  < 300 yellow, else blue (0x3030FF).

### Port (core/hud_layout.lua cross_* / air_*, spikegmod/hud.lua "gadget cross", builder/hudtex.py)
- Sprites: the gadget menu atlas (materials/spikegmod/hud/gadget_menu: icons 0-9, button symbols plain / lit, halo)
  plus the dial as two layers at (384, 0) opaque and (448, 0) additive (builder/hudtex.py DIAL, dial_layers).
- Positions: PS1 pixels mapped like the other HUD elements: one PS1 line = picture height / 240, one column = that x
  320/384; x keeps its distance from the right screen edge (`spike_hud_anchor edge`; `43` = inside the centred 4:3
  picture), y from the picture's top; `spike_hud_scale` grows it from the top-right corner; `spike_hud 0` hides it.
  1280 x 720: triangle button at (1060, 72) 80 x 96, halo (1040, 51) 120 x 144 (tests/lua/test_gadget_hud.lua).
- Driven by `spike_gadget_slots` (the slots), the active weapon (the held gadget: core/controls.lua MENU_GADGETS),
  movement.lua `M.Air` (swimming + the vanilla air meter value). The halo shares gadget_menu.lua's position.
- CHOICE: an active weapon that is not one of Spike's gadgets (physgun, toolgun, guns) = vanilla "no gadget" (held 9):
  nothing drawn. CHOICE: Spike players only. CHOICE: a dead Spike keeps the last cross (GMod strips the weapons at
  death; vanilla keeps drawing it during the death anim); died while swimming -> the air dial with the last air.
  CHOICE: keyboard players see the vanilla PS symbols (number keys 1-4 = triangle, square, circle, cross).
- Hidden while the gadget menu is open (the page draws the same cross; vanilla draws it once there too).
- Look mode (L2): unchanged, the HUD stays (camera study: "HUD stays").
- GMod's kill feed is drawn top right too and can overlap the cross when kills happen (not changed: hud.lua only
  hides GMod's health number; see the report).
- GUESS: the PS1 quad edge rule (right / bottom edges not drawn) is not copied: GMod's DrawPoly fills the whole quad.
- Testplan step `gadgethud` (tools/gmod_testplan.py): needs the GMod window at 1280 x 720; checks the debug draw list
  (7 sprites, halo, positions), shots gadgethud_club / gadgethud_net plus _zoom crops.
