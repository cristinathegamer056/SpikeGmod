# Monkey Hunt (Ape Escape): a GMod gamemode

**NOT VANILLA, the whole gamemode.** User decision 2026-12-10 (docs/ROADMAP.md). It ships after the first public
release. Ape Escape has no mode like this. Its **Time Attack** is a different thing: one player replays a cleared
story stage against a stored best time, with the stage's own fixed monkeys and layout (GUESS: from memory of the
game, not checked on the disc or in the EXE). Monkey Hunt instead puts any number of randomly chosen monkeys at
random spots on any GMod map, for several players at once, who race a countdown to catch the most.

Tags used below: EXE / GAME DATA / MEASURED (taken from the game), GUESS (not checked), CHOICE (our decision).
Nothing in this mode is EXE or GAME DATA except the monkeys, gadgets and HUD pieces it reuses from the addon.

## Files
All inside the addon, so the build copies it (`builder/build.py` copies `addon/spikegmod/` whole, and the builder
.exe bundles every tracked addon file):

    addon/spikegmod/gamemodes/monkeyhunt/
      monkeyhunt.txt              display name "Monkey Hunt (Ape Escape)", base sandbox
      gamemode/shared.lua         DeriveGamemode("sandbox"), teams, ConVars, host rule
      gamemode/init.lua           server: rounds, placement, catches, respawn, net, navmesh button
      gamemode/cl_init.lua        client: receives the state, hides the sandbox monkey row
      gamemode/cl_hud.lua         HUD: timer, monkeys left, own count, team / co-op totals, vanilla row, results
      gamemode/cl_menu.lua        the round menu (derma)
      gamemode/core/mh_round.lua  PURE: state machine, settings, scoring, teams, co-op best
      gamemode/core/mh_place.lua  PURE: placement picking, filters, fallback hop maths
    addon/spikegmod/lua/spikegmod/gm/  [helper/race] shared with Spike Race (docs/RACE.md):
      countdown.lua               PURE: the vanilla 3-2-1 (core/mh_count.lua now just loads it)
      place.lua                   PURE: ground / nav filters, fallback hops (core/mh_place.lua copies it in)
      spots_sv.lua                server: candidate spots from the navmesh or the traced hops (init.lua calls it)
    tests/lua/test_monkeyhunt.lua      pure modules
    tests/lua/test_monkeyhunt_sv.lua   init.lua against a stubbed GMod (whole rounds)

The sandbox game is unchanged: nothing outside `gamemodes/monkeyhunt/` was edited (except the public-tree allowlist,
the build test and the test plan).

## Why sandbox as the base (CHOICE)
- The context menu's **Player Model** picker is a sandbox feature: players choose Spike or Jake there.
- The **Q menu** carries the gadgets and slingback ammo (roadmap: everything stays in the Q menu).
- In the lobby people can still build, fool around and spawn monkeys to practise.
- During a round (countdown and playing) the gamemode blocks props, NPCs, vehicles, other SENTs (slingback ammo is
  still allowed), other weapons (`spike_*` allowed), the tool gun, noclip, and physgun / gravgun / properties on hunt
  monkeys.

## Round flow
1. **Lobby.** The host gets the round menu (once on arrival, then F1, `!hunt` in chat or `mh_menu` in the console).
   - Round time: 1 / 3 / 5 / 10 / 15 min (user), Unlimited (user: no timer shown, the round ends when every monkey is caught or the host ends it) or custom 0.5-60 min (CHOICE limits).
   - Monkey count: 1-100, default 20 (user default; the 100 cap is CHOICE, many NextBots slow a listen server).
   - Monkey types: "Random mix of every type", or tick boxes for each class the addon ships: `spike_monkey`,
     `spike_monkey_snow`, `spike_monkey_suit`, `spike_monkey_gunner`, `spike_monkey_bomber`, `spike_monkey_brawler`,
     `spike_monkey_pistol`, `spike_monkey_thrower` (a test checks this list against `lua/entities/`). With nothing
     ticked the mix is used. The "fights back" types shoot / throw at players as in the sandbox.
   - Scoring: each player for themselves / teams (Blue and Red; players pick in the menu or `mh_team 1|2|0`, the rest
     are auto-balanced onto the smaller team at the start; picks are never moved) / co-op total (everyone together
     against their best total).
   - Everyone else sees the same menu read-only and can pick a team.
2. **Countdown 3-2-1** (user). Every player is respawned at a spawn point (CHOICE), so the spawn warp plays
   (`spike_spawn_fx`). Every monkey already on the map (lobby practice monkeys too) is removed (CHOICE).
   Sounds and sprites are vanilla Time Attack's start countdown (helper/mhsound, `core/mh_count.lua`): a beep
   (common bank id 6) with "3", "2", "1" one second apart, the start sound (id 7) with "START!" at 0, 2-D on every
   client from the networked end time. No end-of-round sound: vanilla's Time Attack module has none (EXE).
3. **Placement** when the countdown ends (see below).
4. **Catching** with the gadgets as usual. Counted only through the addon's catch hook `SpikeMonkeyCaught`
   (fired by `ENT:Catch` in `entities/spike_monkey.lua`), only for this round's monkeys (`ent.MonkeyHunt`), only while
   playing, only when a player caught it, once per monkey. A monkey removed any other way (remover, admin cleanup,
   falling out of the world) leaves the round: "monkeys left" goes down but nobody scores.
5. **End** when the timer runs out, or early when no hunt monkey is left. A round where no monkey could be placed ends
   at once ("No monkey could be placed").
6. **Results** for 12 s (CHOICE): the winner line in chat and on screen, the per-player table (team colours in team
   mode, the total and the record in co-op), then back to the lobby. Ties share the win; nobody wins with 0.
   [helper/victory] Before the results, the round's winners play vanilla's stage-clear victory (the pose, the jingle,
   the sparkle; docs/victory.md). Who (CHOICE, `R.victors`): **ffa** every player with the top score (a tie shares
   it, nobody with 0); **teams** every player of the winning team, catches or not (a draw: nobody); **coop**
   everyone when every monkey was caught or the round set a new best (else nobody). Others see "<name> wins!",
   "Blue team wins!" or "Everyone wins!". The results wait for it and then stay their full 12 s.
- **Cleanup:** all hunt monkeys (and monkey projectiles) are removed at the round end, on "End round now" and on
  shutdown.
- **Respawn:** 2 s after a death during a round (CHOICE; the addon's vanilla respawn takes 4.1 s, MEASURED in
  docs/health_study.md, and then finds the player already alive).
- **Late joiners** join the running round at 0 (teams: the smaller team or their pick).
- **Leavers:** their score stays in the results; a player who rejoins is a new entry (scores are per connection,
  `u<UserID>`, CHOICE).
- **Co-op best** is saved in the host's `garrysmod/data/monkeyhunt/best.json`, one record per map **and monkey count**
  (CHOICE: a 40-monkey round cannot be compared with a 10-monkey one). More monkeys caught wins; the same number with
  more time left wins.

## Settings (ConVars, server, archived, host only)
| ConVar | default | meaning |
|---|---|---|
| `mh_time` | 300 | round time, seconds (30-3600; 0 = unlimited, no timer) |
| `mh_count` | 20 | monkeys per round (1-100) |
| `mh_types` | spike_monkey | classes used when `mh_random 0` (comma list) |
| `mh_random` | 1 | 1 = random mix of every type |
| `mh_mode` | ffa | `ffa`, `teams` or `coop` |
| `mh_dispensers` | 4 | cookie dispensers placed at random each round (0-100, 0 = none); CHOICE: a fixed 4 |

They are `FCVAR_ARCHIVE | FCVAR_REPLICATED | FCVAR_NOTIFY`, like `spike_monkey_speed`: a client cannot set a
replicated ConVar. The menu sends `mh_settings` (net); the server checks the host rule and sets them.
**Host** = the server console, the listen-server host or a superadmin; a bot never is. Commands: `mh_start`,
`mh_abort`, `mh_team`, `mh_navgen`, `mh_menu` (client). From the **server console only**, `mh_start <seconds>` forces a
short round (5 s minimum): a test aid for the test plan.

## Placement
Goals: spread out, not in walls, not in water, on ground, away from players, on any map.

- **Away from players:** 750 u (CHOICE: the farthest vanilla notice range, a running Spike, `monkey_brain.lua`), so no
  monkey sees someone the moment it appears.
- **Spread:** wanted gap = half the side of the square each monkey would get on the walkable area, 96-1500 u (GUESS).
  Big open maps spread monkeys far apart; small maps pack them.
- **Picking** (`mh_place.lua` `pick`): candidates are shuffled and taken greedily. If not enough fit, passes relax first
  the gap (1/2, 1/4, 0: never two on one spot, 24 u), then the player distance (375 u, last resort 96 u).
- **Height** counts double in distances (a floor above is "far", CHOICE).

### With a navmesh
Nav areas are sampled by size (big areas more often). Skipped: underwater areas, areas narrower than 24 u (the
monkey hull is 20 u wide), blocked areas. Each sampled point is checked: ground found by a trace that also stops at
water (landing on water is refused), slope at most ~45 deg, the monkey hull (20 x 20 x 40, GUESS, same as the entity)
not inside anything, and no water/slime at the feet.

### Without a navmesh (any map)
The round still works. Candidates come from random **hops** out of every spawn point (25 spawn classes of common
games, plus where players stand): a hop is a monkey-sized hull trace in a random direction, 150-2500 u (GUESS); it
stops 24 u before the wall it meets, drops to the ground and passes the same checks. Later hops start from earlier
hop points (3 generations, CHOICE), which is how monkeys get out of a **spawn room with a door**. Trace budget:
max(400, 40 x count) traces, once per round (CHOICE). The monkeys then flee in straight lines (the existing no-navmesh
behaviour of `spike_monkey`). Everyone is told on the round start; the lobby HUD and the host's menu show it too.

### Map cases
- **Tiny maps** (fewer good spots than monkeys): what fits is placed and everyone is told "Only k of n monkeys found
  a free spot on this map" (+ the navmesh tip when there is none). Tested (pure test and stubbed server test).
- **Big open maps:** the gap grows with the area (up to 1500 u) and the navmesh sampling favours big areas. Without a
  navmesh the hops reach about 3 x 2500 u from a spawn: monkeys stay in the spawn's part of a very large map (GUESS;
  generate a navmesh there).
- **Water-heavy maps:** underwater nav areas are skipped, every point is checked for water at the feet and under it,
  so monkeys never start in water. If the map is all water, fewer or no monkeys are placed and the message says so.
  Tested with stubs only.
- **Spawn points inside closed rooms:** hops stop before walls; with no way out all monkeys end up in the room (then
  packed by the relaxed passes, at least 96 u from players). A room with an open door is left by later hops. A
  navmesh fixes both (nav_generate walks through doors).
- Not handled: `trigger_hurt` areas, kill-barriers and the like (a monkey placed there dies or is removed: it then
  leaves the round without a score).

### Cookie dispensers (helper/dispenser)
Vanilla Ape Escape's cookie dispenser (docs/dispenser.md: hit it with a gadget while near it, three cookies fly out,
used again after 3 s) as a round helper for players who need health. The vanilla dispenser is real; its **per-level
random placement is NOT VANILLA** (vanilla levels have one dispenser at a fixed place). At the round start, right after
the monkeys, `mh_dispensers` of them (menu: "Cookie dispensers", default 4, CHOICE: a fixed number, not scaled by map
size) are placed with the monkeys' own code: the same candidate spots (navmesh or the traced hops: never in water, on
ground, not in walls), the same `pick` (spread out by the same area rule, away from players), and at least 128 u from
every monkey's spot (`mh_place.lua` `away_from`, CHOICE). They are tagged like the hunt monkeys (`ent.MonkeyHunt`), as
are the cookies they throw, so the round end, the host's abort, a new round and the shutdown remove them all. The
late-join state carries their count (`dp`); the entities themselves are networked. Players cannot physgun / tool them
during a round (the hunt-monkey rule).

Up to 100 (helper/disp100, user request; was 20). The placement reuses the monkeys' unused candidate spots first and
makes more (`P.DISP_CANDIDATES` = 3 per dispenser, CHOICE) only when they run short. It runs as a job over ticks:
at most `P.TRACES_PER_TICK` = 300 traces and `P.DISP_SPAWN_PER_TICK` = 20 spawns a tick (CHOICE), so 100 never
freezes the server; a few are placed at once. A new round / abort stops a job still running. `pick` relaxes the
spacing in steps (to 24 u apart at the least); when the map still has too few spots, the ones that fit are placed and
the host is told in chat "Placed N of M cookie dispensers: not enough free spots on this map." (console on a
dedicated server). An idle dispenser thinks once a second (`core/dispenser.lua` `think_delay`, CHOICE), every tick
only while its hit / cooldown runs; one networked float (the hit time) each.

### "Generate navmesh" (host, lobby, maps without one)
The menu shows the notice and a **Generate navmesh** button. GMod's generator is heavy on big maps (a user's try
nearly froze the game), so (user decision, helper/navconfirm) the button opens a confirm box: "Building a navmesh can
freeze Garry's Mod for several minutes on big maps. The map reloads when it's done, and this only has to happen once
per map. Continue?" (Yes / Cancel). After Yes every player is told in chat that the navmesh is being built and the game
may freeze, and every HUD shows "Building navmesh... m:ss" (elapsed time from the server's start time `gent`; GMod's
navmesh library has no progress getter, only `BeginGeneration` / `IsGenerating`). No round can start meanwhile (the
menu's Start button is off and `MH.Start` refuses). On a listen server the host's own HUD freezes with the game while
the generator works (GUESS: the generator runs on the main thread). It runs GMod's generator: walkable seeds at the spawn points and players, then
`navmesh.BeginGeneration()` (no sv_cheats needed). If that Lua function is missing, the console route is used:
`sv_cheats 1` + `nav_generate`, with a flag file (`data/monkeyhunt/navgen_cheats.txt`) that turns `sv_cheats` back to 0
after the reload. GMod saves the result as `maps/<map>.nav` in the user's own `garrysmod` folder, so it is made once
per map. GUESS (not seen here): that GMod reloads the map by itself when done, how long it takes, that the console
route accepts `sv_cheats` from Lua. If the generator does not start within 2 s (no walkable seed) the host is told and
rounds keep using the fallback.

## HUD (client only draws what the server sends)
- Top centre (CHOICE position, ~10 % down, under the vanilla chip counter's spot): timer m:ss (red under 10 s),
  "Monkeys left: x / n", "You: k" and in team mode "Blue a - b Red" + your team, in co-op "Together: t (best b)".
- Bottom right: the **vanilla monkey row** (`core/hud_layout.lua`, the disc's icon sprites, the same scale/anchor
  ConVars). One icon per monkey of the round, a glass dome per monkey gone, like a vanilla level goal (EXE layout;
  the per-round meaning is CHOICE). Over 20 monkeys the row is scaled to 20 icons (CHOICE). Without the sprites a text
  counter is drawn. The sandbox row (`hud.lua`, own catches + free monkeys) is switched off in this gamemode only.
- Centre: the 3-2-1 countdown (vanilla Time Attack sprites "3" "2" "1" "START!", or text without the build), the
  results panel.
- Lobby line: next round's settings, how to open the menu, missing build / missing navmesh warnings.

## Multiplayer
Every decision is on the server (`init.lua`); the client receives one compressed JSON state (`mh_state`) on every
change and at least every 2 s. Client requests (`mh_settings`, `mh_cmd`) are rate-limited (0.25 s per kind) and
host-checked. Bots: always Spike, never host, auto-balanced, respawn without input (base gamemode rule) and score like
anyone (the test plan catches with bots).

## Tests
- `python tools/run_lua_tests.py`: `test_monkeyhunt.lua` (settings, state machine, scoring for all modes, teams,
  co-op record, row icons, placement picking for open / tiny / corridor maps, filters, hops) and
  `test_monkeyhunt_sv.lua` (init.lua with stubs: full round with fallback placement, counting only via the hook, the
  same monkey twice, removed monkeys, early end, timer end + cleanup + co-op best, host-only settings, bots never
  host, team picks and late joiners, Spike/Jake model rule, no spawn points, all-water map, in-round blocks; the cookie
  dispensers: host-only and clamped setting, placed count, away from monkeys, not counted as monkeys, late-join
  count, removed with their cookies at the end, none with 0). `test_dispenser.lua`: the dispenser itself.
- In game (DEV test bridge): `python tools/gmod_testplan.py --only monkeyhunt --out ...` with the server in the
  gamemode (`changegamemode <map> monkeyhunt`, then restart the bridge session). Checks placement (ground, no water,
  distance to players), counting per player, removed monkeys not counted, early end, timer end, cleanup, teams,
  late joiner, quick respawn, co-op end; shots of the countdown, HUD and results.

## Not seen in game yet (needs the user's eyes)
Music (helper/music, docs/music.md): the F1 menu has a *Music* section for EVERY player (pick a song, Shuffle, Off,
volume); it is client side and not part of the host-only settings. Everything above runs only in tests. To check: the gamemode shows in GMod's list as "Monkey Hunt (Ape Escape)"; the
menu layout; HUD positions at a few resolutions; the vanilla row in the corner; placement on gm_flatgrass (has no
navmesh: fallback), gm_construct (navmesh after "Generate navmesh"), a water map and a tiny map; the navmesh button
end to end (does the map reload, is the .nav saved, sv_cheats back to 0); bots in a team round; a real second player.

## README section (draft, for after the first release)

> ### Monkey Hunt (game mode)
> A separate game mode in Garry's Mod's game mode list: **Monkey Hunt (Ape Escape)**. Not in the original game.
> Monkeys are hidden at random all over the map and everyone races the clock to catch the most.
>
> 1. Start a game with the game mode set to *Monkey Hunt (Ape Escape)* (any map; on maps without a navmesh the
>    host can press *Generate navmesh* once, it takes a while and reloads the map).
> 2. The host picks the round time, how many monkeys, which kinds, and the scoring (each for themselves, two teams,
>    or everyone together against your best) in the round menu (F1 or `!hunt`), then presses *Start round*.
> 3. 3-2-1, go: catch monkeys with the Monkey Net (and stun them with your other gadgets). The round ends when time
>    runs out or every monkey is caught. Results, then the next round.
>
> **Music:** F1 > *Music*: every player picks his own Ape Escape song (or Shuffle, or Off) and volume; only he hears it.
>
> Everyone plays Spike (or Jake, picked in the context menu's Player Model). Settings are also ConVars for the host:
> `mh_time`, `mh_count`, `mh_types`, `mh_random`, `mh_mode`, `mh_dispensers`.
>
> **Cookie dispensers:** each round a few of Ape Escape's cookie dispensers (the floating cans) are placed at random on
> the map (*Cookie dispensers* in the round menu, 4 by default, 0 for none, up to 100). Hit one with your club, slingback, punch,
> hoop or Sky Flyer while standing near it and three cookies pop out (1 health each); it works again after 3 seconds.
> The dispenser is from the original game; placing them at random in every map is not. Also in Sandbox's spawn menu
> (Entities > Ape Escape > Cookie Dispenser).
