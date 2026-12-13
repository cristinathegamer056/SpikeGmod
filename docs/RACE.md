# Spike Race (Ape Escape): a GMod gamemode

User request 2026-12-10: a racing gamemode like Spike's race against Jake in vanilla Ape Escape. Every player tries to
reach the finish first; everyone has a live race position.

Tags: **EXE** (static disassembly of SCUS_944.23 / the race overlay, DAT 425), **GAME DATA** (read from the disc),
**MEASURED**, **GUESS** (not checked), **CHOICE** (our decision), **NOT VANILLA** (a part vanilla does not have).
The vanilla study was static only (no research-copy run); its scratch is `wt/race-scratch/study/` (not in git: it holds
disc entries and renders).

## Vanilla (what the port is based on)

### The races
- Two levels race Jake (Buzz in PAL), both in world 3 (EXE level table 0x800A81B0):
  - level id 0x13, stage 7 **"Stadium Attack"**: loads DAT 287 (textures), 425 (race code, at 0x8013D000), 288 (level at
    0x80154000).
  - level id 0x24, stage 14 **"Gladiator Attack"**: loads 290, 425, 291.
  - Correction to docs/jake.md: entry 247 is level 0x46 (stage 25, Monkey Madness), not the race. The races have their
    own Jake: 18 bones / 293 verts / 310 faces at 288:0x243EC (and 291:0x1D910), the bones of candidate A (GAME DATA),
    face texture 287:0x2249C. So Jake = candidate A, confirmed by GAME DATA.
- **On foot** (no cars). EXE 0x8007B1F8 at level start in world 3 empties the gadget slots: **Stadium Attack: no
  gadgets**; **Gladiator Attack: the Sky Flyer only** (cross = 6, held = 6). The player's own slots are saved
  (0x8007C9D8) and given back on leaving (0x8007CA10). EXE.
- **Start: the Time Attack 3-2-1 + START!** The level controller (0x80094F48 / 0x80097678) takes state 1 when the world
  is 3: the 90-tick counter, PlaySe 6 at 90 / 60 / 30 ticks before, PlaySe 7 + the "START!" sprite at 0, the timer
  G+0x100 reset at START. No level-entry warp in the races. EXE (same code as research/NOTES.md "Time Attack start
  countdown").
- **Who wins:** a goal object in the race overlay (init 0x8013D000, update 0x8013D010) holds a flat box. Spike in it
  first -> win (event 0x12); one of the racers (objects at 0x800E5500 + 0x250 i with +0x7A == 4) first -> lost; Spike
  then entering -> event 0x1A (loss). Goal boxes (GAME DATA): Stadium centre (6272, -2560, 11520) half 768 x 768;
  Gladiator centre (11776, -5632, 7680) half 1024 x 1024. **No lap or checkpoint code** was found: first to the goal
  wins, a point-to-point course (strong GUESS).
- **HUD:** a minimap (overlay 0x8013D424, drawn from EXE 0x8005E3F8 for stages 7 / 14): the map (Stadium 64 x 128,
  Gladiator 96 x 96, tpage 0x26), a Spike dot and a rival dot (Jake = monkey slot 0). **No 1st / 2nd sprites and no
  lap counter exist.** The Time Attack timer shows only if 0x800B38B8 != 0 (GUESS: not in races).
- **Win / lose sounds:** win -> 0x8004BBF0: PlaySe 9 + 10 (the warp-out sounds, already exported as spawn_9 /
  spawn_10). Loss: the SEs stop, PlaySe 5 only with a camera flag. EXE.
  [helper/victory] Correction: the win is scene request 0x12, the same as the last monkey of a level, and its camera
  script "last_monkey_get" goes on to request 0x13 at tick 20: the victory pose (anim 72), the stage-clear **jingle**
  (CD-XA clip 0x39, /STR/GOV2.STR channel 6, not a sequenced song) and the gold / blue / pink sparkle. The port
  plays all of it for the **first finisher only** (`SpikeGmod.Victory.Play`, docs/victory.md); later finishers keep
  the stock bell (CHOICE). The results screen waits until the victory is over (it then stays its full 15 s).
- **Music:** both races load DAT 27 (EXE 0x8005C874..0x8005C8A4): the song at 27:0xAD8 (0xA48C bytes), music bank header
  27:0x28, body 27:0xAF68. Byte-identical to the song in DAT 245 (Monkey Madness). helper/music names it
  `jake_race` ("Jake Race"). GAME DATA + EXE.
- Not found: Jake's AI and speed, what happens after a loss (GUESS: a restart), which pause-menu item is greyed out.

### The speed boost = dash zones (Stadium Attack only)
- Object type 0 (EXE-generic init 0x80093740 / update 0x80093788) on a region record (56 B, box test 0x8009091C):
  Spike inside when |dx| <= half-x, |dz| <= half-z and y - h <= Spike y <= y.
- On entry 0x80066EEC(dir, **30**): dir along the region's axis, away from the side Spike came in on; an effect
  (0x8006CE9C, id 0x116, look GUESS). Spike's update 0x80061078: facing = dir, **velocity = dir x 32 PSX/tick at
  once**, anim **6**, **PlaySe(39)** 2-D (the hoop dash sound, `hoop_dash`).
- Anim 6 (range table 0x8012A45C): the run frames, turn type 1 (0x71 = 9.9 deg / tick, only with the stick out),
  **motion 15**: target = facing x RUNSP >> 3 = 126.25 PSX/tick, its own limiter **0x6000 = 6 PSX/tick per tick**; the
  integrator clamp (64 PSX/tick per axis, EXE 0x80063320) still applies, so along an axis the dash tops out at
  **64 PSX/tick = 480 u/s** (about 2x the full run of 231 u/s). The row (6, cond 60, 5): cond 60 counts the 30 down,
  then the **run** again: **1.0 s**.
- The zone **re-arms 31 ticks** after a trigger, works every time, never despawns. **Only Spike** (Jake is never
  boosted). EXE.
- Stadium Attack has **two** zones (GAME DATA, objects 0/1 -> regions 8 / 9, x axis): half 256 x 256, 512 tall = a
  512-PSX cube on the floor = **128 x 128 x 128 GMod units**. Thin posts frame them (a gate with two openings, GUESS).
  Gladiator Attack has none. **No ring model** exists on the disc (the gate is level mesh, GUESS).

## The port (NOT VANILLA as a mode)
Vanilla races are one fixed course against one AI rival. Spike Race builds a **random course on any GMod map** for
any number of players. Taken from vanilla: the 3-2-1 start, first-to-the-finish, no laps, the dash zones (as round
rings: user), the gadget limits as one of the host's choices, the Jake race music.

### Files
    addon/spikegmod/gamemodes/spikerace/
      spikerace.txt                display name "Spike Race (Ape Escape)", base sandbox
      gamemode/shared.lua          settings ConVars, host rule, gate size
      gamemode/init.lua            server: course build job, race tick (gates, rings, positions), net, players, navmesh
      gamemode/cl_init.lua         client: state / live positions, music, countdown sounds
      gamemode/cl_hud.lua          HUD: clock, next gate + height hint, position, list, results, lobby line
      gamemode/cl_menu.lua         the race menu (derma, F1 / !race)
      gamemode/cl_world.lua        gates, start line, rings and the 3D arrow drawn in the world
      gamemode/core/sr_race.lua    PURE: state machine, settings, gates in order, positions, results, records, gadgets
      gamemode/core/sr_course.lua  PURE: graph, Dijkstra, course chain, rings along the legs, start line, crossings
      gamemode/core/sr_arrow.lua   PURE: the 3D arrow (target, aim with pitch, height hint, smoothing, mesh)
    addon/spikegmod/lua/spikegmod/gm/   shared with Monkey Hunt (moved there from monkeyhunt/, helper/race):
      countdown.lua / countdown_cl.lua   the vanilla 3-2-1 (logic / client glue)
      place.lua / spots_sv.lua           placement maths / spots from the navmesh or traced hops, navmesh generator
      boost.lua                          the dash-zone numbers and the ring trigger
    addon/spikegmod/lua/spikegmod/core/movement.lua   the dash: main anim 6 "dash" (M.dashStart)
    tests/lua/test_spikerace.lua, test_spikerace_sv.lua, test_spikerace_cl.lua, test_race_boost.lua,
      test_spikerace_arrow.lua

### Race flow
1. **Lobby** (plain sandbox). The host's menu opens once on arrival; F1, `!race` or `sr_menu` later. Everyone else
   sees it read-only.
2. **Start race** -> the server builds a random course (a job over ticks: at most 200 traces and 1500 Dijkstra steps a
   tick, CHOICE), then: every Spike monkey and monkey shot is removed (user: no monkeys in a race), every player
   becomes a racer, gets the gadget loadout (below) and is put on the **start line** (rows of 6, 56 u apart, 72 u
   between rows, facing the first leg; slots in walls skipped; CHOICE).
3. **Countdown 3-2-1 START!** (vanilla, shared with Monkey Hunt): the racers are held (no stick, no jump: SetupMove
   zeroes them; CHOICE: the view still turns).
4. **Racing.** Pass the checkpoints **in order** (a gate out of order does nothing), then the finish. The first
   finisher wins; from then on the others have **30 s** (`R.FINISH_GRACE`, user decision, not a host option), then
   they are **DNF**. No clock before the first finish. The race also ends when every racer finished or left.
5. **Results** for 15 s (CHOICE): finish order with times, DNF rows with their gates, the record and session best.
6. Back to the lobby; watchers join in.
- **Death in a race:** back after 2 s (CHOICE) at the last gate passed (the start before the first), with the loadout.
- **Late joiners** (and anyone not on the start line) spectate (roaming, CHOICE) until the next race.
- **Leavers** drop to the back as "left"; they stay in the results.
- **Blocked during a build / race:** props, NPCs, vehicles, SENTs (slingback ammo only with "All gadgets"), noclip, the
  tool gun, and any weapon the gadget rule does not allow (give, spawn, pick up).
- **Spike or Jake only** (the Player Model choice when it is one of them, else Spike; like Monkey Hunt).

### Settings (ConVars, server, archived, replicated, host only; the menu sends `sr_settings`)
| ConVar | default | meaning |
|---|---|---|
| `sr_checkpoints` | 5 (user) | checkpoints before the finish, 1-20 (CHOICE range) |
| `sr_length` | 8000 | course length in units along the path, 1500-40000; menu presets Short 4000 / Medium 8000 / Long 16000 / Marathon 32000, or custom (CHOICE) |
| `sr_rings` | 1 | speed rings on / off |
| `sr_ring_count` | 12 | rings per race, 0-60 (CHOICE) |
| `sr_gadgets` | move | `all` / `move` / `none` (CHOICE default) |
Commands: `sr_start` (host; from the server console `sr_start <s>` shortens the 30 s grace, test aid, 1-30),
`sr_abort`, `sr_navgen`, `sr_menu` (client).

### Gadget rule
- **All gadgets:** all 8 (Stun Club, Time Net, Monkey Radar, Slingback Shooter, Super Hoop, Magic Punch, Sky Flyer, RC
  car); you can stun each other.
- **Movement gadgets only:** the gadgets that move Spike himself: **Super Hoop** (the fast hoop run, 63 PSX/tick,
  docs/hoop.md) and **Sky Flyer** (rise and glide, docs/flyer.md). Not movement: club, net, radar, slingback, punch,
  RC car (the car moves, Spike does not). Vanilla's Gladiator Attack is close to this (the Sky Flyer only).
- **No gadgets:** vanilla Stadium Attack.
The Water Net is not a held gadget (it works while swimming) and is never removed. The loadout is given at the start
line and on every respawn; anything else is taken away (CHOICE). After the race the players keep it (lobby = sandbox).

### Course (NOT VANILLA: random every race, any map)
- **The map as a graph** of reachable ground (`sr_course.lua`):
  - **with a navmesh:** a node per nav area (its centre), the area's connections as directed edges (a one-way drop is
    not walked back up). Gate spots: a size-weighted sample of up to 500 areas (CHOICE) that can hold a body, each
    checked with traces: ground under it, not water, slope <= ~45 deg, the player hull (32 x 32 x 72) clear.
  - **without:** the traced hops of Monkey Hunt's fallback (`spots_sv.lua` traceCandidates, 400 points, player hull),
    each hop an edge (a hull trace = walkable); the way back only when it climbs at most 64 u (GUESS). Positions then
    use straight distances.
- **The chain** (`C.build`): a start, then N checkpoints and the finish. Each leg's wanted path length = length /
  (N + 1). The next gate is a checked spot whose **path distance** (Dijkstra) from the current one is in 0.75-1.35 x
  the leg (relaxed to 0.5-1.8, 0.25-3, then anything reachable) and at least 0.45 leg straight-line away from every
  earlier gate (relaxed 0.25, 0): further on, not back onto a gate. Random among the best quarter by length. 4 starts
  are tried; the course with all gates and the length nearest the wanted one wins. All CHOICE.
- **Small maps:** fewer gates or a shorter course; everyone is told "This map only fits a k-gate, L u course (asked:
  ...)" (+ the navmesh tip without one). No course at all -> the race does not start ("no course fits").
- **Gates:** a cylinder of radius 128 u and height 256 u on the ground (CHOICE: run through anywhere inside, a jump
  still counts), tested on the segment between two race ticks (0.1 s) so a fast dash cannot skip one.
- **Markers** (no vanilla checkpoint gates exist, CHOICE look, drawn by the client, not entities): a circle on the
  ground, a light column and the number ("FINISH" for the last); the next gate yellow and tall, passed ones grey,
  later ones blue, the finish white. A **3D arrow** points at your next gate (below); the HUD names it with its
  distance.

### The 3D arrow (helper/race3d, `core/sr_arrow.lua`; NOT VANILLA, all CHOICE unless said)
User: "Make the arrow pointing to the next checkpoint 3D, so it can show whether a checkpoint is high or low."
- **Where:** 30 u above the top of Spike's hull while the Spike camera has the view (it is always third person, so
  the arrow never covers Spike); in look mode, noclip or the plain GMod view, 60 u ahead of the eye, 20 u below it.
  A slight bob (3 u, 0.8 Hz).
- **Direction:** straight at the next gate in full 3D, pitch included: aimed from Spike's feet to the gate's ground
  centre, so a gate on your level reads level, a high one tilts up, a low one down. `SR.Arrow3D.pitch` is the
  elevation (up = positive: a gate below gives pitch < 0).
- **Smooth:** yaw and pitch approach the aim at 10/s (exponential, yaw the short way round, no overshoot); it snaps
  when it appears.
- **Look:** a square shaft and a four-sided head, 40 u long, built from 16 triangles each frame (no model, no disc
  data), shaded by a fixed light from above, in the next-gate colour (yellow; white for the finish), drawn after the
  world with **no depth test** (`cam.IgnoreZ`: walls never hide it), triangles sorted back to front.
- **Hidden** when not racing (lobby, countdown, results), finished, out, dead, observing, or spectating (no live row).
- **HUD:** the flat 2-D arrow is gone; "Checkpoint k / Finish  N u" stays under the clock, with a height hint under it
  when the gate is more than 64 u above or below: "↑ 120 u" (blue) / "↓ 120 u" (orange). GUESS: Roboto (GMod's
  font) draws the arrows; if not, the number still reads.

### Vanilla course on ae_stadium_attack (helper/stadium-map s8)
On a map whose level data carries a `course` (Stadium Attack) the race skips the random course (user 2026-12-12):
start = Spike's start facing -x, no checkpoints, the vanilla goal box is the finish (x / y only, strict, EXE
0x8013D060), the two dash zones are the speed rings with their vanilla 128 u boxes (feet inside, x axis). Distances
to the finish are straight (CHOICE). Details: docs/stadium.md "In GMod". Code: sr_course.lua `vanilla`, init.lua.

### Speed rings (vanilla dash zones as round rings)
- Spread over the legs in proportion to their length, evenly along each leg's path, never within 200 u of a gate
  (CHOICE); each dropped to the ground under the path (none in water / walls).
- **Trigger:** a vertical ring across the path, **radius 64 u** (the vanilla box's half side, GUESS for round), centre
  **64 u** above the ground (GAME DATA box middle), tested at the player's middle (feet + 36 u, CHOICE) by plane
  crossing. Either way through counts.
- **Boost = the vanilla dash** (EXE, above): with the Spike movement on, the movement core enters anim 6 "dash"
  (`core/movement.lua` `M.dashStart`): facing = along the ring away from the side you came from, 32 PSX/tick at once,
  +6 per tick toward 126.25 under the per-axis clamp of 64 (480 u/s along an axis, up to ~640 u/s diagonally: the
  vanilla clamp is per axis), turn 9.9 deg/tick with the stick, 1 s, then the run. Plays the run frames (GUESS: anim
  6 uses them). Sound `hoop_dash` (PlaySe 39), 2-D, for the racer. Re-arms 31 ticks later **per ring and per player**
  (CHOICE; vanilla has one Spike). Without the Spike movement (`spike_move 0`): a push to 480 u/s (CHOICE).
- **Look:** no vanilla ring model exists, so an orange ring is drawn (CHOICE); `boost.lua` `RING_MODEL` can name a
  model later. Speed streaks on the HUD while the dash lasts (CHOICE; the vanilla effect 0x116 is not ported).

### Positions (NOT VANILLA: vanilla only has two dots on a minimap)
Order: finished racers by time; then gates passed (more first), then **distance to the next gate** (less first): the
**path distance** with a navmesh (a reverse-Dijkstra field per gate, built with the course; the player's nearest nav
area + the straight part to its centre), else the straight distance; racers who left / DNF last. Sent 5 times a second
(`sr_live`) to everyone, spectators too.

### HUD (CHOICE layout, plain GMod text: vanilla has no rank sprites)
Top centre: race clock (m:ss.cc), "Finish closes in" after the first finish, "Checkpoint k / Finish, N u" and the
height hint ("↑ / ↓ N u" past 64 u). The arrow itself is 3D, above Spike (above).
Top right: your position big ("1st" gold, "2nd" silver, "3rd" bronze) "of n" and "Gates k / n". Left: every racer's
position, name and gates (or time). Centre: the vanilla 3-2-1 sprites, "FINISHED! 1st", the results. Lobby: the next
race's settings, the record for them, build / navmesh warnings.

### Records
Best time saved per **map + course settings** (`sr_checkpoints`, `sr_length`, rings and their count, gadget rule;
CHOICE: random courses differ, so only races built with the same settings compare) in the host's
`garrysmod/data/spikerace/best.json` {time, name, date}; plus the **session best** (same key, memory only). Shown in
the menu, the lobby line and the results ("New record" / "Best of the session").

### Music
User: the race plays the Jake race theme by default. The client calls `SpikeGmod.Music.PlayDefault("jake_race")` when a
race starts (countdown) and `SpikeGmod.Music.ClearDefault()` when it ends (docs/music.md): the music player plays the
default only while the player has made no explicit choice (`spike_music_chosen` 0; any pick, Off included, wins).
Without the music player it is a no-op (tested). Track key `jake_race` = DAT 27's song (above; EXE 0x8005C898).

### Navmesh
Monkey Hunt's flow (helper/navconfirm), shared code: the menu warns and asks, everyone is told, the HUD shows the
elapsed time, `data/spikerace/navgen_cheats.txt` for the console route. No race during generation.

## Multiplayer
Every decision on the server; clients get `sr_state` (JSON, on change and every 2 s) and `sr_live` (positions, 5 Hz).
Requests (`sr_settings`, `sr_cmd`) are rate-limited (0.25 s per kind) and host-checked (listen host, superadmin, server
console; never a bot). The second-window setup is a normal second client (not the host: read-only menu). Late joiners
watch until the next race.

## Tests
- `python tools/run_lua_tests.py`: `test_spikerace.lua` (settings, gadget rule vs the weapon files, race flow, order,
  positions, 30 s grace + DNF, results, records + session, ordinals, music action, graph / Dijkstra / walls / one-way
  drops / hop graph, course length + spacing + randomness + only checked + reachable spots, tiny maps, rings, start
  slots, gate and ring crossing, path vs straight distance, the work callback), `test_spikerace_sv.lua` (init.lua on
  stubs: traced course race end to end with freezing, order and records; fake navmesh course with path fields; the
  30 s grace; the console test aid; host-only settings; late joiner + leaver; gadget rule; no monkeys; the ring dash,
  re-arm, other direction and the push fallback; respawn at the last gate), `test_spikerace_cl.lua` (music by default,
  no-op without the player, countdown sounds), `test_race_boost.lua` (vanilla numbers, re-arm, dash direction, the
  core's dash: 32 at once, +6 per tick, clamp, 30 ticks, turn rate).
- In game (DEV test bridge): `python tools/gmod_testplan.py --only race --out ...` with the server in the gamemode
  (`changegamemode <map> spikerace`, then restart the bridge session).

## Not seen in game yet (needs the user's eyes)
Everything. To check: the gamemode in GMod's list as "Spike Race (Ape Escape)"; the menu; the course on gm_flatgrass
(no navmesh: traced) and gm_construct (navmesh): does it feel like a race, gates reachable, not in walls / water; the
start line and the frozen countdown; the gate markers; the 3D arrow (size, height above Spike, turn speed, readable
through walls, the "↑ / ↓" glyphs); the rings' size and the dash feel (vanilla 1 s dash; does 480 u/s along an axis
vs ~640 diagonally feel odd?); positions with 2+ players and bots; the 30 s grace; results
and records; spectating as a late joiner; the Jake race music (default) vs a player's own pick.

## README section (draft, for after the first release)

> ### Spike Race (game mode)
> A separate game mode in Garry's Mod's game mode list: **Spike Race (Ape Escape)**. Like Spike's races against Jake
> in Ape Escape, on any map: every race builds a new random course with checkpoints and a finish.
>
> 1. Start a game with the game mode set to *Spike Race (Ape Escape)* (any map; on maps without a navmesh the host can
>    press *Generate navmesh* once for longer courses, it takes a while and reloads the map).
> 2. The host picks the number of checkpoints, the course length, the speed rings and the gadgets (all, movement only:
>    Super Hoop and Sky Flyer, or none) in the race menu (F1 or `!race`), then presses *Start race*.
> 3. 3-2-1, START! Run through the checkpoints in order (follow the 3D arrow above Spike: it tilts up or down for high and low gates), then the finish. Run through a
>    speed ring for Ape Escape's dash. When the first racer finishes, everyone else has 30 seconds.
> 4. Results with times; the best time for the map and settings is saved.
>
> Everyone plays Spike (or Jake). The race plays the Jake race music unless you picked your own track. Settings are
> also ConVars for the host: `sr_checkpoints`, `sr_length`, `sr_rings`, `sr_ring_count`, `sr_gadgets`.
> The countdown, the dash and the music come from the original game; the random courses, checkpoints and positions do
> not.
