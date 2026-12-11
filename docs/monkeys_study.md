# Pipo Monkeys: vanilla study (helper/monkeys, 2026-12-09)

US Ape Escape (SCUS-94423). Sources: EXE = disassembly of research/captures/fossil_field_ram1.bin (and the research
copy's live RAM); GAME DATA = the disc (entries named below) or a RAM capture table; MEASURED = the research copy
(slot 9 Fossil Field start, 4 monkeys polled at 30 Hz over the debug server, Spike far away, 75 s). GUESS = not
measured; CHOICE = our decision where GMod has nothing to match. Method as docs/gadgets_study.md. Units: GMod u =
PSX * 0.25, tick = 1/30 s.

Monkey object: 0x800E5500 + n * 0x250 (current one at *0x800B4D08). +0x78 state, +0x79 alerted, +0x7C record index,
+0x94 turn ticks, +0x14C colour row offset, +0x20C distance to Spike (PSX), +0x218 next path segment length,
+0x222 action repeat count, +0x228 edge action flags, +0x248 flags, +0x249 missed calm checks, +0xF2 / +0xF4 path
nodes. State dispatcher 0x8004149C, jump table 0x800A4AB0 (67 states); state -> anim range / flags table 0x800AE940
(8 bytes: +0 range, +4 flags); SetState 0x80033220.

## 1. Monkey records and types (GAME DATA)

Every level has 0x88-byte monkey records (Fossil Field: disc entry 91 at 0xD1E0, u16 last index then 4 records);
DAT entry 83 holds the master list of all monkeys (records at 136 + k * 0x88). Fields:

| off | meaning | Fossil Field |
|---|---|---|
| +0x00 | type (bits 6-8; type >> 6 = colour / voice index) | 0x80, 0x80, 0x80, 0xC0 |
| +0x02 | calm walk speed (PSX per 8 ticks) | 80 (75 u/s) |
| +0x04 | flee speed | 150 (140.6 u/s near Spike) |
| +0x08 | idle chance % when an action ends | 30 |
| +0x0A | idle wait (ticks, wait = 2w - (2r % w)) | 20 |
| +0x0C..+0x1A | notice range per noise class 0-7 | run 3000 (record 0) / 2000, near 500 / 350 |
| +0x1E..+0x5D | 8 action groups g0-g7 (enable / count, chance %, min dist, max dist) | g2 (1, 10 %, 0-2000), g7 |
| +0x5E | name, then description (text: A-Z = 0x10.., a-z = 0x30.., 0xFF space) | Noonan, Jorjy, Nati, Shaq |

Types over entry 83 (count, what the descriptions and groups say):
- 0x00 (10): armed fighters ("black belt in judo", "lost his machine gun", "kickboxing"): walk 110, flee 200-350,
  g0 (1, 13 %, 400-3500), g1 (4, 5 %, 250-2000).
- 0x40 (7): fast runners (flee 300-350, idle chance 90-99, notice 3000 for walk / jog / run).
- 0x80 (115): normal. g2 (1, 10 %, 0-2000), g7 (chance 1-10, 0-600).
- 0xC0 (33): timid ("hides from danger").
- 0x100 (7): bomb builders, g1 (4-6, 99 %, 0-3500).
- 0x140 (11): "on the lookout", "bust some heads", Robo-monkey: g0.
- 0x180 (21): specials (horseback, tank, UFO, O2 tank).

Action groups (EXE table 0x800AEBB4, per group: repeat kind, state, item, flags): g0 -> state 0x21 (item 5),
g1 -> 0x22 (item 7), g2 -> 0x23, g3 -> 0x1B, g4 -> 0x1C, g5 -> 0x38 (item 6), g6 -> 0x39, g7 -> 0x37. TryAction
0x8003710C: enabled, distance in [min, max], rand % 100 < chance -> +0x222 = kind * count, enter the state (g7 also
plays pickA). Pickers: 0x8003738C (groups 0, 1, 4, 5, 7; on flee entry if +0x248 bit 23, and in idle 0x8003E004),
0x80037420 (groups 2, 6; every 5th tick of flee_2 if bit 23 -> 0x8003429C spawns object kind 5 (10 for g6) via
0x80059304 and plays 73), 0x800374B8 (groups 0, 1, 5). Fire functions: 0x80033DF0 (state 0x22, every 5 ticks,
sound 75), 0x80033E4C (0x21 / 0x38, sound 100), 0x800343B0 (0x1C, 72), 0x8003440C (0x1B, 73). Fossil Field's
monkeys all have +0x248 bit 23.

NOT settled: the spawned objects' behaviour (jump table 0x800A5310: model, speed, hit volume, damage) was not
decoded. Spike's Damage(n) takes 1-3 of his 5 HP per hit by strength (EXE 0x80062508). So fight-back monkeys are
not implemented: a faithful one needs the projectile / punch volumes and timings first (NEXT). Per the conductor
(2026-12-09) a fight-back monkey will deal GMod damage (DMG_CLUB or similar) and the Spike-health helper converts it.

## 2. Speeds and the flee start (EXE)

- Walk: v = record +0x02 / 8 PSX per tick (0x8003BF94 / 0x8003C114) = 75 u/s; turning (+0x94 > 0): calm x0.2,
  alerted x0.85 (0x8003C068; modelled since helper/monkeys2, section 9.1).
- Flee: record +0x04, scaled by the distance to Spike (as before: (75 + 75 cos(min(d, 600) / 600 * 90 deg)) / 8 per
  tick for 150).
- Flee entry 0x80037550: bit 26 and distance 300-1500 -> state 0x0B; else flee_2 (state 8) 30 % when +0x94 <= 0,
  else flee (state 3).
- No look-back pauses in vanilla: spike_monkey_burst stays an option, default 0 (user decision 2026-12-09).

## 3. Calm cycle (EXE 0x80037908 "next action", MEASURED)

- Idle (0x80036300): state 1, wait 2 * rec+0xA - (2r % rec+0xA) ticks; clears +0x248 bit 19. Then a look.
- Look end (0x8003F4B4): rand % 6 == 0 -> idle, else next action.
- Next action: stationary record (walk = flee = 0) -> idle (far: rand < rec+8 idle else state 0); +0x94 > 0 -> walk;
  if the action was a look end or a walk: rand % 100 < rec+8 (30) -> idle; after a walk: rand % 100 < 10 -> flip
  (state 0x27, range 29, 38 ticks) or look_left_2 (0x28, range 30, 30 ticks) by rand & 1; alerted -> calm down
  (Spike beyond rec+0xE: flee_stop (0x18, range 22) else walk then flee_stop (0x19)); rand % 100 < 9 -> laugh
  (0x8003641C: state 0x17, range 21, 60 ticks, voice 70 queued 30 ticks in); else walk (state 2 -> range 1, which
  the builder names `idle_2`: it is the walk).
- Laugh / flip / look_left_2 / flee_stop end -> next action (0x80033B9C is true only for look ends, so no idle roll).
- Predicted after a look: idle 41.7 %, laugh 5.25 %, walk 53 %.

MEASURED (poll_calm, 4 monkeys, 75 s): idle 0.74-1.43 s then always a look (left 3, right 5, back 6, scratch 11);
look end -> walk 19 / idle 6 / laugh 1; walk end -> idle 18 / laugh 5 / flip 5 / look_left_2 4; laugh 2.0 s
(4.04 s = twice); flip 1.25 s; look_left_2 ~1.0 s; walk segments 0.27-6.85 s; lamp row always 0.

Why the laugh was never heard (the brief's sound bug): our brain sent every look end back to idle, so laugh_bend
never played; sound_logic did map laugh_bend -> monkey_laugh. Fixed by the calm cycle (with the vanilla 30-tick delay).

Paths (GAME DATA, RAM capture, *0x800B4D00, 24-byte nodes: +0 flags, +4/6/8 s16 position, +A count, +C neighbour list):
Fossil Field 198 nodes, 307 edges; edge length deciles (PSX) 32, 72, 226, 302, 385, 435, 480, 559, 611, 708, 1274.
CHOICE: a walk / flee "segment" in GMod is drawn from these deciles (MonkeyBrain.segment_len; median 109 u).

## 4. Helmet light and colours (EXE + GAME DATA)

- 0x80039B90 picks the light: alerted with +0x249 >= 1 missed calm check -> 1; +0x248 bit 19 (set by 0x800363A4,
  the calm "look round at once" after a stun / flinch; cleared by a plain idle) -> 1; alerted -> 2; else 0. Stored
  at +0x14C as state * 7 (rows).
- Bit 19 lives only in the calm looks: every tick 0x800423E8..0x8004242C clears it unless the state is idle or a
  look (0x80033B10: states 1, 0x0D-0x15, 0x3A-0x3C). So a suspicious monkey that spots Spike is red from the next
  tick. The misses counter +0x249 is reset only by the first notice (0x800375C0, not alerted), a calm check that
  sees Spike (flee, every 300 ticks: 0x8003C7AC -> 0x8003C7D0) or calming down; between checks an alerted monkey
  that missed one stays yellow even while it sees him (vanilla).
- helper/lampred (2026-12-10, user: "lights stay yellow when they see me"): the port kept `b.suspicious` until the
  next plain idle, and the light checks it before "alerted", so a monkey flinched / stunned while calm, or one that
  noticed a noise (monkeyai), fled with a YELLOW lamp. Now cleared outside idle / looks / search
  (`MonkeyBrain.clear_suspicion`, and `light` ignores it there), as vanilla. Heard-only (a noticed noise, the
  directed look, the search) stays yellow: CHOICE, like vanilla's bit-19 look round. A screech warning or a close /
  loud noise alerts: red.
- Draw (0x80019BCC) adds (+0x14C + type >> 6) << 16 to every textured face's CLUT id: CLUT row += light * 7 + type
  index. So +0x79 (alerted) is read through this light, not directly by the draw.
- GAME DATA (disc entry 9; the VRAM capture research/captures/fossil_field_vram1.bin is byte-swapped per pixel, use
  the disc): lamp CLUT 0x4E37 rows 0-6 blue (0x7D60...), 7-13 yellow (0x03FF...), 14-20 red (0x001F...); pants CLUT
  0x7337 (0x4837 on snow / suit) one colour per type: 0x00 red, 0x40 blue, 0x80 yellow-orange, 0xC0 pale cyan,
  0x100 green, 0x140 dark grey, 0x180 white. Our old build drew row 0 = red pants; Fossil Field's 0x80 monkeys wear
  yellow. All lamp faces are on bone 5.
- Glow (0x8006ABF0, decoded in full by helper/monkeylamp: research/NOTES.md "Monkey helmet lamp flare"): 2 additive
  flares at the lamp top, or 8 on a line sweeping round (a turn per 16 ticks) while idle / looking / attacking /
  stunned or 10 ticks after a colour change; new size and colour every tick: light 0 (24, 24+r2, 64+r), 1 (40+r,
  32+r2, 16), 2 (56+r, 20, 8+r2/2). Port: core/monkey_lamp.lua.

Implementation: builder writes each distinct CLUT row of the monkey materials as `<material>_k<row>`
(builder/apeexport.py write_clut_rows: lamp k7, k14; pants k1-k6); spike_monkey picks them with SetSubMaterial
(MonkeyBrain.clut_row / row_material) and draws the glow in DrawTranslucent.

## 5. Sounds

- Alert: pickA by type (0x40 / 0xC0 -> 82, 0x00 / 0x140 -> 84, else 83), EXE 0x800356C0.
- Laugh: 70 queued 30 ticks into the laugh (EXE 0x80036444).
- Flee hop (0x80036F04 -> 0x80035A7C): fleeing in state 3, at a node, next segment 300-800 PSX, rand % 100 < 10 and
  neither node flag bit 0: hop (state 4, range 3 = `anim_03`, 20 ticks), 68 queued at +3, 69 at +anim length. This
  is the flee chatter (replaces the GUESS chatter per run-cycle swap). 66 % of Fossil Field edges are 300-800.
- 73 (`monkey_flee_cry`): MEASURED around flee anims 2 / 7; the EXE writers found are the flee_2 action 0x8003429C
  and state 0x1B (0x8003440C). Kept on the flight start as measured; exact trigger open.
- 73 settled (helper/monkeys2): all 33 callers of QueueSe3D 0x80033744 were checked; 73 is queued only at 0x80034374
  (0x8003429C, peel / bomb drop in flee_2, picker B) and 0x80034494 (0x8003440C, state 0x1B crate). The Fossil Field
  "73 around flee anims 2 / 7" was the g2 peel drop. The flight-start cry is removed; drops play it (spike_monkey.lua
  OnAttackEvent).
- Leap (0x80036964, edge flag 0x10000) plays 68 at +3 and 69 at +12 ticks (range 33's length); ported with the leap
  (section 9.3).

## 6. Routing in GMod (CHOICE)

- Flee (helper/monkeys2): at each segment end (MonkeyBrain fleeSeg) with a navmesh, the candidates are nav areas
  0.5-1.5 segments away (CHOICE: the nodes), minus the one within 32 u of the last segment start (CHOICE: the previous
  node); Flee.pick_flee is the vanilla fallback chooser 0x80038A9C (section 9.2): in list order a candidate more than
  60 deg off Spike is taken at once 5 % of the time, else the one most directly away. No navmesh or no candidate:
  straight away from Spike, aimed once per segment (vanilla aims at a node, it does not re-aim mid-segment).
- Walk: a random nav area about one segment away, else a random heading (trace-limited).

## 7. Values in code

| value | where | tag |
|---|---|---|
| LOOK_END_IDLE 1/6, TRICK 10 %, LAUGH 9 %, idle chance 30 % | monkey_brain.lua | EXE + MEASURED |
| LAUGH_TIME 2.0 s, flip 38 ticks, look_left_2 30 ticks | monkey_brain.lua | GAME DATA + MEASURED |
| HOP 20 ticks, 10 %, segment 300-800 PSX; voices +3 / +20 ticks | monkey_brain.lua, sound_logic.lua | EXE |
| segment length deciles | monkey_brain.lua | GAME DATA (RAM path graph) |
| profiles fossil_0/1/3, runner | monkey_brain.lua | GAME DATA (entries 91, 83) |
| light rules, CLUT rows, glow colours | monkey_brain.lua, spike_monkey.lua | EXE + GAME DATA |
| glow size 16 u, lamp offset (0, 0, -25) on bone 5 | spike_monkey.lua | GUESS / derived |
| candidate set (nav areas), PREV_R 32, MIN_TARGET 24 | flee.lua, spike_monkey.lua | CHOICE |
| flee chooser (most away, 5 % early pick beyond 60 deg) | flee.lua | EXE 0x80038A9C |
| turn rates 34 / 170 / 22, speed x0.2 / x0.85 while turning | monkey_brain.lua, spike_monkey.lua | EXE (section 9.1) |
| attack turn rates, dead zone rate + 45 | monkey_brain.lua | EXE 0x8003CC3C |
| jump arc, gravity 6, hop T, hop frames, leap 13 / T / 9 ticks | monkey_brain.lua | EXE (section 9.3) |
| leap trigger (navmesh climb / gap / drop > 18 u, ledge traces), max 64 u up / 256 down, reach 40 | spike_monkey.lua | CHOICE |
| ratan2 as float atan2 | monkey_brain.lua | GUESS (+-1 angle unit) |
| spotted during laugh / flip -> flee at anim end | monkey_brain.lua | GUESS |

## 8. Monkeys that fight back (helper/fight, 2026-12-10; static: EXE disassembly of the RAM capture + disc)

Code: `core/monkey_attack.lua` (tables, attack ticks, shot flight), `core/monkey_brain.lua` (pickers in the flee),
`entities/spike_monkey.lua` (events -> GMod), `entities/spike_attack_shot.lua` (shots), `builder/monkeyattack.py`
(models + peel sprite). Nothing here was MEASURED in the research copy (Fossil Field has no armed monkeys): all
EXE / GAME DATA, open points marked GUESS.

### 8.1 Action groups (record +0x1E + 8 g: count, chance %, min, max PSX) and table 0x800AEBB4

| g | state | anim range | what | repeat | held item (block 0xD788) | picker |
|---|---|---|---|---|---|---|
| 0 | 0x21 | 27 (aim poses) | machine gun, kind 1, every 4 ticks | 3 x count | 5 gun, hand (matrix 17) | A, C |
| 1 | 0x22 | 0 (idle) | missiles, kind 6, every 5 ticks; cooldown +0x174 = 90 | count | 7 pack, back (matrix 3) | A, C |
| 2 | 0x23 | 7 (flee_2) | banana peel, kind 5 | count | - | B |
| 3 | 0x1B | 0 | crate roll, kind 8 at frame 25 (no record uses it) | count | - | none |
| 4 | 0x1C | 26 (20 frames) | rock throw, kind 7 at frame 10 | count | - | A |
| 5 | 0x38 | 27 | blaster, kind 2, every 5 ticks | count | 6 blaster, hand | A, C |
| 6 | 0x39 | 7 | bomb, kind 10 | count | - | B |
| 7 | 0x37 | 38 (8 frames) | tantrum: kind 3 at frames 3 / 7, kind 4 after the last anim | 3 x count | - | A |

- TryAction 0x8003710C: group on, Spike's distance (+0x20C) in [min, max], g1 off cooldown, rand % 100 < chance.
  "Angry" (+0xD4 > 0, set to 4 by 0x80032F24 at 3 % per node, counts down per node): g7 chance x 100, every other
  group's chance = g (0x80037068).
- Pickers: A 0x8003738C at every flee node in the short cycle (state 3, 0x80037550; also 0x8003E004 in an idle
  branch, not traced); B 0x80037420 every 5th frame of flee_2 (0x8003C9B4; needs +0x248 bit 23, set on all Fossil
  Field monkeys in the RAM capture); C only in states 0x1E / 0x20. Each makes up to 12 tries of g = rand & 7 and
  returns at once while Spike is invulnerable (Spike +0xEA != 0).
- Attack ticks 0x8003E6C0..: fires only while Spike is in [min, max]; +0x222 counts shots; anim end with +0x222 = 0
  -> 0x800378C0 (flee, alerted). Gun pose frame 0x80034034 by the aim's vertical sine (4 level, 6 / 8 up, 2 / 0 down).

### 8.2 Shots (spawn 0x80059304, pool 0x800B8D30 16 x 0x30; update 0x80059FA4; draw 0x80059B54)

| kind | look | flight | body (Spike contact 0x80066FC8) |
|---|---|---|---|
| 1 bullet | particle | 128 PSX / tick toward Spike + a 400 PSX circle sweep (100-tick period), 125 lower; 56 ticks | r 64, Damage(1), knock 0x200 |
| 2 blaster | particle | 115 PSX / tick, same aim without the drop | r 64, Damage(1), knock 0x200 |
| 3 / 4 tantrum | none | one tick at the monkey | r 200; 3: Damage(0), bump 0x102; 4: Damage(1), knock 0x201 |
| 5 peel | sprite (entry 2, page 0x5B, CLUT 0x7CAD, 8 x 32 px at v 64) | drops from 200 above; 90 ticks on the ground, blinks from 60 | Spike within 80 PSX: trip (0x600: anim 47 + sound 74, no damage) |
| 6 missile | item 1 of block 0x8E18 | fan table 0x800AF800; homing v * 475 / 512 + 16 * dir, caps 28 / 26; falls once within 196 PSX; boom 64 above ground or tick 91 (sound 77) | r 40 within 128, Damage(1) |
| 7 rock | item 3 | lob: vy -48, horizontal = offset to Spike + 16 ticks of his velocity / 24; gravity 4; bounce | r 32 within 128 horizontally, Damage(1), knock 0 |
| 10 bomb | item 12 (+ particle) | 32 PSX / tick toward Spike, 46 down, gravity 8 | r 64, Damage(1) |

Hit test (fix after live run tb_run10): Spike's body is kind 1 in the body pool (0x800BBDA0; RAM capture entry 0:
r 64, h 256, at his position = his feet); bodies of kinds 1-5 are tested at their centre, 128 PSX above the feet
(0x80077C28), and against shot bodies (kinds 6 / 7) by the FLAT test: horizontal < r_shot + 64 and vertical gap
< r_shot + 128 (0x80078088 at 0x80078338; helper/hitshape: the sphere branch at 0x800782EC is dead code).
Model shots carry their body 64 PSX above them (0x80059A54). Bullets end on Spike (sound 107), on the world (body
+0x2C = 0xA0000000 from 0x80078780; sound 89) or silently at the end of their life. The machine gun aims 125 PSX
BELOW Spike's feet: on level ground its bullets hit the floor short of a still Spike beyond about 110 u (pure model:
0 of 9 at 200 u, 3 of 9 at 90 u; a monkey 100 u higher hits at 200 u). The blaster aims at his feet.

### 8.3 What Spike hears and feels (corrects NOTES "strength 1/2/3")

The contact handler plays the strength sound (52 / 51 / 53) only for bodies whose +0x24 high byte is 0x300 / 0x200 /
0x400; no monkey shot sets it. A monkey hit plays the knockback: anim 29 + sound 95 + voice 137 (0x80067914, table
0x800B0250, speed 0 for knock 0x200 / 0, 24 PSX / tick at 60 deg for 0x201). The bump (0x102) plays anim 27 + 91
(+ voice 136 only with damage). The old "strength 1 / 2 / 3 -> Damage(1) + 52 / 51 / 53" path at 0x80062508 is the
GROUND SURFACE probe (scratch 0x1F8003F0 + 8), not attacks.

GMod mapping (CHOICE): every monkey hit is TakeDamageInfo of 10 (core/health.lua: any hit = Damage(1); the
sound_logic.HIT_STRENGTH_DMG {20, 40} buckets read < 20 as strength 1, 20-39 as 2, 40-99 as 3, >= 100 as 0 =
Damage(5)); types DMG_BULLET (bullets), DMG_BLAST (missile, bomb), DMG_CLUB (rock, tantrum). The knockback sounds
ride along as `ply.SpikeHitSounds` (sound_events.lua uses them instead of the strength sound). Damage(0) hits (bump,
crate) deal no GMod damage (our health would make them Damage(1)); open: whether vanilla Damage(0) still starts the
60-tick invulnerability.

### 8.4 Records with attacks (GAME DATA, entry 83 + entry 91)

Counts over all records: g0 20, g1 14, g2 143, g4 7, g5 78, g6 9, g7 182, g3 0. Ours: `fossil_0/1` (g2 10 %, g7
1 %), `fossil_2` (g2), `runner` (g2 5 %, g7 5 %), `gunner` = Bong #184 (type 0x00: g0 13 % 400-3500, g1 4 x 5 %
250-2000, g6 15 %, g7 99 % 0-450), `bomber` = Manic #520 (0x100: g1 6 x 99 % 0-3500), `brawler` = Long #305 (0x140:
g0 3 x 28 % 300-2000, g7 99 % 0-800), `pistol` = Troopa #127 (0x80: g2 13 %, g5 3 x 10 % 400-4000, g7 5 %),
`thrower` = Maki #63 (0x80: g4 3 x 20 % 600-3000, g7 20 %).

### 8.5 Flee node chooser 0x80038120 (partly traced)

At a node: when 0x800339EC (monkey state 0x1E-0x20) any neighbour at random. Else a turn limit from 0x80032F24 (the
angry roll) / 0x80037D6C (state 0x29 / 0x43 / 0x35 per 0x8003398C) or 0x80037DEC (distance < 260 PSX -> 0x2AA, up to
3000 a falling line), through cos (0x8002FC20), doubled for states 0x0C / 0x24 (0x80033C00). 0x80038054 excludes
neighbours (+0x1DA). Per-neighbour turn cosines +0x176 come from 0x8003AC54 (dot of the Spike->monkey vector with each
neighbour direction, 0x800348CC). Among allowed neighbours (not excluded, not the previous node +0xEC) it keeps the
best node score (node +0x14 + monkey +0x7B) whose cosine passes the limit. Fully traced in section 9.2.

### 8.6 Values in code

| value | where | tag |
|---|---|---|
| group table, repeat kinds, pickers, 12 tries, angry 3 % / 4 nodes | monkey_attack.lua | EXE |
| fire periods 4 / 5 ticks, throw frame 10, tantrum frames 3 / 7, g1 cooldown 90 | monkey_attack.lua | EXE |
| shot speeds, lifetimes, radii, missile homing, rock lob, banana timers | monkey_attack.lua | EXE |
| bullet2 life 128 ticks | monkey_attack.lua | GUESS (default particle life) |
| missile fan axis order | monkey_attack.lua | GUESS |
| bomb dies on the ground; its ground blast hits | monkey_attack.lua, spike_attack_shot.lua | GUESS |
| rock life cap 300, attack give-up after 150 ticks out of range | monkey_attack.lua | CHOICE |
| profiles gunner / bomber / brawler / pistol / thrower, fossil groups | monkey_brain.lua | GAME DATA |
| peel drop keeps the flee_2 cycle running | monkey_brain.lua | CHOICE |
| damage 10, damage types, all players hit | monkey_attack.lua, spike_monkey.lua | CHOICE |
| Spike body r 64, centre 128 PSX above the feet; sphere test | monkey_attack.lua | GAME DATA (RAM body pool) + EXE |
| bullet world contact as "body bottom reaches the ground" | monkey_attack.lua | GUESS (0x80078C9C shape) |
| held items on bones 16 / 2 with no offset | monkey_attack.lua, spike_monkey.lua | GAME DATA (bone) + GUESS (frame) |
| bullet colours, peel sprite size x2, 3-D attack sounds | spike_attack_shot.lua | GUESS / CHOICE |

## 9. Movement polish (helper/monkeys2, 2026-12-10; static: EXE disassembly of the RAM capture)

### 9.1 Turning (EXE 0x8003C204, run at every node)

- The move direction +0x68 is aimed straight at the next node (0x80034834 / 0x800347D8); the body always moves along
  it. The facing +0x60 turns toward it at a rate per state from jump table 0x800A49B8: state 2 (calm walk) 0x22 = 34
  angle units per tick (3.0 deg, 90 deg/s); states 0x0C / 0x24 (swim, read as crawl before: section 14) 0x16 = 22; every other state, flee 3 / 8
  included, 0xAA = 170 (14.9 deg per tick, 448 deg/s).
- +0x94 = trunc(|diff| / rate) ticks (diff wrapped to +-2048); a rotation matrix (+0x9C, 0x80030FA0) turns the
  facing each tick (flee 0x8003CA98, walk 0x8003DBCC) while +0x94 counts down; at 0 the main update
  (0x800413C8 -> 0x80034834) snaps the facing onto the move direction.
- While +0x94 > 0 the speed is cut (0x8003C068): calm x1/5, alerted x85/100.
- Attack states turn toward Spike (0x8003F100 -> 0x8003CC3C): rock 0x1C, gun 0x21, blaster 0x38 at 0xAA; tantrum 0x37
  at 0x1FE; 0x0B at 0x11C; only when |diff| >= rate + 0x2D. Missiles 0x22, peel / bomb 0x23 / 0x39 do not turn.
- Port: MonkeyBrain.turn_plan / turn_tick / turn_speed_factor / attack_turn; spike_monkey.lua owns the facing
  (loco:SetMaxYawRate(0), SetAngles each tick, 30 Hz tick accumulator).

### 9.2 Flee direction (0x8003B074 -> 0x80038A1C -> 0x80038120, fallback 0x80038A9C)

- Scored chooser 0x80038120: neighbours other than the previous node (+0xEC) and the excluded ones (0x80038054 via
  the edge permissions 0x80037E8C); best node score (node +0x14 + monkey +0x7B) whose turn passes a limit (angry roll
  0x80032F24 -> 0; level types 0x29 / 0x43 / 0x35 -> 0x80037D6C; +0x248 bit 26 -> 0x38; else 0x80037DEC: d < 260 PSX
  60 deg, up to 3000 (3000 - d) * 60 / 2740 deg, beyond 0). A second loop takes any neighbour with a higher score.
- All scores 0 -> -1 -> fallback 0x80038A9C, forced (a1 = 1 at 0x8003B1F0): +0x176 per neighbour = 2-D dot of the
  3-D-normalised (Spike - monkey) and (neighbour - monkey) (0x8003AC54 / 0x800348CC, Q12). In list order, c < cos 60
  (2048) and rand % 100 < 5 takes that neighbour at once; else the minimum c (the most away). Forced, so it always
  picks one, even toward Spike.
- Fossil Field nodes do carry scores (2-15 on routes 0 / 1), so vanilla Fossil Field flees down the level's score
  gradient; GMod has no scores, so the fallback rule is the port (CHOICE: equivalent to "all scores 0"). The
  mid-segment re-check 0x800386C8 (score based) is not ported.

### 9.3 Height, hops and leaps (0x80036CD0, 0x800364BC, 0x8003F530 / 0x8003F86C)

- Height: each tick the monkey stands on the level height map (0x80043400 via 0x80041D50) unless the edge has flag
  0x2 (straight line between the nodes, 0x80040CFC) or the node flags 0x400 / 0x40. Monkeys never fall.
- Edge action dispatcher 0x80036CD0 (flee entry 0x80037550, calm next action 0x80037908, flee tick, look end
  0x8003F308): 0x100 -> 0x800359F0, 0x800 (+node 0x200) -> 0x1E, 0x20 -> 0x1A, 0x20000 -> 0x35, 0x8 -> 0x0A,
  0x4 -> state 9 (hanging, 0x8003601C), 0x10 -> swim 0x24 / 0x0C (range 11; read as a crawl before, see section 14), 0x1 -> forced hop, 0x10000 ->
  leap 0x80036964 (state 0x2C range 33 crouch 13 f in place, 0x2D range 34 air, 0x2E range 35 land 9 f; voices 68
  +3, 69 +12), 0x800000 -> 0x3D, 0x1000000 -> 0x3E, else the flee hop roll. Fossil Field's 103 edges carry only
  0x2 / 0x202 / 0x203: its monkeys never leap or crawl.
- Jump arc 0x800364BC (rise up+, h horizontal, PSX): |rise| < 100 counts as level; level / up:
  angle = (atan2(rise, h) + 0x400) / 2; down >= 100: atan2(drop, h) * 70 / 100, max 0x155. angle >= 0x3EA: T = 30,
  vh 0, vy = (rise + 2700) / 30. Else e = |c rise - s h| (Q12 sin / cos), vh = 1.2 * sqrt(c * 1080000 / (100 e)) *
  h / 60, vy = sqrt(s^2 / (100 c) * 300 h^2 / e), T = 1.1 * sqrt(100 e / (300 c)) (GTE sqrt 0x800303C0, ported with
  its table). Flight: x = vh t, y = vy t - 3 t^2 (gravity 6 per tick^2), never under the straight line start -> target
  (0x80040CFC(1)); ends at t >= T. Examples: level 300 PSX -> T 11, 500 -> 13, up 256 over 120 -> T 9.
- The flee hop flies the WHOLE next segment in T ticks (not 20); its anim runs frames 0-5 at once, holds, then goes on
  from T - 10. Hop / leap states have anim hit class 0 (table 0x800AE940 +4 & 3): the club misses; the net catches.
- Port: MonkeyBrain.jump_arc / jump_pos / hop_frame / set_hop_arc / start_leap; spike_monkey.lua flies the arc with
  hull traces (a wall stops the forward part: CHOICE) and maps vanilla's leap edges onto GMod terrain (CHOICE):
  navmesh climb / gap segments and drops deeper than the 18 u step, or on a straight line a ledge (blocked at step
  height, top within 64 u = the body height 256 PSX) or a drop (<= 256 u; deeper: the monkey stops, vanilla never
  falls). Anims anim_33 / 34 / 35 are exported as leap_start / leap / leap_land (builder/apeexport.py). Crawl and
  hanging (0x10 / 0x4 edges) have no GMod trigger: not ported.

## 10. Audit fixes (helper/monkeys3, 2026-12-10; static EXE; full table docs/monkeys_audit.md)

- Idle detection (ordinary nodes, `0x8003E4B0`): spotted -> `0x800357E0` (pickA + alert anim, state 7). The NOTES
  "flee when the idle cycle ends, no alert pose" read the node-flag-0x400 branch (`0x8003DCE8`): corrected.
- Alert `0x80040170`: on frame first + 1 the facing is set straight at Spike (x / z of Spike - monkey).
- Only state 1 detects inside the idle handler (`0x8003E468`): laugh, flip, look_left_2 and flee_stop never notice.
- Long stun (attack 0x3x): state 0x41, hold 40 ticks (`0x800418F0`), immunity 90 (`0x80035C30`).
- Hit: 78 at once, 71 queued +3 (`0x80035C68`); effect at feet + 128 PSX (`0x80035CF0`).
- Dust `0x80038F00`: particle kind 9 at feet + 32 PSX on global ticks % 3 == 0, every flee tick (states 3 / 8) and
  once at alert / hop / leap starts.
- The calm walk chooses its next node with the flee chooser (`0x8003D9D4` -> `0x8003B074(1, 0)`), so with no node
  scores it walks "most away from Spike" among its neighbours. Fossil Field node degree (GAME DATA, node +0x0B):
  2 x69, 3 x59, 4 x56, 5 x10, 6 x3, 7 x1. Port (CHOICE): that many navmesh areas drawn from the ring, then the
  fallback chooser, for flee and walk (core/flee.lua node_degree / sample_neighbours).
- Stunned monkeys do not slide (+0x166 = 200: velocity x 200 / 32768 per tick) and have no stars.

## 11. Facing vs running (helper/monkeyface, 2026-12-10)

User report: fleeing monkeys do not face the way they run. Vanilla: the body moves exactly along +0x68 (velocity set
outright each tick, 0x8003C114) and the facing snaps onto +0x68 when the planned turn ends (0x80034834), so outside
the turn the monkey faces where it runs. The port before the fix:
- the turn was aimed at the straight line to the goal node and snapped onto it, while the body follows the
  PathFollower's legs (and wall slides), which can point elsewhere for the whole segment;
- after the turn it followed `loco:GetVelocity()`; whether that carries the Approach / path motion and how the loco
  accelerates (GMod default 400 u/s^2) is GUESS (engine source not available here, not measured in game);
- the 30 Hz turn clock dropped the server tick each 0.1 s MoveToward call started on (~10 % slower turns).
Fix (CHOICE): the move direction is the body's real displacement over the last 30 Hz tick (MonkeyBrain.move_yaw,
>= 0.25 u); the turn's last tick snaps onto it and then the facing follows it (MonkeyBrain.facing_tick); a fresh
turn is re-aimed at the path's first leg (ENT:AimTurnAtLeg); the facing clock runs on across calls; loco acceleration
and deceleration 20000 u/s^2 (velocity taken at once, as vanilla). Lua sim (tests/lua/test_monkey_entity.lua
zigzag_flee_faces_where_it_runs): outside planned turns the facing is > 15 deg off the run 0 % of ticks after the fix,
13-100 % before depending on the loco model. Note: with the GMod zig-zag (helper/monkeys3, a node's worth of random
ring areas, segments 0.15-1 s) even vanilla's own planned turns keep the facing off the run ~40 % of the time in that
sim; if the user still sees it after this fix, the turn sizes / frequency of the sampled-neighbour chooser are the
next suspect (compare against Fossil Field's real node-to-node turn angles). Testplan step `monkeyface`.
Follow-up (same day): MOVE_ACCEL 20000 made monkeys teleport. MEASURED by the conductor on gm_construct (server Tick
hook, 3 monkeys): every NextBot update (0.105 s = 7 server ticks) a monkey jumped ~213-222 u back and forth across its
goal (= 20000 * 0.105^2), yaw flipping 180, loco velocity flipping sign at the desired speed, even while calm
walking. MOVE_ACCEL is back to GMod's default 400 (4.4 u per update, under the 8 u walk arrival radius). Testplan step
monkeyface now fails on any step > 40 u between samples; Lua test loco_accel_cannot_teleport.
Speed (same day, user: "a bit faster"). MEASURED by the conductor (gm_construct): fleeing 67-113 u/s near Spike
(loco 400 u/s^2 never reaching the speed between zig-zag turns); far from Spike exactly 70 u/s = the vanilla flee
speed beyond 600 PSX (flee_speed: 140.6 u/s next to Spike, 70.3 from 150 u, EXE 0x8003BEAC), so "far" monkeys were
already right; calm walk 15 u/s = 75 x 1/5, always inside a planned turn: the brain's walk / flee segment ran on the
clock at full speed, so a calm turn (up to 60 ticks) was cut by the next node's new turn and never finished. Fix:
ENT:StepBody moves the body itself each server tick by speed * dt (vanilla 0x8003C114 sets the velocity outright),
never past the leg end / goal (MonkeyBrain.step_toward, STEP_MAX 40 u), hull trace at step height with one wall
slide, ground within a step (no ground = no move); the PathFollower only supplies the legs (GetAllSegments).
The brain's segment clocks run at the body's speed (brain.moveScale = turn_speed_factor, set by the entity).
Lua tests zigzag_flee_runs_at_vanilla_speed (140.6 u/s outside turns, never more), walk_segment_stretched_by_the_turn_
slowdown; testplan monkeyface checks median measured / flee_speed 0.95-1.05 outside turns.
Frozen monkeys (same day, user: "running in place" + "a script error when capturing"). MEASURED by the conductor: every
plain spike_monkey stood still in "walk" (idle_2 at rate 2), loco NULL ("Tried to use a NULL CLuaLocomotion!"),
BehaveThread nil (base_nextbot drops the thread for good after one error); gunner / snow fine. Root cause not
reproduced offline (GUESS: the NULL loco - possibly Lua autorefresh of spike_monkey.lua while those monkeys lived,
which merges only the exact class - made the per-tick loco call in StepBody error and kill the thread). Hardening:
ENT:SafeLoco (no loco call on a NULL loco; StepBody moves by SetPos anyway), RunBehaviour runs each step under xpcall
(logged via SpikeGmod.Log, move state reset, goes on), ENT:BehaveUpdate restarts a dead / dropped thread (1 s apart),
ENT:OnReloaded logs a NULL loco, ENT:Catch queues the removal first and protects the hooks. Tests in
tests/lua/test_monkey_entity.lua; testplan monkeyface checks every monkey class (loco, thread, walks).
Attack "freeze" (same day, user: "they freeze when swinging at Spike"; conductor live: gunner #173 entered the attack
on anim_38 at cycle 0.63 / 0.52). anim_38 is the tantrum (g7, range 38, 8 frames, played 3 x count = 24 ticks; the
"swing" of every type with g7: Fossil Field, gunner, brawler, pistol, thrower), anim_26 the rock throw (g4, 20 f).
Both are one-shot sequences (builder LOOPS), and the entity applied the brain's frame only to the aimed guns: so the
anim began at the flee loop's cycle (Source's ResetSequence keeps the cycle when the OLD sequence loops), ran to its
end in < 0.3 s and held its last frame for the rest of the 0.8 s attack. Fix: SetSeq sets cycle 0 on every change;
in an attack the entity sets the cycle from the attack's game frame on each brain step (MonkeyAttack.attack_cycle:
f / (n - 1) one-shot, f / n looping) and plays at rate 1 (30 fps = one frame a tick) in between; aim poses stay held.
The flee -> attack -> flee rhythm is the vanilla picker A at every flee node (EXE 0x8003738C; g7 chance 99 % for the
gunner within 450 PSX), not a loop. Body during an attack: standing, turning toward Spike (helper/fight / monkeys2;
no attack-state motion found, GUESS that there is none).

## 12. Improved AI (helper/monkeyai, 2026-12-10; NOT VANILLA, user decisions in docs/ROADMAP.md)

ConVar `spike_monkey_ai` (server, archived, replicated, host only): 1 = improved (default), 0 = the exact vanilla
detection of sections 3 / 9-10. Built on the vanilla brain: same states, anims, reactions and light (0 calm / 1
cautious / 2 alert); only the inputs grow. Rules: `core/monkey_ai.lua` (pure, tests/lua/test_monkey_ai.lua); brain
hooks: `core/monkey_brain.lua` (detects, hearStep, search, calmDown); GMod side: `spikegmod/monkey_ai_sv.lua` (noise
events, debug view) and `entities/spike_monkey.lua` (Hear, staggered sight trace, warning, SearchOn).
Every value is a CHOICE:

| what | value |
|---|---|
| noise radius (u): step_walk / step_jog / step_run | 40 / 250 / 450 (crawl, crouch, standing: none) |
| land / land_hard (fall speed >= 600 u/s) | 250 / 600 |
| swing_club / swing_net (incl. water net) / punch / sling_shot / hoop / flyer | 300 / 250 / 400 / 350 / 350 / 400 |
| rccar_motor / rccar_blast / explosion / screech | 300 / 1000 loud / 1200 loud / 600 loud |
| wall between (one brush trace, only when it decides) | radius x 0.5 |
| heard within half the reach, or a loud kind | alert at once (vanilla alert -> flee) |
| heard otherwise | the vanilla directed look toward it (yellow), then search the spot |
| sight on top of vanilla's: +-60 deg / +-120 deg / behind | notice range x 1.5 / x 1.0 / 100 u |
| line of sight | MASK_SOLID (walls and solid props), once per 0.3 s per monkey, random phase |
| warning | one screech (the vanilla alert voice, EV_ALERT) 0.4 s after an alert; a monkey alerted by a screech stays quiet |
| search | calm walk to the last seen / heard spot (navmesh path when there is one), arrive at 40 u or give up after 10 s, looks left / right / back (vanilla anims and cones), then calm (after an alert: flee_stop) |
| targets | Spike / Jake players only (SpikeGmod.IsSpike) |
| polling | steps every 0.2 s, swings / RC motor every 0.1 s per Spike; hooks for landing, punch, sling, hoop, flyer, water net, RC blast, explosions |

Hearing works in the calm states that watch (idle, looks, walk, flee_stop, search); laugh, tricks, stun and attacks
stay deaf as in vanilla's sight. An alerted monkey that hears something only restarts its calm checks. Debug:
`spike_monkey_debug 1` shows, to admins only, each noise's ring (full and walled reach) and each monkey's last known
spot. The lamp's wide beacon (core/monkey_lamp.lua) is on during the search's looks, narrow while walking there.

## 13. Aggression setting (helper/aggression, NOT VANILLA when not 1)

ConVar `spike_monkey_aggression` (server, archived, replicated, notify; host only like `spike_monkey_speed`; Monkey
Hunt's host menu sets it through the host-checked `mh_settings` message). Range 0-3, default 1. At 1 (or unset) every
code path is the vanilla one (golden tests: `test_monkey_attack.lua` aggression_1_*). Code: `core/monkey_attack.lua`
`aggr_*`, used by `try_action` / `chance` / `start` / `tick`, and the alert block of `core/monkey_brain.lua`.

| Rule (a = aggression) | Value | Source |
|---|---|---|
| range | 0 .. 3, default 1 | CHOICE |
| a = 0 | pickers A and B never pick (monkeys still notice, alert, flee, search) | CHOICE |
| chance per try | vanilla chance x a, max 100 % (the angry g7 x100 and "chance = group number" rules are applied first) | CHOICE |
| distance window [min, max] | min / sqrt(a), max x sqrt(a), also for the in-range check while attacking | CHOICE |
| g1 missile cooldown | 90 ticks / a (a > 0) | CHOICE |
| attack at the alert | a >= 2: picker A runs once when the alert ends, before the flee; a pick starts the attack at once | CHOICE |

## 14. Swimming (helper/monkeyswim, 2026-12-10; static: EXE disassembly of research/captures/fossil_field_ram1.bin)

User: "in vanilla they could swim, with a swim animation". The research copy was not run.

- **The swim is the old "crawl"**: edge flag 0x10 (edge action 0x80036CD0) -> 0x80035F1C -> state 0x24, or
  0x80035F54 -> 0x0C while a turn runs (+0x94 > 0). Both use range 11 (table 0x800AE940, flags 0x25). Entering
  either from another state calls 0x80039248 = particle script 0x100 at the monkey + QueueSe3D(114, 1). The RC car
  plays exactly that pair when it drives into water (0x800998F0 / 0x800998F8, docs/rccar.md). Leaving a swim state for
  another state at a node splashes again: 0x80037890 / 0x80037D38 test "was 0x0C / 0x24, now not" -> 0x80039248.
- **Ripples** (0x80041D70 -> 0x80039200): while swimming, effect 0x14 at the monkey on every tick with global tick
  % 50 < 10. 0x14 is also the Water Net's water hit (0x8007C994). **No dust** (0x80038F84 skips 0x0C / 0x24).
- **Speed** (0x8003BF98 -> 0x8003BFCC): s = record +0x02 * 2. That is the calm walk doubled, calm or fleeing, and it
  replaces the flee speed: 150 u/s for the common record. The turn cut of 0x8003C068 still applies.
  **Turn rate**: 0x16 per tick (0x800A49B8).
- **No attacks or hops on a swim edge.** At a flee node the edge action runs first and returns (0x80037700 ->
  0x80037888), so picker A and the hop roll never run. Picker B runs only in state 8.
- **Height**: monkeys never fall, and they take the height map or the edge's straight line (section 9.3). No dive:
  the shared set (45 ranges) and every level-specific list (scanned in all 64 level pieces: idle activities only)
  have no underwater anim. Range 11 (29 frames, step 3) is flat on the belly with breast-stroke legs. Its root sits
  12-16 u up, against 22 standing. Exported as **"swim"**, looped (builder NAMES / LOOPS).
- **Club**: range 11 has hit class 1 (0x8004209C). The club plays the flinch anim only: no hit sound, no sparks, no
  immunity. The net path (0x80041F94) runs first, so the Time Net and the Water Net catch a swimming monkey.
- **Who swims**: every Pipo Monkey record. The state, anim and speed rule do not depend on the type, and the snow /
  suit outfits share the 45 ranges.
- **Sound 114** is exported a second time as `monkey_splash` (3-D, CHAN_BODY), sharing the id with `rccar_splash`.

Port (core/monkey_swim.lua, spike_monkey.lua WaterAt / SetSwim / SwimHere / SwimRipples, the brain's b.swimming).
GMod maps have no swim edges, so water is found under the body with MASK_WATER traces:

| Rule | Value | Source |
|---|---|---|
| swim speed | calm walk x 2 (x spike_monkey_speed) | EXE |
| turn rate | 0x16 / tick | EXE |
| anim | "swim" = range 11, loop; standing modes in water also play it, at half rate | EXE / CHOICE |
| no attacks, hops or leaps in water | edge action first; no leap into or out of water | EXE / CHOICE |
| club | flinch only, no sound / sparks / immunity; nets catch | EXE |
| splash | effect "watersplash" + monkey_splash 1 tick later, on every change | EXE (look GUESS) |
| ripples | "waterripple" at most once per move call, ticks with % 50 < 10 | EXE (look GUESS) |
| start / stop depth | 24 u / 16 u (hysteresis) | CHOICE |
| origin under the surface | 12 u (the swim pose's hips, 12-16 u up, at the waterline) | GUESS |
| climbing out of the water | a bank up to 32 u above the origin | CHOICE |
| water probed | up to 128 u above the body, down to 64 u below (a small drop into a pool) | CHOICE |

Monkey Hunt still refuses to spawn monkeys in water (mh_place nav_area_ok / ground_ok, init.lua). Swimming into
water is allowed.

### 14.1 Standing in the water (helper/monkeyswim fix, 2026-12-10)

Live bug (conductor's recording, gm_construct pool, 1001 server ticks): a swimmer that stood (idle / burst / looks)
sank under the loco's gravity to the pool floor (~590 u) and snapped back every ~2.5 s; moving it was fine (StepBody
holds the surface). Fix: while swimming the loco's gravity is 0 (restored on land) and ENT:Think holds the body on
its surface line (self.swimZ, set where it last swam) with no loco velocity, every tick and in every state, except in a
leap's flight. Test: standing_swimmer_holds_the_surface_every_tick (300 ticks, idle / burst / look).

### 14.2 Diving in (helper/monkeydive, 2026-12-10)

User: "If a monkey is near a body of water, have it be able to choose to dive into the water. There is already an
animation like this in vanilla Ape Escape."

**Vanilla (static EXE):**
- **No dive anim.** Checked again: the 45 shared ranges and every level-specific list (logical 45-149, all 64 level
  pieces: idle start / loop / end triplets). Rendered the candidates. anim_24 (48 f) and anim_36 hang from the hands
  (bars); anim_25 (9 f, used by no state) is a crouch-sit; anim_37 (14 f, state 0x31, set only by 0x80036A34, which
  has no caller in the RAM image or any of the 350 overlay captures) is an upright stretch with the arms out. None is
  a jump into water. The only in-air anims are the leap's: range 33 crouch (13 f), 34 air (5 f, a forward tuck /
  somersault), 35 land (9 f). The hop is anim_03. The animation the user remembers is most likely this leap ending on
  the water.
- **No dive state and no water choice.** Water is entered only by the level's edges. A leap edge (flag 0x10000,
  0x80036964: states 0x2C / 0x2D / 0x2E, arc 0x800364BC) or a hop (0x80035A7C) ends at a node. At the end of the land
  phase (0x8003F86C: state 0x2E -> 0x8003FA94) the next edge is chosen: 0x8003B074(1, 0), then 0x800378C0 (alerted
  +0x79 = 1 -> 0x80037550, else 0x80037908 -> edge action 0x80036CD0 at 0x800379F8). An edge with flag 0x10 there
  sets state 0x24 / 0x0C (0x80035F1C / 0x80035F54) and splashes (0x80039248: effect 0x100 + sound 114). The land anim
  always plays in full first (0x8003F904). A flee hop into water is never rolled (0x80037700 skips hops on swim edges).
- So "leap off the bank, land on the water, splash, swim" is vanilla wherever a level put a leap edge before a swim
  edge. Choosing to go for the water is not vanilla: the chooser (0x80038A9C / 0x8003AC54) scores level nodes only.

**Port:**

| Part | Rule | Tag |
|---|---|---|
| the dive itself | the vanilla leap: leap_start / leap / leap_land, jump_arc + Airborne, dust at take-off | EXE |
| into the water after the leap | ENT:LandAt: on deep water it swims at the surface, one splash | EXE (swim edge after a leap) |
| landing anim on the water | leap_land plays in full (SW.seq keeps leap / hop modes) | EXE (0x8003F904) |
| where it dives | deep water (24+ u) within DIVE_REACH 48 u ahead along its path, surface 8-256 u under the feet | CHOICE |
| lands | DIVE_OUT 40 u past the first deep point (if still deep), at the swim height | CHOICE |
| low lip / beach (< 8 u) | no leap: it walks (swims) in, as before | CHOICE |
| fleeing picks the water | at each new flee segment, deep water about a segment away (8 headings, at len and len / 2) and not toward Spike: chance 0.5, the one farthest from Spike | NOT VANILLA (CHOICE) |
| a calm walk picks the water | chance 0.15 per walk segment, a random one | NOT VANILLA (CHOICE) |

**Fix (live bug, 2026-12-10): dived THROUGH the floor.** A monkey on a floor over water (or a bridge, a dock) found
the water under it with the MASK_WATER trace, which goes through solids, and leapt down into it. Now:
- WaterAt (swimming, landing, diving, the choice) counts water only when nothing solid (MASK_SOLID: world and props)
  lies between its surface and OPEN_ABOVE 8 u over the feet (CHOICE). A monkey on a floor over water never swims.
- DiveAhead also traces the leap's whole flight (8 legs of the jump_arc, the monkey's hull, MASK_SOLID) and dives
  only when it is clear.
- The choice (WaterCandidates) marches 8 headings in SEEK_STEP 24 u steps up to the segment length: clear hull at
  step height, ground under every dry point, and stops at a wall or a drop. Water found that way is reachable on foot.
  The candidate carries its edge (the last dry point). The monkey walks to the edge (MoveToward goes to diveEdge) and
  dives from there. No reachable opening: no water is chosen. The chance is rolled before the scan (it costs traces).
- Reachability is by straight lines only, not navmesh paths (CHOICE): water reachable only around a corner is not
  chosen.
Tests: floor_over_water_no_dive_no_swim, opening_200u_away_walks_there_then_dives, bridge_over_a_river_walks_across,
no_dive_when_the_flight_is_blocked (the first three fail with the open-water check removed). Testplan step 8
(s_monkeydive_cover): finds solid over water on the map, if any.

Code: core/monkey_swim.lua (is_dive, pick_water, DIVE_*), spike_monkey.lua (WaterAt maxDrop, LandAt, DiveAhead,
WaterCandidates; MoveToward checks DiveAhead before LeapForSegment / LedgeAhead; NewFleeTarget / NewWalkTarget).
Tests: test_monkey_swim.lua (dive rule, pick_water), test_monkey_entity.lua (dive from a bank: arc up, lands in the
water at the surface, one splash, swims; no dive from a low lip / shallows / far water / while swimming; flee and walk
choose the water). Testplan: step monkeyswim (6-7, s_monkeydive).

