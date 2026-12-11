# Sky Flyer (gadget index 6), helper/flyer 2026-12-10

Source: static disassembly of the RAM captures (`build/archive/controlsstudy-scratch/all.asm`, SCUS-94423), the flyer
set `e8_7` and the gadget items in disc entry 8 (GAME DATA), and the gadgets study's research-copy trace
`build/archive/gadgetsstudy-scratch/L_6_fly.json` (MEASURED 2026-12-09). The research copy was not launched for this
job. Units: PSX world units, 1 tick = 1/30 s, velocities in 1/4096 PSX per tick, y down; GMod = PSX x 0.25.

Code: `core/movement.lua` (flyer block at the end: states `fly_spin`, `fly_spin_walk`, `fly_spin_run`, `fly_takeoff`,
`fly`, `fly_land`), `core/gesture.lua` (`activity`), `core/flyer.lua` (sounds, model choice), `core/camera.lua`
(class 5), `core/anim_state.lua` (`FLY_SEQ`), `input_sv.lua` (`IN.FlyerTick`), `input.lua` (activity in the gesture
message), `movement.lua` (NW -> `inp.fly`, DT flag bit 30, `SpikeFlyerRumble`), `rumble.lua` / `core/rumble.lua`,
`weapons/spike_flyer.lua` (draw, sounds), `autorun/spikegmod_flyer.lua`, `builder/gadgetmodels.py` (`FLYER`),
`builder/apeexport.py` (set `e8_7` names), `builder/soundexport.py` (29 / 30).

## How it works

The flyer has no physics of its own. Its per-tick function (EXE 0x8009B1C0) only plays sounds and draws. The flight is
Spike's own anims 128-133 of set `e8_7`, their transition rows (conds 0x800B0298 + 4c, actions 0x800B03AC + 4a) and
the per-tick action in range byte 6 (run after the main and gadget rows, EXE 0x80062C24..0x80062C60).

### Anims (GAME DATA, ranges entry 8 +0x2F5B8)

| Anim | Name | Frames | Flags | Turn / motion / action / posture class |
|---|---|---|---|---|
| 128 | fly_spin | 7 | 0x02000002 | turn 2, motion 0, -, class 0 |
| 129 | fly_spin_walk | 16 | 0x22000302 | turn 2, motion 3 (walk/jog, m / 128 frames a tick), class 2 |
| 130 | fly_spin_run | 10 | 0x01000402 | turn 2, motion 4 (run), class 0 |
| 131 | fly_takeoff | 5 | 0x51070003 | no turn, motion 0, action 7, class 5 |
| 132 | fly | 20 | 0x51070501 | turn 1 (0x71 a tick to the stick), motion 5, action 7, class 5 |
| 133 | fly_land | 11 | 0x02000003 | no turn, motion 0 |

### Rows (GAME DATA, entry 8 +0x2F5E8; first match wins, X:30 = anim X ended)

- From main anims: 0:5 -> 128, 3:5 -> 129, 5:5 -> 130 (walk 2 has none), 8/9/10:5 -> 131 + action 35,
  36:62 -> 131 (no action), 54:5 -> 131 + action 36. No rows from swim (70/71), climb (56-60) or hurt states:
  no flyer in water or on ladders (a GMod ladder makes the core inactive anyway).
- 128: -5 -> 0, 30 -> 128, -5 -> 0, 34 -> 131 + action 6, 30 -> 128.
- 129: -5 -> 0, 30 -> 129, 12 -> 128, 15 -> 130, -5 -> 3, 34 -> 131 + action 6, 30 -> 129.
- 130: -5 -> 0, 30 -> 130, 12 -> 128, 17 -> 129, -5 -> 5, 34 -> 131 + action 6, 30 -> 130.
- 131: 30 -> 132. 132: -62 -> 36 (fall), 11 -> 21 (ground pound), 19 -> 133, 30 -> 132. 133: 30 -> 0.

Conds: 5 (0x800650D8) right stick spinning (state & 0x30); 34 (0x800650E8) spinning and |spin sum| >= 21;
62 (0x80064E6C) spinning or activity >= 0x321 (801); 11 no left stick and L3; 12 left class 0; 15 m >= 125;
17 m 1..123; 19 on the ground.

Activity (pad +0x1BC, EXE 0x80013F08..0x80014008): over the 40-sample right-stick ring, the sum of |dx| + |dy|
between ring[(newest + k) % 40] and ring[(newest + k + 1) % 40] for k = 0..38 (the newest -> oldest wrap pair is
counted, the (newest - 1) -> newest pair is not). Offline (core/gesture.lua, 60 Hz rim circles, 120 samples):
12 samples a turn -> 3374 (|sum| 33: take-off), 20 -> 1948 (|sum| 18: keeps flying, no take-off), 60 -> 945,
80 -> 736 (falls).

### Actions (EXE)

| Action | Address | What |
|---|---|---|
| 6 | 0x80065E9C | counter +0x100 = 0, vy = 0, SetRumble(1, 255, 20) |
| 7 | 0x80065ED4 | every tick of 131 / 132: counter + 1; old counter < FLY_T: vy += TOBUP << 7, SetRumble(1, 140, 5); else vy += TOBDM << 7, vy = min(vy, cap), cap = TOBLT << 5 or 0 if \|sum\| <= 7 and activity < 801, SetRumble(1, 80, 5) |
| 35 | 0x80065FC8 | counter = FLY_T, vy = TOBJP << 5 |
| 36 | 0x80065FF0 | counter = FLY_T, vy = TOBNP << 5 |

Tuning block 0x800EC010 (names from the debug menu): FLY_T 1 (0x800EC028), TOBIM 200 (0x800EC02C), TOBUP -1900
(0x800EC044), TOBJP -5550 (0x800EC048), TOBNP -4440 (0x800EC04C), TOBDM -120 (0x800EC050), TOBLT 2650 (0x800EC054).
Gravity (every tick, before the rows): GRAVT << 7 = 22144 (5.41 PSX/tick).

Motion 5 (0x80061E80): target = (m x left stick world vector x TOBIM) >> 10 along the stick (not the facing), then the
usual 4 / 12 a tick limiter. Full stick: 101600 = 24.8 PSX/tick = 186 GMod u/s.

### Numbers

- Ground take-off: idle + spin -> 128; fast spin -> 131 with action 6 then action 7 in the same tick: vy = -243200
  (the first tick moves 59 PSX up). Rise 1077 PSX (269.25 u) in 36 ticks (integer simulation = MEASURED
  L_6_fly.json y -1536 -> -2613), then down at the cap 84800 = 20.7 PSX/tick (whole units 20 = 150 u/s).
- From a jump (8/9/10): vy = -177600 (-43.4) then TOBDM a tick; from a double jump (54): -142080 (-34.7). No lift tick,
  no action-6 rumble.
- Stop spinning (and activity < 801) in 132: fall (36), plain gravity. Spin again in the fall (cond 62): back to 131
  without a new lift (counter already FLY_T).
- Rumble: the take-off's 255 is replaced in the same tick by the lift's 140 (only the last SetRumble counts).

### Sounds, model, effects (EXE 0x8009B1C0, state block 0x800F5120)

State +8: 0 none, 1 loop 29 (anims 128-130), 2 loop 30 (131-132), both 2-D (PlaySe2D 0x800878E0). State 1 stops 29
when the anim leaves 128-130, state 2 stops 30 when it leaves 131-132, each back to 0, so 130 -> 131 is one silent
tick. 133 is silent. The set's event list (+0x2F670) has only the main-set events 23 / 24: no anim sounds, no hit.

Draw: item 6 (stick and two green semi-transparent blades, 20 v / 14 f, entry 8 +0x5560) except in 131 / 132, which
draw item 18 (the additive spinning disc, radius 146 in the hand's y-z plane, 7 v / 8 f, +0x81C4). Both through
0x800161C0 with matrix 0x800E9E40 = M[15] (bone 14, the hand) and no offset: the hand frame as stored, like the
slingback. In 131 / 132 0x8006CEF0 also spawns particles every tick (effect 0x800698B8 kind 0x30 at Spike +
(rand +-128, 256 up, rand +-128), kind 4 every 4th tick): NOT ported.

No hit effect: the flyer does not touch monkeys.

### Camera (posture class 5 = 131 / 132)

The follow camera (0x800495F4) tests class 5 in three places: while Spike sinks (vy > 0) the desired target goes
vy << 6 lower (0x8004A0FC) and the desired eye vy << 6 higher (0x8004A448; a world clamp y <= 0 follows, not ported);
the top-of-screen kick starts at screen y < 0x30 instead of 0x20 (0x8004A65C). Ported in `core/camera.lua`.

## GUESS / CHOICE

- CHOICE: the flyer put away mid-flight: 131 / 132 -> fall, 128-130 / 133 -> idle (vanilla cannot switch gadgets in
  the air the same way).
- CHOICE: the port's core has no state for main anim 10 (its jump is 8 `jump_start` / 9 `jump`), so rows 8/9/10:5 are
  taken from `jump_start` / `jump` only.
- GUESS: a silent client (no gesture message for IN.STALE 0.5 s) counts as activity 0.
- CHOICE: other players hear a player's flyer loops with the same 3-D fade as their other sounds (radar, hoop).
- Not ported: the particles of 131 / 132; the camera eye's world clamp.

## Check by hand

Hold the flyer (menu cell 6, or the weapon in Q menu "Ape Escape") and circle the right stick (or the mouse with the
hold key). Standing: the hold-up pose, blades turning, spin loop sound. Circle fast: a strong rumble, he shoots up
~270 u, the blades become a translucent disc and the sound changes. Keep circling: he glides down at ~150 u/s; the left
stick steers him fast toward the stick. Stop circling: he falls. Circling while jogging / running: the walk / run spin
poses. In a jump: he takes off without the big lift. Gliding down, the camera looks down at him more than in a normal
fall.
