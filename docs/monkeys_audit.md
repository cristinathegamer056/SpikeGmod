# Pipo Monkeys: audit against vanilla (helper/monkeys3, 2026-12-10)

User feedback after the last build: monkeys "behave more like vanilla" but animations / look, sounds, movement /
paths and reactions to Spike "could use some improving". This is the master table: every vanilla monkey behaviour
found in the EXE (static disassembly of `research/captures/fossil_field_ram1.bin`; the research copy was NOT
launched) or GAME DATA, compared with the port. Earlier study: docs/monkeys_study.md (sections 1-9; section 10 = this
audit's EXE notes). Units: GMod u = PSX * 0.25, tick = 1/30 s.

Status: **OK** = port matches; **FIXED** = was WRONG / MISSING, fixed on helper/monkeys3; **WRONG** / **MISSING** =
still open; **GUESS** = not measured; **CHOICE** = our decision where GMod has nothing to match.

## 1. States, animations, timing

| behaviour | vanilla (source) | port before | status |
|---|---|---|---|
| anim playback | one frame per tick for every state, `0x800330C8` (+0x5C += 1, clamped at last + 1); ends at last + 1 (`0x80033A3C`) | sequences at 30 fps, loops as the builder writes them | OK |
| idle | state 1 range 0 (29 f loop), wait 2w - (2r % w) ticks (w = record +0x0A) | same | OK |
| looks | starts / holds / ends (ranges 12-20, 39-41); start: front cone every 3rd tick (`0x8003F1E0`, (tick + index) % 3); hold rand % 20 + 10 ticks, its cone every 8 ticks (`0x8003F334`) | every 0.1 s step | OK (cadence within a tick or two) |
| look end | 1/6 idle else next action (`0x8003F4B4`) | same | OK |
| next action (walk / laugh / flip / look_left_2) | `0x80037908` | same (helper/monkeys) | OK |
| **spotted while idle** | ordinary node: `0x8003E4B0` -> `0x800357E0` = pickA voice + **alert anim** (state 7, range 6, 12 f), alerted, then flee (`0x80040170` -> `0x80037550`). The "voice, no pose, flee when the idle loop ends" path (`0x8003DCE8`) runs only on nodes with flag 0x400 | voice, idle pose for 29 ticks, then flee (taken from the 0x400 branch) | **FIXED** |
| **alert faces Spike** | `0x80040170`: on the alert's 2nd frame (`0x80033ACC`) +0x60 = normalise(Spike - monkey) on x / z: the monkey snaps round to look at Spike | no facing change during the alert | **FIXED** |
| spotted during a look start / hold | alert anim (anim flag bit 6) (`0x8003F254`, `0x8003F3F0`) | same | OK |
| spotted while walking | front cone every 3 ticks, alert anim then flee (`0x8003DA98`) | same | OK |
| **laugh / flip / look_left_2 / flee_stop notice Spike?** | NO: the idle handler `0x8003DC7C` detects only when state == 1 (`0x8003E468`); these play to their end, then the next action | GUESS: alert voice at once, flee at the anim end | **FIXED** (removed) |
| flee cycles | flee (10 f) / flee_2 (40 f, 30 %, never twice) | same | OK |
| flee speed | (p/2)(1 + cos(min(d, 600) / 600 * 90 deg)) / 8 per tick | same | OK |
| flee hop | 10 % at a node, segment 300-800, whole segment on the arc | same (helper/monkeys2) | OK |
| leap | edge 0x10000: 33 / 34 / 35 | mapped onto ledges / navmesh climbs (CHOICE) | OK / CHOICE |
| crawl, hang, hide (0x10 / 0x4 edges, ranges 11, 8, 49-51) | only on level edges with those flags | none (GMod has no such edges) | CHOICE (not ported) |
| calm down | 2 missed omni checks on the global 300-tick clock | same | OK |
| flee_stop | range 22, 60 f | same | OK |
| attacks / tantrum / drops | docs/monkeys_study.md section 8 | ported (helper/fight) | OK (see section 8 GUESSes) |
| stunned | club 0x2x: state 5 (range 4, 15 f) -> 0x25 hold 5 ticks (range 28) -> state 6 get-up (range 5, 30 f) = 50 ticks; immunity 30 ticks | same | OK |
| **long stun** | attack 0x3x (`0x800420C4` -> state 0x41): same anims, hold **40** ticks (`0x800418F0`), 85 in all; immunity **90** ticks (`0x80035C30`) | punch / explosive got the 50-tick club stun (CHOICE of helper/sling) | **FIXED** |
| flinch | 0x1x and class-1 states: range 43, 14 f, no push | same | OK |
| knock-back while stunned | `0x800417C4`: velocity +0x70 decays by +0x166 / 32768 per tick (+0x166 = 200 in RAM: gone after one tick) | stands still | OK |
| stars over a dazed monkey | none: the monkey draw `0x80039ED4` has no stunned-state effect | none (only the hit sparks) | OK |
| hit class per state | table 0x800AE940 +4 & 3 (0 none / 1 flinch / 2 full) | hop / leap 0; the rest 2 | OK |
| caught | net in any state (kind 8), state 0x1E | removed at once with the catch effect | OK / CHOICE |
| eyes | separate rigid model by type, no blink | bodygroup (helper/monkeyeyes) | OK |
| helmet light / colours | `0x80039B90`, CLUT rows | same | OK |
| LOD | 3 LODs by distance 1000 / 2000 (`0x8003A384`) | LOD0 only | CHOICE |

## 2. Look and effects

| behaviour | vanilla | port before | status |
|---|---|---|---|
| **running dust** | `0x80038F00`: particle kind 9 (table 0x800B175C) at the feet + 32 PSX when the global tick (0x800AEB60) % 3 == 0; called every tick of flee states 3 / 8 (`0x8003C6D4`) and once at the alert, hop and leap starts; not for stationary records | none | **FIXED** (effects/spikegmod_dust.lua; the puff's look is a GUESS: the particle script was not decoded) |
| **hit effect height** | `0x80035CF0`: effect `0x8006B3CC` at the feet + 0x80 PSX (32 u) | OBB top + 4 (44 u) | **FIXED** |
| hit effect look | particle effect `0x8006B3CC` (not decoded) | yellow sparks orbiting 1 s | GUESS (unchanged) |
| helmet glow | `0x8006ABF0` colours, flicker | same, size 16 u | OK / GUESS size |

## 3. Movement and paths

| behaviour | vanilla | port before | status |
|---|---|---|---|
| turning | 34 / 170 units per tick, speed x0.2 / x0.85 while turning | same (helper/monkeys2) | OK |
| flee node choice | scored chooser; with no scores (GMod) the forced fallback `0x80038A9C` over the node's neighbours, measured against Spike | fallback over EVERY nav area in a ring 0.5-1.5 segments away: in practice straight away from Spike | **FIXED** (CHOICE): a node's worth of areas (2-7, GAME DATA degree distribution of Fossil Field's 198 nodes: 2 x69, 3 x59, 4 x56, 5 x10, 6 x3, 7 x1) drawn from the ring, then the vanilla fallback. Runs "the best of ~3 ways" like a node instead of a straight line |
| **calm walk node choice** | walk handler `0x8003D9D4` -> `0x8003B074(1, 0)` at every node: the SAME chooser; with no scores the forced fallback, measured against Spike's position (`0x8003AC54`): calm monkeys drift away from Spike | any nav area at random | **FIXED** (CHOICE as above; no Spike -> random; no navmesh -> random heading, CHOICE) |
| segment lengths | Fossil Field edge deciles | same | OK / CHOICE |
| height / never fall | height map, leap edges | ground + leaps, stops at deep drops | OK / CHOICE |

## 4. Sounds

| event | vanilla | port before | status |
|---|---|---|---|
| alert | pickA by type, queued delay 0 (`0x800357E0`) | from the "alert" sequence; idle spotting sent it as a server event | OK (now always from the alert sequence) |
| laugh | 70 queued +30 ticks | same | OK |
| hop / leap chatter | 68 +3, 69 +20 / +12 | same | OK |
| **club / spin / punch / sling hit** | 78 Play3D at once; cry 71 **queued +3 ticks** (`0x80035C68`) | both at once | **FIXED** |
| 78 repeat guard | +0x248 bit 21 + 0x158 = 50 (`0x80035CB8`); bit cleared by `0x80042EE4` under a draw-state test not decoded | 78 on every accepted hit | GUESS (unchanged) |
| drop (peel / bomb) | 73 | same | OK |
| catch | capture jingle (`0x8006C6D4`); monkey voice pickB MEASURED once (86); also `0x8003581C` starts sound 0x6050 through `0x800882C4` (handle at +0x15C; id mapping not decoded) | pickB + jingle | GUESS (open: 0x6050) |
| 3-D falloff | full to 2048 PSX, 0 at 8192 (`0x80087C8C`) | same | OK |
| special-node sounds (pickB / 72 on 0x400 nodes, 43 / 71 / 120 / 121 in states 0x3D, 0x31, 0x1E specials) | only on level-specific nodes / states | none | CHOICE (no such nodes in GMod) |

## 5. Reactions to Spike's gadgets

| gadget | vanilla attack word -> monkey | port | status |
|---|---|---|---|
| club swing | 0x24 -> stun | stun | OK |
| club spin | 0x14 -> flinch | flinch | OK |
| net | catches in any state | same | OK |
| slingback normal / homing | 0xD02 flinch / 0xF24 stun | same | OK |
| **slingback explosive + blast** | 0xE36 -> long stun | club stun | **FIXED** |
| **Magic Punch** | 0x836 -> long stun | club stun | **FIXED** |
| Super Hoop ring | 0x12 -> flinch | flinch | OK |
| RC Car | helper/rccar (threat = car; hits) | merged main | OK (not changed) |
| radar | no monkey reaction found | none | OK (not traced further) |
| swing noise | swings are noise class 2 (notice 2000 PSX) | same | OK |

## 6. Several monkeys

No monkey writes another's state: the only writers of +0x79 (alerted) are the current monkey's own AI functions
(`0x80037550`, `0x8003DC7C`, `0x8003F18C`, `0x8003F308`, `0x80040D90`, `0x80037908`, init `0x8003A414`; `0x8001DB74`
is the generic blend code of another object). Each monkey notices, flees and calms down on its own. The port is the
same (one brain per NextBot). OK.

## 7. Left open

- GUESS: dust puff look; hit-effect look; 78 repeat guard; catch sound 0x6050; glow size.
- CHOICE: navmesh candidates sampled to a node's degree (flee and calm walk); no crawl / hang / hide edges; LOD0.
- Not traced: monkey-to-monkey body collision; the score-based mid-segment re-check `0x800386C8`.
