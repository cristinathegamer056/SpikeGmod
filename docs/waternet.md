# Water Net (vanilla) and the gadget sound fix (helper/sounds2, 2026-12-10)

Evidence: static disassembly of the disc's SCUS_944.23 (capstone; scratch `wt/sounds2-scratch/mdis.py`, not in git)
and GAME DATA (disc entry 8). Nothing was run in the research copy. PUBLIC INFO (fan transcripts / controls lists):
"press the right stick in to launch the net and catch monkeys in the water", "R3 - throw net", "L3 - swim down".

## What vanilla does

| Thing | Vanilla | Source |
|---|---|---|
| When | Spike's anim is 70 / 71 / 73 / 74 / 76 (swim_idle, swim, death_water, death_water_lie, swim_hurt) | EXE 0x80068B7C, called at 0x80063BAC |
| Held gadget | its whole step (draw + tick, 0x80063C94..) is skipped while swimming; the held byte 0x800EC2D2 is not written, so the gadget is back on land | EXE 0x80063BAC..0x80063C90 |
| In the hand | item 8 of entry 8 block 0 (descriptor 0x800EC0E0), drawn with Spike's matrix 0x800E9E40 = M[15] (bone 14, hand), no own transform. The gadget studies called item 8 "an unlisted toy hammer": it is the Water Net | EXE 0x80063BBC..0x80063C0C |
| Button | R3 pressed (pad held & new & 0x400); not in plain look mode (camera +0x32 != 1); HP > 0; no net out (0x800F51E0 == 0) | EXE 0x80063C10..0x80063C60 |
| Right stick swing | none in water (no swim row in any gadget set) | docs/controls_study.md |
| Anim | none: no SetAnim, Spike keeps swimming | EXE 0x8007C618 |
| Shot | state W = 0x800F51D0: dir = Spike +0x80 (swim body direction, pitch included), pos = midpoint of M[15] / M[16] translations (the hands), t = 1, scale 0x200; SetRumble(1, 255, 6); PlaySe(40) 2-D | EXE 0x8007C618 |
| Flight | same tick and every tick: scale += 0x400; while t < 16: pos += dir >> 6 (64 PSX = 16 u per tick), water probe 32 PSX below (0x800797F8 type 1) and ground probe 0x80043400, else t = 16; one body in list 8 (the net-catch list, monkey side kind 8) radius 16 t PSX, code 0x100; bubble effects 0x14 / 0x12 / 0x15 (not decoded). t + 1; t >= 21 -> gone | EXE 0x8007C6CC..0x8007C9B0 |
| Look | item 13 (descriptor 0x800EC130, a bowl) at the net, scaled W+6 / 0x1000, turned 90 deg about X so the bowl's closed end leads (sign GUESS), colour 255 - 51 (t - 10) after t = 10 | EXE 0x8007C6FC..0x8007C810 |
| Swim sound | loop 2-D: anim 71 -> 115, or 63 with R1/R2 held; other swim anims -> 115 while |vx|+|vy|+|vz| >= 9; same id keeps playing, a change restarts | EXE 0x80068BC0 |
| Air warning | sound 35, 2-D, air < 300 every 25 ticks, < 150 every 10 | EXE 0x80061450..0x800614C4 |
| Owning the net | no gate found in the EXE (as for the dive); the mod gates both on `spike_dive` (CHOICE, default 1) | |

Reach in GMod units: the body centre runs 16..240 u ahead, radius 4..60 u; the flat test (horizontal < r + monkey 16,
vertical < r + 32). A monkey standing on the bank is caught if Spike shoots from near the surface (tests/lua/test_waternet.lua
`monkey_at_the_water_edge_is_caught`); from 20 u deep it is out of reach.

Monkeys: no swimming monkey code was looked for (GUESS: vanilla water-level monkeys are level objects); GMod's monkeys are
NextBots on the navmesh and do not enter deep water. The net catches what its body touches: monkeys in shallow water or at
the edge, GMod NPCs / NextBots (as the land net, helper/npccatch), players with spike_pvp.

## In the mod

- `core/waternet.lua` (pure; tests/lua/test_waternet.lua), `spikegmod/waternet.lua` (server 30 Hz tick: R3 = IN_RELOAD edge,
  shot, flight, catch via `catch.lua` WaterNetHit; client: swim loops, air warning), `entities/spike_waternet_net.lua` (the
  flying bowl), `gadget_draw.lua` (Water Net in the hand, every gadget draw hook hides while swimming), `input_sv.lua`
  (no gadget tick in water), `rumble.lua` (`waternet_shot`), builder `gadgetmodels.py` WATERNET (items 8 / 13),
  `soundexport.py` (40, 115 a/b, 63 a/b, 35).
- CHOICE: out of the water the net is removed (vanilla only steps and draws it while Spike swims). Plain look mode is not
  known to the server: not gated. Bubbles not ported. Other players' fast stroke is told by speed.

## Gadget sounds: why they were silent

All sound files were exported and registered (build/spikegmod/sound has every WAV; the client registers 86 names). The
one-shots play through `sound.PlayFile` (BASS) and were heard (club, net, catch). Every LOOP (radar 37 / 38, hoop 44 / 45,
flyer 29 / 30, RC motor 22 and its rev) was started with `CreateSound` (Source's sound system, soundscript, level 0): never
checked in game (the test plan only checked `sound.Add` registration), and exactly those gadgets were reported silent.
Root cause inside Source not proven (GUESS: the odd native sample rates 5351-22201 Hz of the raw loops, or the soundscript
path); fixed by playing loops through the proven PlayFile backend (`SoundEvents.LoopStart`, looping on, loop bodies
`*_loop.wav` written by the builder). Also fixed: `spike_rccar_car.lua` client Think called `smoothCar` before its local
definition (a nil global: a Lua error every frame).
