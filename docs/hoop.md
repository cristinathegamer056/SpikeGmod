# Super Hoop (gadget index 4), helper/hoop 2026-12-10

Source: static disassembly of the RAM captures (`build/archive/controlsstudy-scratch/all.asm`), the hoop set in disc
entry 8 (GAME DATA), and one research-copy trace from the gadgets study
(`build/archive/gadgetsstudy-scratch/L_4_hooprun.json`, MEASURED 2026-12-09). The research copy was not launched for
this job. Units: PSX world units, 1 tick = 1/30 s, angles 4096 = 360 deg; GMod = PSX x 0.25.

Code: `core/hoop.lua` (rules), `core/movement.lua` (hoop block at the end: states `hoop` / `hoop_run`),
`input_sv.lua` (`IN.HoopTick`, the server tick), `weapons/spike_hoop.lua` (draws, sounds), `builder/gadgetmodels.py`
(`HOOP`), `builder/apeexport.py` (set `e8_5` names), `builder/soundexport.py` (44 / 45 / 39).

## The tick (EXE 0x800986E0, state block 0x800F5120)

| Field | Meaning |
|---|---|
| +4 | state: 0 charging, 1 charged (cond 66 = `+4 == 1`, 0x80065B54) |
| +6 | "first": set on 0 -> 1; motion 16 reads and clears it |
| +8 | counter c |
| +0xC/+0x10/+0x14 | the three bodies of the last tick |
| +0x18/+0x1C | the hoop's draw offset (world x / z) |
| +0x20/+0x22 | handles of the loops 44 / 45 |

Inputs, copied each tick: the right-stick strength m (pad +0x182) and the spin sum (pad +0x1B4, the gesture
engine's quadrant sum). Both are zeroed in game mode 0xB or when 0x800EC2C8 == 0.

### State 0 (charging)

1. Stop loops 44 / 45 and clear +6.
2. If the hoop is allowed (0x8007CA48: HP > 0, not game mode 5 / 6 / 0xB, Spike not in anims 14 / 15, 27-33, 47 / 48,
   66 / 67):
   - Set the offset to (stick world unit x m) >> 13, up to 63 PSX. MEASURED (12, -62) with the stick at the rim.
   - If the OLD c >= 0x141 (321): state = 1, +6 = 1, start loop 44.
   - Set c = max(c + |sum| - 8, 0).
3. If it is not allowed: offset 0, c kept.
4. Draw item 4 (the striped hoop, radius 85 PSX) at matrix M[1] (bone 0, `spike_b00`, the hips) plus the offset on
   the world axes.
5. Anims 49-51 (crawl hide): the gadget is hidden (0x8007CD0C(0)).

### State 1 (charged)

- Anim 141 and 45 not playing: start loop 45.
- Effect 0x800698B8(9, Spike's position) every tick. Not ported (GUESS: particle kind 9).
- For each body of the last tick whose +0x2C >> 28 != 0 (it touched something):
  - Spike's velocity -= body direction << 5 (32 PSX/tick away);
  - c -= 60.
- On any hit: vy += -0x8000 (8 PSX/tick up), SetAnim(36) (fall), +0x8C = 0.
- Anims 49-51: hidden, c = 0.
- Then c -= 3. If c < 0: state = 0. Otherwise:
  - volume of loop 44 = 0x200 + 8c of 0x1000 (0x80087BA4; 0x800A119C clamps it);
  - rumble = SetRumble(1, min(trunc(256 c / 320), 120), 2).
- Three bodies (0x80072220, list 6), at angle a = tick x 256 + k x 0x514:
  - position = Spike + (cos a x c >> 14, -128 (up), sin a x c >> 14);
  - direction = (cos, sin), radius 0x80, attack 0x12, code 0x201.
- Draw item 12 (white additive ring, radius 155 PSX) at M[1] x RotY(250 x tick) x Scale(1 + c / 1024). Item 4 is not
  drawn.

MEASURED (L_4_hooprun.json):
- c rose from 0 to 321 in ~40 ticks of running and circling;
- state 1 started at c = 327, then anim 141 at 63 PSX/tick;
- c fell 3 a tick while still spinning (no recharge in state 1);
- a contact ended it (anim 36).

How long a charge lasts: from c of about 330-380, (c / 3) + 1 = 111-128 ticks = 3.7-4.3 s with no hits.

## Spike's anims (set e8_5, ranges +0x2CBA0, rows +0x2CC10)

| Anim | Sequence | Frames | Rows |
|---|---|---|---|
| 128 / 129 / 130 | hoop_fwd_start / hoop_fwd / hoop_fwd_end | 4 / 1 / 4 | from idle: cond 67 (stick within 30 deg of the facing) |
| 131 / 132 / 133 | hoop_back_* | 4 / 1 / 4 | cond 68 (stick within 30 deg of his back) |
| 134 / 135 / 136 | hoop_left_* | 4 / 1 / 4 | cond 59 (cross > 0xDDB) |
| 137 / 138 / 139 | hoop_right_* | 4 / 1 / 4 | cond 58 (cross < -0xDDB) |
| 140 | hoop_spin | 14, loop | from idle or a hold (cond 5, right stick spinning); -5 -> idle; left class walk / jog / run -> 2 / 3 / 5; jump -> 8 + action 1 |
| 141 | hoop_run | 4, loop | from walk / jog / run with cond 66 (charged); jump -> 8 + action 1; -66 -> run; falling -> 36 |

Row order from idle: 5, 67, 58, 59, 68. Holds loop while their cond holds, go to 140 on cond 5, and go to the end
part otherwise. The end part returns to idle.

Ranges:
- 128-140: turn type 2 (toward the left stick, 0x155/tick), motion 0, class 0.
- 141: turn type 1 (0x71/tick, only while the left stick is out), motion 16.

Motion 16 (0x80062364): target = facing x RUNSP (1010) >> 4 = 63.1 PSX/tick (MEASURED 63), whatever the left stick.
That is twice the full run (31.3). On the tick with +6 set, the previous velocity is also set to the target (no
ramp), sound 39 plays (2-D) and +6 is cleared.

Left / right: the sides come from the cross sign through the PSX -> GMod mapping (GUESS). Check the two poses by eye.

## Port choices

- Hit tests: a body touches a free monkey (centre 32 u up, radius 16 u) or, with `spike_pvp`, another player
  (radius 16 u, GUESS). It is the vanilla flat test (body radius 32 u; horizontal < r + r, vertical gap < r + half height; helper/hitshape),
  like the club's kind-6 bodies. The monkey takes
  `Catch.SlingHit(ply, monkey, 0x12)`, the club spin's flinch. Spike's knock comes on the next tick, as in vanilla.
  GUESS: props and walls do not count as contacts; GMod NPCs / NextBots do (helper/npcdmg, docs/npc_damage.md: they
  take a flinch-weight hit, once per second each, and are knocked away). In vanilla, any object that tests list 6 can set +0x2C.
- Rumble: hook `SpikeHoopCharge` -> `rumble.lua` id `hoop_charge` (variable value, 2 ticks).
- Sounds:
  - 44 `hoop_charged` and 45 `hoop_run` are client loops (`weapons/spike_hoop.lua`, from `core/hoop.lua audio`);
  - 39 `hoop_dash` is sent by the server on the first hoop-run tick (`SpikeHoopDash`).
  - GUESS: the volume is linear in Source's volume.
- Draw:
  - charging: `hoop.mdl` at the `spike_b00` bone matrix + (OX, OY, 0);
  - charged: `hoop_ring.mdl` at the same matrix, turned about its own up axis by -(250 x tick) (sign GUESS) and
    scaled 1 + c / 1024;
  - stock player models: their pelvis with the player's yaw (GUESS).
- Camera: no hoop-specific camera code was found in the EXE (CHOICE: none).
- A gadget change clears the counter (EXE 0x8007AD40 writes 0x800F5128 = 0); the port drops the whole state. Death
  drops it too.
- The hoop has no attack button: only the right stick (or the mouse with the hold key, `input.lua`).

## Check by hand

1. Hold the hoop and circle the right stick. The striped hoop leans toward the stick at the waist.
2. It charges in ~0.6 s at 5 turns/s (offline: charged on tick 18, |sum| 33, m 125) or ~1.3 s at a calmer circle.
3. Once charged: a white ring spins around Spike and shrinks, the loop sound fades and the pad rumbles. It ends after
   ~4 s.
4. Run while charged: a dash sound, twice the run speed even with a light stick, slow turns, the run-loop sound. A
   jump keeps the speed.
5. Touch a monkey: it flinches, Spike bounces back and up, and the ring loses 60 per body.
6. Standing, hold the right stick ahead / behind / left / right: the four poses. Spin the stick: the spin pose.
