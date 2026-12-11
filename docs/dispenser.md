# Cookie dispenser (vanilla) - helper/dispenser, 2026-12-10

Static study only (EXE disassembly of the RAM dumps in research/captures, the user's disc); the research copy was not
run, so nothing here is MEASURED. Code: `lua/spikegmod/core/dispenser.lua` (rules), `lua/entities/spike_cookie_dispenser.lua`,
`lua/entities/spike_pickup.lua` (`StartDrop`, the thrown cookie), `lua/autorun/spikegmod_dispenser.lua` (hit glue),
`builder/dispenser.py` (model + bob table). Monkey Hunt placement: docs/MONKEYHUNT.md "Cookie dispensers".

| What | Vanilla | Source | Here |
|---|---|---|---|
| Object | event record type 2 in the record list (count `*0x800BBC50`, 24-byte entries at 0x800BBD34: +0 type, +4/6/8 pos, +0xA cooldown, +0xC rotation, +0x14 frame, +0x16 anim state), made by event object kind 0 (table 0x800AF86C -> init 0x80091060 / tick 0x80091178) | EXE | entity `spike_cookie_dispenser` (Spawn menu: Ape Escape > Cookie Dispenser) |
| Model | level bundle block kind 0x11 (loader 0x80031D54 -> 0x80071694, model object 0x800BBCC4): 1 bone, 34 vertices, 48 textured faces, page 0x3A, CLUTs 0x7C2B / 0x7BEB: a red-and-silver can with a cookie on each end. The same block in entries 149, 151, 156, 193, 237, 244, 270 (one dispenser per level there) | GAME DATA | `models/spikegmod/dispenser.mdl` from entry 156 |
| Trigger | trigger entries (24 bytes, +8 flag, +0xA type, +0xC yaw, +0xE radius): all seven dispensers have +8 = 1, radius 512, so state 1 for good: used on a tick when Spike is within 512 AND the world hit object (table G+0x20C, 56 bytes) has +0x1E >= 0 (it was hit this tick) | EXE + GAME DATA | `core/dispenser.lua triggers`: the attacking player within 128 u (512 PSX) of its base |
| Which attacks | +0x1E is written by 0x80078C9C only for class 1, which 0x80078088 gives to attack kinds 6 / 7 / 12 / 13 owned by a body of kind 1 (Spike) or 5: club (swing, spin, crawl swing), slingback pellets (all three), Magic Punch, Super Hoop, Sky Flyer rotor. Not: nets (kind 8), the explosive's blast (kind 17), the RC car (owner kind 2), monkey shots (owner kind 3) | EXE | `HIT_BY`; hooks in catch.lua (club, SlingHit), spike_slingback_shot.lua (pellet), input_sv.lua (hoop, punch, flyer) |
| Hit box | world hit object +6 / +8 / +0xA = 80 / 256 / 80 (0x800910E0) | EXE; shape GUESS | box 20 u to each side, 64 u tall from its base (also its collision) |
| Use | only when the anim is idle (+0x16 = 0) and cooldown <= 0: anim state 1, frame 58, cooldown 90, three `0x80083AA8(1, (x, y - 0x140, z), 3, 0)` = three cookies, then PlaySe(15) 2-D | EXE 0x800717B4 | 3 `spike_cookie` 80 u above its base, sound `dispenser_hit` (2-D for the hitter, 3-D for others) |
| Refill | the cooldown counts down every tick (0x800719F8): usable again after 90 ticks (3 s), forever | EXE | same (30 Hz record tick on the server) |
| Animation | frame + 1 a tick: idle loops 0..57 (bob, root y -69..-50), the hit plays 58..87 (30 ticks) then idle frame 0. The hit frames squash (x/z 1.35, y 0.43) then stretch (y 1.49) | EXE + GAME DATA; scale reading GUESS | client: `dispenser_data.lua` (built) -> render origin + scale matrix |
| Cookies out | 0x80083844 a2 = 3: vx, vz = rand5 - 16, vy = -31 - rand5 (two LCGs x*5+1, 0x800AE8F0 / F2); tick 0x80083CB8: move, vy + 7, rest 64 above the ground probe; a landing bounces vy = -vy / 3 (effect 4) and settles once vy >= -14; more than 128 under the rest height = a wall (x / z undone, halved, reversed); after 90 ticks it stays put; then 240 ticks, blinking (drawn on odd ticks) in the last 45, then gone. Kind 1 = cookie: Heal(1) | EXE | `core/dispenser.lua drop / fly`, `spike_pickup` StartDrop (taken on the way too, like vanilla's collider) |
| Shadow | not traced | - | none (CHOICE: GMod's would be cast from the entity's place, not the floating squashed can) |

Not traced: the effect list 4 look at each bounce (none drawn), the particle list 0x112 (only used by state 3, levels
0x5C..0x62), the draw path 0x80015780 (the scale reading of the third anim word), the exact world-hit-object test.
`spike_skid` (sound 15) in builder/soundexport.py was a misreading of 0x800717B4; `dispenser_hit` is the same sound.
Monkey Hunt's per-level random placement is NOT VANILLA.

Server cost (helper/disp100, CHOICE): an idle, ready dispenser thinks once a second (`think_delay` = `IDLE_THINK`):
the idle bob is drawn by the client from the clock, so the server has nothing to tick. A use wakes it; it ticks at 30 Hz
until the hit and the cooldown are over. Monkey Hunt places up to 100 (docs/MONKEYHUNT.md).
