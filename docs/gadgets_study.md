# Other gadgets (vanilla): inventory, dossiers, Garry's Mod feasibility

helper/gadgetsstudy, 2026-12-09. ROADMAP priority 10: groundwork only (no addon code). Ape Escape US, SCUS-94423.
Tags: `EXE` (code in the RAM captures, research/captures/*.bin, disassembly from wt/controlsstudy-scratch/all.asm),
`GAME DATA` (disc entry 8 / RAM tables), `MEASURED` (research copy, savestate slot 6 = slot 8 + all gadget bits,
2026-12-09), `PUBLIC INFO` (links at the end), `GUESS`.
Units: PSX world units (GMod = x 0.25), 1 tick = 1/30 s, 4096 = 1.0 / 360 deg. Scratch scripts and logs:
wt/gadgetsstudy-scratch/ (not in git). Previews: build/gadget_previews/more/ (not in git).

## 1. Inventory

Held-gadget index = byte 0x800EC2D2 (Spike +0xF2). Selecting a gadget writes it (MEASURED: slot table 0x800F51A8
square = k, press square -> 0x800EC2D2 = k for k = 2..8). Unlock bits 0x800F51C4: bit k = gadget k (EXE: start
value 3 at 0x8007B1E0; GiveGadget(mask) 0x8007B358 ORs it; the slingback-ammo drop check 0x80083764 tests bit 3).

| idx | Name (menu text, MEASURED) | Unlock (PUBLIC INFO) | Per-tick / draw fn (switch 0x80063CC4, table 0x800A5B28) | Rigid items drawn (block 0) | Anim set (0x800F4DE0 + 16(k+1)) | Controls in one line |
|---|---|---|---|---|---|---|
| 0 | Stun Club | start (Fossil Field) | 0x8009A800 | 0 handle, 9 blade | e8_1, 14 anims | done (v1) |
| 1 | Time Net (US menu name; "Monkey Net" in later games) | start | 0x80098FEC | skeletal net +0x82F8 (19) | e8_2, 4 | done (v1) |
| 2 | Monkey Radar | entering Thick Jungle (after Molten Lava) | 0x80099D70 (+ draw 0x8009A574) | 2 stick, 15 head, 16 screens, 17 beam | none (0); Spike plays main anim 1 | right stick = aim the beam (Spike turns 30 deg/tick); beeps/rumbles stronger toward monkeys; L2 = close-up view |
| 3 | Slingback Shooter | entering Cryptic Relics (after Dark Ruins) | 0x8009AD60 | 3 (the Y) + 2 band lines | e8_4, 8 | right stick pulled back (toward you) = stretch, release = fire; L2 = targeting (first person) |
| 4 | Super Hoop | entering Crabby Beach (after Stadium Attack) | 0x800986E0 | 4 hoop (+12 ring) | e8_5, 14 | rotate right stick = spin the hoop (shield); keep spinning while running = fast run |
| 5 | Magic Punch | post-game (after Specter, first stage entered) | 0x8007A514 | 10 glove + 5 spring (from 0x8007Cxxx) | e8_6, 3 | push right stick out hard = punch |
| 6 | Sky Flyer | entering Frosty Retreat (after Snowy Mammoth) | 0x8009B1C0 | 6 (still), 18 (spinning blur) | e8_7, 6 | rotate right stick = spin; fast enough = take off, keep spinning = slow glide down |
| 7 | RC Car | entering City Park (after Crumbling Castle) | 0x80099C44 (Spike's remote); car = object 0x800F5A20, update 0x800994A8, draw 0x80099AE0 | 7 remote, 11 car | none (0); main anim 1 | press the gadget button again = put the car down; right stick = drive it |
| 8 | (no menu entry; a toy hammer, name unknown) | never granted (no GiveGadget mask for bit 8 found) | default rigid path 0x80063CF4 | 8 hammer | e8_9, 8 | right stick = club-like swing (club hit events) |
| 9 | (gadget put away during idle fidgets) | - | nothing | - | - | - |
| - | Water Net | entering Primordial Ooze (after Fossil Field) | not a held gadget (no index, no menu slot) | - | - | swimming ability (PUBLIC INFO); not researched further |

- Menu (select) layout MEASURED: row 1 Stun Club, Time Net, Monkey Radar, Slingback Shooter; row 2 Super Hoop, Magic
  Punch, Sky Flyer, RC Car = indices 0..7 in order (the HUD icon for index 5 is the glove, 6 the flyer, 7 the car;
  index 8 shows no icon of its own). Screens: build/gadget_previews/more/ingame/msheet.png, nsheet.png.
- Menu texts (GAME DATA, seen in game): Radar "tracks down those pesky monkeys. Press L2 button for a close-up
  view"; Slingback "long distance attacks. Pull right stick towards you and let it go! Press L2 button for
  targeting"; Hoop "Spin the Super Hoop round and round to create a shield. You'll run faster too!"; Punch "Push it
  out HARD for a powerful punch"; Flyer "Rotate the Sky Flyer for an uplifting experience!"; RC Car "A
  Radio-Controlled Car! It's really fun AND it'll get into areas too small for you!".
- Gadget training rooms (EXE 0x80097820): entering level id 0x5C..0x62 grants radar (4), sling (8), hoop (0x10),
  punch (0x20), flyer (0x40), car (0x80), and 1 (club) for 0x62 (which room: GUESS) through GiveGadget 0x8007B358.
- Shared Spike anims (GAME DATA): every gadget set's event list carries the main-set events (23 frame 0 type 2) and
  (24 frame 1 type 4): the same as the club/net lists.

## 2. Models (all decodable today)

All 19 rigid items of entry 8 block 0 (0x34B0) decode with builder/rigid.py unchanged; item 19 is the skeletal net
(builder.apeexport.Model). Textures come from disc entries 5 + 9 exactly as for the net: every texture page/CLUT the
items use samples identically from the disc and from the live VRAM capture (builder/tests/test_more_gadgets.py,
4 tests). The game's descriptor table 0x800EC060 + 16k points at item k for all 19 (same test).

Previews (front / side / 3-4, textured, disc only): build/gadget_previews/more/NN_<name>.png and contact_sheet.png.

| item | entry 8 off | verts / faces | tpage/CLUT | what (evidence) |
|---|---|---|---|---|
| 2 | 0x4688 | 81 / 81 | untextured | radar stick/antenna (EXE 0x8009A598 in the radar draw) |
| 3 | 0x4E7C | 14 / 15 | untextured | slingback Y (EXE 0x8009AE24) |
| 4 | 0x500C | 32 / 32 | 3E/7DFB | super hoop, yellow/purple stripes (EXE 0x800988BC) |
| 5 | 0x54A8 | 6 / 4 | 3E/7DBB | punch spring strip (EXE 0x8007CC34) |
| 6 | 0x5560 | 20 / 14 | 3E/7E3B | sky flyer: stick + two green blades (EXE 0x8009B31C) |
| 7 | 0x5770 | 21 / 21 | 3E/757B | RC remote with antenna, Spike's hand (b = 15) (EXE draw 0x80099C44) |
| 8 | 0x5A7C | 29 / 35 | 3E/7A3B, 7A7B | toy hammer, red head, yellow frame (default draw, gadget 8) |
| 10 | 0x6084 | 22 / 29 | untextured | punch glove (EXE 0x8007CCC0) |
| 11 | 0x6348 | 46 / 44 | 1E/7E7B, 7F7B | RC car (EXE draw 0x80099B4C) |
| 12 | 0x69A8 | 9 / 8 | 3E/737B | white ring (hoop 0x80098EA0 and 0x8009B5D4; effect, GUESS) |
| 13, 14 | 0x6AE4, 0x6F08 | 32/34, 38/69 | 3E/7F3B | net-textured bowl and closed bag (used near 0x8007C780, 0x800913B0, 0x8009B5xx; catch effect? GUESS) |
| 15 | 0x76C0 | 32 / 36 | untextured | radar head, grey box with red eye (EXE 0x8009A798) |
| 16 | 0x7A78 | 8 / 6 | 3E/7AFB | radar screen grids (EXE 0x8009A674) |
| 17 | 0x7B74 | 30 / 48 | 3D/7B77 | radar beam, hexagonal rings, semi-transparent (EXE 0x80099EAC, 0x8009A018) |
| 18 | 0x81C4 | 7 / 8 | 3E/75BB | sky flyer spinning blur (EXE 0x8009B314) |

Header `b` (matrix index) is 14 or 15 for the hand-held parts (= spike_b14/M15 as for the club), 0/1 for
world-space or effect parts. A builder export would reuse gadgetmodels.write_gadget (one SMD per gadget, hand frame).
Not done: the transforms each draw fn applies (radar head height, hoop at the waist, flyer blades above the head,
punch spring stretch), so in-hand placement of anything but item 3/7/8 is GUESS until those fns are read like the
club's 0x8009ABF4.

## 3. Dossiers

### 2 Monkey Radar
- Code (EXE 0x80099D70 per tick): right stick state (0x800E5320 +0x17A) != 0 and Spike HP > 0 -> Spike turns to the
  right stick world vector (+0x19C) at 0x155 = 30 deg/tick (Turn 0x80066C90); the beam direction is kept at
  0x800F5124. Signal n = 0x8009A1A4: for each of the 8 monkey objects (0x800E5500 + 0x250 i, skipping +0x7A in
  {0, 2, 3}) the horizontal vector from a point 128 units ahead of Spike (facing / 32) to the monkey; inside a cone of dot >= 0xDDC/4096
  (+-30 deg): within 512 units +4096/(d/4 + 1) + 2, else ((dot - 3547) << 12)/(277 d/4 + 1) + 2; sum, capped at 32,
  and the strongest monkey is remembered (0x800F5138/3C). With no loaded monkey in the cone it scans the level's
  monkey list (G+0x28C records of 0x28) and gives 1 per hit.
- Feedback: n > 0 -> looping sound 38 with pitch 0x1000 + 80 n and rumble large 40 + 4n for 2 ticks every tick; n = 0
  -> looping sound 37; beam (item 17, drawn with 0x80020A20 + a GPU sprite) brightness 8n + 32 (255 when n > 20)
  (EXE 0x80099E7C..0x8009A00C). MEASURED: right stick held -> beam drawn toward the stick, Spike turns
  (film_2_right.png); Spike plays main anim 1 (held up) the whole time.
- L2 close-up view: menu text; camera code not read (rig types 2-5 list in NOTES "Camera").
- Effect on monkeys: none found (it only reads them).

### 3 Slingback Shooter
- Anims (GAME DATA, set 3): 128 pull start (4 f), 129 (1), 130 (6), 131 stretched/aim (30, loops while held),
  132 release (10), 133/134/135 crouch variants (10/20/12). Rows: idle/jog/run + right stick active -> 128; air
  (8/9/10/54, cond 43) -> 128; crouch 17/19 (cond 33) -> 133; 131/134 + right stick released (cond 8) -> 132/135 with
  action 8 = fire (0x800660C8 -> 0x8007AA98). MEASURED: flick: 128 x4, 129, 130 x3, 131, 132 x6; pull and hold:
  128, 130, 131 x18, 132.
- Fire (EXE 0x8007AA98): ammo type 0x800F51C0: 1 uses counter 0x800F51C1, 2 uses 0x800F51C2 (shot kind 2/3), else
  normal unlimited (kind 1). Aim: L2 view (0x800E6916 == 1) = camera eye -> point; otherwise the nearest target
  within 400 of the facing point (0x8007CDFC), else straight ahead. Kind 3 fires 3 pellets at the up to 3 locked
  targets (0x800F5090, lock sound 24, 0x8007A32C). Spawner 0x80085254: up to 3 pellets (array 0x800BF300, 0x1C each),
  speed = unit direction / 20 = 204.8/tick.
- MEASURED (pellet record 0x800BF30C): 204/tick straight, NO gravity (y constant), 81 above Spike's feet, about 29
  ticks (~5900 units) then gone. Shot sounds: 118 normal, 119 kind 2 (+ rumble large 240, 5 and a camera shake
  0x80048A00: explosive, GUESS name); event sounds 31 (pull, anims 128/133) and 32 (release, 132/135).
- Ammo pickups: kinds 6/7 (counters 0x800F51C1/C2, NOTES "Pickups") drop only once the slingback is unlocked
  (EXE 0x80083764). HUD shows three ammo counters while held (held_sheet.png).
- Effect on monkeys: pellets stun (PUBLIC INFO: needed in the game); hit code not read (GUESS: same stun as club).

### 4 Super Hoop
- Anims (set 4, 14): 140 spin (14 f loop) while the right stick spins (cond 5); 128-130 / 131-133 / 134-136 /
  137-139 = four 3-part moves picked by conds 67/68/59/58 (stick directions, GUESS); 141 = hoop run (loop) from
  walk/jog/run (2/3/5, cond 66); 140/141 -> jump with action 1.
- MEASURED: run 30/tick; with the stick circling (3 turns/s) the run switched to 141 after ~50 ticks and ran 63/tick
  (2.1x, ~472 GMod u/s; formula GUESS: 2 x RUNSP). Spin in place: 137-140 then 140 loop (act_sheet.png).
- EXE 0x800986E0: reads the stick rotation sum 0x800E54D4 / activity 0x800E54DC, writes Spike's velocity (+0x120/+0x128),
  loops sounds 44 and 45, rumble large min(0.8 (count - 3), 120), 2 (charge). Shield/hit bodies: 0x8007CD0C calls
  (not decoded; effect on monkeys GUESS).

### 5 Magic Punch
- Anims (set 5, 3): 128 punch (19 f), 129 crouch punch (27, from 17/20), 130 recover (29) -> main 1; triggered by
  cond 10 with action 15 (0x80066198). Event sound 27 at frame 2 of 128/129. MEASURED: flick -> 128 x12, 130, main 1;
  the big red glove shoots forward (film_5_flick_up.png).
- EXE 0x8007A514 (per tick): uses object 0x800FA240, moves Spike's position fields, rumble large 200, 4 at two sites
  (contact), collision probes 0x80072220 / 0x80071E44. Glove = item 10, spring = item 5. Reach, what it breaks: not
  measured (GUESS: walls/obstacles per public guides).

### 6 Sky Flyer
- Anims (set 6, 6): 128 spin standing (7 f), 129 spin walking (16), 130 spin running (10), 131 take-off (5),
  132 flying (20 loop), 133 land (11). Spin = cond 5 from 0/3/5; 128-130 + cond 34 -> 131 with action 6; air (8/9/10)
  -> 131 with action 35; 54 -> 131 with action 36; 132 + cond 62 -> 36 fall; 132 on ground (19) -> 133.
- Physics (EXE, tuning block 0x800EC010, names from the debug menu 0x800AFC24..): action 6 (0x80065E9C) = take-off:
  counter +0x100 = 0, vy +0x124 = 0, rumble large 255, 20. Action 7 (0x80065ED4) every flying tick: counter < FLY_T
  (1) -> vy += TOBUP << 7 (-1900 -> -59.4/tick), rumble 140, 5; else vy += TOBDM << 7 (-120 -> -3.75/tick against
  gravity 5.41) and the fall speed is capped at TOBLT << 5 (2650 -> 20.7/tick) (cap 0 when spinning with activity
  0x800E54DC < 801: reading GUESS), rumble 80, 5. Air start: action 35 vy = TOBJP << 5 (-43.4), action 36 TOBNP << 5
  (-34.7). TOBIM 200 / JUMPM 1920: not traced.
- MEASURED (L_6_fly.json): take-off -57/tick, rise ~1077 in ~36 ticks (EXE predicts 59.4 decaying by 1.66/tick^2 ->
  1063), then constant descent 20/tick while spinning (= TOBLT), landing anim 133, stop spinning -> fall (main 36,
  gravity). Sounds: loops 29 and 30 (0x8009B224/58).

### 7 RC Car
- Spike holds the remote (item 7), main anim 1. MEASURED: pressing the gadget's button again puts the car down
  ~150 ahead (object 0x800F5A20, position s32 +0x24); right stick up -> the car accelerates to 41/tick (~307 GMod u/s)
  and keeps the stick's camera-relative heading (Turn 0x80066C90 with the stick vector, EXE 0x8009968C); the camera
  stays on Spike; it stopped at a wall and stayed (no time-out within 5 s seen).
- EXE 0x800994A8: ground probe 0x80043400, wall probes 0x80072220/0x80071E44, sounds 121, 114 (and 0x800698B8
  effects 256/258), an explosion through the projectile spawner 0x80085630 (seen once: the car met a red enemy and a
  blast + "02" counter appeared; what triggers it: GUESS). Battery/time limit: not found (GUESS: none, or ends on
  the button). Effect on monkeys: GUESS (bump/stun).
- Note: the recomp's quick-gadget-select plugin opens a bar when the held gadget's button is pressed twice
  (film_7_sq.png); that bar is NOT vanilla.

### 8 Unlisted hammer (index 8)
- Rigid item 8 (red/yellow toy hammer), set e8_9 (8 anims: 128 swing 8 f, 129, 130, 131/132 13-14 f with voice and
  sound 20, 133-135); events: type-6 attack 0x24 radius 18 x 8 on 128/129/131/132 frames 5-7, like the club; voice
  events. MEASURED: swings overhead (film_8_flick_up.png). No menu entry, no icon, no GiveGadget mask: leftover or
  special-mode gadget (GUESS). Not a v1 candidate.

### Water Net
- PUBLIC INFO: given at Primordial Ooze; helps underwater traversal (Wikipedia). Not in the menu, no held index. NOTES
  "Spike's animation graph": no underwater swim anim exists in any set; what the Water Net changes in code is not
  found yet (search the water path 0x80062B40 / surface type 1 next).

## 4. Garry's Mod feasibility

| gadget | maps 1:1 | hard / closest option | rough size |
|---|---|---|---|
| Slingback | model, anims (8), pull/aim/release on the right stick (same gesture engine), pellet = straight 204/tick, ~29-tick life, no gravity: a simple trace or a small entity; sounds 31/32/118 | L2 first-person targeting (camera study has the look mode); ammo types and 3-target lock (do normal shots first); monkey stun reuses the club rules | M (Lua ~300 lines + model export + tests) |
| Super Hoop | model at the waist, spin = club spin detector already ported, speed 63/tick when spinning while running | shield hit volume not decoded; GMod Move hook already owns speed (core/movement.lua) so the 2x run is a parameter | M |
| Sky Flyer | take-off/glide physics fully in EXE numbers (TOBUP/TOBDM/TOBLT), anims 6 | GMod needs a custom MOVETYPE_WALK override in the Move hook (vertical velocity per tick, our core already integrates gravity per tick); multiplayer prediction | M-L |
| Monkey Radar | signal formula and cone are exact; sounds 37/38 and rumble map directly | the beam effect (item 17 sprite) and the L2 close-up view (a custom camera, not studied); monkeys in GMod are NPC entities so the loop is easy | S-M |
| Magic Punch | anims 3, glove + spring models | reach/stretch and breakable walls: GMod maps have none, so only the monkey/physics-prop hit stays | M |
| RC Car | model, speed 41/tick, stick steering | a driven entity owned by the player while Spike stands (prediction, collision with map/players), camera stays on Spike (good: no vehicle camera); explosion trigger unknown | L |
| Water Net | - | needs the water code studied first | ? |
| Hammer (8) | - | not a vanilla player-facing gadget | skip |

Proposed build order (after ROADMAP 1-6 are done for club and net):
1. Slingback Shooter (closest to club/net: same right-stick gesture, anims and a straight projectile; monkeys get a
   long-range stun).
2. Monkey Radar (pure read of monkey positions; sound/rumble/beam; skip the L2 view first).
3. Super Hoop (spin detector exists; speed multiplier + shield once its hit bodies are decoded).
4. Sky Flyer (Move-hook physics with EXE constants).
5. Magic Punch (needs its reach traced first).
6. RC Car (separate driven entity; biggest).
Water Net after a code study; hammer never.

Each step: export the model (gadgetmodels.write_gadget with the draw fn's transform traced first), add its anim
names to apeexport NAMES (set e8_4..e8_9), port the transition rows, then the behaviour, then test with the bridge.

## 5. GUESS / open list
- Name and purpose of gadget 8 (hammer); which training room grants bit 0 (level 0x62).
- Hoop: formula of the 63/tick run (2 x RUNSP?), the meaning of conds 58/59/67/68, the shield's hit bodies/effect.
- Sky Flyer: the cap-0 branch reading (activity < 801), TOBIM/JUMPM use, conds 34/62.
- Slingback: pellet hit effect on monkeys, ammo kind names (explosive/homing from public guides), the L2 view.
- Punch: reach, contact effects, the PlaySe id at 0x8007A7A0; ownership of the 0x8007C000.. functions (sound 40,
  rumble 255,6) between punch and others.
- RC car: explosion trigger, battery/time-out, effect on monkeys, how it is recalled.
- Radar: the L2 close-up view.
- Items 12/13/14 use; in-hand transforms of all new items except where noted.
- Water Net code path.
- Unlock stages are PUBLIC INFO (two guides agree on the order; one lists the stage the gadget is used first).

## Sources (PUBLIC INFO)
- Gadget order and stages: Ape Escape Wiki (Miraheze), https://saruget.miraheze.org/wiki/Ape_Escape ; Dayngls'
  trophy guide, https://daynglsgameguides.com/2022/05/31/ape-escape-trophy-guide/ (received "after" the previous
  stage: same order).
- Water Net "assists in underwater traversal", right stick manipulates gadgets: https://en.wikipedia.org/wiki/Ape_Escape_(video_game)
