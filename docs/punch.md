# Magic Punch (gadget index 5), helper/punch 2026-12-10

Source: static disassembly of the RAM captures (`build/archive/controlsstudy-scratch/all.asm`, SCUS-94423), the punch
set `e8_6` and the gadget items in disc entry 8 (GAME DATA), and two research-copy traces of the gadgets study
(`build/archive/gadgetsstudy-scratch/film_5_flick_up.json`, `g5_flick_up.json`, `g5_circle.json`; field `g` = the
gadget state block 0x800F5120, MEASURED 2026-12-09). The research copy was not launched for this job. Units: PSX world
units, 1 tick = 1/30 s, angles 4096 = 360 deg, y down; GMod = PSX x 0.25.

Code: `core/punch.lua` (machine, extension, bodies, draw numbers), `input_sv.lua` (Magic Punch block: `IN.PunchTick`,
`IN.PunchClear`, flick flag), `input.lua` (gesture flag 32 = the new push is a flick), `core/movement.lua` (helper/punch
bits: state `punch_crouch`, the hold idle's missing walk row), `movement.lua` (`inp.hold`, state list),
`core/anim_state.lua` (hold sequences), `player.lua` (`hold` in the pick state, START_GADGETS), `core/controls.lua`
(menu cell 5), `core/rumble.lua` / `rumble.lua` (`punch_hit`, hook `SpikePunchHit`), `weapons/spike_punch.lua` (draw),
`autorun/spikegmod_punch.lua`, `builder/gadgetmodels.py` (`PUNCH`, `NOCULL_MATERIALS`), `builder/build.py` ($nocull),
`builder/apeexport.py` (set `e8_6` and the hold family's names), `builder/soundexport.py` (27 / 28, the e8_6 event list).
Tests: `tests/lua/test_punch.lua`, `tests/lua/test_punch_sv.lua`, `builder/tests` (`TestPunchGraph`, `TestPunch`,
`test_punch_events`), testplan step `punch`.

## How it is used (vanilla)

- Holding the punch puts Spike in the two-hand "hold" family of main anims (EXE 0x80067A1C on a gadget change; gadgets
  2, 5 and 7 = radar, punch, RC car, test 0x80065694): 0 -> 1 hold idle, 3 -> 4 hold jog, 5 -> 7 hold run, 19 -> 20
  hold crawl, and the jump 8-10 -> 11-13. Their ranges carry the same flags as the plain anims (GAME DATA, checked by
  `TestPunchGraph.test_hold_family_mirrors_the_main_ranges`). The hold idle's rows (main table, anim 1: 24, 50, 13, 14,
  26, 30) have **no walk row**: with a walk-class left stick (m 1-70) Spike keeps standing. Port: `inp.hold` in the
  movement core; helper/gadgetfix: the radar and the RC car's remote use it too (`core/anim_state.lua HOLD_GADGETS`).
- A **flick** of the right stick (cond 10 = scratch 0x1F800062 & 8: the gesture engine's push flag 8, m >= 125 and a
  move of >= 30 in one sample) punches from hold idle / jog / run / jump start / jump / fall (rows 1, 4, 7, 11, 12, 13
  -> 128) and crouch / hold crawl (rows 17, 20 -> 129, the low punch). From the double jump's fall (54) the stick
  just being out (cond -8) punches. A **slow push** (any push, cond 43) from the hold idle gives the recover pose 130.
  No row from walk (2), the hold family has no walk.
- Every row into 128 / 129 runs action 15 (0x80066198): if right m >= 65, Spike faces the right stick at once. In all
  three anims turn type 6 (0x80061A7C) keeps turning him toward the right stick at 0x155 = 30 deg a tick while it is
  out (MEASURED: g5_circle turns with the stick during 128).
- 128 has motion 8 (stop, +0xEE cleared): Spike stays put (MEASURED: position unchanged in the traces; no lunge).

### Anims (GAME DATA, ranges entry 8 +0x2E1DC; frame numbers are the set's absolute key frames, Spike +0x5C)

| Anim | Name | Frames | Flags | Turn / motion / posture class |
|---|---|---|---|---|
| 128 | punch | 0-18 (19) | 0x03000806 | turn 6, motion 8, class 0 |
| 129 | punch_crouch | 19-45 (27) | 0x83000036 | turn 6, motion 0, class 8 (crouch) |
| 130 | punch_recover | 46-74 (29) | 0x13000006 | turn 6, motion 0, class 1 |

Rows (entry 8 +0x2E1F4): `1:10->128 a15, 1:43->130, 4/7/11/12/13:10->128 a15, 17/20:10->129 a15, 54:-8->128 a15,
128:30->130, 129:30->17, 130:8->1, 130:30->130`. Events (+0x2E230): sound 27 on frame 2 of 128 and 129.

## The glove (EXE 0x8007A514, state block 0x800F5120)

`+4` target, `+6` extension e (each tick `e = (e + target) / 2`), `+8` state (0 rest, 1 punching, 2 contact),
`+0xC..` glove position, `+0x14` / `+0x18` the two bodies of the last tick.

| When | Rule | EXE |
|---|---|---|
| state 2 | target 0x400; right stick idle -> state 0; in 130 -> SetAnim(1); no frame rules | 0x8007A56C |
| 128 frame 0 | right m >= 121: state 1, target m << 5 (m 125 = 4000 MEASURED); else state 0, 0x400 | 0x8007A614 |
| 128 frame 13, state 1 | state 0, target (m << 3) + 0x400; stick out: frame - 1 (one tick more) | 0x8007A648 |
| 129 frame 19 (first) | state 1, target 0x1000 | 0x8007A6B4 |
| 129 frames 33-45 | state 0, target 0x400 (out 14 ticks, back 13) | 0x8007A6B0 |
| 130 | state 0, target (m << 3) + 0x400 (held out with the stick) | 0x8007A684 |
| any other anim | state 0, target 0x400 | 0x8007A6E0 |

Trace check (MEASURED film_5_flick_up / g5_flick_up, m 125): target 4000, e 2512, 3256, 3628, 3814, 3907, ..., 3998;
after frame 13 with the stick released target 1024 and e 2511, 1395, 1116, 1047; 128 lasts 19 ticks, then 130 at
frame 46. `test_punch.lua` replays these numbers.

### Hit bodies (EXE 0x8007A880..0x8007AA00)

Made when state 1, or in 130 when right m >= 121 and the stick . facing (pad +0x1AC) < 0xE10 (GUESS: cos x 4096, i.e.
the stick more than 28.5 deg off the facing: the recover pose hits while it is turning). Two one-tick bodies:
list 0xD at the glove, list 0xC half way between Spike's feet and the glove (x / z) at the glove's height; in 129 both
64 higher. Radius 0x96 = 150 PSX (37.5 u), attack 0x836, code 0x202. Kinds 12 / 13 use the club's tester (0x80078088):
the monkey reads attack & 0xF0 = 0x30 = the **long stun** (HP -500, 90 ticks of immunity), like the explosive pellet.

Contact: if the glove body of the last tick got class 0xA in +0x2C (touched a world hit object, 0x80078C9C):
PlaySe(28) (2-D), SetRumble(1, 200, 4), target 0x400, state 2. The second check reads the +0x14 it just cleared
(vanilla bug): only the glove body counts.

### Draw (EXE 0x8007CAE0, a2 = 1 from the tick)

base = Spike's bone 0 world matrix (0x800F4750, `spike_b00`); crouch posture (+0x70 & 0xF0 = 0x80): base x
[I | (0, 32, -48)]. M = base x [I | (0, -16, -64)] (16 up, 64 forward). Spring = item 5 (a flat lazy-tongs strip x
+-51, z 0..-512, cut-out texture tpage 0x3E CLUT 0x7DBB) drawn with M x diag(min(4096 / e, 1), -, e / 4096): length
e / 8 PSX. Glove = item 10 (22 v / 29 f, red, cuff at z 0, fist to z -99) at M x (0, 0, -430 e / 4096), scale
clamp(3 e, 4096, 8192) / 4096 (1x at rest, 2x punching). Rest: 171.5 PSX ahead (MEASURED ~170, 113-117 up); full
punch (e 3998): 484 PSX ahead (MEASURED 484). Hidden (0x8007CD0C(0), table 0x800A5EF8) in anims 14 / 15, 49-51 and
56-65. The gadget menu draws the same function with the menu matrix, e = 0x555, a2 = 0 (EXE 0x800809C0): that pose is
`punch.mdl` (the dropped / menu model).

Camera: no change (the punch set has no camera class of its own; 129 uses the crouch class 8).

## Port

- Server (`input_sv.lua`): `core/punch.lua` runs once per 30 Hz tick, like the club's machine: SpikeSwingSeq / Serial /
  Lock / Kind "punch" and SpikeFacing (the movement core stops Spike and takes the facing; `player.lua` plays the
  sequence; 129 is the core state `punch_crouch` which goes back to crawl), plus `SpikePunchE` for the draw.
- Flick vs slow push: the client marks the gesture message with flag 32 when the new push is a flick (the gesture
  engine's own flag 8); injected samples (test bridge, bots) take it from `Gesture.sample`.
- Hits: both bodies against monkeys, pvp players, NPCs and props (the hoop's target list), each target once per punch
  (CHOICE: vanilla's monkey has its own 90-tick immunity after the long stun; NPCs / props would otherwise be hit up
  to 14 times). `Catch.SlingHit(ply, ent, 0x836, {dtype = "club"})`: monkeys get the long stun as the explosive pellet
  does (CHOICE of helper/sling: the monkey brain has no long stun, it gets the club stun); NPCs / props the long-stun
  damage of the existing table: **25** (DMG_CLUB, CHOICE, core/npc_damage.lua `long_stun`).
- Contact: CHOICE: GMod props (physics props, anything NpcDamage calls "prop") are the "world hit objects"; monkeys,
  NPCs, players and walls do not stop the glove (vanilla: monkeys are tested by the bodies, not the other way round;
  level walls are not hit objects). Read on the next tick as vanilla. Sound 28 to the owner, hook `SpikePunchHit` ->
  rumble `punch_hit` (large motor 200, 4 ticks).
- Hold family: `core/anim_state.lua` maps idle / jog / run / jump start / jump / fall / moving crawl to `hold_*` while
  the punch is held; CHOICE: no idle fidget while holding (vanilla row 50 -> 16 from the hold idle not ported).
- Draw (`weapons/spike_punch.lua`): glove and spring client models at `spike_b00`; spring scaled per axis with
  `EnableMatrix("RenderMultiply")`; the spring's material gets `$nocull` (GUESS: one flat strip seen from both sides).
  Other player models: their pelvis, turned to their facing (GUESS). Shadow copies (spikegmod/shadow_proxy.lua,
  core/shadow_proxy.lua): glove + spring at the same places and scales (`core/punch.lua drawLocal`).
- helper/gadgetfix: the radar / RC car use of the hold family is ported. The punch SWEP's own engine shadow was left
  on (missing from `core/shadow_proxy.lua GADGET_CLASSES`): `punch.mdl` bone-merged at the hull centre with the eye
  yaw cast a second, wrong glove shadow. Now off; the copies use slots p1 / p2.
- Not ported: punching breakable level objects (GMod has props instead).

## Check by hand

Hold the punch: Spike stands with the glove up (hold idle); a gentle left stick does not walk him. Flick the right
stick (or the mouse with the hold key): he snaps to the flick, the red glove shoots out about 120 u on its spring and
grows to twice its size, a "boing" plays, and it comes back after about 0.45 s. A slow push from standing: he holds
it half out and turns with the stick until you let go. Crouched: a low punch that stays out longer. A monkey in reach
is stunned (long); a crate is knocked, the glove springs straight back with a thump and the pad rumbles.
