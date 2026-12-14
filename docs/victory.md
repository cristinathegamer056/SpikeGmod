# The stage-clear victory (helper/victory)

What vanilla Ape Escape plays when Spike clears a level (the last monkey caught) or wins a race against Jake, and how
the port plays it for the winners of Spike Race and Monkey Hunt. The exit (jump, double jump, warp-out) was added by
helper/victory-warp (2026-12-13): static EXE read of `wt/catchfx-scratch/all.asm` plus 3 runs in the research copy.

Sources: a static read of `research/captures/fossil_field_ram1.bin` (SCUS-944.23 in RAM, base 0x80000000; Spike's
object 0x800EC1E0, the game globals G = 0x800F4350), the race overlay (DAT 425) and the disc. Nothing was run. Tags:
**EXE** (read in the code), **GAME DATA** (read in the data tables), **MEASURED** (measured on decoded data),
**GUESS**, **CHOICE** (a port decision).

Code: `lua/spikegmod/core/victory.lua` (pure), `lua/spikegmod/victory.lua` (glue), `lua/effects/spikegmod_victory.lua`,
the exit warp in `core/spawn_fx.lua` (`newExit`, `exitDraw`) and `lua/effects/spikegmod_warpout.lua`,
the sparkle kinds in `core/catch_fx.lua`, the jingle in `spikegmod/music.lua`. Tests: `tests/lua/test_victory.lua`,
`builder/tests/test_music.py`, `test_anim_graph.py`, `tests/lua/test_spawn_fx.lua` (exit). Testplan step `victory`.

## 1. Vanilla

### Trigger (EXE)

- **Last monkey:** the capture (game mode 8) ends with game event 0. 0x8007BB14 then calls 0x80097A60, which tests the
  level goal: caught (G+0x166) >= the goal (G+0x188). When it is met it sends scene request **0x12**. Otherwise it
  sends request 3 plus 0x80095244(0).
- **Race win:** the race overlay sends request 0x12 too (0x8013D0B4 / 0x8013D0F4, with G+0x812A = 2). So the race win is
  the same sequence.
- **Race loss:** when Jake finishes first and Spike then enters the goal, the overlay sends request 0x1A (0x8005D428). That
  request stops the music, sets G+0x130 = 2 (leave the level) and plays no anim.

### Timeline (ticks at 30 Hz from request 0x12)

| tick | what | tag / address |
|---|---|---|
| 0 | request 0x12 (0x8005D800) -> 0x8009543C -> 0x8004BBF0. It starts camera script 4 "last_monkey_get" (0x8004BB68(4,0,0)), sets 0x800AF130 = 24 (the screen afterimage), plays PlaySe 9 + PlaySe 10 (the warp sounds) and fades the level music out (0x8008760C -> 0x800A2F54(song, 90, 0)). Spike can still move. | EXE |
| 0..23 | screen afterimage: 0x8004CEB4 draws the previous frame over the new one as 2 full-screen POLY_FT4 (-32..416 x -32..272) at 50 % (tpage mode 0). The counter drops 1 per frame. | EXE |
| 20 | "last_monkey_get" command 22 2 -> 0x8004BA0C case 2 -> request **0x13** (0x8005D820). That gives game event 9 (0x8007B7EC): SetAnim(0x48 = **72**), game mode 9 (no control), and the velocity zeroed (+0x30 / +0x38 / +0x114 / +0x11C). It also runs 0x8009546C (0x800B37E0 = 0x50, state 0x800B37E2 = 0; camera mode 1 = script "stage_clear") and 0x80011F6C(0x39), which plays the **CD-XA jingle**. | EXE |
| 20 | the first of the pose's **sparkle bursts** (effect list 0x103, every 5th frame of anim 72: ticks 20, 25 .. 100), see "The pose's sparkle bursts" below | EXE + MEASURED |
| 20..102 | request 0x13's per-tick handler 0x800954C4 calls 0x80032D38(1, G+0x8126, 1) every tick: Spike is put on a point of the level data and turned (Fossil Field slot 9: moved from (1280, -1536, -3072) to (256, -1792, 223), the top of the stone pedestal). Not ported (CHOICE). | EXE + MEASURED |
| 22 (reading the script: 23) | "stage_clear" command 22 3 -> 0x8004BA88: effect list **0x119** at 0x800B4D88 (Spike's position, y - 0x80 = 32 GMod units up) and SetRumble(1, 180, 9). MEASURED: the list is spawned on tick 22 after the particle update (its particles still rgb 0), runs first on 23 and is drawn from 24. | EXE + MEASURED |
| 20..103 | 0x800954C4: state 0 -> 2 (counter 80 down past 0) -> 4 -> request 0x14. GUESS +-1 tick: it assumes this runs once per tick. | EXE / GUESS |
| 103 | request 0x14 (0x80095588): game event 0xB (G+0x152 = 0xB, G+0x100 = 0xE: the controls stay locked), SetAnim(0) idle, Spike +0xE0 \|= 0x20 (the exit flag). The request's per-tick handler 0x8005DC30 sets the flag again every tick. | EXE |
| 104..117 | the exit jump and double jump (below) | EXE + MEASURED |
| 118 | game event 13: the exit warp, mode 13 (below) | EXE + MEASURED |
| 119..134 | the warp-out effect, counter t = 0..15; Spike stretched for t = 1..7, hidden from t = 8 (tick 127) | EXE + MEASURED |
| ~252 | the level ends: 0x8005DC30 sends request 8 (0x800955C8, the next scene) once 0x800E3890 == 0. That word is written only by the CD-XA player (0x80011F6C..0x80012858), so it waits for the 7.73 s jingle (started at 20) to stop. | EXE; "XA state" and the tick are GUESS |

### The exit: jump, double jump, warp-out (EXE + MEASURED)

The play handler (0x80061124, the default case of the mode switch 0x800A5A40, used by modes 0 / 4 / 9 / 11) tests
Spike +0xE0 & 0x20 every tick (0x80061250):

- anim **0** (idle): SetAnim(**8**) jump_start, vy (+0x34) = **-60** PSX/tick, y - 1.
- anim **9** (jump) and |vy| < **38**: vy - **20**, the facing copied to +0x74, SetAnim(**53**) double_jump_start. No
  button: this is the "jump twice" of the ending.
- anim **54** (double_jump): game event **13** (0x80061304).

Event 13 (0x8007BC50): mode G+0x150 = 13, counter Spike+0x100 = 0. Mode 13 (0x80061068 -> 0x80068B1C), every tick:
velocity 0 (he freezes in the air), the draw 0x800689F0 with the counter t (Spike drawn only while t < 8, scaled
(1 - t/8, 1 + t/2, 1 - t/8): the spawn warp's stretch, growing this time), the effect **0x8006CC28(t)** while t < 16,
then t + 1. The counter never stops: he stays hidden until the level ends.

The exit effect 0x8006CC28(t) (centre 0x800B4D88 = Spike's position, y - 128):

| t | what |
|---|---|
| 0, 4 | particle list 0x112 (t < 8 and t % 4 == 0) |
| 1 | 4 tilted rings 0x800B1A8C (count 1 each, delays 0 / 2 / 4 / 6, random direction (r >> 4) & 0xFF0 per axis); sphere type 1, r **+224** (grows 56 -> 224); ring 0x800B1A38 (count 2, delay 4); the flat glow 0x800B1C28 (frame from G+0x60); **PlaySe 12** |
| 7 | 40 x particle 0x29; ring 0x800B1990 (count 1, delay 0, the rising column); **PlaySe 10** |

No bolts and no sounds 8 / 9 / 11 (those are the level-entry warp's, mode 12).

MEASURED in the research copy (slot 9, Fossil Field, 2026-12-13): the 0x20 flag written into Spike +0xE0 every
poll (as 0x8005DC30 does every tick), with G+0x150 = 0 and once with 9 (same path). r = ticks after the flag tick:

| r | anim | y (PSX, start -1536) | read velocity |
|---|---|---|---|
| 1-2 | 8 (frames 125-126) | -1591 at r 1 | -54, -49 |
| 3-5 | 9 | | -43, -38, -32 |
| 6-13 | 53 (frames 753-760) | -1978 at r 13 | -47, -42, -36, -31, -25, -20, -15, -9 |
| 14 | 54 | -1982 | -4 |
| 15 | 54, mode 13, counter 0 | -1982 (frozen) | 0 |
| 16.. | counter 1, 2, ... (+1 a tick) | -1982 | 0 |

So the rise is **446 PSX = 111.5 GMod units** and the warp starts 15 ticks after the idle. The model in
`core/victory.lua exitPath()` (flag test, then gravity +173 << 7, then a move of the velocity's whole units; +1 on the
jump tick) gives exactly these heights and anims. Screenshots of the runs: scratch only (never committed).

Without the flag every tick (once only, the first run) Spike only jumps (anim 8 -> 9 -> lands): the request's
per-tick handler is what makes the double jump and the warp.

### The anim (GAME DATA)

- Anim **72**: frames 1089..1163 of the range table (0x8012A45C) = **75 frames** (2.5 s at 1 frame a tick), flags
  0xD1000003.
- The transition row 72 -> 72 on cond 30 makes it a loop. It plays 83 ticks, so it restarts once for 8 frames before
  the idle.
- A strip render (scratch only, never committed) shows idle, a fist pump, a crouch wind-up, a jump with the fist up and
  the landing.
- Spike has no other win anim. The exporter names it `victory` and marks it as a loop (`builder/apeexport.py`).
- The playback rate in mode 9 is taken as 1 frame a tick: GUESS (the same as every other gait).
- The exit's anims (8, 9, 53, 54) advanced 1 frame a tick in the copy (MEASURED).

### Jake (EXE / GAME DATA)

None of Jake's 14 own anims is a win (docs/jake.md: all of them are cutscene acting). The race overlay does not
animate him at the goal: messages 0xE / 0xF at 0x8013D290 only create body-pool records. So **Jake has no win anim**.
The port plays Spike's anim 72 on Jake's model, which plays Spike's sequences under the same names.

### The jingle (EXE / GAME DATA / MEASURED)

- 0x80011F6C(n) reads the XA table at 0x800A8530, 12 bytes per entry: {u32 LBA, u32 sectors, u8 file, u8 channel,
  u8 flags}.
- Entry **57** (0x39): LBA 0x9CFB (= `/STR/GOV2.STR`), 0x4FB sectors, file 1, **channel 6**, flags 5. Repeat bit 2 is
  clear, so it is a one-shot.
- Decoded: 145 audio sectors, 37.8 kHz stereo, **7.73 s**. There is sound up to **6.88 s** (MEASURED, |s| > 200) and the
  peak is 32710. Channel 7 is identical.
- Other entries: 4-15 are TALK.STR, 43-50 are GOV1 channels 0-7, 51-57 are GOV2 channels 0-6. The level start plays
  XA 4 + (counter % 5) (0x80095018), and the death jingle is XA 13 / 15.
- It is not a sequenced song: the song list (docs/music.md) has no "clear" track. Nobody has listened to it yet: that it
  is the stage-clear fanfare is a GUESS from where it plays.

### The sparkle (effect list 0x119, GAME DATA, decoded with the particle VM)

The list pointer is 0x800B1828 + 0x19 x 4 -> 0x800B1728. Its records are {kind, dy, n, extra}:
`{0x2C,0,5}, {0x2A,0,5}, {0x2E,0,5}, {0x2D,0,2}, {0x2B,0,2}, {0x2F,0,2}`.

| kind | texture | CLUT (row) | colour | size | speed | life | slow |
|---|---|---|---|---|---|---|---|
| 0x2C | spark | 10 (506) | gold | 30 + r34 | rand(128) - 64 | 10 + r6 | 3481 |
| 0x2A | spark | 6 (502) | blue | 40 + r44 | rand(128) - 64 | 10 + r6 | 3276 |
| 0x2E | spark | 11 (507) | pink | 40 + r44 | rand(128) - 64 | 10 + r6 | 3481 |
| 0x2D | puff | 10 (506) | gold | 60 + r60, jitter 80 | rand(32) - 16 | (4 + r3) x (2 + r2) | 3481 |
| 0x2B | puff | 6 (502) | blue | 60 + r40, jitter 48 | rand(32) - 16 | same | 3686 |
| 0x2F | puff | 11 (507) | pink | 60 + r40, jitter 48 | rand(32) - 16 | same | 3686 |

- CLUT n is row (704, 496 + n). Row 506 = 0x7EAC (gold) and 507 = 0x7EEC (pink); both were checked by rendering the
  rows (scratch only).
- The builder writes `catch_spark_gold / _pink` and `catch_puff_gold / _pink` from the player's own disc
  (`builder/catchfx.py`).
- That makes 21 particles, drawn from tick 24 (a particle is drawn before its update), all gone by tick ~38.

### The pose's sparkle bursts (helper/victorysparkle, 2026-12-13: EXE + GAME DATA + MEASURED)

The 0x119 burst is not all: vanilla keeps sparkling round Spike for the whole pose, until the exit jump.

- **Where (EXE):** Spike's per-tick update, 0x800629D4 (it runs before the particle system 0x80069C4C): if anim
  (+0x5E) == 72 and the anim frame (+0x5C) % 5 == 0 (0xCCCCCCCD / 4), effect list **0x103** (0x800698B8) at
  Spike's pos + (rsin(a) >> 5, -(rsin(a) >> 5) - 128, rcos(a) >> 5) (shifts rounded toward 0), with
  a = 360 x the logic counter 0x800EC350 (4096 = a turn): a point running round a tilted circle (x and up move
  together, 128 PSX = 32 u each way; z 128 each way), 31.6 degrees a tick (11.4 ticks a turn). 0x8002FB50 = rsin,
  0x8002FC20 = rcos.
- **When (MEASURED):** anim 72's frame is 1090 on tick 20 (SetAnim then the first advance), 1 a tick, 1163 -> 1089 on
  tick 94. So a burst on ticks **20, 25, 30 .. 100** (17 bursts). Request 0x14 sets anim 0 on 103: the bursts stop
  when the exit jump starts; the last particles fade out by tick ~130 (MEASURED), while he warps out (118..).
- **List 0x103 (GAME DATA 0x800B1570, {kind, dy, n, extra}):** `{0x28, 0, 14, 8}, {0x26, -64, 10, 2}, {0x03, 0, 8, 2}`.

| kind | what (kind script, GAME DATA) | texture / blend | life |
|---|---|---|---|
| 0x28 (0x800B10A0) | a **gold star that twinkles**: op 0x1F u += 40 / -40 flips it between a "+" and an "x" frame every tick. rgb 128, fade 2; size 24 + r40; spread x / z rand(48) - 24, y rand(32) - 16; vel x / z rand(24) - 12, y rand(28) - 36 (up), + 2 a tick (it falls back); size and vel x 3686 / 4096 every 2 ticks. Then fade 8 and size 3 + r6. | uv (128, 56) + 39 and (168, 56) + 39, CLUT 10 (gold), additive | (5 + r4) x 2 + (3 + r5) x 2 ticks |
| 0x26 (0x800B0FA0) | an invisible emitter (rgb 0, no sprite) that draws a **gold streak** each tick (op 0x34 entry 4), pos -> pos + 3 vel, 5 wide, then 3, then 2; vel rand(96) - 48 per axis, x 3276 / 4096 between the three parts. Starts 64 PSX above the burst centre. | texture entry 4 (0x800B1B98): the spark rect (192, 0) + 47 through CLUT 0x7EAC (gold), tpage 0x7C = B + F/4, raw texels | 3 x (2 + r3) ticks |
| 0x03 (0x800B04BC) | a **soft white glow**: rgb 80, fade 4; spread rand(20) - 10; size 48 + r26; vel rand(32) - 16; size x 3891, vel x 3686 a tick | uv (128, 0) + 31, CLUT 2 (0x7CAC), op 0x2D = tpage 0x7C (B + F/4) | 9 + r5 ticks |

- **Size on screen (EXE 0x80069A24, MEASURED 2026-12-14):** a sprite of size w is 328 w / (SZ >> 2) px wide: **4 w
  PSX = w GMod units** (the glow 0x03 at 48 + r26 is 48..73 u across, a star 24..63 u at first); streaks the same
  (0x8006F3D0). A test sprite of size 40 at view z 894 drew 58 x 46 px, as the formula says (the first port drew
  everything at a quarter: fixed in fx_draw for every effect using it).
- **Pool (EXE 0x80069548):** 100 particles (0x800B9900, 0x34 each), a round-robin cursor; with no free slot the next
  slot is taken anyway (its byte +2 is 0) and its particle is gone. MEASURED: the pool sits at ~95-100 from tick ~35
  on, so later bursts overwrite older stars.
- **MEASURED (research copy, Fossil Field slot 9, 2026-12-13, 3 runs):** the last-monkey end triggered through the real
  path (caught G+0x166 = 10, capture countdown 0x800F5174 = 1, mode 8 -> event 0 -> 0x80097A60 -> request 0x12); the
  pool, Spike and G read every tick (debug server read_ram). First burst on tick 20: 18 x 0x28 (rgb 126 after its first
  tick), 11 x 0x26, 8 x 0x03 (rgb 76). The mean of each burst's 0x03 positions minus Spike's pos equals the formula
  above to the unit for the counter of its tick. Screenshots (scratch only): gold twinkling stars and streaks and a
  white glow round Spike, from the camera cut on.
- Nothing else spawns between requests 0x13 and 0x14: no rings or bolts (ring pool 0x800BAF00 empty until the
  warp-out), only one ambient particle of kind 9 (the level's, not the victory's).
- **Camera command 22 4 / 22 5 (verified):** flag 0x800AF131 is read only at 0x8004CE2C, inside the camera rig
  update: it adds +3 to the target's y and -6 to the eye's y before they are stored in the rig (+0x12 / +0x0A).
  Camera only, not a sparkle emitter. (Whether it accumulates over the frames was not traced.)

### Camera (EXE + MEASURED, ported: helper/victorycam)

Sources: EXE = the disc EXE read in all.asm, RAM = research/captures/fossil_field_ram1.bin, MEASURED = write traces in
the research copy (Fossil Field slot 7, 2026-12-14, two real last catches with the caught count poked to total - 1, one
per capture direction; tests/lua/data_victorycam_traces.lua, private tree only). The port matches both traces bit for
bit over 342 / 250 ticks (one target value 1 PSX off on the exit's first tick, Spike's y written after the camera).

- **Bank (RAM 0x80102800):** count 5, 40-byte records at 0x80102808 `{u16, u16 offset, name}` from base 0x80102800:
  0 `__non_definition__`, 1 `stage_clear` (0x801028D4), 2 `monkey_get_r`, 3 `monkey_get_l`, 4 `last_monkey_get`
  (0x80102998). Resolved by 0x8004BAD8 (block +0x50 / +0x58).
- **last_monkey_get:** `10 | 13 100 0 | 18 3 10 | 18 3 18 | 18 3 25 | 18 3 34 | 18 3 40 | 18 3 50 | 18 2 60 | 22 2 |
  18 4 0 | 2`. The target is Spike + 100 ahead (y - 128); the eye moves **straight toward it** (op 18), 651 units in 20
  ticks, starting from the view on screen when the rig is made (no placement op).
- **stage_clear:** `10 | 16 0 200 -20 | 18 3 -90 | 22 3 | 18 2 -80 | 18 1 -60 | 18 1 -50 | 18 1 -40 | 18 1 -30 |
  18 2 -15 | 18 3 -8 | 7 30 | 22 4 | 7 220 | 22 5 | 7 -1 | 2`. A cut to an eye 200 in front of Spike, 20 above the
  target (148 above his feet), looking back at him. It pulls back 664 units in **14** ticks, waits 30, then climbs 6
  a tick for 220 ticks (1320 PSX) with the drift on, then holds forever. The target follows Spike all along, including
  his exit jump.
- **Interpreter (EXE 0x8004C318, opcode table 0x800A4D28, 26 ops):** it runs only while the rig's count +0x88 is 0,
  and runs ops until one sets a count. The motion runner 0x8004CA70 then runs in the **same frame**: count 0 = nothing,
  > 0 = count - 1 and move, -1 = forever. Both run for every type-4/5 rig in slot order (0x80047C34). New rigs go in
  the first free slot (0x800471E4); their eye = the final eye 0x800F45A8 (0x800470CC). Motion table 0x800A4D90:
  3 / 4 / 6 wait, 5 orbit, 7 eye += velocity, 8 / 9 lerps. The target is recomputed every tick (0x8004B8F4, mode 0:
  Spike +0x24 with y - 128, plus facing +0x60 x a4 >> 12, y + a6).
- **Ops:** 1 relative jump; 2 end (0x80047290); 3 / 4 block +0x34 / +0x36; 5 target to the scratchpad; 6 / 9 motion
  2 / 1; **7 / 8 n** wait (motion 3); **10 / 11 / 12** target mode 0 / 1 / 2 and a4 = a6 = 0; **13 a4 a6**; 14 / 15
  +0x92; **16 deg d dy**: angle = ratan2(facing) + deg, eye = T + (rcos, rsin)(angle) x d >> 12, eye.y = T.y + dy;
  17 the same with an absolute angle; **18 n v**: motion 7, velocity = VectorNormalSS(T - eye) x v >> 12, taken once;
  **19 n deg dd dy**: motion 5 (capture); 20 / 25 motion 8 / 9; 21 scratchpad +=; **22 c**: 0x8004BA0C; 23 a sub-mode;
  24 sets the final eye; **26 d dy** (capture).
- **22 c (0x8004BA0C, table 0x800A4CF0):** 1 nothing; 2 request 0x13 + 0x8004BB68(1, 0, 0) = a new `stage_clear` rig,
  made active as a cut (+0x41 = 1, +0x30 = 0); 3 list 0x119 + SetRumble(1, 180, 9); 4 / 5 flag 0x800AF131 = 1 / 0.
- **The drift (0x8004CE2C):** after every motion tick, while the flag is on, the target y + 3 (recomputed each tick:
  no build-up) and the eye y - 6 (stored back: it climbs).
- **VectorNormalSS (0x800301E0):** s = x^2 + y^2 + z^2, lz = leading zeros & ~1, t = s shifted into 64..255, f =
  table[t - 64] with table 0x800A9C14[i] = floor(4096 sqrt(64 / (i + 64))) (all 192 entries checked in RAM), result
  (c x f) >> ((31 - lz) >> 1). Ported exactly (core/capture.lua normSS; the capture's op 26 uses it too).
- ratan2 (0x800145D0) uses a table (0x800B4430) that is not a closed formula: float atan2 rounded in the port (GUESS,
  +-1 / 4096 turn).
- **Timeline (MEASURED, vanilla tick V from 0x8004BBF0, catch tick c):**

| V | c | what |
|---|---|---|
| 0 | 37 | C = 0 (mode 8 stays 8 on a last catch). 0x8004BBF0: afterimage 24, PlaySe 9 + 10; `last_monkey_get` made in slot 4, made active (cut); not run this frame. The capture rig (slot 3) still has one motion left but is no longer shown: **no blend back** |
| 1..20 | 38..57 | last_monkey_get: the eye moves in toward Spike + 100 ahead (from the capture camera's eye) |
| 21 | 58 | its 22 2: the pose (mode 9, anim 72 frame 1090, the pedestal move) and `stage_clear` in slot 5, run in the same frame (slot 5 > 4) and shown at once. A second stage_clear rig (slot 3, one tick behind) runs too and is never shown |
| 21..34 | | pull back 664 |
| 35..64 | | `7 30` |
| 65..284 | | `22 4`, `7 220`: the climb; the exit jump (V ~142) and the warp-out happen during it |
| 285 on | | `22 5`, `7 -1`: held |

- Note: the active rig runs `22 3` on V 24 = pose + 3, and the hidden second rig runs it again on V 25 (that may be a
  second list 0x119 + rumble; not checked). The port keeps its sparkle / rumble tick (pose + 2, measured before).

### The port (helper/victorycam)

- **One interpreter** (core/capture.lua `rigNew` / `rigTick`, `SCRIPTS`): the capture camera (`camNew` / `camStep`)
  and both victory cameras run on it (`victoryNew` / `victoryTick`). The capture traces still match bit for bit.
- **Port tick v = V - 1:** it is lined up on the pose, so last_monkey_get steps on v 0..19 from the view shown on
  v -1, and stage_clear starts on v 20 with the pose. CHOICE: the port's warp sounds / afterimage come 20 ticks before
  the pose (vanilla: 21).
- **After a last catch:** victory.lua Play starts on capture tick 38 (was 39), so the pose comes on capture tick 58
  as in vanilla. last_monkey_get starts from the capture view of tick 37, and the capture's blend back is dropped.
- **camera.lua VictoryTick (client):** only LocalPlayer, and only while his own NW `SpikeVictoryStart` is set (only
  the winners have it), so other players' views never move. Every winner of a tie or team runs his own. It runs on the
  victory clock and catches up if the client saw the start late. The follow rig keeps ticking underneath.
  - It ends when the victory ends (respawn, spike_victory's return, death): a cut back to the follow view (CHOICE:
    vanilla ends the level instead).
  - While it runs: no L1 / L2 (CHOICE), and the look view and radar close at its start (CHOICE).
  - The hidden winner's view holds the climb, then the still view, looking at where he vanished, until the gamemode
    respawns him.
- **Switch:** `spike_capture_cam` (default 1) covers the capture and the victory cameras. The label is now "Capture +
  victory cameras" in Utilities > Spike > Options and in the Monkey Hunt / Spike Race F1 menus. Off at a victory's
  start = off for that whole victory. Turning it off mid-way cuts back to the follow view.
- Only with Spike's own camera on (`spike_cam 1`), as the capture camera. With GMod's view nothing changes.
- Not ported: the hidden second stage_clear rig, the pedestal move (user), ratan2's exact table.

### On-screen sprite

None. No "STAGE CLEAR" sprite or text is drawn in requests 0x12 / 0x13 / 0x14; the tally is a separate results scene.

## 2. The port

`SpikeGmod.Victory.Play(players, {names = {...}})` runs on the server. It sets NW float `SpikeVictoryStart` on each
winner and sends one broadcast net message (`spikegmod_victory`: winners, positions, seeds, the "wins!" line).

| tick | port | tag |
|---|---|---|
| 0 | effect `spikegmod_victory` at each winner: PlaySe 9 + 10 (2-D for the winner, 3-D for the others). The winner's own screen gets `DrawMotionBlur(0.5, 1, 1/30)` for 24 ticks. | EXE timing; the blur is an approximation (CHOICE) |
| 0..19 | the winner can still move (vanilla) | EXE |
| 20 | pose `victory` (AnimState: it beats every other anim, gadget held or not); controls held (movement Move: no stick / buttons, horizontal speed 0, gravity kept; input_sv: no gadget use); jingle through the music player | EXE; keeping gravity is a CHOICE |
| 20..100 | the pose's bursts (list 0x103) every 5 ticks round a point circling the winner (core/victory.lua `burstAt`, `burstOffset`); the circle's phase is the victory tick (CHOICE: vanilla's counter phase is arbitrary); one pool of 100 per winner (vanilla: one pool for everything) | EXE + MEASURED |
| 22 | sparkle list 0x119 at 32 u above the winner, spawned after the particle update (CatchFx `onAfter`): first run on 23, drawn from 24, as in vanilla; rumble `stage_clear` (large motor 180, 9 ticks) on the winner's pad. Both on the vanilla tick since s11 (before: 23, the rumble 1 tick late). | EXE + MEASURED |
| 103 | idle; from here the position is the vanilla exit path (movement.lua -> `Victory.HoldMove`: no engine move) | EXE |
| 104..117 | jump_start, jump, double_jump_start, double_jump; up 55, 104, 147 .. 446 PSX (x 0.25 u), linear between ticks | MEASURED; the in-between is CHOICE |
| 103..end | no anim-event sounds (no jump sound, no jump / double-jump voice, Jake's grunt included): sound_events.lua skips them while `Victory.Holding` | vanilla is silent here (user observation 2026-12-14; the exit sets the anims at 0x80061250, not through the jump action: cause not traced) |
| 118 | frozen at the top (111.5 u up, less under a ceiling) | MEASURED; the ceiling stop is CHOICE |
| 119..134 | effect `spikegmod_warpout` (core/spawn_fx.lua `newExit`): list 0x112, rings, sphere, glow, sparks, column; sounds spawn_12 (t 1) and spawn_10 (t 7), 2-D for the winner, 3-D for the others; the gadget is not drawn | EXE |
| 120..126 | Spike stretched (x / z 1 - t/8, height 1 + t/2, about his feet) | EXE; the pivot is GUESS (as the spawn) |
| 127 on | hidden: not drawn, no shadow, no weapon model, no collision and no traces (COLLISION_GROUP_IN_VEHICLE), no damage, no club / net hit, no knock, monkeys do not target him | USER CHOICE (2026-12-13) |

- **Jingle (CHOICE):** `Music.Jingle` pauses the player's Spike song, plays `sound/spikegmod/victory/stage_clear.ogg`
  once at the music volume and resumes the song after 6.88 s. A second jingle while one plays is ignored. It plays
  even with the music Off; `spike_victory_jingle 0` turns it off. Without the built file there is no jingle. Vanilla
  fades the level music out and never resumes it.
- **Text (CHOICE):** the players who did not win see "<name> wins!" (also "A and B win!", "Blue team wins!",
  "Everyone wins!") at the top centre while the pose plays. The winner sees no text (vanilla has none).
- **Dead / respawn:** a dead player gets no pose but stays in the line. A respawn, a death or a disconnect ends it
  (`Victory.Clear`: visible and solid again).
- **Hidden until (USER CHOICE):** the winner stays hidden and frozen until the gamemode respawns him. Spike Race:
  at the race end (`ev == "end"`) every player with a victory is respawned (the spawn warp-in plays); an aborted
  race frees him in the lobby (`freeAll`) and a new race respawns him. Monkey Hunt: the next round's start respawns
  everyone (`MH.Start`), so he comes back with the normal spawn warp-in; until then (results, lobby) he stays hidden.
- **Several winners** (ties, teams, co-op): each has his own networked start (all the same `CurTime()` from one
  `Play`), so all hide on the same tick on every client. The warp-out effect is made by each client from the winner's
  networked start and a seed from the broadcast (`(seed x 5 + 1) % 65536`), so 3+ players see the same rings.
- **Camera:** the two camera scripts run on the winner's own view (helper/victorycam, above); everyone else keeps his own.
- **Test aid:** `spike_victory` (host) plays it on yourself; `spike_victory all` plays it on every player. After the
  warp-out (tick 135) each stays gone until he presses triangle, circle, square or cross (keys 1-4): input.lua sends
  `spike_victory_back` and he comes back where he stood, with the spawn warp-in (USER CHOICE s12; was a 3 s timer).
- **Results wait** for the warp-out (`Victory.Remaining` / `Busy`: 135 ticks = 4.5 s), not for the gone time.

### Gamemodes

- **Spike Race:** the **first finisher only** (`R.is_winner`; `st.winner` is set at the first finish). Later
  finishers get the stock bell and nothing else (CHOICE). The race goes on for the 30 s grace. If it ends while a
  victory plays (e.g. a one-racer race), `R.finish(..., hold)` keeps the results up that much longer and the HUD
  waits for `Victory.Busy()` before drawing them.
- **Monkey Hunt** (`R.victors`, CHOICE values), at the round end after the co-op best is known:
  - **ffa:** every player with the top score (a tie shares it; nobody with 0).
  - **teams:** every player of the winning team, with catches or not (a draw: nobody). The line reads "Blue team
    wins!".
  - **coop:** everyone, when all monkeys were caught or the round set a new best (else nobody). The line reads
    "Everyone wins!".
  - The results wait (`R.hold_results` + `Victory.Busy()` in the HUD), then stay their full 12 s.

### GUESS / open

- [helper/victorysparkle] The bursts' centre is the winner's position at tick 20 (CHOICE: vanilla takes Spike's
  position at each burst; he is held still, so it only differs if he falls during the pose). Vanilla's pedestal move
  (0x80032D38 every tick of request 0x13) is not ported.
- The pool's cursor starts at 0 (vanilla: wherever it was) and the warp-out effect has its own pool (vanilla shares
  one, so late stars may be overwritten by the warp-out's particles there).

- 0x800954C4 is assumed to run every tick (so the anim plays 83 ticks): +-1 tick.
- The playback rate in mode 9 is 1 frame a tick.
- That XA 0x39 is the fanfare: by where it plays; not listened to.
- The afterimage: GMod's motion blur only approximates a 50 % blend with the previous frame.
- The results scene after vanilla's level end was not decoded (it may hold more victory art).
- The exit's first jump tick is the one after request 0x14 (MEASURED from the flag write; the real request also sets
  anim 0 itself: +-1 tick).
- The draw's local offset (0, 32 t, 0) in mode 13 is not ported (as the spawn); the stretch pivot (his feet) is GUESS.
- The level-end wait for the jingle (0x800E3890 as the XA state): GUESS. The port has no level end.
- [helper/victorycam] Camera GUESS / CHOICE: ratan2 by float (+-1 / 4096); the port lines the camera up on the pose (v = V - 1);
  the end cut back to the follow view; no L1 / L2 while it runs.
