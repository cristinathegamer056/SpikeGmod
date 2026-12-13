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
| 23 | "stage_clear" command 22 3 -> 0x8004BA88: effect list **0x119** at 0x800B4D88 (Spike's position, y - 0x80 = 32 GMod units up) and SetRumble(1, 180, 9). | EXE |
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

### Camera (EXE, noted only: not ported)

The common camera-script table is at 0x80102800 (count 5, 40-byte records, resolved by 0x8004BAD8 with a3 = 0). The
interpreter is 0x8004C318 and its opcode table is at 0x800A4D28.

- **last_monkey_get** (0x80102998): `10 | 13 100 0 | 18 3 10 | 18 3 18 | 18 3 25 | 18 3 34 | 18 3 40 | 18 3 50 |
  18 2 60 | 22 2 | 18 4 0 | 2`. The camera targets Spike, orbits, and moves in at growing speeds for 20 ticks.
- **stage_clear** (0x801028D4): `10 | 16 0 200 -20 | 18 3 -90 | 22 3 | 18 2 -80 | 18 1 -60 | ... | 18 3 -8 | 7 30 |
  22 4 | 7 220 | 22 5 | 7 -1 | 2`. It cuts to in front of Spike at 200 PSX units, then pulls back about 664 units
  over about 17 ticks. Command 22 4 / 5 turns on and off a slow drift (flag 0x800AF131, 0x8004CE2C: +3 / -6 per
  frame).
- Opcodes: 10 = target Spike; 13 a b = orbit speeds; 16 deg dist height = place the camera; 18 n v = move v units a
  tick for n ticks (negative = away); 7 n = wait (-1 = forever); 22 n = 0x8004BA0C(n); 2 = end.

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
| 23 | sparkle list 0x119 at 32 u above the winner; rumble `stage_clear` (large motor 180, 9 ticks) on the winner's pad | EXE |
| 103 | idle; from here the position is the vanilla exit path (movement.lua -> `Victory.HoldMove`: no engine move) | EXE |
| 104..117 | jump_start, jump, double_jump_start, double_jump; up 55, 104, 147 .. 446 PSX (x 0.25 u), linear between ticks | MEASURED; the in-between is CHOICE |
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
- **Not ported:** the two camera scripts. The view is the player's own (third-person camera or first person).
- **Test aid:** `spike_victory` (host) plays it on yourself; `spike_victory all` plays it on every player. 3 s after
  the warp-out (tick 135 + 90) the command brings each of them back where he stood, with the spawn warp-in (CHOICE).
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

- 0x800954C4 is assumed to run every tick (so the anim plays 83 ticks): +-1 tick.
- The playback rate in mode 9 is 1 frame a tick.
- That XA 0x39 is the fanfare: by where it plays; not listened to.
- The afterimage: GMod's motion blur only approximates a 50 % blend with the previous frame.
- The results scene after vanilla's level end was not decoded (it may hold more victory art).
- The exit's first jump tick is the one after request 0x14 (MEASURED from the flag write; the real request also sets
  anim 0 itself: +-1 tick).
- The draw's local offset (0, 32 t, 0) in mode 13 is not ported (as the spawn); the stretch pivot (his feet) is GUESS.
- The level-end wait for the jingle (0x800E3890 as the XA state): GUESS. The port has no level end.
- Camera: vanilla's "stage_clear" script ends with `7 -1` (wait forever), so the camera holds still during the exit;
  the port keeps the player's own camera (not ported, as before).
