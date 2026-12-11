# Camera study: vanilla Ape Escape -> Garry's Mod (proposal; implemented on helper/camera, see the end)

Source of every number: research/NOTES.md, section "Camera (vanilla)" (measured in the research copy plus the
disassembly of the follow camera 0x800495F4). PSX units x 0.25 = GMod units (exporter scale). 1 tick = 1/30 s.
Anything marked GUESS was not measured.

## What vanilla does, in one paragraph
A third-person "leash" camera. It looks at a point ~223 PSX units (56 GMod) above Spike's feet, from 498 (124.5)
above his feet and 850-990 (212-248) behind, pitched ~18 deg down. The look-at point follows Spike with 1/32 smoothing
(plus a velocity lead, so no lag at constant speed); the eye moves halfway to its desired spot each tick and keeps
whatever horizontal distance it has, as long as it stays in [864, 1376] (216-344 GMod). It swings behind Spike slowly
(1/64 of the angle per tick) while he runs, never while he runs straight at it, and recenters (accelerating) after he
has stood still for 18 ticks (0.6 s). Vertical follow is slow (1/32), so jumps hardly move it. Walls are not ray-
tested: terrain-height probes shorten the distance (48/tick, min 384 = 96 GMod) and keep the eye above the ground.
Movement is camera-relative. FOV: 60.7 deg horizontal, 52.5 deg vertical (H = 328 on a 384x240 frame).

## Controls
| Vanilla | Effect (measured) | GMod binding (proposal) |
|---|---|---|
| D-pad left/right | rotate around Spike 2.99 deg/tick (89.6 deg/s) while held | two bindable keys (default: arrow left/right) |
| D-pad up/down | raise/lower the eye 48/tick (12 GMod); springs back (1/32 per tick) on release | arrow up/down |
| L1 | recenter behind Spike: 1/8 of the angle per tick, up to 24 ticks; distance -> ~992 (248) | bindable key (default: middle mouse? GUESS) |
| L2 | toggle first-person look; Spike hidden and frozen | bindable key |
| L2 mode, left stick | yaw 2.73 deg/tick; stick up = look down; pitch -41.4 / +20.5 deg | WASD in look mode (W = look down, inverted as vanilla) |

Mouse look does not exist in vanilla. Faithful default: mouse does nothing to the camera (ConVar
`spike_cam_mouse 0`); an opt-in 1 for players who want it (not vanilla, off by default).

## How to build it in GMod (one client module + a tiny shared part)
1. **Pure Lua core `core/camera.lua`** (testable with stubs, like the other core modules): the state of rig 0 (eye,
   target, yaw, dist, still/moving ticks, L1 countdown, D-pad rates) and a `step(state, input)` that is a straight port
   of 0x800495F4 at a FIXED 30 Hz tick, in PSX units and 4096-angle integers (same rounding), converted to GMod only
   at the end. Unit tests replay the measured logs (rest pose, D-pad, L1, run sideways, run at camera) and compare.
2. **CalcView** (client): run `step` for every 1/30 s that has passed, interpolate eye/target between the last two
   ticks for smooth 60+ fps, return `origin = eye`, `angles = (target - eye):Angle()`, `fov = 66.6`, `drawviewer = true`
   (ShouldDrawLocalPlayer true outside look mode). 66.6 is the Source 4:3 horizontal fov whose vertical is 52.5 deg
   (matches vanilla framing on any aspect); the alternative 60.7 matches the horizontal only. Pick 66.6 (GUESS which
   the user prefers).
3. **Camera-relative movement** (shared, CreateMove / StartCommand): set the command's view yaw to the camera yaw and
   pitch 0, so forward = away from the camera, exactly as vanilla. Spike's model faces his movement direction, not the
   view: set the render angles from velocity in the animation hook (Spike turns instantly in vanilla? GUESS: measure
   his turn rate later). The server already trusts cmd view angles, so multiplayer works without extra netcode.
4. **"Behind Spike" yaw** = Spike's facing (the model yaw from step 3), the same input vanilla uses (obj+0x60).
5. **Look mode (L2)**: eye = feet + 50 (200 x 0.25), target 512 (2048 x 0.25) ahead; stick/keys rotate it at the
   measured rates and limits; `drawviewer = false`; block movement (zero the move in CreateMove); ~12-tick blend in
   and out (the vanilla blend counter).
6. **Occlusion**: vanilla probes terrain height only. Closest faithful option in Source (no height map): every tick
   trace a hull (4x4x4) from the target to the desired eye; if blocked, apply the vanilla rule (after 5 blocked ticks
   shrink dist by 12 GMod/tick, floor 96; after 13 clear ticks recover the preferred distance by 1/4 per tick). Keep
   the eye >= 32 (0x80 x 0.25) above the ground under it (trace down). Differs from vanilla on vertical walls, which
   vanilla ignores (it would show the wall); an exact copy would clip through props, so the trace is the proposal.

## What maps 1:1 and what cannot
- 1:1: all distances/heights (scaled), smoothing factors, recenter rules, D-pad/L1/L2 behaviour, FOV (vertical),
  camera-relative movement, look-mode limits. Running the core at 30 Hz keeps the integer maths and timings exact.
- Not 1:1: analog stick speeds on keyboard (keys = full tilt; analog only on a gamepad, rates proportional: GUESS);
  occlusion (rays vs terrain height map, see 6); the special/event cameras (not needed for the sandbox map); the PS1
  y-squash (0.742 lens) is a pixel-aspect correction, not reproduced.
- Gadgets: vanilla swings toward the RIGHT-STICK direction relative to the camera, and the camera ignores swings.
  With the camera-relative yaw from step 3, the current SWEPs (swing along the view) will swing "away from the camera"
  instead of the stick direction; a later task can map swing direction to keys/mouse (GUESS, design needed).
- First-person view model (today's GMod default) is NOT vanilla and goes away; the gadget is only seen in Spike's
  hand in third person (gadget_draw world model).

## Open (needs the user's eyes or more measurement)
- Key bindings (defaults above are GUESS).
- Spike's own turn rate (model facing vs stick), velocity-lead scale, analog stick rates.
- Whether to offer mouse look at all (default off = vanilla).

## Implemented (helper/camera, 2026-12-09)
Code: `addon/spikegmod/lua/spikegmod/core/camera.lua` (pure port, PSX integers), `core/cam_ctl.lua` (ticks, keys,
facing rule), `spikegmod/camera.lua` (client glue). Tests: `tests/lua/test_camera.lua`; bridge step `cam` in
`tools/gmod_testplan.py`. Every value carries its tag (EXE / MEASURED / GUESS) in the code.
- **User decisions applied:** FOV 66.6 = vertical match (core `M.FOV` derives it: 2 atan(120/(328 x 0.742)) = 52.5
  deg vertical; Source fov is horizontal at 4:3, 2 atan(tan(26.25 deg) x 4/3) = 66.6). Mouse look off
  (`spike_cam_mouse 0`; 1 = non-vanilla orbit, said in its help text). First-person view model removed (SWEPs return
  true from PreDrawViewModel, no view-model placement code left); look mode is the only first person.
- **Port checked against the logs (offline replay):** rest pose exact (eye 498 up, target 223 up, dist 846), D-pad
  right 29 ticks exact (yaw 4058, eye 2120,-2034,-3134), D-pad up heights exact tick by tick (-546 ... -1011),
  release recenter (17 ticks wait, 1020 -> 1004), L1 offsets within 1 unit, L1 dist ~987.
- **Found while porting (EXE):** the rig's sqrt is libgte SquareRoot0 (table floor(sqrt(i) x 512), i = 64..255,
  rebuilt by formula and identical to the game's): it reads 849 as 846, which is why the rest distance sits below
  the band floor 864, and why the distance creeps inward after a run (walkfwd.json 889 -> 858). The 31 units
  "ahead" and the 223 (not 238) target height at rest are the dead bands of the truncating 1/32 and 1/16 smoothing
  (focus = Spike's feet). The occlusion probe runs twice per blocked tick, so the shrink starts on the 3rd blocked
  tick (count 5), and recovery after ~7 clear ticks while the 6-tick blocked timer runs.
- **GMod adaptations (not vanilla, closest option):** terrain probe = trace down (world brushes) from the probe
  point, "inside a wall" = ground far above; eye occlusion = hull trace (4 units, GUESS) from target to wanted eye,
  world brushes only (GUESS: props ignored), with the vanilla shrink/recover rules; ground clamp as vanilla. Ticks
  at a fixed 30 Hz on RealTime, interpolated per frame; more than 8 ticks behind drops the rest. Teleport (>256
  units in a tick, GUESS) re-inits the rig as a spawn does. Noclip, vehicles, death and spectating use GMod's own
  view (vanilla has no noclip).
- **GUESS / not ported:** Spike state mapping (grounded = walk/run states 0x20/0x30/0xA0), states 0x40/0x50/0x80,
  water mode, flag 0x800F4350 bit 0 (eye lead on), gate 0x8005DC78 (open), scratch 0x2C (= feet y), the L1
  handler (goal = behind Spike, MEASURED effect), the look-mode exit blend (same x3/4 as entry), float stand-ins for
  rsin/rcos/ratan2/VectorNormalS (may differ by a unit), the projection used by the two falling rules, Spike's
  facing rule in GMod (velocity direction; aim while swinging; turn rate instant), keys (proposal below).
- **Default keys (PROPOSAL, client ConVars `spike_key_*`, plus bindable commands):** arrows = D-pad (rotate /
  height), MOUSE3 = L1 recenter, G = L2 look toggle; in look mode WASD look (W = down, vanilla inverted).
