# Slingback Shooter (vanilla) — helper/sling, 2026-12-10

Spike's third gadget (index 3), built to behave like vanilla Ape Escape. Sources: static disassembly of the RAM capture
(`build/archive/controlsstudy-scratch/all.asm`, EXE addresses), disc entry 8 (GAME DATA), one short live session in
the research copy (slot 8, 2026-12-10, MEASURED). Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE.
Corrections to `docs/gadgets_study.md`: up to **4** pellets at once (not 3), and the shot sounds are the anim events
31 / 32 (118 / 119 belong to projectile kinds 4 / 5, not the slingback).

## Files
| what | where |
|---|---|
| weapon (Q menu "Ape Escape", slot 1 / pos 4), band drawing | `addon/spikegmod/lua/weapons/spike_slingback.lua` |
| pellet entity | `addon/spikegmod/lua/entities/spike_slingback_shot.lua` |
| numbers and pure rules (flight, ends, auto-aim, ammo, lock-on) | `core/gadget_rules.lua` `M.SLING*` |
| pull / aim / release machine | `core/swing.lua` `stepSling` |
| server glue (fire, lock-on, ammo, NW ints) | `spikegmod/input_sv.lua` "Slingback Shooter" block |
| client: ammo button, back-push flag, mouse rest direction | `spikegmod/input.lua` block, `core/mouse_flick.lua` `cfg.restY` |
| monkey / player effect | `spikegmod/catch.lua` `Catch.SlingHit` |
| models (Y, 3 pellets) | `builder/gadgetmodels.py` `slingback_parts`, `SHOTS` |
| anim names (set e8_4) | `builder/apeexport.py` helper/sling block |
| sounds + anim events | `builder/soundexport.py` sling rows, `sling_sound_events` |
| tests | `tests/lua/test_sling.lua`, `builder/tests/test_gadgetmodels.py` `TestSlingback`, testplan step `sling` |

## The gesture (EXE transition rows, GAME DATA set e8_4)
Rows {current, condition, next, action} (entry 8 +0x2BBD4, walked by 0x800649D8):

| from | condition | to | note |
|---|---|---|---|
| idle 0 / jog 3 / run 5 | -8 (right stick NOT idle) | 128 | any stick direction starts the pull |
| air 8/9/10/54 | 43 (0x1F800062 & 0xC, not decoded) | 128 | GUESS: not wired in GMod (air pull) |
| crouch 17 / crawl 19 | 33 (a push "back" in the last 10 samples) | 133 | back = against the facing (GUESS reference) |
| 128 | 30 (anim ended) | 129 | |
| 129 | 8 (stick idle) | 0 | **cancel, no shot** |
| 129 → 130 → 131 | 30 | | |
| 131 | 8 | 132, action 8 = FIRE | release fires |
| 131 / 134 | 30 | same | the aim loops: no hold limit |
| 132 | 30 | 0 | |
| 133 → 134 | 30 | | |
| 134 | 8 | 135, action 8 = FIRE | |
| 135 | 30 | 17 | back to crouch |

Anims (GAME DATA ranges +0x2BBB4; frames at 1 per tick): 128 `sling_pull_start` 4, 129 `sling_pull` 1,
130 `sling_stretch` 6, 131 `sling_aim` 30 loop, 132 `sling_fire` 10, 133 `sling_crouch_pull` 10,
134 `sling_crouch_aim` 20 loop, 135 `sling_crouch_fire` 12. Events (+0x2BC48): 128/133 frame 0 sound 31
(`sling_pull`), 132/135 frame 0 sound 32 (`sling_release`).

Turning: range flags & 0xF = 5 for 128-131, 133, 134 (EXE 0x80061A20): while the stick is out Spike turns toward
the **negated** stick world vector by 0x38/4096 turn = **4.921875°/tick**. 132 / 135 (mode 3) do not turn.
So "pull toward you" aims away from the camera. Spike stands while slinging (SpikeSwingLock; speed nibbles 8 / 0 as
the club; exact slide-to-stop GUESS).

Latency: MEASURED once — stick centred at tick 2535, pellet alive (life 29) at tick 2536 → 1 tick
(`Swing.SLING_LATENCY = 1`). Pull start to 131: 128 at ~2502, 130 by 2506, 131 by 2513 (matches 4 + 1 + 6).

## The shot (EXE 0x8007AA98 fire, 0x80085630 / 0x80085254 spawner, 0x80084C94 projectile, 0x800856FC pellet)
- Ammo type 0x800F51C0: 0 → kind 1 normal (unlimited); 1 → kind 2 explosive while counter 1 > 0; 2 → kind 3 homing
  while counter 2 > 0; empty → kind 1. A shot takes one from its counter.
- Direction: auto-aim 0x8007CDFC(feet, facing, 400): nearest target of the list 0x800F51F0 (monkeys' +0x1C points,
  MEASURED in the list) with |unit(target − feet) − facing| < 400/4096, vertical part halved (~5.6° cone); else the
  facing. In the L2 view the camera direction (not wired: GMod has no L2 view on the slingback, CHOICE).
- Spawn: Spike's +0x1C point = MEASURED 82 PSX above the feet on his axis (20.5 u). Speed unit/20 = 204.8 PSX/tick
  = **51.2 u/tick** (MEASURED vel (−15, −7, 204)). Life **30** (moves 29 times ≈ 1485 u). Body radius 64 PSX = 16 u.
  Max **4** pellets (records 0x800BF300); no free record → no pellet.
- Kind 3: 3 pellets at 0 / ±0xAA (±14.9°, yaw GUESS), each with its lock-on target; with a target: life 90,
  start vy 60 PSX up, homing v = v·925/1024 + unit(target + 64 up − pos)·16, each axis clamped to ±96 PSX.
- Ends (projectile status 1): kind 1 → ricochet (v = −v/8 horizontally, up rand&63, gravity 12/tick, bounces at
  ground + 32 with vx,vz /2 and vy = −vy/3, gone when the bounce rises < 19 or after 60 ticks); kind 2 → blast
  (radius 48·t PSX for t = 1..9, attack 0xE36); kind 3 → gone. Timeout: gone, no sound.
- Sounds (projectile +0x26 object / +0x27 wall): kind 1 95 / 34, kind 2 121 / 121, kind 3 79 / 79.
  Lock-on 24, ammo change 3, water 114 (not wired).
- Rumble (1, 110, 4) from the spawner (0x80085254) on every shot: not wired (core/rumble.lua is not this helper's; NEXT).
- Lock-on (EXE 0x8007A32C, per tick in 131 while type 2 has shots): the auto-aim target takes the first free of
  3 slots (sound 24); locks drop outside 131 and on an ammo change.
- Ammo change (R3, EXE 0x8009ADA8 → 0x8007AD48): type = (type + 1) % 3, sound 3, locks dropped. GMod: pad right
  stick click, keyboard R (+reload). Start ammo for kinds 2 / 3: cvar `spike_sling_ammo_start` (default 0 = vanilla
  start without pickups; CHOICE).

## Ammo panel and ammo rules (helper/ammohud, EXE static disassembly 2026-12-10; NOT seen live)
- **Fire** (0x8007AA98, checked again): type 1 / 2 with its counter > 0 -> kind 2 / 3 and the counter - 1 (one per
  shot, also for homing's 3 pellets); counter 0 -> kind 1 normal, nothing taken, the type stays selected. (Game modes
  G+0x124 = 0x20 / G+0x120 = 0x13 fire kind 2 / 3 without taking a shot: not wired.) input_sv.lua already did this.
- **Cycle** (R3 -> 0x8007AC64(3, 3) -> 0x8007AD48): (type + 1) % 3 always, empty types included (no skip), sound 3,
  +0x9A = 28 (counted down in the drawer, no reader found), locks dropped.
- **Picking the slingback** from another gadget (0x8007AC64(3, old) with Spike +0xF2 != 3 -> 0x8007ADB4): type = 0,
  panel x (0x800F51B8) = 400, +0x9C = 1. GMod: weapons/spike_slingback.lua Deploy -> input_sv.lua IN.SlingSelect.
- **Counts survive a death**: 0x800F51C1 / C2 are written only by the pickups (0x80078C14 / 0x80078C50), the fire, a
  special setup (0x8007B0DC: 9 / 5) and the save loader (0x80095F5C; saved at 0x80095E08). GMod: the PlayerSpawn
  hook no longer clears them (it did before: ammo was lost on every respawn). The cvar start applies to the first spawn.
- **Panel** (drawer 0x800813D8, called from 0x800816F4 every tick only while Spike +0xF2 = 3, i.e. the slingback is
  the held gadget, in normal play; hidden on the gadget menu page like the rest of the HUD). Positions in PS1 px of
  the 384 x 240 picture (the brief's "320 x 240" is not the frame: display mode 384, as docs/HUD.md):
  rows k = 0 normal, 1 explosive, 2 homing at y = 90 + 12 k; x = the slide value (300 when in).
  | piece | where | size | texture (tpage 0x1A, 4-bit) |
  |---|---|---|---|
  | icon k | (x + 21, y) | 16 x 16 | table 0x800B2728: u/v 0xE0/0x40, 0xF0/0x40, 0xE0/0x50; CLUT 0x742B / 0x74AB / 0x752B; GP0 0x65 (opaque) |
  | count | (x + 37, y + 3) | normal: infinity 16 x 11 (u 0x10 v 0x96); others two digits 8 x 11, leading zero kept, u (d % 4) * 8, v 0x80 + (d / 4) * 11 | CLUT 0x756B, GP0 0x65 |
  | bar (selected row only) | (x + 14, y) | 48 x 16, twice | u 0x40 v 0xA0 CLUT 0x786B semi mode 0, then u 0x40 v 0xB0 CLUT 0x78AB semi mode 2 (subtract) |
  One ordering-table slot: the PS1 draws it in reverse order (row 2 first; per row subtract bar, semi bar, count, icon).
  Slide: drawn at x, then x - 10 (300 once x < 310): 400, 390, ..., 310, 300 = 10 ticks in from off-screen. The
  slide-out branch (+0x9C <= 0, 0x800815C8) is unreachable in practice; putting the slingback away just stops the draw.
- Sprites: builder/hudtex.py sling_atlas -> materials/spikegmod/hud/sling_ammo (128 x 64), pixel-identical to the
  live VRAM capture gadget_vram.npy. Layout: core/hud_layout.lua sling_*; drawn by spikegmod/hud.lua (HUDPaint
  "spikegmod_sling_hud"), anchored to the right edge like the monkey row (spike_hud, spike_hud_scale, spike_hud_anchor).
- CHOICE: any player holding the slingback gets the panel (the counts work for other models too); counts drawn capped
  at 99 (vanilla cap 9). GUESS: hidden while dead; the special-anim case (0x80068B7C: Spike anims 0x46-0x4C draw
  something else) is not wired.

## Effect on monkeys (EXE, NOT seen live)
Pellet bodies are kind 7, the blast kind 6; both report class 0xB (fp = 0xB0000000 at 0x80078104), so the monkey
runs the club path on attack & 0xF0 (0x80041280 / 0x800420C4): 0x20 stun (−400, 50 ticks), 0x30 long stun (−500,
85 ticks), else flinch (anim 0x40, −300). Normal 0xD02 → **flinch**, homing 0xF24 → **stun**, explosive / blast
0xE36 → **long stun**. CHOICE: the GMod monkey has no long stun, it gets `Stun()`. Players (spike_pvp): flinch →
the club's flinch, stun → the club's freeze (CHOICE; vanilla has no other players). Players are never auto-aimed.

## In hand (EXE draw fn 0x8009AD60)
Item 3 of block 0 (desc 0x800EC090, 14 v / 15 f, untextured) drawn with M15 (bone 14, right hand) **as is** →
gadget_draw offsets all zero. Band: gouraud line tip B (vertex 5 (21, 61, −42)) → centre → tip A (vertex 1
(21, 58, 33)), colours (136, 119, 102) / (187, 187, 204). Centre: in 129-131, 133, 134 Spike's vertex 325 (bone 15,
left hand, local (28, −9, 4)); otherwise eased each tick c = (c + midpoint − 32 PSX)/2. Not drawn in L2 view.
GMod draws it with `render.DrawLine` (4 segments per half for the colour ramp).

## L2 targeting (EXE, static disassembly 2026-12-10; nothing here was seen live)
- **Entering** (camera rig fn 0x80048454, L2 pressed): gadget 3 held -> 0x8004B4B8 sets control block 0x800E68D0
  +0x46 = 1 (sound 4); pressed again -> 0x8004B510 clears it (sound 5). Allowed from anims 0, 3, 5, 8-10, 16, 17,
  19 and 128-135 (also mid-pull). Club / net -> 0x80048398 = the plain look mode (+0x32, also sounds 4 / 5);
  radar (gadget 2) -> nothing here. +0x46 = 1 clears +0x32 (0x8004ACC4): one view, not two.
- **View**: the same look path of the camera tick (0x8004AC84, control +6 = 2): eye = Spike's x/z, 200 above the feet
  (120 when his posture is crouch, +0x70 & 0xF0 = 0x80), target 2048 ahead. The left stick turns **Spike's facing**
  by stick x / 4 per tick (+-0x18 with the D-pad) and the view follows it; pitch = target y += 2 x stick y (D-pad
  up/down +-0x100), clamped to eye - 0xABC .. eye + 0x400 (targeting) / + 0x734 (plain look). No FOV change (H
  stays 328; no write to it on this path).
- **Spike's input** (0x80060A30): in any look mode Spike gets no left stick, no L1/L2/R1/R2 (buttons & 0xFA, then
  & 0x2F0: face buttons and L3 only). Only with +0x46 = 1 the right stick's state (+0x17A) and strength (+0x182) are
  copied (0x80060B44); push events and stick-vs-facing are zeroed. So: in plain look mode no gadget works (club /
  net do nothing, as measured); in targeting the slingback pull / aim / release works, the crouch row (cond 33) never
  fires, no jump, no walking. The stick turning (mode 5) is skipped in this view (0x8006179C).
- **Shot** (0x8007AB5C): direction = unit(camera target 0x800F45B0 - camera eye 0x800F45A8): yaw and pitch, no
  auto-aim; spawn point unchanged (Spike +0x1C).
- **Lock-on** (0x8007A350): reference = unit(camera target - Spike's feet) instead of his facing; same cone.
- **Reticle** (0x8004AF78): screen centre, 2 semi-transparent textured quads (tpage 0x1B, texels (0x40,0)-(0x6F,0x30)),
  half size 24 px of 240 lines; in anims 130-132 / 134 it pulses 12..27..12 (32-step counter). Outside L2, while
  aiming, the same reticle at half size is drawn on the ground about 1365 PSX ahead (projected, with a line): NOT
  done in GMod (NEXT).
- **GMod**: camera.lua `M.Targeting()` (L2 with the slingback: `lookNew(..., sling)`, limit `LOOK.TY_MAX_SLING`,
  sounds `cam_look_on` / `cam_look_off` for both look modes); input.lua keeps the right stick / mouse flick on in
  targeting and sends flag 16; input_sv.lua sets Spike's facing to the view yaw, fires along `EyeAngles():Forward()`,
  locks on around `GadgetRules.sling_look_ref`; core/swing.lua: no stick turn, no crouch row (`inp.target`). The
  left stick turns the view (main da9909b). Reticle: weapons/spike_slingback.lua HUDPaint (ring + cross: GUESS look,
  EXE sizes). Club / net keep the plain look mode (no gadget there, EXE).
- Look-mode pitch fixed from the EXE (core/camera.lua M.LOOK, both look modes): clamp eye - 0xABC (53.3 deg up) ..
  eye + 0x734 (42.0 deg down; targeting + 0x400 = 26.6 deg), target eased y (2 old + desired) / 3 and x / z
  (3 old + desired) / 4 per tick, rates proportional to the stick (yaw trunc(a / 4), pitch 2a; a = -127..127). The
  old 20.5 deg up was where l2f released the stick, not a limit; l2d's 1560, 1754, 1804, 1838 is this easing into
  0x734. Still open: the crouch eye height (120) is not in core/camera.lua; full-tilt a = 127 is GUESS (126-127 fit).

## Check by hand (the user's eyes)
1. Hold the slingback as Spike: Y upright in the right hand, band between the prongs sagging slightly.
2. Pull the right stick toward you: Spike turns to face away from the camera (~5°/tick), the band stretches to his
   left hand, `sling_pull` sound. Let go quickly (within 4-5 ticks): no shot. Hold, release: one pellet, `sling_release`
   sound, band snaps back.
3. Pellet: small grey ball flying straight ~1500 u; on a monkey it flinches and the pellet bounces back.
4. Ammo panel on the right while the slingback is held (slides in from the right; normal with infinity, explosive and
   homing with two-digit counts; bar on the selected row). R / R3: ammo click sound, the bar moves. With `spike_sling_ammo_start 5`: explosive (textured ball, explosion, monkey stunned),
   homing (3 missile-like pellets; while aiming at monkeys the lock sound plays, pellets curve).
5. Crouch, push the stick back (away from Spike's facing): crouch pull/aim/fire.
6. L2 (G key) with the slingback: first person, reticle in the centre, click sound; left stick / WASD turn and
   pitch the view (up to ~53 deg up, no further down than ~27 deg; plain L2 look: ~42 deg down); pull and release the right stick: the pellet flies to the centre
   of the screen (also up / down); the reticle pulses while aiming. With the club or net, L2 view: right stick does nothing.
Live check via the test bridge: `python tools/gmod_testplan.py --only setup,sling --out ...`.
