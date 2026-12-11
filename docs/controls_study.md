# Controls: vanilla Ape Escape pad map and the mod (master table)

helper/controls, 2026-12-10 (rewrite of the helper/controlsstudy study of 2026-12-09; the gesture engine, club / net
timings and the mouse-flick design are in docs/input.md). Vanilla = PS1 US SCUS-94423. Sources: static disassembly
of the boot EXE in the RAM capture research/captures/fossil_field_ram1.bin (build/archive/controlsstudy-scratch/all.asm;
Spike's transition rows and anim ranges read from the same RAM), plus the MEASURED runs of the earlier studies
(research/NOTES.md "Controls (vanilla)", "Camera (vanilla)", "Movement", docs/moves_study.md, docs/slingback.md).
No research-copy run this time. Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE. Rules in code:
`core/controls.lua` (pure, tests/lua/test_controls.lua).

## 1. How the game reads the pad (EXE)
- Pad block 0x800E5320, filled per sample (60 Hz) by 0x8001325C: +0x158 = buttons held, +0x160 = changed (xor with
  the last sample), so "pressed" = held & changed (a new press). Bits: L2 0x1, R2 0x2, L1 0x4, R1 0x8, triangle 0x10,
  circle 0x20, cross 0x40, square 0x80, Select 0x100, L3 0x200, R3 0x400, Start 0x800, up 0x1000, right 0x2000,
  down 0x4000, left 0x8000.
- Sticks: ring of 40 samples, each rewritten as unit direction x m, m = clamp(((x^2+y^2)/128 - 21) x 127/106, 0, 127)
  (dead zone: raw radius below ~52 = 0). **+0xA0 = the newest ring entry** (0x800140A8), so +0xA2 / +0xA3 = the
  processed left stick (new: the look mode and climbing read these, so they are proportional to m, not to the raw
  tilt: raw half tilt 64 = m 13). Left class +0x178: 0 / 2 walk (m 1-70) / 4 jog (71-124) / 8 run (>= 125). Right
  stick state +0x17A (gesture engine, docs/input.md): push 4 / 8, held 0x80, spin 0x10 / 0x20.
- **Spike's input copy 0x80060A30** (scratchpad 0x1F800054..): normal play = everything. Plain L2 look (control
  0x800E68D0 +0x32): buttons & 0xFA (L1 / L2 dropped; R1, R2, face buttons kept), no sticks. Slingback targeting
  (+0x46) or +0x38: buttons & 0x2F0 (face buttons and L3 only), the right stick's state and strength kept. Dead
  (HP +0xE8 = 0) or mode 0x800F44A2 = 0xB: nothing.
- Conditions used by the rows (0x800B0298 + 4c, EXE): 25 R1|R2 held, 26 R1|R2 pressed, 11 no left stick and L3 held,
  50 no left stick and L3 pressed, 4 right stick idle and R3 held, 38 jump pressed and |vy| < 38, 48 jump pressed,
  L3 up, within 200 of the water surface, 49 jump pressed (+ ground checks), 12 left class 0, 8 right stick idle,
  43 right-stick push this sample, 33 back push in the last 10 samples.

## 2. Master table: vanilla per state, and the mod's three input paths
Paths: **SP** = spikepad module (DualSense / DS4, the user's setup), **GP** = GMod's own pad (XInput, `joystick 1`),
**KB** = keyboard + mouse. Status after this branch: OK / FIXED (was WRONG or MISSING, fixed here) / TODO (not done,
see 4) / CHOICE (a deliberate non-vanilla mapping).

### Normal play (stand / walk / jog / run)
| Input | Vanilla | SP | GP | KB |
|---|---|---|---|---|
| Left stick | camera-relative move; dead zone m 0; walk m 1-70, jog 71-124, run >= 125 (EXE rows, speeds EXE) | OK | OK; FIXED: GMod's own joystick move inside the dead zone is zeroed | WASD (CHOICE spike_kb_gait 2: jog, Shift run, Alt walk) |
| Right stick | gadget: push (m >= 125) / hold / spin (gesture engine 0x8001325C) | OK | OK (axes GUESS) | mouse flick + MOUSE1 hold (CHOICE, NOT VANILLA) |
| R1 / R2 | jump on a NEW press (cond 26); held through jump_start = higher (action 2) | OK | OK | Space |
| L3 | crouch, only with the left stick centred (rows 0:11 held, 2:50 press) | FIXED (could crouch while moving) | FIXED | crouch bind (+duck), FIXED |
| R3 | slingback: next ammo type (0x8009ADA8); crouched: anims 49-51 (below) | FIXED (module R3 was not read) | OK | R (+reload) |
| Triangle / Square / Circle / Cross | gadget in slot 0 / 1 / 2 / 3 (0x800F51A8) on a new press; several in one sample: the LAST of triangle, square, circle, cross wins (0x80067974); empty slot: nothing | FIXED (order was random) | FIXED | keys 1-4 |
| D-pad | camera: left / right orbit 34 units/tick, up / down eye height 48/tick (MEASURED) | OK | OK | arrows |
| L1 | recenter behind Spike + sound 4, only if the last recenter's countdown is below 15 (0x80048640) | FIXED (no sound, no gate) | FIXED | MOUSE3 |
| L2 | look mode only from standing (anims 0 / 1) or treading water (70); elsewhere the refusal sound 0x30 (12-tick cooldown, 0x8004898C). Slingback: targeting from 0, 3, 5, 8-10, 16, 17, 19, 128-135, else silent | FIXED (entered from any state) | FIXED | G (FIXED: G's GMod bind, the spray, is swallowed) |
| Select | gadget menu 0x8007292C(0xA): D-pad cursor over 8 cells (4 per row, wrap), a face button puts the cell's gadget on it (swap; the held gadget follows); sounds 2 / 0x24 / 0x30 | FIXED (was nothing) | FIXED | B (CHOICE key) |
| Start | pause menu (sound 2) | CHOICE: opens GMod's menu (no pause in multiplayer) | CHOICE | Esc |

### Gadget use per Spike state (the held gadget's transition rows, EXE, read from RAM)
| Spike anim (core state) | Club | Net | Slingback | Mod |
|---|---|---|---|---|
| 0 idle, 3 jog, 5 run | swing (cond -8: stick not idle) | swing (idle -8; jog / run cond 43 = a fresh push) | pull | OK |
| 2 walk (m 1-70) | **nothing** | nothing | nothing | FIXED (swung); the push is kept while the stick stays out and starts when Spike stops (club -8) |
| 8 / 9 / 10 jump, 36 ledge fall, 54 double jump | swing | swing (cond 43) | pull (8-10, 54 only) | OK (air pull GUESS in swing.lua) |
| 17 crouch / 19 crawl | crawl swing (main anim 52) | crawl swing 52 | crouch pull (cond 33, back push) | sling OK; club / net: crawl swing 52 (helper/react) |
| 53 / 55 double-jump start / land, 37 landing, 16 / 18 crouch start / end | nothing | nothing | nothing | FIXED (gated) |
| 70 / 71 / 76 swimming | nothing; and no gadget change (0x80068B7C) | nothing | nothing | FIXED (gated; slot change blocked) |
| hurt 27 / 28, knockdown 29-33, trip 47 / 48, hard landing 75, launched 43 | nothing | nothing | nothing | FIXED (gated) |
| during a swing (128+) | club rows only; no jump (no main rows) | same | same | OK |

### Air (jump / fall)
| Input | Vanilla | Mod |
|---|---|---|
| R1 / R2 | double jump on a new press when vy within +-38 (cond 38), from 9 / 10 / 12 / 13 | OK (core) |
| Left stick | air control at run speed (motion 7), no turning | OK |
| L3 | **ground pound**: rows 8 / 9 / 10 / 12 / 13 / 25 / 26 / 54 cond 11 -> 21 (4 f, motion 9) -> 22 (5 f, motion 9; action 4 at its end, JUMP4 = 1280) -> 23 (fall, class B) -> on the ground 69 (21 f, landing action 12). With a gadget held, every tick of 23 places that gadget's pound body: the net a catch (kind 8), any other gadget a long stun (0x0734); none without a gadget | DONE (helper/react: core pound states; helper/poundnet: the gadget bodies) |
| Right stick | club / net swing, slingback pull (above) | OK |

### Crouch / crawl (class 8)
| Input | Vanilla | Mod |
|---|---|---|
| Left stick | 17 -> 19 crawl (m/8 per tick, turn 0x71); back to 17 when centred | OK |
| L3 | must be held only while the stick is centred: 17 with L3 up -> 18 stand up; crawling needs no L3 | FIXED (core rule; input keeps IN_DUCK down while crawling, so GMod's crouch hull stays) |
| R1 / R2 | 17 / 19 / 20 cond 26 -> 68 (16 frames, stand up, NO jump) -> idle | FIXED (no jump); anim 68 played (helper/react) |
| R3 | with the right stick idle: 49 (10 f) -> 50 (29 f, while R3 held) -> 51 (10 f) -> 17; class 8, no motion; poses: lying flat, hands over the head (a hide pose; no other use found) | DONE (helper/react; R3 -> IN_RELOAD) |
| Right stick | crawl swing 52 / sling crouch pull | see the gadget table |
| L2 | slingback targeting (eye 120 above the feet, 0x8004AD38); other gadgets refused | FIXED (eye 120 in core/camera.lua) |

### Swimming (anims 70 / 71)
| Input | Vanilla (EXE, docs/moves_study.md) | Mod |
|---|---|---|
| Left stick | turn 0x71/tick toward it; strength sets the pitch m*6 - 0x300 | OK (helper/react) |
| L3 | dive (+0x300) | OK (spike_dive 1) |
| R1 / R2 | no stick: rise; with stick: stroke 32/tick; near the surface (200) and L3 up: jump out | OK |
| Face buttons | no gadget change | FIXED |
| Right stick | nothing | FIXED (gated) |
| L2 | look mode from 70 (treading water) only | FIXED |

### Plain look mode (L2, club / net)
| Input | Vanilla | Mod |
|---|---|---|
| Left stick | yaw trunc(x/4) per tick, pitch +2y, on the processed stick (proportional; stick up looks down) | FIXED (a pad was full tilt or nothing) |
| D-pad | yaw -+0x18, pitch +-0x100 per tick (up = down, like the stick) | FIXED (did nothing) |
| L1 or L2 | leave look mode (sound 5) | FIXED (L1 did nothing) |
| R1 / R2 | Spike jumps and the jump leaves look mode (mask 0xFA keeps R1/R2; 0x80065C74) | FIXED (was blocked) |
| Face buttons | gadget change works (mask keeps them) | OK |
| Right stick, L3 | nothing | OK |
| Hit / knockback | leaves look mode (0x80062570, 0x8006726C) | DONE (helper/react, camera.lua) |

### Slingback L2 targeting
| Input | Vanilla | Mod |
|---|---|---|
| Left stick / D-pad | as plain look (Spike's facing turns), down limit eye + 0x400 | OK (D-pad FIXED as above) |
| Right stick | pull / aim / release fires along the view (0x8007AB5C) | OK |
| L1 or L2 | leave targeting (0x8004B510) | FIXED (L1 did nothing) |
| R1 / R2 | nothing (mask 0x2F0) | OK |
| R3 | ammo type | OK |

### Ladder / climb, hurt, ledge
| State | Vanilla input | Mod |
|---|---|---|
| Climb (0x80067CAC) | processed LY: up a = -LY >> 3 (max 15), down x2 (max 32); stick x turns ~10 deg/tick round the pole; jump: off (anim 8, vy -30) | GMod ladder (CHOICE), engine input |
| Ledge hang 14 | jump or stick forward -> 15 climb up; stick back -> 36 let go | not in GMod (no ledges) |
| Trip 47 / wall stop 66 | jump (cond 49) -> jump; 66 + stick released -> 67 | trip OK (helper/react); wall stop not ported |
| Hurt / knockdown / hard landing | no input rows (no control) | OK (core REACT) |

## 3. What changed in the mod (helper/controls)
- `core/controls.lua` (new): the rules above. `spikegmod/gadget_menu.lua` (new): the Select menu.
- `spikegmod/input.lua`: sources report r3 / select / start; slot order and the swim block; R3 from every source;
  Start / Select; GMod's own pad binds swallowed for Spike while spike_pad is on (GMod's 360controller.cfg binds A
  +jump, B +reload, LB / RB weapon switch, D-pad noclip / spawn menu, triggers attack...: CHOICE); dead-zone
  zeroing; IN_DUCK held while crawling; `PadLeftLook()` (processed stick for the look view).
- `spikegmod/camera.lua`: `Shoulder("L1" / "L2")` applies the L1 / L2 rules; jump leaves plain look; look-mode
  D-pad; crouched look eye; camera keys' own GMod binds swallowed. `core/camera.lua` lookStep takes the D-pad part,
  lookView the crouch eye.
- `spikegmod/input_sv.lua`: `GateStart` (gadget start per Spike state, pending push).
- `core/movement.lua` (small edit, helper/react idle): crouch entry / exit / jump rules.
- Sounds: `ui_denied` (48) and `ui_menu` (2) exported (builder/soundexport.py).
- Test bridge: step `controls` in tools/gmod_testplan.py.

## 4. Not done (TODO) / GUESS / CHOICE
- DONE (helper/react): L3 ground pound (motion 9 = velocity 0, action 4 = drop at JUMP4 << 7), crouch stand-up 68,
  crouched R3 49-51 (hide pose), club / net crawl swing 52 with its frame-7 hits, a hit leaves look mode.
  The ground pound's own gadget events (anim 23 frame 0) are wired by helper/poundnet (docs/moves_study.md
  "Ground pound": Time Net catch body, long-stun body for every other gadget).
- GUESS: GMod pad axis names (spike_pad_*), trigger threshold 50 %, the menu's start cell and look, look / targeting
- TODO movement: L3 ground pound (21-23, 69; motion type 9 and action 4 not decoded), crouch stand-up anim 68,
  crouched R3 anims 49-51 (meaning unknown, needs a look at the poses), club / net crawl swing 52 (and its hit
  events), hit / knockback leaving look mode.
- GUESS: GMod pad axis names (spike_pad_*), trigger threshold 50 %, look / targeting
  allowed when the movement core is off.
- CHOICE: mouse flick (keyboard right stick), keyboard keys (B menu, G look, MOUSE3 recenter, arrows D-pad, R ammo,
  1-4 slots), Start = GMod menu, GMod pad binds swallowed, no game pause in the gadget menu, (crawl swing 52 wired by helper/react).

Gadget menu: its look, start cell (cell 0, EXE), button order and sounds are studied in docs/gadget_menu.md
(helper/menu, 2026-12-10); the menu is redrawn from the disc's own art there.

## 5. Check by hand (user's eyes)
DualSense (spikepad, Steam Input off):
1. L2 while running with the club: a short "denied" sound, no look mode; standing: look mode. In look mode D-pad and
   left stick turn / tilt the view (a light stick turns slowly), L1 leaves it, R1 jumps out of it.
2. L1 twice quickly: the second press does nothing until the first recenter is mostly done; a click sound each time.
3. Walk slowly (light left stick) and flick the right stick: no swing; keep the right stick out and stop: the swing
   starts. Swimming: no swing, triangle / cross do not change gadget.
4. Standing still, press L3: crouch; push the stick: crawl; let go of L3 while crawling: keeps crawling; centre the
   stick: stands up. R1 while crouched: stands up, no jump.
5. Slingback: R3 changes the ammo (click). Create (Select): gadget menu; D-pad moves, a face button puts the gadget
   on that button. Options (Start): GMod's menu.
Keyboard + mouse: the same with G (L2), MOUSE3 (L1), arrows (D-pad), Space (R1), the crouch bind (L3), R (R3), B
(Select), 1-4 (face buttons); G no longer sprays.
