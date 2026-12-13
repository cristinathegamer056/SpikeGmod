# Playable Jake (Buzz): disc research and plan

helper/jake, 2026-12-10. Static only: the user's disc through the builder readers (`builder/disc.py`,
`builder/apeexport.py`, new `builder/jake.py`) plus `research/captures/fossil_field_ram1.bin` disassembly. The research
copy was not run. Renders are in `` (not in git: they are game data).
Tags: EXE (disassembly), GAME DATA (read from the disc), MEASURED (computed from disc data), GUESS, CHOICE (ours).

User decision (2026-12-10): Jake is playable like Spike: same controls, physics, camera, gadgets, sounds and shadows.
Not vanilla: Jake is not playable in the original game. Display name "Jake".

## 1. Verdict

**Jake's rig IS Spike's rig plus two hair bones** (GAME DATA, `test_jake.test_bones_0_15_are_spikes`). Bones 0-15
have the same parents and the same offsets as Spike's bones 0-15, in the same order. Bones 16 and 17 are a two-piece
hair tail on the head (bone 3). So all 157 of Spike's animations play on Jake's mesh directly, with no retarget. The
renders show idle, walk, run, jump, crawl, swim, climb, death, club, net and sling poses on Jake, all clean
(`jake_plays_spike_anims.png`, `jake_gadget_anims.png`). In Spike's idle his feet touch the same ground line
(MEASURED: lowest vertex y equals Spike's, -0.81 PSX).

**Caveat: who is Jake on the disc is a GUESS** (strong, not confirmed in game). Two spiky-haired boys are on the disc
besides Spike; the user should check `jake_model_views.png` and `helmet_model.png`:

| | Candidate A (chosen) | Candidate B |
|---|---|---|
| Look | blue spiky hair with a tail, dark sleeveless top, black trousers, dark fingerless gloves, angry red eyes | white spiked helmet with navy tips and a visor/goggle band, grey camouflage top and shorts |
| Header (faces, bones, verts) | 295, 18, 271 | 337, 16, 322 (boss variant 358, 16, 322) |
| Rig vs Spike | identical bones 0-15, plus 2 hair bones | same tree, different bone order and lengths |
| Entries | 38, 72, 199 (x2), 241, 247 (x3) | 67, 199, 241, 279, 285, 294 (+ boss variant 294) |
| Own anims | 14 cutscene anims (entries 38, 72, 199, 247) | 2 cutscene anims (67) + 7 fight anims (boss variant, 294) |

Why A is chosen as Jake (GUESS): he is the only character built on Spike's own skeleton (Spike's friend, same kid
proportions), he is in the cutscene pairs of entries 69-73 (Spike + one main character each: the Professor, the
orange-pigtail girl, the green-haired girl, A, and a small 21-bone figure), in the race-car level entry 247 (three
copies next to a 15-bone car) and in the levels with Specter's machines (199, 241). B looks like a boy under a spiked
helmet with a visor (GUESS: Jake under Specter's helmet in the boss fights; his boss variant has 7 fight anims in 294).
If the user says B is the Jake he wants, section 6 covers B.

## 2. Model (GAME DATA)

Model header format as Spike's (research/NOTES.md "Spike's model"): u16 f0, faces, bones, verts, colours, normals.
Found by scanning all 331 DAT entries for valid headers (bone vertex spans chaining to the vertex count).

Candidate A, all copies byte-identical in bones and vertices (`test_all_copies_same_geometry`):

| Entry | Offset | Texture entry (eyes) | Context |
|---|---|---|---|
| 38 | 0x34 | eye page 0x2D / CLUT 0x3437, from entry 36 | cutscene bundle with Spike (0x1DC4) |
| 72 | 0x29D0 | page 0x2A (VRAM 640,0) / CLUT 0x3C2B (688,240), entry 68 | cutscene pair with Spike (0x1C) |
| 199 | 0x158D4, 0x48A14 | page 0x28 / CLUT 0x2567, entry 198 (v 128-191) | level piece: Spike, B, 21-bone machines, 4 x 18-bone 338-vert figure |
| 241 | 0x15944 | page 0x26 / CLUT 0x2AB7, entry 240 | level piece with Spike, Professor, orange-pigtail girl, B |
| 247 | 0x1BA68, 0x1D7F8, 0x30B44 | entry 246/249 | level piece with Spike and two 15-bone race cars |

- Mesh: 271 vertices, 295 faces, 292 untextured (gouraud/flat colour-table faces, 103 colours) + 3 textured.
- Bones (offsets in PSX units, parent): 0 root, 1 chest, 2 pelvis, 3 head (65 along bone 1), 4/5 upper arms
  (50, 0, +-29), 6/7 thighs (11, 0, +-13), 8/9 forearms 37, 10/11 shins 40, 12/13 feet 36, 14/15 hands 24
  (Spike's numbers exactly), 16 hair root (-19, -1, 0) on bone 3, 17 hair tip (43, 0, 0) on 16.
- Vertex counts per bone differ from Spike's (his own mesh): head 61 (Spike 70), chest 26 (24), pelvis 16 (22),
  hands 12, feet 19, hair 6 + 4.
- Size: in Spike's idle frame 0 Jake is 277.8 PSX units from feet to hair tip, Spike 267.1 (MEASURED; Jake +4 %,
  from the tall hair spike). At the export scale 0.25: 69.4 vs 66.8 GMod units of model height.
- LODs: none (one model only). Spike has none either.
- Held items: none in any of his models or anims.

### Eyes and mouth (GAME DATA)
- Faces 0, 1, 2 are FT4 0x2D (textured, alpha) on exactly the same 4 vertices as untextured skin faces 292, 293, 294:
  the same coplanar-plate scheme as Spike's faces 11-13 over 358/228/359 (NOTES "Spike's eyes"). Listed earlier, so
  drawn on top on the PSX. `apeexport.decal_offsets` already handles this generically (it found [0,292], [1,293],
  [2,294] for Jake): no new code for the z-fight fix.
- Texture: a 64 x 64 4-bit face (both eyes + mouth): angry red eyes, small frown (`jake_faces.png`,
  `jake_eye_pages.png`). Same picture in entries 68, 198, 240 and 36.
- Frames: entry 68 holds only the one 64-texel frame. Entries 198 and 240 hold four 64-texel frames side by side
  (u 0, 64, 128, 192): eyes about the same, mouth closed / dotted / open "o" / teeth. These are mouth (talk) frames,
  not blinks: no closed-eye frame exists for Jake (GAME DATA). Spike's own blink is a VRAM copy of u 64 + 64n onto
  u 0 (EXE 0x80067AF0); for Jake we found no such code path (not searched beyond Spike's; GUESS: cutscene lip sync).
  CHOICE for GMod: static eyes (no SpikeEyes proxy), or use the 4 frames as a talk/voice mouth later.

### Candidate B (helmet boy), for reference
- 67:0x3C (textures entry 66), 199:0x1A018 (198), 241:0x176D4 (240), 279:0xE40C (278), 285:0xCC10 (284),
  294:0xB1AC (293); boss variant 294:0x1CCE8 (358 faces, different bone order again).
- 100 textured faces (page 0x08, CLUTs 0x3B1F/0x3B5F/0x3B9F/0x3C1F in entry 66); 6 coplanar groups (face plates).
- Bone tree = Spike's with a different order: Spike bone i -> B bone `SPIKE_TO_HELMET` =
  [0, 1, 2, 5, 4, 3, 7, 6, 9, 8, 11, 10, 15, 14, 13, 12] (`test_helmet_boy_is_spikes_tree_reordered`). Lengths
  differ: chest->head 44 (Spike 65), shoulders (28, 0, +-25), upper arm 33, forearm 32, thigh 29, shin 29, hips
  (12, 0, +-9). Spike's anims through the remap pose him correctly (`helmet_plays_spike_anims_remapped.png`) but he
  is 92 % of Spike's height and floats 6.9 PSX above the ground in idle (MEASURED).

## 3. Animations (GAME DATA + EXE)

### New format: channel-list blocks (EXE 0x80015780)
Cutscene and level-character animations use a third decoder next to Spike's per-frame (0x80014D70) and the monkeys'
keyed one (0x80014E34). Block: `u32 nranges, nranges x (u16 first, u16 last), u32 nch, nch x (u8 matrix, u8 parent
matrix, u8 kind, u8 0)`, then frames of nch u32 words; frame f at channel table + 4 * nch * (f + 1) (EXE: `lw (a1)`
times frame+1). Kind 1 = rotation word (Spike's packing, x4; RotMatrix 0x8002FCC0), kind 2 = translation word (same
packing, no scale; replaces the bone-table offset), kind 3 = scale word (x16, 4096 = 1.0; 0x80030E60). A bone with no
rotation channel gets the identity (0x8004637C); with no translation, its bone-table offset. Parent multiply
0x8002FF50. Level copies have an extra u32 0 before the range count. Every block found ends 4 bytes before the next
item of its entry (`test_anim_blocks_fit_his_hierarchy_and_end_at_next_item`). The channel list carries the parent of
every bone, so each block can be matched to a skeleton: `builder/jake.py ChanAnim.parents`.

### Jake's own animations (A)
All are cutscene acting; none is a gameplay move (strip renders `jake_own_anims_1/2/3.png`, 6 frames each):

| Block | Anims (frames) | What they look like (visual read, GUESS on meaning) |
|---|---|---|
| 38:0x4778 (19 ch: root rot+trans, 17 rot) | 54, 160, 36, 25, 55, 54, 54, 54, 106, 125 | 0 stand; 1 talk with arm gestures; 2 arms out, step; 3 shrug / arms out; 4 jumps and crouches forward (surprise); 5 stand, slight sway; 6 step forward with a kick-like stride; 7 stand, hand on hip; 8 point / reach out; 9 talk, arm out |
| 72:0x4FAC (19 ch) | 320, 250 | long talk scenes, hand gestures, lean back |
| 199:0x4A7A4 (54 ch: rot+trans+scale per bone) | 30 | standing idle, breathing |
| 247:0x328D4 (54 ch) | 30 | standing idle, breathing (same look as 199) |

Use for Spike's actions: none needed (Spike's 157 play directly). Possible extras (CHOICE, not vanilla): the two
30-frame idles as Jake's own idle, 38 #3 / #4 / #8 as taunts or emotes. Hair: in his own anims bone 16 swings
z = -410..-226 raw (x4 units) and bone 17 z = -89..70 (MEASURED over entry 38).

### Candidate B's animations
67:0x2534 (17 ch): 725 and 473 frames (cutscene). 294:0x1F538 (48 ch, boss variant rig): 10, 15, 12, 53, 4, 80, 54
frames: crouch, lunge, dive, kick, fall, sit (`candidates_own_anim_strips.png` row 3). In the levels 199/241/279/285 B
has no animation block of his own (the per-frame tables there belong to other characters).

### Other things found on the way
- The per-frame table at 199:0x2E298 that looks like Spike's format is a channel block (199:0x2E29C, 36 ch) for the
  18-bone 338-vertex figure (four copies in 199) and 203. Not Spike's.
- Every cutscene pair entry 69-73 holds Spike + one character + a 30-frame Spike anim + that character's anims.
- Entry 36 holds a "Stadium Attack" title texture (stage name; GUESS: Jake's race stage, entry 247 with the cars).
  CORRECTION (helper/race, docs/RACE.md): entry 247 is level 0x46 (Monkey Madness). Stadium Attack is level 0x13 (DAT
  287 / 425 / 288), on foot; its Jake (18 bones / 293 v / 310 f, 288:0x243EC) has candidate A's bones: Jake = A.

## 4. Voice and sounds (GAME DATA + MEASURED)

- Spike's voice is the common bank (DAT 10/11) ids 132-139 (NOTES "Sounds"). No Jake id in the common bank is known.
- Cutscene speech is XA audio in /STR (NOTES): not in the SE banks, not used.
- Level SE banks (bundles with "SShd") of the Jake levels: 191 (pieces 192-199), 229 (230-241), 245 (246-247),
  277 (278-285), 292 (293-294). SEs whose samples appear in no other level bank (MEASURED, sample hash compare over
  all 40 level banks): 191 g0 i3/6/7/8/9/11/12, 229 g0 i9-14/17/18, 245 g0 i0-6/9, 292 g0 i0-7. One sample is in two
  Jake banks and nowhere else: 229 g0 i17 = 245 g0 i4 (15,036 samples). Rendered with `builder/sounds.render` to
  `wt\jake-scratch\snd\b<bank>_g<g>_i<i>.wav` (31 files) for the user to listen to. Which of these is Jake's voice
  (if any) is unknown: they may be Specter machine / car / stage sounds (GUESS).
- Plan (CHOICE until the user picks): Jake uses Spike's sound effects (steps, jump, land, swing, gadgets) unchanged,
  and for voice either Spike's voice lines, or the user's picks from the candidates above mapped onto the same
  events (double jump 133, swing 134, catch 132, hurt 137, ...), or silence.

### Jake's jump grunt (helper/stadium-surf, s8 2026-12-13; EXE + GAME DATA + MEASURED)
- **SE id 177** = id table 0x800B2D08 entry (key 2, group 0, index 5): the LEVEL bank slot, index 5 (ids 172-197 =
  level g0 i0-25). EXE / GAME DATA.
- **Bank in the races = DAT 27**: for level 0x13 / 0x24 the play init loads DAT 27 to 0x80146000 (EXE 0x8005C874..
  0x8005C8A8: 0x800112E4(0x1B, 0x80146000), then 0x8001256C(0)); the race load lists have no sound bundle. DAT 27's SE
  bank has 6 SEs (ids 172-177); **27 g0 i5 = one note (key 33, vel 100, program 0), 0.39 s**. Its sample is in no other
  level bank (PCM hash compare over 89, 191, 229, 245, 277, 286, 289, 292, 310), so it is not the 229 i17 / 245 i4 pair
  above. GAME DATA. Render (not in git): `build\jake_voice\jake_jump_177_dat27_g0_i5.wav`.
- **Code (EXE, live RAM in the race)**: the monkey jump state 0x80035A80 (+0x78 = 4) -> jump arc 0x800364BC -> if
  0x800339EC() (true when the world G+0x122 is 3, 6 or 8, or the level G+0x126 is 0x46 = Monkey Madness) it queues
  3-D SE **177 then 17** (the common jump sound, (0, 1, 0)) at the monkey's position (0x80033744, a 16-slot queue,
  0x800E6780). Jake runs on the monkey code (racer slot 0 at 0x800E5500, +0x7A = 4; state +0x5E 3 = jump). Another
  PlaySe(177) (2-D) sits at 0x800891C0 in the world-hit-object code (not traced). In worlds 6 / 8 and level 0x46 id 177
  is that level's own g0 i5 (245 g0 i5 rendered beside it for comparison, `b245_g0_i5.wav`; GUESS: Jake or Specter
  levels).
- **MEASURED** (research copy, Stadium Attack, Spike teleported next to Jake every poll so the 3-D sound is in range,
  id-table handle method of NOTES "Sounds"): every Jake jump (13 of 13 entries into state 3) played 177 + 17 together,
  landing 19, water entry 114 (Jake swims, state 11), a slope slip 43. No other id at jumps: **every jump, no
  double-jump variant** (Jake showed no second jump). At the goal (Jake won) ids 172 and 173 played a few s apart
  (GUESS: his win cheer / taunt = 27 g0 i0 / i1). Caveat: the research copy reached the race by a RAM level request
  that does not load DAT 27, so what sounded there was the Time Station bank's i5; the ids and the code are measured,
  the bank is EXE.
- Port (helper/jakegrunt, 2026-12-13): `builder/soundexport.py` LEVEL_SOUNDS exports 27 g0 i5 as `jake_voice_jump`
  (`sound/spikegmod/jake/voice_jump.wav`, raw sample bit exact, 16042 Hz, 6216 samples = 0.39 s, vanilla volume law
  0.5532; the export checks the EXE id table says 177 = (2, 0, 5)). `core/sound_logic.lua` CHARACTER_SOUNDS + the hook
  in `sound_events` M.Play: a Jake player's `spike_voice_double_jump` (133, anim event of double_jump_start) plays
  `jake_voice_jump` instead (user 2026-12-13: DOUBLE JUMP only, NOT VANILLA timing). Spike's jump sound 17 is not on
  the double jump in our port (only jump_start has it), so the grunt plays alone there; single jumps, Spike and every
  other voice unchanged. Not built -> Spike's line.

## 5. Plan for playable Jake (candidate A)

### Builder (about half a day, with tests)
1. `apeexport.CHARACTERS['jake']`: mesh = JAKE (72:0x29D0) with textures [5, 9, 68]; animation sets = Spike's
   (all 16 sets, same offsets) through a Model whose bones are Jake's 18. Angles for bones 16/17: CHOICE, the
   constant from `jake.hair_angles` (his own frame 0), or a `$jigglebone` on bones 16/17 in the QC (CHOICE, not
   vanilla; GMod supports it).
2. Bone names: export Jake's nodes as `spike_b00 .. spike_b17` (CHOICE). Then every `LookupBone("spike_bNN")` in
   the Lua (hand spike_b14/b15, hips spike_b00, shadow copies, water net, hoop, punch, slingback, radar) works
   unchanged, and all sequence names (idle, run, club_swing_1, ...) are identical, so anim_pick, sound events by
   sequence and the gestures need no change. `apeexport.nodes(m, who)` takes the prefix: pass 'spike'.
3. Materials: `jake_*` names (colour atlas + one face texture page 0x2A / CLUT 0x3C2B). Not in `EYES`, so no
   SpikeEyes proxy (no blink frames on disc). decal_offsets already moves faces 0-2 out (verified on Jake: groups
   [0,292], [1,293], [2,294]).
4. QC/model: `models/spikegmod/jake.mdl`, same $scale (0.25), same $surfaceprop; verify with verify_char (needs an
   18-bone path through Spike's frames) and a studiomdl compile with tools\studiomdl; add jake to builder tests.
5. Optional: his own 30-frame idle (199:0x4A7A4) and a few cutscene anims as extra sequences (`jake_idle_own`, ...),
   decoded with `jake.ChanAnim`.

### Lua (about 2-3 hours, minimal changes; NOT done in this job)
Every gameplay file asks `SpikeGmod.IsSpike(ply)` (60+ call sites: movement, camera, input, gadgets, health, death,
doors, rumble, shadow, shadow_proxy, sound_events, waternet, rccar, pickups, ammo). Generalise there, not at the call
sites: "IsSpike" then means "is a Spike-type character (Spike or Jake)".

| Place | Today | Change |
|---|---|---|
| `lua/spikegmod/shared.lua` MODELS / ORDER / HasContent | `spike` model, every model required | add `jake = "models/spikegmod/jake.mdl"`; keep it OUT of ORDER (optional content), or a separate `SpikeGmod.CHARACTERS = {spike = ..., jake = ...}` so a build without Jake still registers Spike |
| `lua/spikegmod/player.lua:5` IsSpike | `GetModel() == MODELS.spike` | lookup in a set of character models; add `SpikeGmod.CharacterOf(ply)` -> "spike" / "jake" / nil |
| `player.lua:15-16` registration | Spike only | also `player_manager.AddValidModel("Jake (Ape Escape)", MODELS.jake)` + `PlayerOptionsModel`, when the file exists |
| `player.lua` hull / view (SPIKE table) | GUESS 50 tall | same for Jake (model +4 % from the hair only) |
| `eyes.lua` / `core/eyes.lua` | SpikeEyes proxy in Spike's VMT | nothing: Jake's VMT has no proxy |
| `shadow_proxy.lua` body copy | copies `ply:GetModel()`, bone spike_b00 / spike_b14 | nothing (same bone names) |
| `gadget_draw.lua` SPIKE_HAND = spike_b14, `waternet.lua` b14/b15, `hoop` / `punch` spike_b00, `slingback` b15 | bone names | nothing (same bone names) |
| `sound_events.lua` / `core/sound_logic.lua` / `core/monkey_attack.lua` voice names `spike_voice_*` | Spike voice | one hook in `sound_events` M.Play: if the emitter is Jake and a `jake_voice_*` sound exists, play that instead (CHOICE; default = Spike's voice) |
| `sound_data.lua` anim events (generated) | keyed by sequence name | nothing (same sequence names) |
| `death.lua` corpse | `ply:GetModel()` | nothing |
| HUD (hud.lua, another helper's file) | Spike HUD | if it draws a Spike face / name: per character later (not checked here, file is being edited by helper/gadgethud) |
| Lua tests | IsSpike stubs | add Jake-model cases to the IsSpike / CharacterOf tests |

## 6. If the user wants candidate B (helmet boy) instead
Export B's mesh re-skinned to Spike's order (`SPIKE_TO_HELMET`) with B's own bone offsets as the skeleton, and play
Spike's animations through it (renders: `helmet_plays_spike_anims_remapped.png`, clean). Extra work: a root height
fix (+6.9 PSX in idle, MEASURED; a per-character root offset or a QC `$origin`), 100 textured faces from entry 66
(4 CLUTs), 6 face plate groups. Lua side as in section 5. About one day for the builder part.

## 7. Preview renders (wt/jake-scratch, scratch only)
- `jake_model_views.png`: Spike and Jake (A) front / side / back, same scale, Spike's idle frame 0.
- `skeleton_overlay.png`: Spike's skeleton and Jake's on the same pose and scale (bones 0-15 coincide; 16/17 hair).
- `jake_own_anims_1.png`, `_2.png`, `_3.png`: his 14 own animations (entries 38, 72, 199, 247).
- `jake_plays_spike_anims.png`: Spike vs Jake in idle, walk, run, jump_start, crawl, swim, climb, death.
- `jake_gadget_anims.png`: club_swing_1, net_swing, sling_aim on both.
- `jake_faces.png`, `jake_eye_pages.png`, `jake_face_tex.png`: face plates and their texture pages.
- `helmet_model.png`, `helmet_level_copies.png`, `helmet_plays_spike_anims_remapped.png`,
  `helmet_vs_spike_labels_swapped.png` (its "front"/"side" labels are swapped): candidate B.
- `candidates_own_anim_strips.png`: A (72), B (67), B boss (294), orange-pigtail girl (71/70), own anims.
- `other_models_in_jake_levels.png`: the race car (247) and Specter machines (199, 294), 279's 6-bone object.
- `snd\*.wav`: SEs unique to the Jake level banks.
Scripts (scratch, need numpy + Pillow): rr.py (renderer), scan.py / scanchan.py (model and anim scans), blue.py
(Jake renders), onspike.py / variants.py (B), snd.py (sound banks).

## GUESS list
- Which character is Jake (A chosen, B possible). Stage names / meaning of entries 199, 241, 247, 294.
- Meaning of Jake's 14 cutscene anims (visual read). Scale-after-rotation order for kind-3 channels (all scales seen
  are 1.0, so it does not matter for these files).
- No Jake voice identified; the 31 candidate SEs are unlabelled.
- Eye frames in 198/240 are mouth frames (no blink); whether the game animates them outside cutscenes.

## 8. Built (helper/jake, part 2, 2026-12-10)
User decisions: Jake = candidate A (72:0x29D0), Spike's voice, hair tail in a FIXED pose (no jigglebone).
- Builder: `apeexport.CHARACTERS['jake']` = Spike's config + `mesh=(72, 0x29D0)`, `tex=[68]`. `RigOn` drives Jake's
  18-bone mesh with each of Spike's 16 sets (bones 16/17 = `jake.hair_angles`, his entry 38 frame 0). `BONE_PREFIX`
  names his bones `spike_b00..spike_b17`; `NAMES['jake'] = NAMES['spike']` (same 158 sequences, same loops).
  Materials `jake_colours`, `jake_p002a_c3c2b` (no SpikeEyes proxy). builder/build.py builds it with the others.
  verify_char: 157 anims, 3600 frames, worst vertex error 0.00006 units (Spike: same). studiomdl (tools\studiomdl):
  jake.mdl, 18 bones spike_b00..b17, 158 sequences, 1031 .vvd vertices, faces +X, hands on the right sides
  (test_compile.test_compile_jake). Full dev build into scratch: models + VMTs present.
- Lua: `shared.lua` MODELS.jake (NOT in ORDER: optional content), `SpikeGmod.CHARACTERS`, `CHARACTER_NAMES`,
  `CharacterOfModel`; `player.lua` `SpikeGmod.CharacterOf(ply)` and `IsSpike` = "is a Spike-type character" (Spike
  or Jake); the picker lists "Jake (Ape Escape)" only when jake.mdl exists. Everything else follows from IsSpike and
  the shared bone / sequence names: movement, camera, gadgets (hand spike_b14), catch.lua HitBody / HitTarget
  (Spike posture body), health, death corpse (copies the player's model), shadow + shadow_proxy body copy (copies the
  player's model), sounds (Spike's names, so Spike's voice: user decision).
- HUD (hud.lua, checked): no Spike face or portrait. The lives row uses the 'shirt' sprite (vanilla life icon,
  entry 9 page 0x0F CLUT 0x3AFF, Spike's shirt; EXE 0x8005F5FC). No Jake sprite exists on the disc: kept for Jake
  too (CHOICE). Catch counters and kill feed use player names: unchanged.
- Tests: tests/lua/test_jake.lua (CharacterOf / IsSpike for both models, registration only when built, optional
  content, start gadgets, hand bone / shadow plan / hit target for Jake, Spike's voice); builder test_jake (export:
  same sequences, bone names, materials, face plates lifted) and test_compile_jake. Test plan step `jake` (bot A as
  Jake: model, Spike-type, hull/view, hand bone, walk/run seqs, club swing, shots front / run / club, shadow body copy
  is jake.mdl + rtt checks, then back to Spike). Not run: GMod was not touched.
- Preview of the compiled model: `wt\jake-scratch\compiled_jake_moves.png` (the .vvd vertices match the compiled SMD
  within 0.00004; posed with the exported idle, run, jump_start, jump, club_swing_1, net_swing, crawl, swim).
