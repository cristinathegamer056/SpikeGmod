# Monkey Radar (gadget index 2)

helper/radar, 2026-12-10. Static study of the EXE (SCUS-94423, disassembly `build/archive/controlsstudy-scratch/all.asm`)
plus the research captures (`research/captures/gadget_club_ram.bin`, `gadget_vram.npy`, `film_2_right.json`). The
research copy was not launched. Code: `core/radar.lua` (pure, every number), `input_sv.lua` (server tick),
`weapons/spike_radar.lua` (draws, sounds, HUD), `camera.lua` (helper/radar block: the L2 close-up),
`builder/radar.py` (sprites, monkey records), `builder/gadgetmodels.py` (models). Tags: EXE / GAME DATA / MEASURED /
GUESS / CHOICE.

## Per tick (EXE 0x80099D70)

- Beam on when 0x8007CA48 allows it (HP > 0, not game modes 5/6/0xB, Spike anim not 14/15, 27-33, 47/48, 66/67)
  and the right-stick state (0x800E5320 + 0x17A, the raw pad block) is not 0. GMod: alive, not in the movement core's
  states for anims 27-33 / 47-48 (hurt_2, hurt, knock, knock_air, knock_land, knock_lie, knock_getup, trip,
  trip_end; core/radar.lua M.allowed, helper/polish) and the gesture's held state. Not ported (no GMod state): anims
  14 / 15 (ledge), 66 / 67 (wall stop), game modes 5 / 6 / 0xB.
- On: `Turn(stick world vector +0x19C, beamDir 0x800F5124, 0x155)` (0x80066C90: rotate about Y by 0x155 = 29.97 deg
  when the angle is larger, else copy). The beam and the head turn, **Spike does not** (MEASURED film_2_right: beam
  (0, 4096) -> (2046, 3548) -> (4094, 6), Spike's facing unchanged; gadgets_study said Spike turns: wrong).
- Off: the beam turns back toward Spike's facing (+0x60) at the same rate; head drawn, screens still, no beam,
  both sounds stopped.
- n = signal(); n > 0: beam colour (t0, t0/2, t0/2), t0 = 8 n + 32 (255 from n = 21); uv offset u 0 / v frame & 31;
  blinking monkey sprite when frame % (40 - n) < 10; sound 37 stopped; 38 started if silent (that tick: no pitch, no
  rumble) else pitch `0x80087C28(38, h, 0x1000 + 80 n)` and `SetRumble(1, 40 + 4 n, 2)`.
- n = 0: beam colour 0x202020, uv u + 32 (the other tile), v scrolling; 38 stopped, 37 started if silent.
- End: the remembered monkey (+0x18 / +0x1C of the state 0x800F5120) is forgotten when 0x8009A17C says it is caught
  (+0x7A == 4 and bit 18 of +0x248).

## Signal (EXE 0x8009A1A4)

For each of the 8 monkey objects (0x800E5500 + 0x250 i) with +0x7A not in {0, 2, 3}:
`v = monkey - spike + facing / 32` (sra 5: the reference point is **128 units behind** Spike; gadgets_study: "ahead",
wrong), y = 0; `d = |v|`; `dot = (normalise(v) . beamDir) >> 12`; in the cone when `dot >= 0xDDC` (30 deg).
`w = 4096 / (trunc(d / 4) + 1) + 2` for d <= 512, else `w = ((dot - 3547) << 12) / (trunc(549 d / 4) + 1) + 2`
(gadgets_study: 277, wrong). n = sum, capped at 32; the largest w is remembered. No loaded monkey in the cone: the
level's unloaded groups (G+0x8238, count G+0x828C, 0x28 records) give n = 1 (set, not added) if one lies in the cone
from Spike's position: not ported (every GMod monkey is loaded).

Example: a monkey 300 GMod units straight ahead = 1200 PSX + 128 -> w = 2248704 / 182269 + 2 = 14.

## Draw (EXE 0x8009A4E8 / 0x8009A574)

Hidden in anims 56-60 (climbing): 0x8009A4E8 then calls 0x8007CD0C(0) (sets 0x800F51C3, rebuilds something of
Spike's through 0x8006CDE0 on a change: not decoded, not ported) and skips the draw; else 0x8007CD0C(1) and draws.
GMod (helper/polish): 56-60 are the climb anims GMod ladders play (core/anim_state.lua M.ladder), so on a ladder
(MOVETYPE_LADDER) the stick, screens, head and beam are not drawn (core/radar.lua M.drawn); the tick and its sounds
go on (0x8007CA48 does not refuse 56-60). GUESS: no blink sprite then (its anchor is the undrawn stick tip). Item 2 (stick, 81 v) with the hand
matrix M15 (bone 14) as is. Item 16 (screen) twice: `hand * [Ry(+-0x400) . Rx(a) | (4, 128, 4) / (4, 128, -64)]`,
a = frame << 7 while on (one turn per 32 ticks), 0 off (RotMatrixX 0x80030A30, RotMatrixY 0x80030890). Head (item
15) and beam (item 17): world `[R | P]`, P = hand * item 2 vertex 40 = (2, 205, -25), R from 0x80014804(beamDir)
= yaw only, model -Z along the beam. Beam: 30 v / 48 f, cmd 0x3E, tpage 0x3D (additive), CLUT 0x7B77, uv
(192-223, 128-159), its strip repeats every 32 rows (GAME DATA, tested). GMod: own material `radar_beam_add`,
`$basetexturetransform` translated by (u, v) / 256 each frame (GUESS on the scroll sign), `SetColorModulation(c / 128)`
(GUESS that values above 1 brighten as on the PS1).

## Sounds, rumble

37 (note 32, 5351 Hz) and 38 (note 35, 8021 Hz): one-tone raw looped samples, 2884 samples, loop at 56 (exported
with a cue point; `radar_idle`, `radar_signal`). 2-D (wrapper 0x800878E0). GMod: CreateSound + ChangePitch(100 *
(0x1000 + 80 n) / 0x1000). Other players' radars: same 3-D fade as their other Spike sounds (CHOICE). Rumble: hook
`SpikeRadarSignal(ply, value)` -> rumble.lua event `radar_signal` (large motor, value 40 + 4 n, 2 ticks).

## L2 close-up (camera rig type 3, EXE 0x8004875C)

- Allowed (0x800468EC): gadget 2 held, 0x8005DC78() != 0, not training rooms 0x58-0x62, not G+0x8152 == 0xB,
  0x80068B7C() == 0. L2 with no remembered monkey: nothing, no sound.
- On: slingback targeting and plain look off, flash 0x80046978(3, 200, -60) (full-screen 384 x 240 grey rectangle,
  semi-transparency mode 2 = subtract, 200 / 140 / 80 over 3 ticks), sound 4, rig snap 0x80048D10 (eye 819 from the
  focus), dist 1120, yaw = ratan2(mfz, mfx) (in front of the monkey), first-tick snap.
- Each tick: silent exit if no longer allowed or the monkey is gone; subject = the monkey (0x80047EE0: face = minus
  its facing, focus y - 128, its velocity), then the same follow camera 0x800495F4. The normal rig is not stepped.
- D-pad 0x8004923C: also the left stick when its magnitude >= 101 (right / left: yaw +-34, up / down: eye -+48;
  GUESS on the Y sign: same inversion as the measured look mode).
- Spike (0x80060A30): buttons & 0x2F0 only (face buttons, L3): no stick, no R1/R2 jump. The radar beam reads the raw
  pad, so it still works.
- Monkeys: 0x8003A394 only forces draw LOD 0. The radar never alerts monkeys (it only reads them).
- L2 again: off, flash, sound 5.

### Info panel (EXE 0x80060448), PSX screen pixels

Boxes (0x80060334: 8 x 8 tiles, GP0 0x77, uv 0x80/0x88/0x90 x 0xA0/0xA8/0xB0, CLUT 0x77AB, E1 0x25A = tpage 0x1A
mode 2 subtract): (0x1C, 0x14, 0x50, 0x18), (0x1C, 0x2C, 0xB0, 0x28), (0xDC, 0x1C, 0x80, 0x38), (0x1C, 0xC4, 0x140,
0x18). Camera icon 24 x 24 at (0x20, 0x10), tpage 0x3A, CLUT 0x75EB, u 0 on ticks with frame & 0x10 else 0x18, v
0xA8. Texts (0x80082288, font not exported: CHOICE GMod font): "LIVE" (0x38, 0x18); name +0x5E (0x20, 0x30);
"Monkey Level d" (0x3C, 0x40), d = (stats / 1000) % 10; "Speed" / "Attack" / "Alert" (0xE0, 0x20 / 0x30 / 0x40);
line +0x6A centred at y 0xC8. Pips (0x80060224): 5 per stat, 8 x 16 at x 0x128 + 8 i, y 0x20 + 16 slot, uv (0x98,
0xA0), CLUT 0x796B / 0x792B / 0x79AB, colour 0x808080 lit (i < digit) / 0x101010; digits speed (stats / 100) % 10,
attack (stats / 10) % 10, alert stats % 10. Pip tpage: GUESS 0x1A (the panel's draw mode, same OT slot).
Records: table *(0x800B4CF0) = 0x801611E2 = disc entry 91 + 0xD1E2 (loaded at 0x80154000 in Fossil Field), stride
0x88, index monkey +0x7C. Text encoding: 0x10.. 'A', 0x30.. 'a', 0xFF space. The builder writes the 4 Fossil Field
records (profiles fossil_0..3) to `lua/spikegmod/radar_data.lua` (not in git).

## HUD

- L2 chip (0x80046BC4; generic, every gadget): sprites table 0x800AF0E0 (u, v, w, h, CLUT, tpage) 0 ball, 1 grey
  L2, 2 green L2, 3 red X, 4 Spike head, 5 binoculars, 6 monkey (radar), 7 slingback. y base 0xB8; L2 icon (0x18)
  green on ticks with frame & 4 while a monkey is remembered; head (0x19, +0x10); mode icon (0x2D, +0x12) = 6 with
  the radar; ball (0x16, +0xE). Hidden in the close-up. Drawn here only while the radar is held (CHOICE: the chip of
  the other gadgets is not in this job); x from the screen's left edge (CHOICE).
- Blink sprite: GP0 0x67, tpage 0x3D (additive), uv (0xA0, 0x40), 32 x 32, CLUT 0x7137, at the stick tip's screen
  point + (-15, -34).
- The sprites decode exactly from disc entries 3 + 5 + 9 (tested against the live VRAM). Atlas: `builder/radar.py`,
  two layers (opaque texels / STP texels drawn with the sprite's blend).

## Slingback ammo pickups

Pickup kinds 6 / 7 (EXE 0x80078C14 / 0x80078C50): +1 to 0x800F51C1 (explosive) / 0x800F51C2 (homing) while below
G+0x154 / G+0x156 (= 9 / 9, MEASURED in three captures), sound 122. Models: world-object draw switch 0x80084454 (jump
table 0x800A61B8): kind 6 -> item 18, kind 7 -> item 19 of entry 8 block 0x8E18 (the same switch confirms cookie 14,
1-up 17, chip 15, big chip 16). Entities `spike_ammo_explosive`, `spike_ammo_homing` -> `InputSV.AddSlingAmmo`. They
drop in vanilla only once the slingback is unlocked (0x80083764); here they are in the Q menu (user decision).

## Check by hand

Hold the radar: no stick = head points along Spike's facing, no beam, silent. Push the stick: the head swings 30 deg
per tick, a faint additive cone with scrolling rings appears, a low tone loops. Sweep across a monkey: the tone
switches to a higher one whose pitch rises as you aim closer, the beam turns brighter red-orange, a blinking monkey
icon shows above Spike (faster when close), the pad rumbles, the L2 chip blinks green. L2: darkening flash, the camera
sits in front of the monkey; panel top-left / top-right / bottom with the monkey's name, level, pips and line; the
left stick moves the camera, Spike does not walk or jump. L2 again: back.

## Spike's pose while holding the radar (helper/gadgetfix, 2026-12-10)

EXE 0x80065694 (static disassembly of research/captures/fossil_field_ram1.bin) returns 1 when the gadget byte
0x800EC2D2 is 2, 5 or 7 (radar, punch, RC car). Its only caller, 0x80067A1C (the gadget-change swap; called from
0x80061BCC and 0x8007AF64), moves Spike between the plain and the "hold" anims: 0 <-> 1 idle, 3 <-> 4 jog, 5 <-> 7 run,
19 <-> 20 crawl; the jump 8-10 <-> 11-13 follow from the hold rows (docs/punch.md). The radar has no anim set of its
own (set table 0x800F4DE0 entry for gadget 2 empty, research/NOTES.md "Anim sets"): Spike stays in the hold family
while sweeping (the beam turns, he does not). Not checked: whether the L2 close-up changes his anim. The stick is drawn with the hand matrix
M15 (bone 14) as is in every pose (0x8009A4E8 -> 0x8009A574), so it follows the hold pose's hand with no offset.
Port: `core/anim_state.lua HOLD_GADGETS` (radar, punch, RC car) -> movement.lua `inp.hold`, player.lua `hold`.
