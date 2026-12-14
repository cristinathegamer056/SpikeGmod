# Spike for Garry's Mod

Play as Spike from Ape Escape (PlayStation, 1999) in Garry's Mod. You get his moves, his camera, the gadgets and the
Pipo Monkeys to catch. It aims to play like the original: speeds, timings and reach are measured from the game.

**No game files come with this project.** The builder makes the models, textures, animations and sounds on your PC
from **your own** Ape Escape disc image. Nothing in this repository or its releases is taken from the game.

> Fan project, not affiliated with or endorsed by Sony Interactive Entertainment. Ape Escape and its characters
> belong to Sony Interactive Entertainment. No game files are included.

## Screenshots
![Monkey Hunt: Spike and Jake chasing a Pipo Monkey](../../releases/download/v1.0.0/1_monkey_hunt.jpg)

| Spike Race | Ground pound with the Monkey Net |
|---|---|
| ![Spike Race: Jake and two Spikes racing to a checkpoint](../../releases/download/v1.0.0/2_spike_race.jpg) | ![Ground pound capture with the Monkey Net](../../releases/download/v1.0.0/3_ground_pound.jpg) |

## What it adds
- **Spike** as a player model ("Spike (Ape Escape)"), with his walk / jog / run, jump and double jump, crouch and crawl,
  swimming, ledge grab, ground pound, hurt and death animations, his blinking eyes and his voice.
- **Jake** (Buzz on the PS1, blue hair) as a second player model (not playable in the original game). He plays exactly like Spike.
- **Ape Escape's own camera**: follows from behind, swings behind Spike as he runs, D-pad style rotate / raise, recenter
  and look mode.
- **Gadgets** (weapons tab, category "Ape Escape"): Stun Club, Monkey Net, Slingback Shooter (with explosive and
  homing ammo), Monkey Radar, Super Hoop, Sky Flyer, Magic Punch, RC Car, and the Water Net while swimming. A gadget
  menu puts them on four slots like the game.
- **Pipo Monkeys** (NPC tab, category "Ape Escape"): normal, snow and suit outfits that notice you, run away and can be
  stunned and caught, and monkeys that fight back (gunner, missiles, machine gun, blaster, rock thrower). They swim
  in water like in the game and dive in from a bank. Settings for their speed (default twice the original), how
  readily they attack (aggression 0-3) and an improved AI (hearing, line of sight, warning each other, searching;
  `spike_monkey_ai 0` gives the original game's detection).
- **Ground pound with a gadget**: with the Monkey Net it catches monkeys right beside or under Spike as he lands; with
  any other gadget it stuns them.
- **Pickups**: cookies (health), energy chips, big chips, 1-ups, and **cookie dispensers** (spawn menu, Entities >
  Ape Escape > Cookie Dispenser): hit one with the club, slingback, punch, hoop or Sky Flyer and it throws out three
  cookies, again every 3 s, like the game. Vanilla 5-hit health shown as cookies, the monkey counter and the gadget cross HUD.
- **Monkey Hunt** gamemode ("Monkey Hunt (Ape Escape)" in Garry's Mod's gamemode list; not in the original game): the
  host picks the round time (1-15 min, unlimited or custom), 1-100 monkeys of chosen or random types, cookie
  dispensers and the scoring (free-for-all, Blue vs Red teams, or co-op against your best total). After the game's
  3-2-1 START! countdown the monkeys are placed at random spots on any map, and the player who catches the most wins.
  Round menu: F1, `!hunt` or `mh_menu`. Without a navmesh the monkeys appear near the spawn points; the host can
  generate one from the menu (`mh_navgen`).
- **Spike Race** gamemode ("Spike Race (Ape Escape)"; inspired by the races against Jake): every race builds a random
  course on the current map with 1-20 checkpoints and a finish, speed rings that dash you forward like the game's
  dash zones, live positions (1st / 2nd / 3rd ...), a 3D arrow above Spike pointing at the next checkpoint (it tilts
  when the checkpoint is higher or lower), the game's 3-2-1 START! countdown and the **Jake Race** music. The host
  sets the course length, checkpoints, rings and which gadgets are allowed. Race menu: F1, `!race` or `sr_menu`.
- **Capture**: a netted monkey struggles in the net for a moment before it warps away, while the game's capture
  camera circles you (only your view; only the catching player is held still, nothing else pauses).
- **Victory sequence**: the winner of a race or a Monkey Hunt round plays the game's stage-clear victory: the zoom in
  on Spike, the pose, the stage-clear jingle, the gold / blue / pink sparkle, then the jump, double jump and warp-out.
  Your own HUD and music step aside for it (the music starts again when you are back). `spike_capture_cam 0` turns
  the capture and victory cameras off (also in Utilities > Spike > Options and the gamemodes' F1 menus);
  `spike_victory_jingle 0` mutes the jingle. `spike_victory` (host) plays it on yourself: press triangle, circle,
  square or cross (keys 1-4) to come back.
- **Music player**: Ape Escape's songs (40 level and menu songs, plus the music of 7 movies such as the opening,
  title and endings), rendered from **your own disc** at build time. Each player picks what he hears and only he hears it: one
  song, Shuffle or Off (default), with its own volume. Spawn menu > Utilities > Spike > Music; in Monkey Hunt F1 >
  Music. It makes the build about 10 minutes longer and adds about 120 MB of OGG files to the addon.
- **Name tags** over other players' heads (fade with distance, hidden behind walls; not in the original game,
  `spike_nametags 0` gives Garry's Mod's own).
- Spike warps in on every spawn with the game's stage-start teleport effect (bolts, rings, sounds).
- Hard landings play Ape Escape's own damage, sound and animation; Garry's Mod's fall "crunch" sound and red damage
  flash are muted for Spike.
- **Ape Escape menu sounds** (optional, a separate addon `spikegmod_uisounds`): Garry's Mod's own click / hover /
  back sounds are replaced by the game's menu sounds **everywhere while it is installed, Garry's Mod's main menu
  included** (it overrides Garry's Mod's sound files). Spike's own menus use them either way. See "Menu sounds" below.
- Sandbox extras (not in the original game, each with a setting): gadgets also hurt GMod NPCs / NextBots and push
  props, the net can catch NPCs, doors open when Spike walks into them.

## Requirements
- **Garry's Mod** (Steam, Windows). The builder uses Garry's Mod's own model compiler
  (`GarrysMod\bin\win64\studiomdl.exe`, installed with the game).
- **Your own US Ape Escape disc image, SCUS-94423.** Other regions (Europe SCES-01564, Japan) are not supported yet.
  - Supported: a raw `.bin` (2352-byte sectors) with its `.cue`, or a `.img` raw image. Pick the `.bin` or the `.cue`.
  - Not supported: `.iso` (2048-byte sectors), `.chd`, `.pbp`, `.ecm`, zipped or 7z images. Convert or re-rip to
    `.bin/.cue` first.
  - The builder checks the image (checksums of its game files) and tells you plainly if it is another version,
    damaged or modified.
- Windows, 64-bit (tested on Windows 11). Nothing else for the `.exe` (Python is inside it).

## Install (with the builder .exe)
1. Download `SpikeGmodBuilder.exe` from this repository's [Releases page](../../releases/latest).
2. Run it. The exe is not code-signed, so Windows SmartScreen may say "Windows protected your PC" / unknown
   publisher: choose "More info", then "Run anyway", only if you got it from this repository's Releases page. Some
   antivirus programs also flag unsigned one-file Python programs.
3. **Disc image**: press Browse and pick your `Ape Escape (USA).bin` (or `.cue`).
4. **Output folder**: where the `spikegmod` folder is written (default `Documents\SpikeGmod build`).
5. **Garry's Mod folder**: filled in automatically from your Steam libraries. If it is empty, browse to
   `...\steamapps\common\GarrysMod`.
6. Tick **"Also copy it into Garry's Mod"** to install it straight away (you are asked once more before anything is
   copied). Otherwise copy the `spikegmod` folder into `GarrysMod\garrysmod\addons\` yourself.
7. **"Also install the Ape Escape menu sounds"** (ticked by default) also builds `spikegmod_uisounds` and, with the
   box above, copies it to `garrysmod\addons\spikegmod_uisounds`. Untick it to leave Garry's Mod's own menu sounds.
8. **"Build the Ape Escape level Fossil Field as a map"** (ticked by default) also builds the `ae_fossil_field` map
   (see "Levels" below) with Garry's Mod's own map tools. Untick it to leave it out.
9. Press **Build**. It takes about 10-15 minutes, most of it rendering the music. Then start (or restart) Garry's
   Mod. The finished addon is about 120 MB larger than the models alone because of the music.
10. In game: pick the "Spike (Ape Escape)" player model, take the gadgets from the weapons tab, spawn Pipo Monkeys from
   the NPC tab.

What the builder touches: it only **reads** your disc image. It runs Garry's Mod's studiomdl with a temporary folder in
your Windows temp folder (deleted at the end), so nothing is written into Garry's Mod during the build. It writes the
finished `spikegmod` folder to your output folder, and copies it to `garrysmod\addons\spikegmod` only if you say yes
(an older Spike build there is replaced; a folder of that name that is not a Spike build is left alone).

Command line (same exe):

    SpikeGmodBuilder.exe "<path to>\Ape Escape (USA).bin" --out "<output folder>" [--install] [--gmod "<GarrysMod folder>"] [--no-ui-sounds] [--no-levels]

Exit code 0 = done, 2 = a problem it explains. It is a window program: in `cmd` use `start /wait SpikeGmodBuilder.exe ...`.

**Update / uninstall**: build again with the new exe (it replaces the old build). To uninstall, delete
`garrysmod\addons\spikegmod` (and `garrysmod\addons\spikegmod_uisounds`).

**Menu sounds**: `spikegmod_uisounds` replaces Garry's Mod's own UI sound files (main menu hover / click / back, the
spawn menu and tool clicks, the options dialogs) with Ape Escape's menu sounds, in every game mode, while it is in
`garrysmod\addons`. To turn it off: untick "Also install the Ape Escape menu sounds" and build again with "Also copy
it into Garry's Mod" ticked (the folder is removed), or delete `garrysmod\addons\spikegmod_uisounds` with Garry's
Mod closed. It does not show in Garry's Mod's Addons menu (that menu only switches Workshop addons). Details:
docs/ui_sounds.md.

### Build from source instead (Python)
Python 3 (tested with 3.15) with numpy and soundfile (`pip install numpy soundfile`), from the repository folder:

    python -m builder.build "<path to>\Ape Escape (USA).bin" out_folder [--no-levels] [--gmod "<GarrysMod folder>"]

studiomdl is taken from your Garry's Mod install (or pass `--studiomdl path\to\studiomdl.exe`). To make the exe
yourself see `docs/BUILDER_EXE.md`.

## Optional: native DualSense / DualShock 4 module (gmcl_spikepad)
The addon works without it: keyboard + mouse, or any gamepad through Garry's Mod / Steam Input. The module reads a
DualSense or DualShock 4 directly (both sticks, all buttons, analog triggers) and adds vanilla rumble. It is a
separate download on the Releases page because it is a DLL that goes outside the addon folder, and Garry's Mod only
loads such modules from `garrysmod\lua\bin`. Install steps: [docs/CONTROLLER_DLL.md](docs/CONTROLLER_DLL.md).

## Controls
Defaults; every key can be changed with the `spike_key_*` settings below or with `bind`.

| Action | Keyboard + mouse | Pad (Garry's Mod / Steam Input or the module) |
|---|---|---|
| Move (camera-relative) | WASD: jog; Shift: run; Alt: walk | Left stick (walk / jog / run by how far) |
| Jump, double jump | Space | R1 or R2 |
| Crouch / crawl, ground pound in the air, dive while swimming | Crouch key | L3 |
| Ground pound with a gadget: the Monkey Net catches monkeys right beside / under Spike as he drops; any other gadget stuns them | Crouch key in the air | L3 in the air |
| Use the gadget (swing, aim, spin) | Flick the mouse that way; hold Mouse 1 to keep it up; circle the mouse to spin | Right stick, like the game |
| Pick a gadget slot | 1 / 2 / 3 / 4 | Triangle / Square / Circle / Cross |
| Gadget menu | B | Select |
| Slingback: next ammo type | R (reload) | R3 |
| Camera rotate / raise / lower | Arrow keys | D-pad |
| Camera behind Spike | Middle mouse | L1 |
| Look mode (first person) | G | L2 |

A gamepad through Garry's Mod needs `joystick 1` in the console (DualSense / DualShock 4 through Steam Input).

## Settings (console variables)
Server settings (host / admins; saved; in multiplayer only the host or server can change them):

| ConVar | Default | What it does |
|---|---|---|
| `spike_move` | 1 | Spike moves like in Ape Escape (0 = Garry's Mod movement) |
| `spike_health` | 1 | Vanilla 5-hit health shown as cookies (0 = GMod health) |
| `spike_health_respawn` | 1 | Respawn by itself after the vanilla 4.1 s |
| `spike_death_anim` | 1 | Vanilla death (no ragdoll) |
| `spike_pvp` | 1 | Club and net also affect other players (0 = monkeys only) |
| `spike_gesture` | 1 | Gadgets by stick / mouse flick like the game (0 = attack button) |
| `spike_monkey_speed` | 2 | Monkey walk / flee speed multiplier, 0.25-4. **Host-only.** Default 2 (twice the original); 1 = the original game's speed |
| `spike_monkey_aggression` | 1 | How readily monkeys attack, 0-3. **Host-only** (Monkey Hunt: the host's round menu). 0 = never attack; 1 = the original game; 3 = three times the attack chance, from further away, missiles reload 3x faster, attacks can start right when a monkey is alerted |
| `spike_monkey_ai` | 1 | Improved monkey AI: hearing, line of sight, warning each other, searching (not vanilla). 0 = the original game's detection. **Host-only** |
| `spike_monkey_attacks` | 1 | Fighting monkeys attack (0 = never) |
| `spike_monkey_push` | 1 | Monkeys push players out sideways like in the game (nobody stands on a monkey) |
| `spike_monkey_burst` | 0 | 1 = monkeys flee in bursts and look back (not vanilla) |
| `spike_dive` | 1 | Diving with the Water Net (0 = surface swimming only) |
| `spike_ledge_grab` | 1 | Grab ledges when falling against them (GMod maps have no vines) |
| `spike_push_mass` | 250 | Heaviest prop (kg) Spike pushes like a block |
| `spike_gadget_damage` | 1 | Gadget damage scale on NPCs, NextBots and props (0 = leave them alone) |
| `spike_net_catch_npcs` | 1 | The net catches NPCs / NextBots like monkeys |
| `spike_sling_ammo_start` | 0 | Explosive / homing shots a Spike starts with |
| `spike_vanilla_shadow` | 0 | 1 = Ape Escape's blob shadow instead of GMod's shadow |
| `spike_spawn_fx` | 1 | Spike warps in with Ape Escape's stage-start effect on every spawn (the warp is vanilla; using it on every spawn is not) |

Monkey Hunt (host only; the round menu sets them):

| ConVar | Default | What it does |
|---|---|---|
| `mh_time` | 300 | Round time in seconds (30-3600; 0 = no time limit) |
| `mh_count` | 20 | Monkeys per round (1-100) |
| `mh_random` | 1 | 1 = a random mix of every monkey type |
| `mh_types` | spike_monkey | Monkey classes when `mh_random` is 0 (comma list) |
| `mh_mode` | ffa | `ffa`, `teams` or `coop` |
| `mh_dispensers` | 4 | Cookie dispensers placed at random each round (0-100) |

Spike Race (host only; the race menu sets them):

| ConVar | Default | What it does |
|---|---|---|
| `sr_checkpoints` | 5 | Checkpoints before the finish (1-20) |
| `sr_length` | 8000 | Course length in units along the path (1500-40000) |
| `sr_rings` | 1 | Speed rings on the course |
| `sr_ring_count` | 12 | Speed rings per race (0-60) |
| `sr_gadgets` | move | Gadgets allowed: `all`, `move` or `none` |

Your own settings (client; saved):

| ConVar | Default | What it does |
|---|---|---|
| `spike_cam` | 1 | Ape Escape's camera (0 = GMod's view) |
| `spike_cam_mouse`, `spike_cam_mouse_speed` | 0, 1 | Let the mouse orbit the camera (not vanilla) |
| `spike_key_cam_left/right/up/down`, `spike_key_recenter`, `spike_key_look` | arrows, MOUSE3, G | Camera keys |
| `spike_key_gadget_hold`, `spike_key_flick_mod`, `spike_key_gadget_menu` | MOUSE1, MOUSE2, B | Gadget keys |
| `spike_music` | 0 | Ape Escape music only you hear: 0 = off, a track id (`spike_music_list`), or `shuffle`. Easiest: spawn menu > Utilities > Spike > Music (Monkey Hunt: F1 > Music). Not in the original game as a choice: the songs are the game's own |
| `spike_music_volume` | 0.5 | Music volume 0-1, separate from the game volume |
| `spike_music_chosen` | 0 | Set to 1 by the music menus once you pick anything yourself; while 0, a gamemode may play its default song (Spike Race: Jake Race) |
| `spike_victory_jingle` | 1 | Play the stage-clear jingle when someone wins (pauses your music; your own win stops it until you are back) |
| `spike_capture_cam` | 1 | The game's scripted capture and victory cameras (only your view; 0 = your normal camera) |
| `spike_kb_gait` | 2 | Keyboard gaits: 2 = keys jog, Shift runs, Alt walks; 1 / 0 other layouts |
| `spike_kb_walk_m`, `spike_kb_jog_m` | 40, 100 | Stick strength used for walking / jogging on keys (vanilla ranges 1-70 / 71-124) |
| `spike_input` | auto | Gadget controls: auto, pad, mouse, module |
| `spike_flick` (+ `_speed`, `_linger`, `_turn`) | 1 | Mouse-flick gadget control and its tuning |
| `spike_pad`, `spike_pad_gaits`, `spike_pad_invert_y`, `spike_pad_lx/ly/rx/ry` | 1 | Gamepad through GMod and its axes |
| `spike_slots`, `spike_gadget_slots` | 1, club / net | Slot keys and which gadget is on each slot |
| `spike_club_glow` | 1 | Stun Club glow: 0 off, 1 vanilla, 2-3 stronger |
| `spike_rccar_cam` | 0 | 1 = the camera turns toward the RC car |
| `spike_hud`, `spike_hud_scale`, `spike_hud_anchor` | 1, 1, edge | HUD on/off, size, position |
| `spike_sound`, `spike_sound_backend` | 1, bass | Sounds from your disc; playback method |
| `spike_smooth` | 1 | Smooth drawing between the game's 30 Hz ticks |
| `spike_shadow_proxy` | 1 | Spike's GMod shadow follows his drawn pose and gadget |
| `spike_shadow_height` | 1 | The shadow fades with Spike's height above the ground like the game's |
| `spike_rumble` | 1 | Rumble (needs the controller module) |
| `spike_nametags` | 1 | Names over other players' heads, fading with distance, hidden behind walls (not vanilla; 0 = GMod's own) |

Admin-only test tools (admins / the listen-server host): `spike_scenario flee|reach|sneak|calm|fight|clear`,
`spike_scenario_reset` and `spike_monkey_debug 1` (an on-screen readout of what the nearest monkey sees; see
`docs/FEELTEST.md`). `spike_shadow_proxy_mode`, `spike_shadow_spring` and `spike_shadow_debug` are debugging
switches for the shadow; leave them at their defaults. Other commands: `spike_music_list` (track ids),
`spike_cam_recenter` / `spike_cam_look` and `+spike_cam_left/right/up/down` (bindable), `mh_team 1|2|0`,
`mh_start`, `mh_abort`, `mh_navgen`, `sr_start`, `sr_abort`, `sr_navgen` (start / end / navmesh: host).

## Levels (Ape Escape maps)
The builder can turn a level of the game into a Garry's Mod map, made on your PC from your disc like everything else:

| Map | What |
|---|---|
| `ae_fossil_field` | Fossil Field, the first level (the turning rings and the scrolling flames and smoke included) |

More levels (the Time Station hub is next) will come in later versions.

- **How to play:** start Garry's Mod, New Game, and pick `ae_fossil_field` from the map list
  (type `ae_` in its search box), or type `map ae_fossil_field` in the console. They are in the `maps` folder of the
  built addon (`spikegmod\maps`), so they are there as soon as the addon is.
- **Every player builds the maps from their own disc**, the host included: a map is never sent to other players. To
  join someone on an `ae_` map you need your own build with the same map. Build with the same version of the builder
  as the host: the same disc and builder give the same map file.
- **Hosts: keep map downloads off for these maps.** Set `sv_allowdownload 0` and do not put `ae_` maps (or anything
  from the build) on a FastDL server (`sv_downloadurl`) or the Workshop. The addon itself never offers them for
  download.
- **"maps skipped: Garry's Mod's map tools ... were not found"** in the build log: the builder uses Garry's Mod's own
  `vbsp.exe`, `vvis.exe` and `vrad.exe` (in `GarrysMod\bin`, installed with the game). Everything else was built. In
  Steam, right-click Garry's Mod > Properties > Installed Files > Verify integrity of game files, then build again.
  If the builder did not find Garry's Mod at all, fill in the Garry's Mod folder box (or `--gmod`). A line
  `map <name> skipped (...)` means that level failed and everything else was still built: please report it with the
  log.
- Building the maps adds a minute or two and about 55 MB to the addon (measured 2026-12-11, both maps). Untick the box (`--no-levels`) to leave them
  out; a build without them still has everything else.

## Multiplayer
- Tested on listen servers with bots and a second client; dedicated servers are untested. **Every player and the server need their own build** made from their own
  disc: the build is never sent over the network, uploaded to the Workshop or served by FastDL.
- A player without the build gets a message in the console instead of errors (missing models show as errors only for
  them).
- `spike_monkey_speed`, `spike_monkey_aggression` and the other server settings are host-only; clients cannot change them.
- Please do not share built files or upload them anywhere. They are made from the game's data.

## Credits
- Made by **cristinathegamer056**.
- Ape Escape by Japan Studio / Sony Computer Entertainment (1999). Ape Escape and its characters are Sony Interactive
  Entertainment's.
- Garry's Mod by Facepunch Studios. The model compiler (studiomdl) is Valve's and comes with your Garry's Mod install;
  it is not included here.
- Menu art in the two gamemodes (`addon/spikegmod/gamemodes/*/logo.png`, `icon24.png`, `backgrounds/*.jpg`): the
  logo is the Ape Escape logo (Sony Interactive Entertainment's); the icon and the background pictures were picked
  by the author. They are included for the gamemode menus only; the MIT license covers only this project's code and
  docs, not this art.
- Garry's Mod module headers: Facepunch's `gmod-module-base` (fetched at build time, not included).
- PlayStation hardware documentation: psx-spx (Nocash / Martin Korth and contributors); the SPU interpolation table
  in `builder/sounds.py` is the documented PlayStation hardware table.
- DualSense / DualShock 4 report layouts: as documented by the Linux `hid-playstation` driver.
- Python, numpy, soundfile (libsndfile, LGPL-2.1, bundled in the exe with its licence), PyInstaller; LuaJIT for the
  offline Lua tests.

## Made with AI
This project was written with **Claude** (Anthropic), working as a coding agent in Claude Code, directed, tested and
reviewed in game by the author. The research (measuring the original game's behaviour), the builder, the Lua addon,
the controller module and these docs were produced that way.

## License
**MIT**, Copyright (c) 2026 cristinathegamer056 (see `LICENSE`). The license covers this project's own code and docs
only. It grants no rights to Ape Escape, to the menu art listed under Credits, or to anything the builder makes from
your disc.

## For developers
- Lua tests (pure logic, LuaJIT): `python tools/run_lua_tests.py` (LuaJIT at `tools/luajit/luajit.exe` or `SPIKE_TOOLS`).
- Python tests: `set SPIKE_DISC=<your disc .bin>` then `python -m unittest discover -s builder/tests -t .`
  (tests that need the disc, a local studiomdl copy in `tools/studiomdl` or private research captures skip without them).
- The `docs/` folder holds the studies of the original game's behaviour (addresses and measured values) that the code
  follows. The project's private research notes, captures and tools are not published.
