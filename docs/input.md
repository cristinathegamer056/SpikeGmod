# Gadget input (vanilla right stick, pad, mouse flick): phase 1

helper/input, 2026-12-09. User decisions of 2026-12-09: controller = GMod's own gamepad reading now, an optional
binary module later; keyboard + mouse = mouse flick. Study: docs/controls_study.md, research/NOTES.md "Controls
(vanilla)". Tags: EXE / MEASURED / GUESS (docs/ROADMAP.md).

## How it fits together
```
 client (spikegmod/input.lua)                                server (spikegmod/input_sv.lua)
 source (core/input_src.lua): pad | mouse flick | module
   -> one pad sample per 1/60 s
   -> gesture engine (core/gesture.lua, port of 0x8001325C)
   -> 30 Hz net message "spikegmod_gesture":                  -> swing machine (core/swing.lua), 1 step per
      push counter, held, spin cw/ccw, push aim, look            30 Hz tick, input 2 ticks late (MEASURED)
                                                              -> NW: SpikeSwingSeq/Serial/Kind/Lock, SpikeFacing,
                                                                 SpikeBlade; hit tests on the vanilla hit ticks
 player.lua: CalcMainActivity plays SpikeSwingSeq; SetupMove blocks walking while SpikeSwingLock
 camera.lua: Spike's facing = SpikeFacing while a swing runs (the camera recenters behind it afterwards)
```
- Aim = camera core yaw (`CameraView.Yaw()`, the same yaw camera-relative movement uses in CreateMove) + stick
  angle (stick up = away from the camera). With Spike's camera off: the eye yaw.
- Look mode (L2): no gestures (vanilla ignores the right stick there, MEASURED; gadget use in look mode GUESS).
- Non-Spike players and `spike_gesture 0`: the old attack-button swing (weapons/spike_*.lua -> Catch.StartSwing).
- Bots / test bridge: `SpikeGmod.InputSV.Inject(ply, {{x, y}, ...}, camYaw)`, `InjectFlick(ply, deg, hold)`,
  `InjectCircle(ply, period, n, dir)` play raw stick samples through a server-side copy of the same gesture engine
  (2 samples per tick, relative to the bot's eye yaw). `InputSV.Debug(ply)` returns the per-tick log
  `{tick, seq, facing, hit}`.

## Vanilla rules implemented (all from the study; the port re-read the EXE and the study's traces)
- Gesture engine (EXE 0x8001325C, disassembly in wt/controlsstudy-scratch/all.asm): m = clamp(((x^2+y^2)>>7 - 21)
  * 127/106, 0, 127); push when m >= 125 (flick if the processed stick moved > 30 units (squared >= 901) over either
  of the last two samples, else slow push; both swing); held next sample; release when |x|+|y| < 70; spin when the
  quadrant-change sum over the last 30 samples (weight (30 - age) >> 2, positive = clockwise) reaches |15|, kept
  while >= 8 / <= -8. Quadrants per 0x8001413C.
- **Correction to the study:** its "a full circle in 0.20 s spins, 0.25 s does not" are the script's intended
  periods. The traces show the injection ran about 3x slower (S_cw020: 10 inputs per turn over ~18 ticks = 0.6 s,
  spun; E_circle: ~1.5 s per turn, did not). The ported engine spins at about 0.5 s per turn and not at 0.8 s
  (steady circles at the rim; it depends a little on where the circle starts). So about 1.5-2 turns/s, not 4-5.
- Club: input latency 2 ticks; club:5 x8, club:6, club:7, club:2 x4 (14 ticks); stick still out: club:7 x3 then
  club:1 loop until release, then club:2; spin replaces club:7 (after club:6) or starts from club:1: club:10 (cw) /
  club:11 (ccw) at 30 deg/tick, after the engine stops: keeps spinning until Spike faces the stick (or the camera
  once the stick is let go) within 15 deg (rule GUESS, fits all 4 traced ends; cap 15 ticks), then club:12/13 x5,
  club:1 x1, then club:2 x4 (or club:1 loop / spin again if the stick is out/spinning).
- Turning: during club:5/6/7 toward the PUSH direction (latched; MEASURED: the facing went 90, 60, 30, 3 and stayed
  while the stick kept moving), during club:1 toward the stick 2 ticks late. 30 deg/tick (EXE 0x155).
- Repeat: push during club:5-7 ignored; push during club:2 -> one normal-anim tick, then club:5 (R_gap traces).
- Net: net:0 x11 (turning), net:1 x1, net:3 x7; net:1 loops while held; no spin.
- Swing stops a run, no walking while the gadget is up (SpikeSwingLock, every swing phase).
- Replays: tests/lua/test_swing.lua plays the study's injected stick inputs (tests/lua/data_stick_traces.lua) through
  gesture + swing and matches the traced anim timeline tick for tick for E_circle_cw, S_ccw015 (also the end
  facing -96), N_flickR, N_hold, R_gap015/033/038 (033 one tick later throughout: that run's first push was logged a
  tick late). Not reproduced: S_cw020's two mid-spin breaks (the sum sits on the threshold; sample timing inside a
  tick unknown) and R_gap030 (a push at club:2 tick 1 that the game ignored; our rule queues it).

## helper/controls (2026-12-10): vanilla pad-map rules on top of this
Master table and evidence: docs/controls_study.md. Summary: a gadget starts only from the states its rows allow (no
swing while walking, swimming, hurt...; input_sv.lua GateStart, the push waits while the stick stays out); face
buttons: the last of triangle / square / circle / cross wins, no change while swimming; R3 from every source; L1 / L2
rules (L2 look only when standing / treading water, else a refusal sound; L1 / L2 leave look and targeting; L1
recenter gate + sound 4); R1 in plain look jumps out of it; D-pad in look mode; proportional look stick (processed
stick, EXE 0x800140A8); L3 crouch only with the stick centred, crawling without L3; Select = gadget menu (B on keys),
Start = GMod's menu; GMod's own pad binds swallowed for Spike (spike_pad 1); GMod joystick move inside the dead zone
zeroed.

## ConVars
| ConVar | Default | Meaning | Tag |
|---|---|---|---|
| spike_gesture (server, replicated) | 1 | Spike uses right stick / mouse flick; 0 = attack button for everyone | - |
| spike_input | auto | auto / pad / mouse / module: which source feeds the stick (auto = last used within 2 s, GUESS) | - |
| spike_flick | 1 | mouse flick on | NOT VANILLA |
| spike_flick_speed | 12 | pixels per 1/60 s that count as a flick (720 px/s) | GUESS |
| spike_flick_linger | 6 | samples (0.1 s) a flick keeps the virtual stick out | GUESS |
| spike_flick_turn | 2 | pixels per sample below which a held gadget does not turn | GUESS |
| spike_key_gadget_hold | MOUSE1 | keeps the gadget up (stick held out); pressing it with no movement pushes straight ahead | GUESS key |
| spike_key_flick_mod | MOUSE2 | hold to flick while the mouse also moves the view | GUESS key |
| spike_pad | 1 | read a pad through GMod (needs `joystick 1`) | - |
| spike_pad_rx / _ry / _lx / _ly | ANALOG_JOY_U / R / X / Y | analog axes of the sticks | GUESS (check in game) |
| spike_pad_invert_y | 1 | pad Y axes grow downward | GUESS |
| spike_pad_gaits | 1 | the pad's left stick moves Spike (raw stick to the vanilla movement core: walk/jog/run, speeds EXE) | - |
| spike_slots | 1 | face buttons / number keys 1-4 pick gadget slots | - |
| spike_gadget_slots | spike_club,,,spike_net | slot 0-3 (triangle, square, circle, cross); default = the research save | MEASURED layout |
| spike_key_gadget_menu | B | the gadget menu (vanilla Select) | CHOICE key |
| spike_rumble | 1 | pad vibration at the vanilla moments (spikepad module only) | - |

Server constants (code, GUESS): stale hold 0.5 s without client messages; 90 messages/s cap.

## Mouse flick and spike_cam_mouse
- Default (Spike's camera on, `spike_cam_mouse 0`): the mouse does not move the camera (vanilla), so all mouse
  movement feeds the flick stick while Spike holds the club or net (InputMouseApply swallows it).
- `spike_cam_mouse 1` (mouse orbit, not vanilla) or `spike_cam 0` (GMod's own mouse look): the mouse moves the view
  as usual; flicks only work while the modifier (`spike_key_flick_mod`, MOUSE2) or the hold key (MOUSE1) is down,
  and during that time the mouse does not orbit/turn the view.
- Circling: the stick turns with the mouse's movement direction, so one mouse circle = one stick circle; the engine
  needs roughly 1.5-2 circles per second at flick speed to spin (vanilla rule, see the correction above).

## Pad (GMod native, phase 1)
- XInput only (GMod's inputsystem). A DualSense works through Steam Input (it shows as an Xbox pad): sticks,
  buttons, triggers; no DualSense rumble. Needs `joystick 1` in the console.
- Right stick -> gestures, face buttons: Y/triangle slot 0, X/square slot 1, B/circle slot 2, A/cross slot 3
  (Back = Select, Start = Start, R3 = slingback ammo; GMod's own binds of the pad buttons are swallowed for Spike),
  RB/R1 or RT/R2 -> jump, left stick -> the vanilla movement core (helper/movement2: ONE movement authority). The
  input path only puts the raw stick in the usercmd (MoveCore.padCmd: analog forward/side, movement key bits cleared;
  inside the vanilla dead zone the usercmd and keys are left alone); the core picks walk (m 1-70) / jog (71-124) /
  run (>= 125), speeds, turning and the jog/walk/run anims (research/NOTES.md "Movement (vanilla)"). No +speed, no
  speeds of its own. GMod's own joystick binds (joy_*/bind) still fire: if A is bound to +jump in the user's config,
  cross both picked the net and jumped: helper/controls swallows every pad-button bind for Spike while spike_pad is
  on (360controller.cfg read: A +jump, B +reload, LB/RB invprev/invnext, Back +showscores, Start pause, L3 +duck,
  R3 +speed, D-pad undo / +voicerecord / noclip / +menu, triggers +attack / +attack2).
- Pad camera: D-pad = orbit / height, L1 = recenter, L2 = look mode (module and GMod pad; vanilla layout).
- Keyboard gaits: spike_kb_gait (default 2 = keys jog, Shift runs, Alt walks; user choice 2026-12-09) / spike_kb_walk_m / spike_kb_jog_m (spikegmod/movement.lua).

## Binary module gmcl_spikepad (phase 2, helper/dualsense; optional)
Source: `module/spikepad/` (C++17, plain Windows HID: SetupDi + HidD_* + overlapped ReadFile/WriteFile, no extra
libraries). GMod headers: `module/spikepad/vendor/gmod-module-base` (Facepunch/gmod-module-base, pinned commit and
licence note in its NOTICE.txt). Binaries are never committed.
- Reads a **DualSense** (also Edge) or **DualShock 4**, by USB or Bluetooth (USB report 0x01; BT full reports 0x31 /
  0x11 and the plain BT report 0x01), on a background thread; Lua only copies the latest state, so nothing blocks.
  No pad: everything reads zero / false; a pad plugged in later is found within 2 s. Unplugging is handled.
- Opened shared (read + write sharing): **Steam Input / DS4Windows can run at the same time**. If another program holds
  the pad without write sharing, it opens read only (no rumble). Steam may send its own output reports; a rumble of
  ours can then be cut short (GUESS, not seen). Rumble reports only flag the motors as valid, so Steam's lightbar /
  LEDs / trigger settings stay as they are.
- Report layouts: PUBLIC INFO (Linux hid-playstation driver structs). Seen live on this PC (2026-12-09): DualSense
  USB, input 64 bytes, output 48, ~270 reports/s, sticks/buttons decoded (harness, read only). BT and DS4: unit tests
  only (test_core), not seen on a real pad.

Lua contract (`require("spikepad")`, client only; spikegmod/input.lua already loads it when
`util.IsBinaryModuleInstalled("spikepad")`, as source "module", priority 3):
| Call | Returns |
|---|---|
| `spikepad.Poll()` | `rx, ry, lx, ly, buttons, l2, r2, connected`: sticks -128..127 (x right, y UP, the game's convention: x = raw - 128, y = 127 - raw), buttons = Ape Escape's pad bits (L2 0x1, R2 0x2, L1 0x4, R1 0x8, triangle 0x10, circle 0x20, cross 0x40, square 0x80, select 0x100 (Create / Share), L3 0x200, R3 0x400, start 0x800 (Options), up 0x1000, right 0x2000, down 0x4000, left 0x8000; extras PS 0x10000, touchpad 0x20000, mute 0x40000), triggers 0..255 analog, connected bool. L2/R2 bits from the analog value >= 128 (GUESS 50 %, as in the controls study) |
| `spikepad.Rumble(left, right, seconds)` | bool. left = strong (low-frequency) motor, right = weak (high-frequency) motor, 0..255; replaces the running rumble; seconds <= 0 stops; capped at 5 s. false = no pad that can rumble now |
| `spikepad.Info()` | `connected, kind ("dualsense", "dualsense_edge", "ds4", ""), bus ("usb", "bt", ""), canRumble` |
| `spikepad.Version` | 1 |

### Build (developer)
Needs Visual Studio 2022+ or Build Tools with "Desktop development with C++" (MSVC + the bundled CMake). On this PC:
VS 2022 Community (MSVC 14.44) and Build Tools 2026 (MSVC 14.52, used), Windows SDK 10.0.26100.
```
module\spikepad\build.bat build\spikepad
```
Outputs (static CRT, depend only on kernel32 / setupapi / hid): `x64\Release\gmcl_spikepad_win64.dll` (GMod x86-64
branch, `bin\win64`), `Win32\Release\gmcl_spikepad_win32.dll` (32-bit main branch), plus `test_core.exe` (unit tests
of the report decoding / rumble reports / CRC, no pad needed) and `spikepad_harness.exe` next to each.

### Test the pad without Garry's Mod
`spikepad_harness.exe [seconds] [--rumble]` prints the pad (kind, USB/BT, report sizes) and then its state 10 times a
second: stick values, triggers, button names. `--rumble` first runs the strong motor 1 s, then the weak motor 1 s.
Exit 0 = pad read, 2 = no pad found. It can run while Garry's Mod and Steam are running (shared open).

### Install (needs the user's OK each time: it is OUTSIDE our addon folder)
1. Copy `gmcl_spikepad_win64.dll` into `GarrysMod\garrysmod\lua\bin\` (create `bin` if missing). On the 32-bit
   main branch copy `gmcl_spikepad_win32.dll` instead.
2. Restart Garry's Mod. In the console: `lua_run_cl print(util.IsBinaryModuleInstalled("spikepad"))` -> true.
   `spike_input module` forces it, `auto` (default) uses it whenever the pad is touched.
3. Uninstall: delete the DLL. Players copy it by hand; it cannot go on the Workshop. Never copied by a helper.

## Rumble (spikegmod/rumble.lua + core/rumble.lua, loaded by autorun/spikegmod_rumble.lua)
Only through the module, only while the module is the input source in use; ConVar `spike_rumble` (1 / 0, like the
vanilla vibration option byte 0x800F4488). Vanilla: SetRumble(motor, value, ticks) EXE 0x80014168, research/NOTES.md
"Rumble (vanilla)". Large PS1 motor -> pad left (strong) motor at the same value; small PS1 motor (on/off) -> right
(weak) motor at 255 (GUESS); 1 tick = 1/30 s (GUESS: the countdown runs in the pad routine, rate not measured).
| Event (how we detect it) | Vanilla | Tag |
|---|---|---|
| Spike hurt (server PostEntityTakeDamage, not fall) | large 150 for 12 ticks | EXE 0x80062540 |
| Fall damage (DMG_FALL) | large 240 for 8 | EXE 0x800667C0 / 0x80066818 |
| Landing (client, the landing-sound rule) | small on for 1 | EXE 0x8006685C (hard landing, sound 19 branch) |
| Club stuns a monkey (nearest Spike swinging the club within 200 u, GUESS) | small on for 1 | EXE 0x800631A0/D0, purpose GUESS |
| Hazard surface (not in GMod yet) | large 240 for 5 | EXE 0x80067310 |
No rumble in vanilla for club swing, club spin, net swing or a catch (EXE: no call reachable from the club / net
gadget code). Vanilla soft landings (sound 18) do not rumble; we play 19 for every landing, so every landing pulses.
After fall damage vanilla does not also pulse the landing motor; ours does (1 tick, negligible).

## Not done / GUESS
- Hit ticks are the vanilla anim events (GAME DATA, disc entry 8 +0x291BC / +0x2A14C; core/swing.lua M.HIT): club:5
  tick 5 (frame 4 sphere) and tick 6 (frame 5 sphere), net:0 tick 10 (frame 9 sphere); club:6 / club:7 have none.
  Volumes: core/gadget_rules.lua (helper/feelprep). The type-6 event is decoded (helper/flinch, EXE 0x8007C468: two
  spheres on the club itself). Spin (club:10/11 and ends, attack type 0x14 = flinch, vanilla): its two spheres in
  the spin poses, swept all round Spike and live every spin tick (GUESS: the game tests the current facing only).
  club:5 tick 7 = the frame 6 type-6 volume (key club_f6: two bodies on the club, 232 / 321 PSX ahead, 87 up, r 176 /
  144; stun), wired by helper/movefix.
- Blade scale 0.5 -> 0.86: the value is networked (SpikeBlade) but NOT drawn: club.mdl is one static prop with the
  blade baked in at 0.5 (builder/gadgetmodels.py), so it cannot be scaled alone. Needs the blade as its own model or
  bone (builder change, next step).
- Rumble: only with the spikepad module (above); the tick length and the small-motor strength are GUESS.
- Movement: the slide in club:5 is GMod friction (vanilla 27 -> 0 units/tick over 8 ticks); jumping during a swing
  is allowed (not measured); client prediction reads SpikeSwingLock from the network (a tick of jitter possible).
- Spin-end rule, net hold turning, net repeat, held club after a spin end: GUESS (see core/swing.lua).
- Transport (net message at 30 Hz, not the usercmd): a design choice; the swing itself runs on the server.

## Check by hand (needs the user's eyes; test plan step 23)
1. Pad (Steam Input on for a DualSense, `joystick 1`): right stick flick swings toward the stick (camera-relative),
   held = club up and turning, fast circles spin; if a stick reads wrong, swap `spike_pad_*` axes / invert.
2. Face buttons pick club (triangle/Y) and net (cross/A); R1/R2 jump; left stick walk/jog/run.
3. Mouse flick feel: threshold (`spike_flick_speed`), hold on MOUSE1, circling to spin; with `spike_cam_mouse 1`
   the MOUSE2 modifier.
4. Number keys 1 and 4 pick club / net; 2 and 3 fall through to GMod's weapon menu.
5. The swing anims in game (club_swing_*, club_spin_* names; club_swing_4 / net_swing loop while held) and Spike's
   turn; the camera recentering behind the new facing.
