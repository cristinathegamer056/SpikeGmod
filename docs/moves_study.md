# Spike moves: vanilla study (helper/moves)

Tags: EXE = read from the SCUS-94423 code, GAME DATA = disc tables, MEASURED = research copy (debug server),
GUESS = not settled, CHOICE = a GMod mapping decision. Units: PSX, GMod = PSX x 0.25, 1 tick = 1/30 s, 1 PSX/tick =
7.5 u/s. Spike object 0x800EC1E0.

## Anim playback (commit 58f8f97)
- Walk/jog (motion 3, 0x80061DE0): +0x8A += m << 5, 1 frame per 0x1000 -> m/128 frames per tick. EXE
- Run (motion 4, 0x80061E1C), crawl (2), swim (12), climb: 1 frame per tick. EXE
- GMod: walk/jog rate = speed / 120 u/s, run rate 1 above 112.5 u/s (core/anim_pick.lua). EXE
- Loops: vanilla wraps last -> first in one tick; Source spends (n-1)/fps, so looping SMDs get frame 0 appended. EXE
- MIN_MOVE 3.75 u/s (half a PSX/tick): CHOICE.

## Fall damage (commit d0487cd)
- Counter +0xFC: +1 each tick that ends with vy == cap 0x80000 (128 PSX/tick), else 0 (0x800633D0). EXE
- Landing 0x80066770: count >= 6 -> Damage(1), anim 75 (hard_landing), voice 9 -> 137, sound 67. EXE
- Smallest hurting drop 2122 PSX = 530.5 u (core sim). A double jump never reaches the cap. EXE (not measured live)
- 1 vanilla HP = 20 health: CHOICE.

## Idle fidget
- 0x80060780: +0x148 counts still ticks; at 901 (30.03 s) loads entry-19 bank (tick & 7, never the last), event 10
  -> anim 128. MEASURED anim 128 at count 906. The old "9 s" note was wrong.
- Bank 3 (idle_fidget_1..3, 38/38/73 frames): 128 -> 129; end of 129: 50% (cond 63) -> 130 else 129; 130 -> 129. GAME DATA
- GMod: bank 3 only, 129/130 alternate instead of the coin: CHOICE.

## Swimming
- Entering (cond 44, 0x800657F0): water type 1 and feet > 192 below the surface, not class C/E -> anim 70, pitch 0. EXE
- Turn type 4 (0x800618DC): facing turns 0x71/tick (9.9 deg) toward the stick. EXE; MEASURED (~50 deg in 5 ticks)
- Pitch target: stick: L3 -> +0x300 (dive 67.5 deg), else m*6 - 0x300 (-18 at full stick); no stick: L3 -> +0x300,
  R1/R2 -> -0x300, else 0. Max 0x20/tick. EXE; MEASURED (-18, 32/tick)
- Motion 12 (0x800620BC): anim 70 target vy -10 (rise 10/tick = 75 u/s, MEASURED); anim 71 target = body dir x 21
  PSX/tick (157.5 u/s; MEASURED ~19.5 flat after accel), x 32 with R1/R2 held (240 u/s). 3-D limiter 1 PSX/tick^2. EXE
- Buoyancy 0x80061540: tread equilibrium feet 156 below the surface. EXE + MEASURED
- Air 0x800F4DC8: max 600 (20 s), +15/tick near the surface, -1/tick deeper than 256 in anims 70/71, warnings
  (sound 35) every 25 ticks < 300, every 10 < 150, Damage(5) at 0. EXE + MEASURED (drain/refill)
- Jump out (cond 48): R1/R2 press, not L3, within 200 of the surface -> anim 8. MEASURED (anim 8 at the surface).
- Water Net gate: NOT FOUND (not the pad copy, not 0x8007A180, no unlock read in the swim code). GUESS: the dive
  is gated by the gadget; GMod convar spike_dive, default 1 (user decision 2026-12-10: the sandbox has no level
  progress, Spike can always dive; 0 = surface only).
- Swim controls (helper/react, re-read of turn type 4 at 0x800618DC): the pad word is 0x800E5478 (bit layout of the
  camera study: D-pad right 0x2000 / left 0x8000, so 0x200 = L3, 0x0A = R1 | R2). Pitch target: L3 (0x200) -> +0x300
  (67.5 deg nose down), with or without the stick; stick (0x800E5498 != 0) -> magnitude 0x800E54A0 * 6 - 0x300 (a
  light push = steep rise, full tilt = level); no stick + R1/R2 -> -0x300 (rise); else 0. Pitch moves 0x20 per tick
  (EXE 0x800619A4). The stick's direction only turns Spike (0x71/tick); there is NO stick forward/back pitch in
  vanilla. Surfacing: R1/R2 near the surface jumps out (cond 48); otherwise rise with a light stick or R1/R2.
  R1/R2 held with the stick under water strokes at 32/tick (motion 12, 0x80062124). EXE.
- GMod input (helper/react): L3 = KEY_XBUTTON_STICK1 (GMod pad) and pad bit 0x200 (spikepad module) -> IN_DUCK in
  the usercmd (input.lua), the keyboard crouch key is the same button; the Move hook reads IN_DUCK as the dive. Keys
  are a full stick (level swim); the Walk key (Alt, m 40) swims upward as a light stick does. The body is drawn
  pitched by the swim pitch (vanilla root orientation from +0x80, 0x80063764; camera.lua render angles).
- Measured with a fake pool (Fossil Field has no water: its volumes are type 0x3000), logs wt/moves-scratch/sw_*.json.
- GMod mapping (CHOICE): swim = waterlevel 3, or 2 while not standing (entry/exit unchanged); the swim replaces the
  engine move (own hull slide); GMod drowning replaced by the vanilla air meter; dive = crouch (vanilla L3), dash/up
  = jump (R1/R2).
- Surface vs deep (helper/react, live bug 2026-12-10: the old eye test said "deep" while Spike floated, the air
  drained at the surface and he drowned): movement.lua WaterFeetDepth bisects PointContents above the feet to find
  the surface; zones by the feet depth as vanilla: deep > 256 PSX (64 u: air -1/tick, deep camera), jump out
  <= 200 (50 u), else the air refills +15/tick. Tread (EXE 0x80061540: below 156 rise, above 156 sink back) holds the
  feet 156 PSX = 39 u under, so the eyes (44 u) stay out of the water. Port of the tread: target up (feet - 156) / 8
  PSX/tick capped at 10 (CHOICE: settles without bobbing; vanilla halves vy and adds 0x2000 per tick above 156).

## Climbing (0x80067CAC, anim table 0x800A5B70)
- Anims: 56 climb_grab (5) -> 57 climb_idle (59, loop); up -> 58 climb (20, loop); down -> 59 climb_down_start
  (7) -> 60 climb_down (1, held). 58 stops on frame offset 5/15. GAME DATA + EXE
- Speed: a = -(LY) >> 3 PSX/tick, up max 15 (112.5 u/s), down doubled max 32 (240 u/s). EXE
- Jump off: anim 8, vy -30, back -16. Full stick x rotates ~10 deg/tick round the pole. EXE
- Top: +0xBA == 1 -> anim 14 (29-frame loop) -> 15 (20) -> idle: probably the climb-over (GUESS, needs a look).
- 0x800681E4: bar/rope traverse, anims 61-65; jump -> 53 vy -64. No GMod equivalent (not wired).
- GMod: ladders (MOVETYPE_LADDER) = this mode (CHOICE); engine keeps direction/mount/dismount, speed set per command.

## Reactions (helper/react; EXE = disassembly of research/captures/fossil_field_ram1.bin, GAME DATA = entry 8 rows)
Contact handler 0x80066FC8 (called every tick; the hitting body = scratch, its +0x24 = damage/strength, +0x26 = knock
code). Code: core/movement.lua (M.react, M.trip, M.REACT, M.landAction), spikegmod/reactions.lua (GMod events),
spikegmod/movement.lua (pending reaction applied in the Move hook; DT flag bits 5-7 hits in a row, 26-29 blink).
- Look mode: an accepted contact clears the look flag G+0x32 (0x80048430, called at 0x8006726C before the knock
  switch, and at 0x80062570 on the anim-77 trap path); it also ends the Slingback aim (+0x46, 0x8004B510: not wired
  here). GMod: spikegmod/camera.lua LeaveLookOnHit (Spike entering knock / hurt / hurt_2 / launch / trip / swim_hurt).
- Ignored contacts (0x80067078..0x800670A4): class D (29-33, 72, 75), anim 76, anim 34, or blink 0x800F4DCE > 0. EXE.
  GMod: while protected, Spike's health invulnerability is kept running (reactions.lua Protect -> health state).
- Knock code (body +0x26) after Damage(+0x24 & 0xF):
  - 0x600 banana peel (0x800672B0): SetAnim 47, sound 74, rumble (0, 1, 5); velocity untouched. EXE.
  - 0x100 + i (0x800675A4): speed = u32 table 0x800B0264 [24, 8, 0, 16, 24, 40][i]; anim 28 (i < 2) else 27 (+ voice
    136); velocity = -dir * speed, facing = dir; speed 0 -> sound 91. EXE.
  - 0x400 + i (0x800676DC): speed, angle = u16 pairs 0x800B0250 [(0, 682), (24, 682), (40, 682), (56, 568),
    (160, 170)][i]; horizontal -dir * speed * cos, vy = -speed * sin (up); anim 43, facing = -dir, sound 95. EXE.
  - anything else (0x800677D8, monkey hits 0x200 / 0x201 / 0): same table; anim 29, facing = dir, sound 95, voice
    137. Bullet / blaster / missile / rock = index 0 = speed 0 (knocked down where he stands); tantrum blast 0x201 =
    24 at 60 deg (core sim: up 28 PSX = 7 u, lands 73 PSX = 18 u back). EXE.
  - In water (class C) any of the above: anim 76, velocity -dir * 16, blink 15. EXE.
  - Hits while in 27/28 count +0xEF; the 8th in a row (+0xEF >= 6) becomes 0x202 = knockdown at 40 PSX/tick. EXE.
  - All but the trip: rumble (1, 240, 5) and camera shake 0 (0x80048A00(0)). EXE.
- Rows / ranges (GAME DATA): 27 (21 f) / 28 (17 f) motion 1 slide -> idle; 29 (5, slide) -> 30 (1-frame loop, slide)
  until on the ground -> 31 (13, motion 6 stop) -> 32 (14) -> action 37 blink -> 33 get-up (15) -> action 37 blink ->
  idle: 48 ticks with no control plus 30 blinking ticks. 43 (20-frame loop, motion 7 air control, turn 2) -> on the
  ground: idle + landing action 12. 47 (1 frame, motion 6: target 0 through the 4/tick limiter) -> jump pressed: jump;
  |v| <= 4 PSX/tick (cond 32): 48 (13) -> idle. 75 (64 frames, motion 0) -> idle. 76 (14, motion 12) -> 71.
- Blink: 0x80066018 sets HUD +0x1E = 15; -1 per tick (0x80063580); Spike not drawn on odd values (0x80063A80).
  Order of set vs decrement inside a tick: GUESS. GMod: PrePlayerDraw skips the draw (reactions.lua).
- Hard landing: landing rows 9/10 -> 0, 36 -> 37, 54 -> 55, 43 -> 0 carry action 12 (0x80066770): fall counter >= 6
  -> Damage(1), anim 75, voice 9, sound 67, landing dust + camera shake 1 (0x8006B570). Core: M.landAction. EXE.
- Wall bump 47 / 66 (0x800668A0): called from the ground-surface code when the slope under Spike is steeper than the
  surface row's limit (+0x104/+0x106 vs table 0x800AEF60 +0xA); facing along the slope normal -> 47 (velocity / 4),
  else 66 (velocity / 2), +0xEE cleared, sound 43. Not ported (needs the vanilla slope model, see "Not done").
- Anim names (apeexport NAMES, poses checked on strip renders of the exported anims): 14 ledge_hang (hanging by the
  hands, loop; rows: jump / stick forward / solid ground behind -> 15, stick back -> 36 let go), 15 ledge_climb
  (pull up, -> idle): the top of the climb mode (+0xBA == 1, 0x80067CAC). 43 launched, 47 trip, 48 trip_getup.
- GMod mapping (CHOICE): any GMod damage that is not a fall or drowning = knock 0x200 (anim 29 chain, no push);
  DMG_BLAST = 0x201. Monkey hits use their vanilla codes (tantrum blast: attacker == inflictor). Direction = toward
  the attacker (else the damage position, else Spike's facing). A protected Spike (knockdown, blink) takes no hit.
  GUESS: no banana trip while swimming.

## Camera per Spike state (helper/react; EXE, follow camera 0x800495F4; code core/camera.lua, spikegmod/camera.lua)
The camera reads Spike +0x70 & 0xF0 (posture class << 4) each tick:
- class 8 (crawl, 0x800496FC): eye height parameter -220 (instead of -370), preferred distance 620 (instead of the
  rig's 1120); L1 does not pull the distance in (0x800499C8 takes the band path).
- deep water (0x8006B9F8: level has water and Spike y > surface + 256; checked after the crawl test, so it wins):
  preferred distance 660, target parameter vy << 5, eye parameter -(vy << 3) (vy = Spike's vertical speed).
  GMod: point 64 u above Spike's origin in water (origin = feet: GUESS).
- class 4 (jump anims 8-13, 25/26, 53/54): no falling pull-in (0x8004A14C), target y eased 1/32 instead of 1/16
  (0x8004A5D4), eye y 1/64 instead of 1/32 (0x8004A7D8).
- step kick (0x80049F04) only in classes 2 / 3 / 10 or anim 6 (idle is class 1: no kick; was "grounded" before).
- class 5 (Sky Flyer only) target/eye follow vy * 64 and a screen-top threshold of 48: no Sky Flyer in GMod, not
  ported. There is no climb (class 9) override.
- Shake 0x80048A00(kind): kind 0 = 10 ticks, x/z ((v >> 8) & 3) - 2, y +-4; kind 1 = 11 ticks, & 7 - 4, +-8; kind 2
  = 12 ticks, & 15 - 8, +-16 (LCG 0x800AE8F0, v = v * 5 + 1). A weaker kind is ignored while one runs. Per tick
  (0x80048BBC): count - 1, offsets negated, halved (toward 0) when fewer than 4 ticks are left; the final eye gets
  the offset, the final target 3/2 of it. Kind 0 = every contact-handler knock (not the trip), kind 1 = the hard
  landing (0x8006B570). GMod: started when the client sees Spike enter the state; the LCG seed per rig (CHOICE).

## Ground pound, crouch stand-up, crawl hide (helper/react, controls TODO; EXE + GAME DATA, static disassembly)
- Ground pound: rows 8 / 9 / 10 / 12 / 13 / 25 / 26 / 54 cond 11 (0x80065214: left stick class 0 and pad 0x200 =
  L3 HELD) -> 21 (4 f, motion 9) -> 22 (5 f, motion 9; action 4 at its end) -> 23 (1-frame loop, motion 7 = air
  control at run speed) -> on the ground (cond 19) 69 (21 f, motion 0) with landing action 12 -> idle. In 9 / 10 / 54
  the landing row comes first, in 8 the pound row comes before the end row. Class B for 21-23 (no camera override).
  - Motion 9 (0x80061FE8): velocity +0x120 / +0x124 / +0x128 = 0 (after the gravity): Spike hangs 9 ticks.
  - Action 4 (0x80065DEC): velocity and the tick-start copies 0, vy = JUMP4 << 7 = 1280 * 128 = 40 PSX/tick down.
  - Landing action 12 in anim 69 (0x80066784): dust + camera shake kind 1 (0x8006BF84) always; fall counter >= 6 ->
    Damage(1), rumble, anim 24 (54 f, sits and rubs) + voice 9 + sound 67; else rumble (0, 1, 2) + sound 66.
  - Gadget bodies (helper/poundnet, 2026-12-10; static disassembly of the RAM captures research/captures/
    gadget_net_ram.bin + gadget_club_ram.bin, scratch wt/poundnet-scratch/ev.py + mdis.py, not in git). Detail below
    under "Ground pound with a gadget".
- Crouch stand-up: rows 17 / 19 / 20 cond 26 (R1/R2 pressed) -> 68 (16 f, motion 6: target 0) -> idle; no jump.
- Crawl hide: rows 17 / 19 / 20 cond 4 (0x800650A8: right stick idle and R3 held) -> 49 (10 f) -> 50 (29-frame loop;
  cond -4 = R3 let go -> 51) -> 51 (10 f) -> 17. Class 8, motion 0, turn 3. Poses (strip renders): lying flat, he
  puts his hands over his head and hides his face. No SetAnim call with a constant 49-51 found (only the rows): a pose, no gameplay effect found.
- Crawl swing: the club / net sets' rows 17 / 19 cond -8 (right stick not idle) -> main anim 52 (20 f, class 8,
  motion 0, turn 1) -> 19. Hit events frame 7: club type 2 sphere 256 ahead, 128 up, r 144, attack 0x24 (stun); net
  type 3, the same sphere. GMod: core/swing.lua S.crawl (started instead of club:5 / net:0 when the core is in its
  crawl state; no turn toward the push, as vanilla), core state crawl_swing (back to crawl), gadget_rules
  CRAWL_CLUB / CRAWL_NET. Turning (helper/polish): turn type 1 = switch 0x800617A8 case 0x80061854: with the left
  stick (+0x5C) Turn(stick world vector, facing, 0x71) = 9.93 deg/tick, the crawl's rule (EXE; range flags read from
  fossil_field_ram1.bin table 0x8012A45C: 17 0x86000031, 19 0x85000231, 52 0x84000031, low nibble 1). The core turns
  in crawl_swing; input_sv.lua keeps the swing's facing (SpikeFacing, hit yaw) on the core's facing.
- Names (apeexport): 52 crawl_swing, 21 pound_start, 22 pound_flip, 23 pound_fall, 69 pound_land, 24 pound_land_hurt, 68
  crouch_standup, 49 hide_start, 50 hide, 51 hide_end. GMod: L3 = IN_DUCK (crouch key / pad L3), R3 = IN_RELOAD.

## Ground pound with a gadget (helper/poundnet; EXE + RAM captures, static disassembly only)
- Event pass: 0x80064454(ranges, list), called from Spike's tick 0x80060780 at 0x80063508 with the MAIN list (set
  table 0x800F4DE0 + 0xC) and at 0x80063528 with the HELD gadget's list (0x800F4DE0 + 16 (gadget + 1) + 0xC; skipped
  when +0xF2 = 9 = put away). A record fires when its anim = +0x5E, range start + frame = +0x5C and +0x8A = 0.
  Record types (jump table 0x800A5B50): 1 PlaySe (4 B), 2 attack body (16 B, 0x8006456C), 3 net catch body (8 B,
  0x800646C4), 4 / 5 function tables 0x800B027C / 0x800B03AC (4 B), 6 club-blade bodies (16 B, 0x8007C468),
  7 net catch body at the point 0x800F5180 (8 B, 0x800647B0), 8 voice (4 B). Earlier notes read type 3 as 16 bytes:
  it is 8 (step 0x80064944..0x8006499C).
- Anim 23 (pound_fall) frame 0, per gadget set (RAM addresses of the records, the same in both captures):
  | set (k) | gadget | record | event |
  |---|---|---|---|
  | 0 | none (main list 0x8012A9D0) | - | nothing on 21 / 22 / 23 / 69 |
  | 1 | Stun Club | 0x8012C2C8 | type 2: offset (0, 0, 0), r 0x19 x 8 = 200 PSX, attack u16 0x0734, code 0x0202 |
  | 2 | Time Net | 0x8012D15C | type 3: offset (0, -16, 0) x 8 = 128 PSX UP (y up is negative), r 200 |
  | 3 | Monkey Radar | 0x8012D178 | type 2, same as the club |
  | 4 | Slingback | 0x8012EC58 | type 2, same (bytes 10-11 differ: unused) |
  | 5 | Super Hoop | 0x8012FCB0 | type 2, same |
  | 6 | Magic Punch | 0x80131230 | type 2, same |
  | 7 | Sky Flyer | 0x80132670 | type 2, same |
  | 8 | RC Car | 0x8013268C | type 2, same (its set has no anims) |
  | 9 | unlisted toy hammer (gadget 8, docs/gadgets_study.md) | 0x80133AC0 | type 2, same |
  Set k = held byte 0x800EC2D2 + 1 (menu order, research/NOTES.md "Index = held byte"); 9 = put away -> no list.
  The Water Net is not a held gadget (its own swim code, 0x8007C6CC): no pound in water, nothing to port.
  No set has an event on anims 21, 22 or 69; anim 24 (pound_hurt) frame 1 has type 4 arg 1 in most sets (not a hit).
  No sound event either: the pound's sounds are the landing action's (66, or 67 + voice 9 when hurt).
- Type 2 (0x8006456C): body from 0x80072220, position = Spike +0x24/28/2C (feet) + R 0x800F4730 x offset x 8, +0x20
  r = byte 7 x 8, +0x18 direction from bytes 8 / 9 (0, 0 -> forward), +0x24 attack = u16 12, +0x26 code = u16 14,
  registered as kind 6 (0x80071E44(6, ...)). Attack 0x0734 & 0xF0 = 0x30 -> monkey long stun (logical 0x41, HP -500,
  hold 40 ticks, club immunity 90; EXE 0x800420C4 / 0x80035BD0).
- Type 3 (0x800646C4): only when mode 0x800F44A2 != 0xB and HP (+0xE8) > 0; position as above, +0x18 = Spike +0x60..
  +0x67, r = byte 7 x 8, +0x24 = 0x100, +0x26 = 0, registered as kind 8 = the net's catch body (catches monkeys in
  ANY state, kind 8 tests kind 3 only, 0x80078088 flat test).
- When: anim 23 is a 1-frame loop. Order in the tick: motion (motion 7 advances +0x5C, 0x80061FAC), transitions
  (0x80062BF8: end of 23 -> SetAnim(23), which zeroes +0x8A and puts +0x5C back on frame 0), then the event pass. So
  the body is placed on EVERY tick of the fall, from the tick 22 -> 23 to the last tick in the air; the landing tick
  is already 69 (no body). The fall is the catch window; the landing itself catches nothing.
- In GMod units (x 0.25): net body 50 u radius, centre 32 u above Spike's feet: a monkey (r 16, 64 tall) is caught
  when its axis is < 66 u from Spike's and Spike's feet are < 82 u above its feet. Club body 50 u at the feet: up to
  114 u above. Any side (no forward offset).
- Port: core/gadget_rules.lua POUND_NET / POUND_CLUB (keys pound_net / pound_club, pound_volume(gadget)),
  input_sv.lua IN.PoundTick (every 30 Hz tick while the movement core is in pound_fall, through Catch.HitTest: the
  capture effect, MonkeyCatches, Monkey Hunt counting, NPCs, RC cars and dispensers like the swings). catch.lua plays
  the long stun (ENT:StunLong). GUESS: R taken as yaw only (no tilt in the fall); one hit per target per pound (vanilla
  re-tests each tick, but a caught monkey is gone and a stunned one is club-immune for 90 ticks, longer than a fall);
  the line-of-sight trace of Catch.HitTest is kept (vanilla has none; it only matters through a thin floor).

## Idle fidgets (helper/react; EXE 0x80060820, GAME DATA entry 19; code core/anim_pick.lua, player.lua)
- Still count +0x148 >= 901 with anim < 2: bank = frame counter & 7, (bank + 1) & 7 if equal to the last bank
  (G+0x2D0, then stored), the bank's 0xA000 bytes copied from entry 19 and anim 128 started.
- Banks (frames per anim 128..; rows): 0 [118, 120] 128->129, 129 loops; 1 [136, 109, 66] 128->129, 129 end: coin
  -> 130 else 129, 130->129; 2 [42, 119] like 0; 3 [38, 38, 73] like 1 (= idle_fidget_1..3); 4 [37, 126, 34, 13, 17]
  128->129->130->131->132->129; 5 [37, 77, 75] 128->129->130->129; 6 [60, 38, 118] 128->129->130, 130 loops; 7 [73,
  119] like 0. Coin = cond 63 (0x80064EAC): LCG 0x800AE8F0 (v >> 8) & 1 and the anim ended. Checked against the disc
  by builder/tests/test_anim_graph.py TestFidgetBanks.
- GMod: frame counter = floor(CurTime() * 30) when the fidget starts, coin LCG seeded with it (CHOICE: vanilla
  shares one LCG with everything else). Each realm picks on its own; other players may see a different bank when
  the realms disagree on the tick (GUESS: rare).

## Not done (GUESS / follow-ups)
- Camera states 0x40/0x50/0x80 in core/camera.lua: not identified.
- Slopes, pushing (38-42, cond 21), wall bump (47/66 on steep slopes): addresses found, not implemented.
- Swim horizontal speed measured only roughly (drift in the fake pool).
