# RC Car (gadget index 7)

helper/rccar, 2026-12-10. User decision: the RC Car next, exactly like vanilla. Static study of the EXE
(build/archive/controlsstudy-scratch/all.asm) and the RAM captures (research/captures); the research copy was not run.
Tags as in docs/ROADMAP.md.

## Files
- `core/rccar.lua`: the rules, pure Lua (every number with its EXE address). Tests: `tests/lua/test_rccar.lua`.
- `entities/spike_rccar_car.lua`: the car (30 Hz ticks, world traces, hits, sounds, effects). Tests (on the GMod stub):
  `tests/lua/test_rccar_sv.lua`.
- `weapons/spike_rccar.lua`: the remote (Q menu "Ape Escape", slot 1 pos 8) and the client camera hook.
- Glue (marked `helper/rccar`): `input_sv.lua` (GADGET kind, `IN.RCCarStick`, `IN.RCCarPut`, net `spikegmod_rccar`,
  removal on respawn, `Debug().rccar`), `input.lua` (slot again / R3 / reload = put down, flag 64 streams the stick,
  `RightM`), `camera.lua` + `core/camera.lua` (car camera), `entities/spike_monkey.lua` (car as threat, monkey shots
  blow it up), `core/controls.lua` MENU_GADGETS[7], `player.lua` START_GADGETS, `gadget_draw.lua` GADGETS,
  `core/shadow_proxy.lua` (the remote's shadow copy).
- Builder: `gadgetmodels.py` RCCAR (`rccar.mdl` = item 7, `rccar_car.mdl` = item 11), `soundexport.py` rows
  rccar_motor / rccar_rev (id 22 split), rccar_stop 23, rccar_put 46, rccar_splash 114, rccar_poof 121.
- Testplan step `rccar` (tools/gmod_testplan.py).

## Vanilla behaviour (EXE)
| What | Value | Evidence |
|---|---|---|
| Put down | the held gadget's button again (select fn 0x8007AC64 case 7 = 0x8007ADF4) or R3 (0x8006328C); refused while swimming (posture 0xC0); a car still launching: nothing; a car out: removed, new one put down; sound 46 (2-D) | EXE |
| Spawn | at Spike's feet, his facing, v = 0, body r 64 h 64, 10 launch ticks | EXE 0x80099360 |
| Launch | 10 ticks at Spike's facing >> 8 = 16 PSX a tick: 160 PSX ahead | EXE 0x80099500; MEASURED ~150 |
| Gravity | vy = max(vy, -14) + 7 a tick | EXE 0x800994D8 |
| Steering | Turn(stick world vector, facing, 0x155 = 30 deg a tick), only with the stick out and on the ground | EXE 0x8009968C |
| Speed | target = facing * m / 12288 (m 125 -> 41, 127 -> 42); per axis v approaches the target by 4 a tick; stick released: brakes 4 a tick | EXE 0x800996A8, 0x80099A20; MEASURED 41 |
| Air | keeps its velocity, no steering | EXE 0x800997B4 |
| Steep ground | an axis steeper than 45 deg (gradient > 0x200): target = v + 0xE00 / gradient (slides down) | EXE 0x80099714 |
| Ground | a heightmap: a step lower than h / 2 is climbed at once; vy = ground - y on landing (so ramps throw it up); more than 255 up in a tick: gone | EXE 0x80072DCC |
| Walls | position pushed out, velocity unchanged (it stays against the wall, motor revving) | EXE 0x80072738 |
| Hit body | speed^2 >= 901 (>= 30.02 a tick) and held: sphere r 80 at +32, attack 0x22 = stun (monkeys); never Spike | EXE 0x800997C0, 0x80078088 |
| Hit on the car | any attack body of record kind 6 / 7 / 12 / 13 touching the car's body (type-2 record, hit word +0x50 = class 0xB): kind-6 blast (the explosive pellet's, attack 0xE36, Spike's), effect 0x102, sound 121 (2-D), gone; the remote can put a new car down at once (+0x70 = 0). Which sources: see "What blows it up" | EXE 0x80099978, 0x80085630, 0x80078088 |
| Water | splash (effect 0x100, sound 114), ripple every 8 ticks, gone after 31 ticks (0x102 + 121) | EXE 0x80099898 |
| Remote put away | the car parks (v = 0, falls) and stays | EXE 0x80099BFC |
| End | recall (put down again), respawn / level restart, the poofs above. No timer, no range limit | EXE (none found) |
| Motor | loop 22 at the car; off when |vx|+|vz| < 3 (sound 23 at the car); pitch word 0xD00 + change of speed^2, 0..0x1FFF | EXE 0x80072A14 |
| Rumble | none | EXE (no call in the car code) |
| Spike | left stick still moves him; main anim 1 family while holding the remote | EXE 0x80060A30; MEASURED L_7_rc.json |
| Monkeys | while Spike holds the remote, each monkey's threat is the car when it is nearer (posture idle) | EXE 0x80042564 |
| Camera | follow camera on Spike; car further than 384 (x / z) and stick out: yaw offset decays by (64-a)/(65-a), a = 16..40 from the car's depth (0x2900 / depth + 16, * 40 / 32), instead of the still recenter; flag +0x81 (set at put-down, rig init, stick >= 21; cleared by L1): "behind" = from Spike toward the car | EXE 0x8004A978, 0x8004AA58, 0x80049878 |

## What blows it up (helper/rcblast, 2026-12-10; static EXE, the research copy was not run)
The collision pass 0x800725C0 runs each attack record by kind (jump table 0x800A5D40): kinds 6 / 7 / 12 / 13 / 8 / 14 /
15 -> 0x80078088 (bodies of kinds 1-5: Spike 1, the car 2, monkeys 3, others 4 / 5); 16 -> 0x80077D18 (Spike only);
17 -> 0x80077EE8 (kinds 3-5 only). In 0x80078088 the car's body (kind 2) is skipped only when the attack's owner is the
car or the car's word is already set this pass; there is no owner / team test, so Spike's own attacks hit it. Kinds
6 / 7 / 12 / 13 write 0xB0000000 | attack << 12 | code into the body (0x800784A4); 8 (nets) writes only kind-3 bodies;
14 / 15 write class 0xE / 0xF. The car body test is flat (0x80078338): horizontal < r + 64, vertical gap from the body
centre (32 PSX up, 0x80077C28) < r + 32.

| Source | Record | Blows it up |
|---|---|---|
| Club swing club:5 frames 4 / 5 (spheres 296 / 280 up, r 144) | kind 6, 0x800646B4, owner Spike | yes, but they pass over a car on Spike's ground |
| Club swing frame 6 blade bodies, crawl swing (128 up) | kind 6, 0x8007C468 / 0x800646B4 | yes |
| Club spin (blade bodies) | kind 6, 0x8007C468 | yes |
| Monkey Net, Water Net | kind 8, 0x80064798 / 0x80064838 / 0x8007C948 | no |
| Slingback pellets: normal, explosive, homing | kind 7, 0x8008511C | yes |
| Explosive pellet's blast (and the car's own blast) | kind 17, 0x80085D04 | no (kinds 3-5 only: never Spike, never the car) |
| Super Hoop ring bodies | kind 6, 0x80098C54 / CFC / DA4, owner Spike | yes; Spike bounces off as off a monkey |
| Magic Punch glove bodies | kinds 13 / 12, 0x8007A954 / 0x8007A9FC | yes; no punch contact (class 6, not 0xA) |
| Sky Flyer rotor body: flyer held (+0xF2 = 6), anim 0x84, vy < -7: 256 up, r 128, attack 0x12 | kind 6, 0x80063270 | yes (a car above Spike) |
| The car's own fast body | kind 6, 0x80099878, owner the car | never itself |
| Monkey shots: bullets, blaster, missile, rock, bomb, tantrum 3 / 4 (r 200, 64 up), the peel's trip body (r 128) | kind 6, 0x80059AE4 / 0x800581E8 | yes |
| Spike walking into it, a monkey bumping it | bodies (kinds 1 / 3) never test bodies | no |
| Level sensors (switches) | kind 9, 0x800788B8 | read the car, do not hit it |
| Walls, falling, water | the collision pass | poof (121 + 0x102, no blast): push-out > 96, rise > 255, death surface, 31 ticks in water |

Blast: 0x80085630(pos, 0, 6) -> projectile kind 6 (0x8008557C: attack 0xE36, no sounds of its own, no rumble; calls
0x8006ED78(pos, 0, 470, 0), an 8-slot ring of 15-tick events also used by the club hit effect: reader not found, not
ported), its body = kind 17, radius 48 t PSX (t = 1..9), long stun on monkeys, never Spike. No rumble or camera shake in
the car code.

Port: core/rccar.lua `BLOWN_BY`, `touches` (the flat test), `volume_touches` (club / spin / crawl volumes),
`flyer_body`; the car's `GadgetHit`, `SpikeGmod.RCCars`, `SpikeGmod.RCCarAttack`; hit tests that now find the car:
catch.lua `HitTest` -> `CarHit` (club volumes, no line of sight as vanilla), `SlingHit` (car branch, opts.source),
the pellet (`touching`, and its world trace no longer ricochets off the car's box), hoop / punch (`hoopTargets`
lists the cars), the flyer body (`IN.FlyerBody`, new: also flinches monkeys / hits NPCs above Spike), monkey shots
(`carHit`), tantrum blasts, the peel's trip body, the bomb's ground blast. Line-of-sight traces of the club / net no
longer stop at the car's box. Testplan step `rcblast`.

## GUESS / CHOICE in the port
- CHOICE: the car's world body is a 32 x 32 x 8 u box from 8 u up (EXE cylinder r 64 h 64; below 8 u = ground).
- CHOICE: players, monkeys and shots do not block the car; props and NPCs do. Players walk through it
  (COLLISION_GROUP_WEAPON, GUESS that bullets still hit it).
- CHOICE: any GMod damage (bullets, explosions, NPCs) from someone other than its owner blasts it; the owner's GMod
  damage does not (his gadgets hit it through their vanilla bodies instead, and his explosive's blast must not).
- CHOICE (helper/rcblast): other players' gadgets blow it up like the owner's, spike_pvp on or off (the monkey-attack
  rule; vanilla has no owner test). Another player's fast car blows it up (vanilla has one car).
- GUESS (helper/rcblast): the missile's / rock's body counts all the time against the car (vanilla only near Spike);
  the bomb's ground blast uses its flight radius (as for players). The flyer body reads last tick's vy.
- CHOICE: hits: monkeys = the club stun, players (spike_pvp) = the club freeze, NPCs / props = npc_damage "stun"
  (20 x spike_gadget_damage, DMG_CLUB, pushed along the car); every target once per 30 ticks (the hoop ring's rule).
- CHOICE: stuck inside something (StartSolid) = the EXE's push-out > 96 poof. Fell out of the world: gone.
- GUESS: the first update the tick after the put-down; the motor's pitch starts at 0xD00 for each new car.
- GUESS looks: dust = "WheelDust", splash / ripple = "watersplash" / "waterripple", gone = "Explosion" (0x102 as the
  monkey shots); the radio effect between remote and car (0x8006D044) is not ported.
- Sound 22 is two keys (GAME DATA script): a one-shot rev with a pitch slide, and at 0.1 s the looped engine. Exported
  as two files: the loop is the raw looped sample (seamless), pitched live; the rev plays at each motor start.
- helper/gadgetfix: Spike's "holding the remote up" family is ported: it is the main hold family 1 / 4 / 7 / 11-13 /
  20 (EXE 0x80065694: gadgets 2 / 5 / 7; the RC car has no anim set of its own), the same as the punch and the radar.
- Not ported: level
  objects that react to the car (switches 0x8008EBB8 / 0x8009079C / 0x80094CFC, carrier 0x8008A114), the car's blob
  shadow (GMod's RTT shadow of the entity instead).

## Check by hand
Hold the RC Car (cell 7), press its slot key again (or reload / R3): a red toy car pops out ~40 u in front of Spike
with a sound. Right stick (or the mouse with the hold key) drives it: quick acceleration, hard turns toward the stick,
motor pitch rising with speed, a short sound when it stops. Spike keeps walking with the left stick. Drive it far
away: the camera swings round Spike toward the car; L1 stops that until the stick is pushed hard again. Fast into a
monkey: stunned. Into water: splash, gone after ~1 s. A monkey shooting it: blast. Your own club (the end of the swing,
low), spin, slingback pellet, punch, hoop ring: blast too, and the remote puts a new car down at once; the net and an
explosive's blast next to it: nothing. Put the remote away: it stays
parked; respawn: gone.
