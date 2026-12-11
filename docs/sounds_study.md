# Sounds study: vanilla Ape Escape -> Garry's Mod (research + prototype decoder)

Branch helper/soundsstudy. Decoder prototype: `builder/sounds.py` (tests `builder/tests/test_sounds.py`).
Evidence and addresses: research/NOTES.md, section "Sounds (vanilla)". Origin tags: EXE, GAME DATA, MEASURED,
PUBLIC INFO, GUESS. No game audio is in git; decoded WAVs only went to ``.

## 1. Format in plain words
- Sound effects are not WAV files on the disc. They are **sound banks**: a small header ("SShd") that lists
  instruments ("programs", each a set of "tones" = one sample + root key + fine tune + envelope + volume + pan) and a
  **body** of raw PS1 SPU ADPCM samples. Each sound effect is a **tiny MIDI-like script** in the header (key on note X
  with program P, wait, slide the pitch, key off...). One game "sound id" = one script.
- **Common bank** (Spike, gadgets, monkeys, menus, pickups...): header = DAT entry 11, body = DAT entry 10
  (260 KB, 99 samples). 172 scripts in 8 groups, 6 programs of up to 64 tones. Loaded in every level (bank slot 1).
- **Level bundles** (about 45 DAT entries, e.g. 89 = Fossil Field): 5 blocks = music bank header, level SE bank
  header, SSsq music sequence, music body, level SE body. Level SEs are ambient/level objects (Fossil Field has 2).
- **Music** is sequenced (SSsq + the level's music bank), not streamed. **XA audio** exists only in /STR/*.STR
  (tutorial/gadget-get voice-overs) and /DEMO/*.STR (FMV). Neither is needed for Spike/monkeys (lower priority).
- Pitch: the SPU plays a sample at 44100 Hz * 2^((note - root)/12 + fine/192) (EXE 0x8009E594 and its table).
  So every sample has an exact native playback rate, which we know from the data (e.g. Spike's footstep 9001 Hz).
- Proof: re-encoding every decoded ADPCM block of the common bank with its own filter/shift gives the disc bytes
  back (50,206/50,206 blocks); all 588 SE scripts on the disc parse and end exactly at the next one; every tone
  address lands on a sample start; in the research copy the driver's voice table showed the notes the decoder
  predicts (footstep note 73, club swing 62 + voice 38, monkey chatter 56).

## 2. Inventory (common bank ids; WAV previews in the scratch dir, see the end)
| id | what | evidence |
|---|---|---|
| 17 | Spike jump (anims 8 and 11, frame 0) | GAME DATA anim events + MEASURED |
| 19 | Spike landing | MEASURED (after every jump) |
| 133 | Spike voice on double jump (anim 53) | GAME DATA (voice 3) + MEASURED |
| 49 / 50 | footsteps, run anims 5 and 7, frames 4 / 9 | GAME DATA + MEASURED |
| 135 | Spike voice on anim 15 (unnamed anim; what anim 15 is: GUESS) | GAME DATA only |
| 95 | knockback/bump hit: contact handlers set anim 43 or 29 and play 95 (EXE 0x800677C8, 0x80067914) | EXE + earlier MEASURED context |
| 136 | Spike voice on bump anims 27/28 (EXE 0x80067640/58); in game modes 5/6 replaces 137 on hazard hits | EXE |
| 137 | Spike hurt voice: fall damage, hazard floor, knockback anim 29 | MEASURED (fall damage) + EXE |
| 138 | Spike voice on an instant-kill hit (attack strength 0: Damage(5), anim 45, EXE 0x800625F4) | EXE |
| 139 | Spike voice on knockback anim 43 (EXE 0x80067060) and hit anims (0x8006C2E8) | EXE |
| 67 | Spike hurt hit (fall damage, with 137; anim 75; HP -1). Also on death: death = 67 + 137 only | MEASURED (HP 5->4 and 1->0) |
| 66 | hazard floor hit (surface type 0x0A: Damage(1), anim 75, + 137); also landing in anim 69 | EXE |
| 18 | soft landing (fall speed +0x34 <= 0x20; normal landing 19) | EXE |
| 52 / 51 / 53 | hit by an attack of strength 1 / 2 / 3 (Damage(1)) (EXE 0x80062508...) | EXE |
| 74 | surface type 0x06 contact (anim 47) | EXE; meaning GUESS |
| 91 | knockback variant (EXE 0x800676CC) | EXE; meaning GUESS |
| 35 | countdown tick before Damage(5) (EXE 0x80061480; air/timer GUESS) | EXE |
| 122 | pickup, generic: cookie (Heal 1), energy chip, big chip (+5), kinds 6/7 | EXE (Pickup 0x80078A18) |
| 13 | 1-up (extra life), also every 100th energy chip | EXE |
| 14 | Specter coin (counter G+0x16A, max 60) | EXE |
| 82 / 83 / 84 | monkey alert voice by monkey type (pickA 0x800356C0) | EXE + MEASURED (83) |
| 85 / 86 / 87 | second monkey voice by type (pickB 0x80035750); 86 = Fossil Field monkeys' one | EXE + MEASURED (86) |
| 72, 75, 100, 114, 120, 121, 39, 43, 177 | other monkey AI sounds (sites listed in NOTES.md) | EXE; meanings GUESS |
| 36 | switch gadget (from one gadget to another; first take-out silent) | MEASURED |
| 20 | Stun Club swing (club anim e8_1 idx 5 frame 0; idx 3/4 frame 2; main anim 52 frame 5) | GAME DATA + MEASURED |
| 134 | Spike voice with the club swing (idx 5 frame 0) | GAME DATA + MEASURED |
| 132 | Spike voice (club idx 3/4; also heard at a capture) | GAME DATA + MEASURED |
| 78 | club hits a monkey (stun), 3D (EXE 0x80035CB0/DA4/E38 via 0x80087A20) | MEASURED x2 + EXE |
| 71 | monkey cry when stunned | MEASURED x2 (with 78) |
| 26 | Monkey Net swing (net anim e8_2 idx 0 frame 5; main anim 52 frame 5) | GAME DATA + MEASURED |
| 86 | heard right after the net hits a monkey; also once near idle monkeys | MEASURED; meaning GUESS |
| 54-60, 82 | capture sequence (flash/beam): 54+55 at the catch, then 56, 57, 58+59+60 over ~1 s (EXE 0x8006C6D4) | MEASURED + EXE |
| 83 | monkey alert (monkey anim 6) | MEASURED x4 |
| 73 | monkey flee cry (around anims 2/7) | MEASURED, several |
| 68, 69 | monkey chatter while fleeing | MEASURED, several |
| 70 | monkey laugh (idle anim 21) | MEASURED, many |
| 15 | skid stop: 3 dust particles + 15 (EXE 0x800717B4) | EXE + MEASURED context |
| 97 | world object family (Play3D at the object, EXE 0x800532E0 when obj+0x80 = 2); which object: GUESS | EXE |
- Group layout (GAME DATA + the above): group 5 (ids 132-139) = Spike's 8 voice clips (all 13006 Hz);
  group 2 (68-94) holds the monkey voices; groups 0/1 menus, Spike movement, gadget sounds.
- Death: no own SE: 67 + 137 then anims 75 -> 34 -> 35, respawn ~6.7 s later (MEASURED, HP 1 + fall). A music
  jingle was not checked (GUESS). Pickups were not triggered in game (EXE only); their sounds were played in the
  research copy by id and compared (section 5).
- Not found yet: other gadgets (not in the Fossil Field kit).

## 3. Triggers (when the game plays them)
- **Spike and gadgets are animation-driven** (EXE 0x80064454): per-animation event lists in DAT entry 8
  (Spike 0x279D0, club 0x291BC, net 0x2A14C): (anim, frame, 1, id) plays id when that frame starts;
  (anim, frame, 8, n) plays Spike voice n (table 0x800A5BA0). `builder/sounds.anim_sound_events()` reads them.
  So in GMod: fire the sound when the vanilla animation reaches that frame (30 fps frames).
- **No random pitch or volume variation**: every game-side wrapper passes pitch 0x1000 and fixed volume (EXE
  0x800877F8, 0x800878E0, 0x80087A20, 0x800882C4). Spike's sounds are 2D (centre, full volume).
- **3D sounds** (0x80087A20 -> 0x80087C8C): listener = Spike's position (RAM 0x800BF688 equals Spike +0x24,
  MEASURED). Distance d (3D): gain 1 up to 2048 PSX units, then linear to 0 at 8192 (0x2000); beyond: not played.
  Pan: from the camera's view direction; the far ear is scaled by (1 - |sin|), so a sound fully to the side is
  one-ear only. GMod units = PSX x 0.25: full volume within 512 u, silent at 2048 u.
- Sustained sounds (looped samples, no key-off in the script; ids 29, 30, 37, 38, 44, 45, 47, 61, ...) are started
  with 0x800878E0 and stopped by the game. Not Spike/club/net sounds in Fossil Field.
- Monkey sounds (EXE, found): the monkey AI state byte obj+0x78 (67 states, jump table 0x800A4AB0) runs handlers
  that call QueueSe3D(id, delay frames) EXE 0x80033744: a 16-entry queue at RAM 0x800E6780 (id, delay, position
  from obj +0x24/28/2C), flushed each frame (0x800337C4 from 0x80042F98) into the 3D path 0x80087A20. So monkey
  sounds ARE 3D, at the monkey. The voice depends on the monkey type (u16 param in table *(0x800B4CF0) + 0x88 *
  obj[0x7C]): pickA 0x40/0xC0 -> 82, 0x00/0x140 -> 84, else 83; pickB -> 85/87/86. Fossil Field: 3 monkeys type
  0x80 (83/86), one 0xC0 (82/85). State entries: hop (state 4) 68 at +3 frames then 69 at the anim end; state 23
  -> 70 (+30 frames); stunned (club) 71 + 78; state 49 -> 71; state 61 -> 43. Full site list in NOTES.md.
  In GMod: play the sound on the monkey entity on the same AI state change, with the same frame delay.

## 4. GMod plan (proposal)
1. Builder step `sounds` (later, not wired now): open the disc, `common_bank()`, `load_pitch_table(exe)`.
2. Export per **sound id** used by the addon:
   - single-tone scripts with no slides (most of the list above): the raw decoded sample, 16-bit mono, **at its exact
     native rate** (`sample_wav`, bit-exact, no resampling). Looped samples get a WAV `cue ` chunk (Source loops
     from the first cue point).
   - multi-tone or sliding scripts (e.g. 2, 13, 54, 78 cc slides, capture beam): render at 44100 Hz stereo with
     `render_se` (mix, ADSR, pitch slides). Volume/pan slides and cc 01/02 in the renderer are GUESS.
   File layout in the addon: `sound/spikegmod/<group>/<name>.wav`, e.g. `spike/jump.wav`, `spike/step_a.wav`,
   `spike/voice_swing.wav`, `club/swing.wav`, `club/hit.wav`, `net/swing.wav`, `monkey/alert.wav`,
   `monkey/flee_cry.wav`, `monkey/chatter_1.wav`, `monkey/laugh.wav`, `monkey/stunned.wav`, `capture/beam_1..7.wav`.
   Plus `sound/spikegmod/manifest.json` (id, source tones, rate, loop) for tests. All built from the player's disc.
3. Lua: one `sound.Add` per name. Spike/club/net: `CHAN_BODY` (steps), `CHAN_VOICE` (Spike voice), `CHAN_WEAPON`
   (swings, hit), pitch 100 fixed (vanilla has no variation), volume 1.0. Played from the vanilla animation event
   frames (a shared Lua table generated from `anim_sound_events`, not hand-typed).
   Other players hear them in 3D: level 75 dB (GUESS; tune so 512 u full / 2048 u ~silent).
4. Monkeys: `EmitSound` on the monkey entity, channel CHAN_VOICE, triggered on the AI state changes measured above
   (alert -> 83, flee -> 73 then 68/69, idle laugh anim -> 70, stunned -> 71). Vanilla falloff is linear 512..2048 u
   from Spike; Source's falloff curve is not linear, so either pick a soundlevel that fits (GUESS ~70 dB) or do it
   exactly: emit with SNDLVL_NONE on the client and set volume ourselves from the vanilla formula (proposal: exact).
5. What stays GUESS: soundlevels/channels, cc 01/02 LFO depth, cc 0A pan slide (not seen in a capture), what
   object plays 97, what anim 15 (voice 135) is.

## 5. Renderer vs the game (MEASURED, helper/soundsresearch)
Method: the research copy (debug server) plays one id at a time (written into Spike's jump anim event), music and
the level ambient loops silenced, reverb sends cleared, `spu_hq = false` (canonical SPU mix; the HQ shadow mix adds
auto-gain). SPU register writes (audio_events) and the SPU output (audio_wav tap 0) are compared with the renderer.
- Registers: pitch at key-on, ADSR, key-on/off times, script timing match the builder exactly.
- Volume register = ((99 * progvol * velcurve[vel] * tonevol) >> 14) * PAN[pan >> 2][side] >> 7, PAN = EXE table
  0x800B4190 ((128,0) ... (120,120) centre ... (0,128), linear law). 56/56 key-ons exact. 99 = channel 100 x 127/128
  master (origin GUESS, value MEASURED). The builder uses equal-power pan: same centre level, +2.5 dB at the sides.
- cc 41 pitch slide: per driver tick (60 Hz), slide16 = trunc(target * 16 * (k + 1) / (dur * 4 * 10)), k = tick
  from the cc. Exact (235 of 237 writes). The builder's per-sample continuous slide is close, not exact.
- cc 07 is a VELOCITY slide (from the key-on velocity to the target), per tick, 16.16 fixed point:
  vel_k = (vel0 * 65536 + ((tgt - vel0) * 65536 // N) * k) >> 16, N = dur * 4; exact on falling slides (ids 78,
  43); rising/partial slides (39, 80, 138) within a few % (exact rule GUESS). The builder slides the total volume
  toward tgt/127 instead: wrong for every cc 07 sound (e.g. 78 should reach 0 after 1.2 s).
- cc 01/02 = pitch LFO: cc 02 starts it; MEASURED shape on ids 64/120: square, period 7 ticks (4 high, 3 low);
  64 (no cc 01): +-12 semitones; 120 (cc 01 depth 30): 0 / +2.81 semitones; 93 (cc 01 after cc 02): no change.
  Depth rule: GUESS (bank +0x18 LFO tables not decoded).
- Reverb: tone byte 15 bit 7 = reverb send (50 of 53 tones agree; Spike voices dry). In game Fossil Field has
  reverb on. The builder ignores it (dry): fine for GMod (Source adds its own room DSP).
- Interpolation: the SPU uses 4-tap Gaussian interpolation; the builder uses nearest sample. Effect: bright
  sounds render too loud (peak +4..+7 dB: 83, 86, 14, 57, 97) and harsh.
- Scratch prototype `exact.py` (Gaussian + Beetle ADSR + driver volume/pan + per-tick slides): 25 of 39 ids now
  match the game at peak +-0.1 dB and waveform correlation >= 0.99 (same ids, builder: peak +0.1..+6.8 dB, corr 0.76-1.00; table: scratch cmp_final.txt).
  Still off: loop/LFO ids 12, 9, 39, 80, 64, 120 (up to -11 dB, looped samples; cause not found), 22/93 (long
  loops, ok in wave but tail env differs), 13 (two-tone, -1.1 dB), 71 (capture timing). Ids 15/46/49/26 have
  extra game sound after ~0.3 s in the capture (other trigger in the test, not the SE).
- Proposed builder/sounds.py fixes (for whoever owns it; not done here):
  1. Gaussian interpolation (table = psx-spx / Beetle 512 entries; 4 taps on the last 4 decoded samples, index =
     (phase >> 4) & 0xFF, 12-bit phase, pitch capped at 0x4000).
  2. Volume: per tone `((99*pv*vel*tv)>>14) * PAN[pan>>2][side] >> 7`, then sample * env >> 15 * (vol << 1) >> 15,
     main volume 0x3F80; read PAN from EXE 0x800B4190 (66 bytes) instead of equal-power.
  3. Run script events and slides on the 60 Hz driver tick (735 samples), not per sample.
  4. cc 07 = velocity slide as above (not total volume); cc 0A same scheme on pan (GUESS until seen).
  5. cc 41 per tick with the trunc formula above.
  6. cc 01/02: at least the square 7-tick LFO for ids 64/120 (GUESS depth), or export those ids from a capture-free
     render and accept the difference.
  7. ADSR: step per sample like Beetle (`exact.py: Env`), incl. the exponential attack slow-down above 0x6000.
  8. Optional: write the reverb flag into the manifest.

## WAVs to listen to (scratch, not in git)
Game vs exact-renderer pairs: `listen\` (`<name>_id<N>_GAME.wav` = the
research copy's dry output, `_EXACT.wav` = exact.py), e.g. spike_hurt_fall_hit_id67, spike_voice_hurt_id137,
pickup_1up_id13, pickup_specter_coin_id14, pickup_generic_cookie_chip_id122, monkey_voice_pickB_typeA_id86.
All dry captures: `...\soundsresearch-scratch\cap\id<N>.wav` (+ .json registers); with reverb: `cap_wet\`.
Earlier set:
`named\` (34 files, e.g. spike_jump_id17.wav, spike_step_a_id49.wav,
club_swing_id20.wav, club_hit_stun_id78.wav, net_swing_id26.wav, monkey_alert_id83.wav, monkey_laugh_idle_id70.wav).
All 172 rendered: `...\soundsstudy-scratch\wav\se_*.wav`; raw samples `raw_*.wav`. Recreate: `renderall.py` there.

## 5. Wired (helper/soundswire, 2026-12-09)
- Builder: `builder/soundexport.py` (ONE table `SOUNDS`: name -> id; a mislabel is a one-line id fix), called from
  build.py (`export_sounds`; a decode failure warns and builds without sounds). Writes `sound/spikegmod/<group>/*.wav`,
  `sound/spikegmod/manifest.json`, `lua/spikegmod/sound_data.lua` (registry + anim events keyed by sequence name).
  Raw (one key/tone, no slide, no key-off): native rate, bit-exact; footsteps 49/50 get their slow SPU attack multiplied
  in (envelope not flat). Rendered: 54-60, 78, 82, 83. Global level MASTER 0.5 (GUESS, avoids clipping the capture mix).
- Addon: `core/sound_logic.lua` (pure: fade, pan, frame events, monkey triggers, capture timing) and
  `sound_events.lua` (client playback; server forwards monkey stun/catch via hooks `SpikeMonkeyStunned` /
  `SpikeMonkeyCaught` fired in `entities/spike_monkey.lua`). Playback backend `spike_sound_backend bass` (default:
  sound.PlayFile, our volume and pan) or `source` (EmitSound level 0). `spike_sound 0` = off.
- Capture timing (EXE 0x8006C6D4): countdown 30 -> 54+55; 18 -> 56; 14 -> 57; 1 -> 58+59+60 (0, 0.4, 0.533, 0.967 s
  if one call per 30 Hz tick: GUESS). 82 is PlaySe 2D at 0x8004BCA4.
- Both event lists are walked: Spike's main list always, the held gadget's list as well (EXE 0x80063508 / 0x80063528).
- GUESS in the wiring: monkey chatter cadence (68/69 alternate on each flee/flee_2 start after the cry), landing needs
  >= 0.1 s in the air, one instance per (entity, sound), pan uses the horizontal plane, 3D gain computed once at start.

## 6. Renderer = game (helper/soundfix, 2026-12-09)
- `builder/sounds.render()` now follows section 5: 60 Hz driver tick (735 samples), driver volume law with the EXE pan
  table 0x800B4190 (read with the pitch table), main volume 0x3F80, Gaussian 4-tap interpolation (public table),
  per-sample SPU ADSR (`sounds.Env`), cc 07 velocity slide, cc 41 per-tick pitch, cc 02/01 square LFO (depth GUESS),
  cc 0A pan slide (GUESS), dry. Looped sample loops are re-decoded with the decoder history of the previous pass.
  Output = the game's SPU output level, so the export has no MASTER/CENTRE factor and no normalisation (a render
  cannot pass the 16-bit mix limit x main volume, `sounds.OUT_CEILING` = 0.992).
- Raw exports stay bit-exact; their playback volume = `output_gain(driver_volume(...))` (all exported tones are centre).
- Check: `builder/tests/test_sounds_vs_game.py` (needs SPIKE_DISC + the research captures; table with
  `python -m builder.tests.test_sounds_vs_game`): 25 ids at peak within 0.12 dB (54: -0.12, same in exact.py), waveform
  corr >= 0.99, lag 0. Before (old builder, cmp_final.txt): peak +0.1..+6.8 dB, corr 0.76-1.00.
- The "unmatched" 9, 12, 39, 80, 120: the CAPTURES are contaminated. They are -7..-10 dB loud before the key-on: a looped
  sound of an earlier capture (22/93/80/120 have no key-off) still plays (SPU voice 11 gets LFO pitch writes, voice 18
  volume slides, with no key-on in the window). The renderer's registers for them are exact. Recapture each after a
  level reload (or key off every SE voice first) to check them. 64: ambient at -24 dB before the key-on.
- Other open: 13 (-1.1 dB: a 3D sound at SPU 0x1010 keys on with it in the capture, L/R +2 dB); 66 (+0.6 dB: the game's
  cc 41 slide on note 40 reaches +12 semitones in 9 ticks, not 12, overshoots to ~+17.6 and comes back; not modelled,
  cause unknown); 80 also has a script loop (cc 60, jump to byte 6 with running status) that the renderer ignores.
- Wired: Spike hurt/death (server hook PostEntityTakeDamage / PlayerDeath -> net -> client): fall = 67 + 137 (vanilla),
  burn/acid/shock/poison/radiation/drown/nerve gas/paralyse = 66 + 137 (CHOICE: vanilla damaging floor), other damage =
  52/51/53 by amount (< 20, < 40, else) + 139 (CHOICE), one per 60 frames (2 s, EXE invulnerability); death = 67 + 137.
  Landing 18 vs 19 by the fall speed of the last airborne tick (<= 240 u/s = 0x20 PSX/frame x 0.25 x 30: unit GUESS).
  Monkey voice by type: alert = pickA, catch = pickB at the monkey (86 MEASURED at a net hit). Types: Fossil Field
  records (disc entry 91 0xD1E0: u16 last index + 0x88-byte records, param +0, name +0x6E: Noonan, Jorjy, Nati 0x80,
  Shaq 0xC0); our monkeys use that 3:1 mix by entity index (CHOICE; snow/suit levels' records not located: GUESS).
  Exported, no trigger: 15 skid (caller of 0x800717B4 not traced), pickups 122/13/14.
