# Music (helper/music)

Ape Escape's own music in Garry's Mod, in Sandbox and in Monkey Hunt. Each player picks what he hears (a song,
Shuffle or Off) and its volume; only he hears it. **Default: Off** (user). Not a vanilla feature: the game plays one
song per level or menu; the songs themselves are vanilla, rendered from the player's own disc at build time.

Tags: EXE = read in the disassembly, GAME DATA = read from the disc, MEASURED = measured, GUESS = not checked,
CHOICE = our decision.

## 1. How the game stores and plays its music (static study)
- The disc has one data track: no CD audio. Level and menu music is **sequenced** (GAME DATA): each level's sound
  bundle (5 blocks, `builder/sounds.bundle_blocks`) holds a music bank (SShd header + SPU ADPCM body) and a song
  (`SSsq`, block 2). The FMV movies (`/DEMO/*.STR`) carry XA ADPCM audio (stereo 37.8 kHz, one channel per movie);
  `/STR/*.STR` are multi-channel XA voice clips (18.9 kHz: STEXP, TALK, LAB, WEPGET; GOV1/2 = 8 channels at 37.8 kHz).
- Song block (GAME DATA, all 40 parse to their last byte): u8 sequence volume (100), u8 0, u16 ppq (480), u16 tempo
  (BPM), 6 zero bytes, `SSsq`, 16 channel records of 16 bytes (+2 program, +3 volume, +4 pan, +0xC LFO rate), then
  at 0x110 a MIDI-like stream. Running status survives FF metas. `Ex` pitch bend has ONE data byte. `FF 51` tempo
  has 2 bytes (BPM, low byte first). `FF 2F` ends.
- Driver (EXE): event dispatcher 0x8009BB58 (8x off, 9x on, Bx cc, Cx program, Ex bend 0x800A0050, FF metas
  0x8009EAAC / 0x8009EB84). cc table 0x800A68C0: cc 1 LFO depth 0x8009EC48, cc 2 LFO rate 0x8009EE28,
  cc 6 data entry 0x8009FF38, cc 7 volume, cc 10 pan, cc 64 sustain, cc 98/99 NRPN. NRPN 20 = loop start, data entry =
  loop count (127 = forever), NRPN 30 = loop end (0x8009FF38). NRPN 4..12 would edit a tone's ADSR (0x8009FB08); no
  song uses them.
- Timing (EXE 0x800A01BC): delta frames = delta x 3600 / (tempo x ppq) at the 60 Hz driver tick, remainder carried:
  every event lands on a 735-sample frame of the 44.1 kHz SPU output. Songs with tempo changes: entries 29, 76, 78,
  157, 160, 248.
- Volume (EXE 0x8009E6B4, the SE law of docs/sounds_study.md): `((chan x progvol x velcurve[vel] x tonevol) >> 14)
  x PAN >> 7`, chan = channel volume x sequence volume >> 7 (0x800A2428). The game sets the sequence volume to its
  music volume, default **75** of 127 (0x80086428; SE 127). Pan = combine(combine(tone, program), channel) through
  the table 0x800B3D90 (0x8009E784).
- Tone choice (EXE 0x8009C77C, range test 0x8009E534): program head byte 0 = 0xFF -> tone[note - head[6]];
  bit 0x80 set -> every tone whose lo..hi (inclusive) holds the note (layers); otherwise only the FIRST such tone.
- Pitch (EXE 0x8009E594, `sounds.driver_pitch`): table 0x800B38D0 index = semitone x 16 + 0xD0 + fine (1/16
  semitone, tone +3) + ((range x (bend - 0x40)) >> 2), octaves by shift; 0x1000 = 44.1 kHz. Key-on (0x8009CBD8):
  root tone +2, channel bend, range = program head[4] if tone flag 0x10 else tone +0xD. A bend event (0x800A0050)
  re-pitches the channel's sounding voices with range tone +0xD. A program change (0x8009EBD0) resets the channel
  bend to 0x40 for later notes. No transpose anywhere.
- LFO (EXE 0x8009CE18), per voice: switched on at key-on only if the tone has flag 0x20 and the channel depth is not 0
  (0x8009CAEC, wave = tone +0xE, or program head[5] with flag 0x40); a cc 1 (0x8009EC48) switches it on for the
  channel's sounding voices with the new depth, any tone. Per tick phase += rate (channel record +0xC = 16; cc 2,
  0x8009EE28, rate = 240 / (60 - v x 58 / 127), also for sounding voices; rate 0x78 advances on 6 ticks of 7),
  at >= 240 phase = rate / 2. lfo = wave[phase >> 2] x depth / 255 - (depth + 1) / 2 + 0x40. Then the channel bend
  is folded into note / fine with the tone range and the LFO goes through the pitch formula with **range 1**
  (0x8009D0A8 .. 0x8009D124): at most about +-1 semitone at depth 127.
  **Fixed in helper/musicpitch**: the first renderer passed the LFO through the tone's bend range (12 in most level
  banks), so cc 1 vibrato swung up to +-12 semitones (wrong notes in Molten Lava, Snowy Mammoth, Hot Springs,
  Crumbling Castle, Monkey Madness 3/4, Peak Point Matrix, Time Station, Records 2), applied it to every voice of the
  channel and read the wave index from tone +0xA. GUESS: a voice switched on by cc 1 whose tone has no wave (+0xE =
  127) reads a stale driver slot in the game; rendered with wave 0 (sine).
- **Is the music dynamic?** No layers found (EXE): the game starts one song per level or menu (0x80087388 ->
  0x800A1DB0), sets the whole song's volume (0x800A2428: options music volume, fades), pauses it, and keeps it playing
  across some level pairs (0x80086F00). No per-channel muting by gameplay was found (GUESS that none exists: the
  handlers reachable from gameplay were read, not every caller). Rendered: the full mix.
- Level -> song (EXE level table 0x800A81B0: level id -> load list of (u16 DAT entry, u16 type, u32 address);
  type 2 = the sound bundle at 0x80146000; +4 = stage number, +6 = world). Level names: the game's own text
  (KKIIDDZZ.BNS, characters +0x31). The races (level ids 0x13 / 0x24) load DAT 27 (EXE 0x8005C898).
  Menu songs: load lists inside the KKIIDDZZ.BNS overlays (no names in the game: GUESS names from the overlay text).

| Track (key) | DAT entry | Where | Intro + loop (s) |
|---|---|---|---|
| Fossil Field (`fossil_field`) | 89 | Levels | 1.4 + 162.9 |
| Primordial Ooze (`primordial_ooze`) | 92 | Levels | 1.4 + 187.3 |
| Molten Lava 1 (`molten_lava_1`) | 95 | Levels | 1.5 + 170.7 |
| Molten Lava 2 (`molten_lava_2`) | 98 | Levels | 1.9 + 181.9 |
| Thick Jungle 1 (`thick_jungle_1`) | 103 | Levels | 1.9 + 137.5 |
| Thick Jungle 2 (`thick_jungle_2`) | 108 | Levels | 10.9 + 172.6 |
| Dark Ruins (`dark_ruins`) | 115 | Levels | 1.4 + 180.7 |
| Cryptic Relics (`cryptic_relics`) | 124 | Levels | 2.8 + 186.4 |
| Jake Race (`jake_race`) | 27 | Levels; also Monkey Madness | 11.3 + 135.5 |
| Crabby Beach (`crabby_beach`) | 133 | Levels | 4.4 + 169.4 |
| Coral Cave (`coral_cave`) | 138 | Levels | 25.0 + 180.0 |
| Dexter's Island (`dexters_island`) | 143 | Levels | 1.4 + 172.5 |
| Snowy Mammoth (`snowy_mammoth`) | 154 | Levels | 5.5 + 153.6 |
| Frosty Retreat 1 (`frosty_retreat_1`) | 157 | Levels | 1.6 + 135.9 |
| Frosty Retreat 2 (`frosty_retreat_2`) | 160 | Levels | 1.6 + 163.7 |
| Hot Springs 1 (`hot_springs_1`) | 165 | Levels | 28.2 + 154.2 |
| Hot Springs 2 (`hot_springs_2`) | 168 | Levels | 16.5 + 162.7 |
| Sushi Temple (`sushi_temple`) | 173 | Levels | 3.0 + 168.0 |
| Wabi Sabi Wall (`wabi_sabi_wall`) | 180 | Levels | 13.2 + 185.4 |
| Crumbling Castle (`crumbling_castle`) | 191 | Levels | 9.9 + 124.2 |
| City Park (`city_park`) | 206 | Levels | 11.8 + 153.1 |
| Specter's Factory 1 (`specters_factory_1`) | 213 | Levels | 4.4 + 185.4 |
| Specter's Factory 2 (`specters_factory_2`) | 216 | Levels | 1.4 + 182.8 |
| TV Tower (`tv_tower`) | 229 | Levels | 1.5 + 177.8 |
| Monkey Madness 1 (`monkey_madness_1`) | 242 | Levels | 13.4 + 108.2 |
| Monkey Madness 2 (`monkey_madness_2`) | 248 | Levels | 1.2 + 103.3 |
| Monkey Madness 3 (`monkey_madness_3`) | 251 | Levels | 21.9 + 130.2 |
| Monkey Madness 4 (`monkey_madness_4`) | 258 | Levels | 1.5 + 184.4 |
| Monkey Madness 5 (`monkey_madness_5`) | 263 | Levels | 61.1 + 128.0 |
| Monkey Madness 6 (`monkey_madness_6`) | 266 | Levels | 10.9 + 141.8 |
| Monkey Madness 7 (`monkey_madness_7`) | 277 | Levels | 1.4 + 171.4 |
| Peak Point Matrix (`peak_point_matrix`) | 292 | Levels | 12.8 + 85.9 |
| Time Station (`time_station`) | 310 | Levels | 97.1 + 86.3 |
| Title / options menu (`title`) | 29 | Menus | 11.0 + 62.3 |
| Time machine (era select) (`time_machine`) | 80 | Menus | 0.2 + 23.6 |
| Stage select (`stage_select`) | 81 | Menus | 0.2 + 55.6 |
| Stage select jingle (`stage_jingle`) | 28 | Menus | 0.0 + 11.6 |
| Professor's lab / results (`lab`) | 79 | Menus | 15.8 + 31.0 |
| Records 1 (`records_1`) | 76 | Menus | 1.3 + 175.4 |
| Records 2 (`records_2`) | 78 | Menus | 11.9 + 165.8 |
| Movie: Opening (`movie_opening`) | /DEMO/OP.STR | Movies (plays once) | 114.0 |
| Movie: Title (`movie_title`) | /DEMO/TITLE.STR | Movies (plays once) | 55.0 |
| Movie: Intro (`movie_intro`) | /DEMO/INTER.STR | Movies (plays once) | 102.5 |
| Movie: Takeoff (`movie_takeoff`) | /DEMO/TAKEOFF.STR | Movies (plays once) | 50.0 |
| Movie: Ending 1 (`movie_ending_1`) | /DEMO/END1.STR | Movies (plays once) | 71.2 |
| Movie: Ending 2 (`movie_ending_2`) | /DEMO/END2.STR | Movies (plays once) | 44.4 |
| Movie: Ending 3 (`movie_ending_3`) | /DEMO/END3.STR | Movies (plays once) | 162.5 |

  "also" = the same song plays there too. Stage numbers 18, 19, 23 have no level entry (bosses? GUESS).

## 2. Rendering (builder/music.py, at build time)
- Reuses `builder/sounds.py`: ADPCM decoding (loops re-decoded with the SPU's running history), ADSR envelope
  (`music.envelope` = `sounds.Env`, stepped per level change; test checks it equals the per-sample version), pitch
  table and pitch formula (EXE 0x8009E594), Gaussian interpolation, pan table, main volume 0x3F80, 16-bit mix clip.
  SPU reverb (helper/musicaudit): mode 4 (EXE table 0x800B41D0, the "studio large" registers) at depth 10
  (0x800860E4 / 0x80086D38 -> 0x800A20F4, out volume 0xA00); tones with flag 0x80 send (EON, 0x8009CCD8).
  psx-spx formula, block-vectorised (equals a step-by-step reference to 1e-12); wet/dry energy about -22 dB,
  RT60 about 2.4 s; 4 s of pre-roll so a loop window starts with its tail. Jake Race is dry (user decision: the
  race path 0x8008725C sets depth 0). GUESS: the reverb is added after the main volume.
- Song -> driver frames; looping songs are rendered intro + 2 passes of the loop; written: `<key>_intro.ogg` (before
  the loop start) and `<key>_loop.ogg` = the **second** pass (so notes still ringing at the loop end sound at its
  start, as in the game). One-shot songs: one file plus 3 s of tail. Loop lengths are whole driver frames.
- Movie music: XA ADPCM (PUBLIC INFO, psx-spx) of `OP, TITLE, INTER, TAKEOFF, END1, END2, END3`.
  Skipped (story scenes, dialogue-led: GUESS, not listened to): A_HA_D1/2, A_NA_D1/2, A_RAI_D1/2, A_SPE_D1, BUILDD1/2,
  CASTLE, JUNGLE, FINAL_D1, SFIN_D1/2/3; `/STR/*` (voice clips). Movies play once (repeat when picked alone).
- Driver voice rules (helper/musicaudit):
  - Note-off is always a key-off (0x8009E2DC). cc 64 only stores chan +0xB (0x8009F8A8): 0 keys off the channel's
    tone-flag-1 voices. A tone-flag-1 key-on while cc 64 = 127 stays protected after its key-off. The old renderer
    held notes like a sustain pedal: Sushi Temple ch 7 (cc 64 = 127, never released) rang forever (-8.3 dB now,
    3203 clipped samples -> 0).
  - Voice +8 ("stealable"): set at key-on for tones without flag 1, else at key-off (0x8009C8DC). cc 7 and cc 10
    reach only sounding voices without +8 (0x8009F3DC, 0x8009F740); the others keep their key-on volume and pan.
  - 24 voices (0x8009DAB4): free voice round robin, else the oldest +8 voice, else the oldest; the stolen voice is
    cut. Freed (0x800A0570) once +8 and envelope < 0x10. Few steals (Records 1: 92, Title 6, Crabby Beach 4).
    GUESS: no sound effects hold voices meanwhile (in levels they share the 24 with the music).
- Not rendered: sub-frame event timing.
- Output: OGG Vorbis via `soundfile` (libsndfile), quality 0.5 (oggenc q5, CHOICE), written in 64 k-frame blocks
  (one big write crashes libsndfile 1.2.2's Vorbis encoder: MEASURED). No soundfile: the build stops with a clear
  message (user rule: never WAV). Files: `sound/spikegmod/music/*.ogg`, table `lua/spikegmod/music_data.lua`
  (id, key, name, group, intro, loop, intro_len, loop_len, duration, loops). Both git-ignored, never in the release
  tree, refused by the exe audit.
- Cost (MEASURED, this PC): the music step adds about 11 min to a build (673 s for 40 songs + 7 movies, single thread, measured while another test suite ran: GUESS 8-10 min on an idle PC; Fossil Field alone 10 s); total OGG 122.8 MB (47 tracks; songs ~2.5-3.5 MB each). The exe grows 26.1 -> 27.7 MB (soundfile + libsndfile).

## 3. The player (client only)
- `lua/autorun/spikegmod_music.lua` (all gamemodes) -> `core/music.lua` (pure logic) + `spikegmod/music.lua` (glue).
- ConVars (client, saved): `spike_music` = 0 (off, default) | track id | `shuffle`; `spike_music_volume` 0..1
  (default 0.5, CHOICE); `spike_music_chosen` = 1 once the player picked anything himself.
- `sound.PlayFile(file, "noblock")` -> IGModAudioChannel: its own volume, separate from the game's sounds, heard only
  by this client. Intro then the loop file with `EnableLooping`. A one-shot track repeats when picked alone (CHOICE).
- Shuffle: every song once per round in random order, a new round never starts with the song that just ended; a
  looping song plays its loop 2 times then the next (CHOICE).
- Menus: Sandbox spawn menu **Utilities > Spike > Music**; Monkey Hunt **F1 > Music** for every player (not part of
  the host-only settings). Song list (double-click plays), Play, Shuffle, Stop / Off, volume slider.
  `spike_music_list` prints the ids.
- For gamemodes: `SpikeGmod.Music.PlayDefault(idOrKey)` plays a track only while the player has made no explicit
  choice (`spike_music_chosen` 0); picking anything, Off included, is explicit and wins. `SpikeGmod.Music.ClearDefault()`
  goes back to the player's setting. Example: a race mode calls `PlayDefault("jake_race")`.
- No build (no music_data.lua): the panels say so and nothing plays.
- Multiplayer: every player plays his own build's files (no downloads are sent; same rule as the other sounds).

## 4. Tests
- `builder/tests/test_music.py`: stream parsing (running status, 2-byte tempo, loop NRPNs), tick -> frame with a
  tempo change, loop schedule, envelope == sounds.Env, XA unit vs a reference decode, Lua table, missing soundfile
  (clear error, nothing written, build stops before reading the disc). With SPIKE_DISC: the catalogue (40 distinct
  songs, Jake Race shared with Monkey Madness), Fossil Field (tempo 165, loop 1920..216960 ticks -> 87 + 9775 frames,
  not silent, every quarter has sound, below 1e-4 clipped samples), OGG round trip, TITLE.STR XA.
- `tests/lua/test_music.lua`: parse/off/shuffle/volume, shuffle without repeats, state machine (intro -> loop,
  one-shot repeat, off), glue on stubs (saved ConVars, default off on join, saved choice on join, volume, off), the
  Sandbox panel and its buttons, PlayDefault / ClearDefault vs an explicit choice, the F1 section not host-only.
- `tools/gmod_testplan.py --only music` (DEV bridge): files present, default restored, track plays at its volume,
  intro -> loop, shuffle moves on, Off, PlayDefault vs explicit Off.
- Not checked against the game yet: a research-copy capture of Fossil Field's music vs the render (conductor).

## 5. Needs the user's ears / eyes
- Does each song sound like the game (instruments, tempo, vibrato depth, balance between parts)? The LFO law (range 1)
  and the music volume 75 are from the EXE; the reverb (mode 4, depth 10) too. After the pitch fix: are the cc 1 songs (Molten
  Lava, Snowy Mammoth, Hot Springs, Monkey Madness 4, Peak Point Matrix) in tune now?
- The loop: no gap or click at the intro -> loop switch and at each loop.
- Menu song names (GUESS), and whether the 7 movies are music (and the 15 skipped ones are dialogue).
