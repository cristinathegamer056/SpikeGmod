# Spike moves 2: slopes, wall bump, pushing, ledge hang, bars (helper/moves2, 2026-12-10)

Static disassembly of research/captures/fossil_field_ram1.bin (main EXE in RAM) and disc entry 8 rows / ranges. The
research copy was not run. Tags: EXE, GAME DATA, MEASURED, CHOICE (GMod mapping), GUESS. Units PSX; GMod = x 0.25;
1 PSX/tick = 7.5 u/s. Spike object 0x800EC1E0; Spike mode = G+0x8150 (0x800F44A0), set by 0x8007B374(mode).
Code: core/movement.lua block "helper/moves2" (pure), spikegmod/moves2.lua (GMod traces), entities/spike_bar.lua.
Tests: tests/lua/test_moves2.lua, tests/lua/test_moves2_hook.lua, builder/tests/test_anim_graph.py TestMoves2,
testplan step `moves2`.

## Ground code after the motion target (EXE 0x800623D8..0x80062838)
Runs only with HP > 0 and Spike on the ground (y >= ground height +0x12C, 0x80062418).
- +0x104 / +0x106 = ground gradient x / z from the ground probe 0x800433B0 (called 0x80060D00). The floor normal is
  normalize(-g104, 512, -g106) (0x800623F4..0x80062410), so 512 = 45 deg and (g104, g106) points downhill.
  GMod: g = 512 * n.xy / n.z of the ground under the hull (MoveCore.gradient).
- Per axis: target x = (x << 9) / sqrt(g104^2 + 512^2), z likewise (0x8006244C, 0x800624A4; 0x80046618 = 3-D length).
  A 45 deg slope along the run: 30 -> 21 PSX/tick.
- Surface row = scratch 0x1F8003F8 >> 1 & 7 (bit 0 = damaging floors, 0x80062508..: not ported); table 0x800AEF60,
  16-byte rows {fast limit, slow limit, +8, A, C, E}: row 0 (49152, 16384, 4096, 4096, 384, 4096), 1 (.., 2048 ..
  2048), 2 / 3 (.., 512, .., 512), 4 (8192, 4096, 512, 512, 384, 256), 5 (4096, 2048, 512, 512, 384, 256), 6 / 7 all 0
  (C 512 / 64). GMod: row 0 everywhere (CHOICE: GMod has no vanilla surface types).
- Rows 0-5 (0x800626D0..0x80062790): if +0xEE is clear, or |g| > row.E on either axis: limiter(row.slow) on the
  target, +0xEE cleared, target += g * 56. Then the normal limiter (0x80062838). **Correction to the old model:** with
  +0xEE clear the target is limited twice, so the second pass reaches it and sets +0xEE again. From rest: 12, 16,
  28, 30 (the core used 12, 16, 20, 24, 28, 30). walkfwd.json MEASURED 12, 28, 30 (the 16 tick missed by the
  sampling, as noted then). Release from 31: 19, 15, 3, 0. On row 0 standing still there is no slide (+0xEE set,
  |g| <= 4096).
- Rows 6 / 7 (0x8006263C..0x800626C4): limiter(0), wall bump (class not A), vy < 0 -> prev / 2, target += g * 56,
  limiter(0): the previous velocity is kept (no control). Not reachable in GMod (row 0 only).
- Wall bump test (0x80062798..0x8006282C): (+0xE0 & 0x04000000 or +0xEC != -1) and class not A / C and |g| > row.A.

## Wall bump 0x800668A0 (anims 47 / 66 / 67)
HP > 0; s1 = facing . normalize(-g104, 512, -g106); vy < 0 -> 0; sound 43 (0x800877F8(0x2B)). s1 > 0 (facing uphill,
into the steep face) -> SetAnim(47) (trip, face down) and target / 4; else SetAnim(66) and target / 2; +0xEE cleared.
Rows (GAME DATA): 66 (1 f, class A, motion 6): cond 49 (jump) -> 8 + action 1; cond 32 (|v| <= 4) -> 67. 67 (28 f,
motion 1 slide): -12 (stick) -> 0; jump -> 8; end -> 0. 47 -> 48 as the banana trip.
GMod (CHOICE): the bump fires when the hull in front touches a face with 0.01 <= n.z < 0.124 (steeper than row 0's
A = 4096/512 = 82.9 deg, not vertical: a vanilla ground probe can stand over such a triangle, never over a vertical
one) and Spike moves into it faster than 4 PSX/tick (cond 32's speed: below it 66 would end at once). Sound
`spike_wall_bump` = id 43 (builder/soundexport.py). Vertical GMod walls are the push contact instead (below).

## Pushing (anims 38-42)
- cond 21 (0x800653C0): contact word +0x50 >> 28 == 0xA, (& 0xF000) not 0x3000 / 0x9000, and contact normal
  (scratch 0x1F800000 / +4) . facing < -0xDDB000 (facing into the wall within 30 deg). Rows 3 / 4 / 5 / 7 (jog /
  run) -> 38 with action 10; walk (2) has no such row. Row 3 tests the fall (24) first, row 5 tests 21 first.
- Action 10 (0x8006611C): turn target (scratch +8 / +0xC) = -normal. Turn type 10 (0x80061B34): components >= 0x800
  -> +-0x1000, else 0, normalised, facing = it (the world axis nearest to -normal). GMod CHOICE: facing = -normal of
  the touched face (GMod props are rotated; on world-aligned walls it is the same).
- cond 22 / 23 (0x8006543C / 0x80065458): +0x53 & 0xF == 8 / != 8 (the contact is a movable block or not).
- cond 37 (0x80064F5C): stick . facing (+0x74) < -0xB50 and stick out; cond 65 (0x80064F28): >= 0xB51 and stick
  out; cond 41 (0x80065770): |stick x facing| (+0x76) > 0xB50 (more than 45 deg sideways).
- Rows / ranges (GAME DATA, builder/tests TestMoves2): 38 (5 f, motion 3): jump -> 8; 12 -> 0; end -> 39. 39 (1 f):
  22 -> 40, 23 -> 41. 40 (10 f, motion 3): -22 -> 0; 12 -> 0; jump -> 8; end -> 42. 41 (23 f loop, motion 0): 12 /
  37 / 41 -> 0; jump -> 8. 42 (55 f loop, motion 11, class 7): -22 / 12 / 41 / 37 -> 0; jump -> 8. All turn type 10.
- Motion 3 (38-40): walk target, frames at m / 128 per tick. Motion 11 (0x80062044): target = facing * m / 8 while
  the stick is out (m 100 -> 12 PSX/tick = 90 u/s), 1 frame per tick.
- GMod (CHOICE): wall = what the hull touches 2 u in front with |n.z| < 0.01; movable = an unfrozen VPhysics prop,
  not a player / NPC, mass <= `spike_push_mass` (default 250 kg); heavier or frozen = 41. The prop gets Spike's
  horizontal velocity every command while 42 plays (vanilla blocks move with Spike). The vanilla push block (a level
  object) is not on the disc as a standalone model we have decoded: no spawnable block (NEXT).

## Ledge hang / climb (anims 14 / 15)
- Only from the climb mode (mode 5, 0x80067CAC): the climbable prims call 0x80066E28(x, top, z, r, len, flag);
  +0xBA = 1 for collision type 0x3B (0x80074F70, 0x80089ED4). Climbing past y < +0xB6 - +0xBE with +0xBA == 1:
  0x8007B374(0) (normal mode), velocity 0, y = limit - 0x100 (256 PSX higher), SetAnim(14) (0x80067F38..0x80067F64).
  There is NO ledge grab from a jump in vanilla.
- Climb mode entry (0x80060E04): contact bit 2 of +0xE0; on the ground it needs R1/R2 (pad & 0xA), in the air it is
  immediate. Climb position: 32 PSX from the pole axis, eased halfway per tick; facing turns to the pole at 0x155.
- Rows (GAME DATA): 14 (29 f loop, class 6, motion 0): 26 jump -> 15; 65 stick forward -> 15; 37 stick back -> 36
  (fall) + action 20; 61 -> 15. 15 (20 f): -> 0. cond 61 (0x80064E04): ground height at pos - facing >> 5 (128 PSX
  behind) above y + 256. Action 20 (0x800662DC): pos -= facing >> 5 (128 back), y += 256 (down), velocity 0.
- Root (GAME DATA, exported anims): 14 root (0, 132, 63) vs idle (0, -101, 0): the body hangs 233 PSX lower and 63
  behind the origin; 15 brings it back to (0, -101, 0). The object position never moves: it is on the ledge top.
- GMod (CHOICE, `spike_ledge_grab` default 1): grab when falling (vy >= 0) in jump / fall / double jump, a wall
  within 30 deg of the facing (cond 21's angle) touched within 6 u, its walkable top 64 u (256 PSX) +- 16 u (+-64
  PSX, the bar test's window) above the feet, hull room on top. Origin -> the ledge top, 63 PSX (15.75 u) in from the
  edge (the body is drawn at the wall), facing = into the wall. Let go: action 20 (32 u back, 64 u down).
  Vanilla's vine-top route is not ported: GMod ladders stay GMod's own ladder move (old CHOICE).

## Bars (anims 61-65, Spike mode 6)
- Bar prims: 0x80076E80 (and 0x80089E80) call 0x80066E8C(P0, P1): +0xC0 / +0xC6 = ends with y + 0x100, +0xE0 |= 4.
  Contact: probe point (scratch 0x1F800080) within 0x40 of the segment horizontally (axis-aligned bars: |dx| <= 0x40
  and within the half length; others: distance to the line) and within +-0x40 of the bar height minus a header
  offset (not decoded: the GMod height reference is GUESS).
- Entry (0x80060E54): +0xE0 & 4, mode != 6, +0x34 (vy) >= 0 -> mode 6. Start 0x8007B664: SetAnim(61); +0xCC = t =
  |pos-P1| * 4096 / (|pos-P0| + |pos-P1|) (P0's weight); +0xD0 = unit(P1 - P0); +0xCE = |P1 - P0|.
- Tick 0x800681E4: velocity 0; x / y / z eased halfway to P0*t + P1*(1-t) (>> 12) (origin 256 PSX = 64 u under the
  bar line); frame + 1; with the stick (0x800E54A0) facing -> the stick at 0x155; switch 0x800A5B88: 62 + stick ->
  64, 63 + stick -> 65, in 64 / 65 t -= ((facing . D) / L) * m >> 15 (= m * cos / 8 PSX/tick, the walk rule), clamp
  0..4096; rows 61 -> 62, 64 -> 63, 65 -> 62 (ends), 62 / 63 loop (GAME DATA). Jump (pad & 0xA) and anim != 61:
  SetAnim(53), horizontal = facing << 4 (16 PSX/tick) if the stick is out else 0, vy = -64 PSX/tick, mode 0. Contact
  gone: mode 0, SetAnim(36).
- Ranges: 61 20 f, 62 29, 63 29, 64 17, 65 18 (class 0, motion 0).
- GMod (CHOICE): GMod maps have no bars; a spawnable `spike_bar` entity (Q menu, Ape Escape) is the bar: GMod's PHX
  block cube025x4x025 (12 x 190 x 12 u, GMod content, not Ape Escape) frozen 128 u above the aimed point; the bar line
  = its long axis through the centre. Grab: airborne, vy >= 0, origin within 16 u of the line horizontally, the hang
  origin (64 u under the line) within +-16 u of the origin (reference GUESS). The bar move replaces the engine move
  like the swim. Other thin brush / prop edges are not detected (CHOICE: too many false grabs).

## Sequences (builder/apeexport.py NAMES)
38 push_start, 39 push_contact, 40 push_begin, 41 push_wall (loop), 42 push (loop), 61 bar_grab, 62 bar_hang
(loop), 63 bar_hang_2 (loop), 64 bar_move, 65 bar_move_2; 14 ledge_hang (loop) / 15 ledge_climb / 66 wall_stop / 67
wall_stop_end / 47 trip unchanged. Poses not checked on strip renders. Camera: classes 6 / 7 / A have no camera
override (step kick for class A: existing rule). Rumble: none found in these paths.

## Open / NEXT
- Vine climb mode (mode 5) and its top -> 14 (needs climbable objects in GMod; ladders stay GMod's).
- The bar contact height reference (header +8 of the prim, probe 0x1F800080): GUESS now.
- Surface rows 1-7 for GMod materials (ice / slides): not mapped.
- A vanilla push-block model from the level data: not searched.
