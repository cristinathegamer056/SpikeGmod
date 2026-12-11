-- Pipo Monkey brain: pure state machine, no GMod globals. The rng is injected
-- (function -> number in [0,1)) so the brain is deterministic given rng + dt.
-- Sequence names are those in the compiled monkey model (research/NOTES.md).
--
-- Vanilla source: research/NOTES.md "Monkey AI (vanilla)" (EXE = read from the game's code, address named;
-- GAME DATA = Fossil Field monkey records / disc animation ranges). Units: GMod = PSX x 0.25, 1 tick = 1/30 s.
local M = {}
-- Fighting back (core/monkey_attack.lua): loaded by the addon before this file; tests load it from the repo.
local A = (SpikeGmod and SpikeGmod.MonkeyAttack) or dofile("addon/spikegmod/lua/spikegmod/core/monkey_attack.lua")
M.Attack = A
-- [helper/monkeyai] the improved AI's inputs (core/monkey_ai.lua; brain.ai = ConVar spike_monkey_ai, NOT VANILLA)
local AI = (SpikeGmod and SpikeGmod.MonkeyAI) or dofile("addon/spikegmod/lua/spikegmod/core/monkey_ai.lua")
-- [helper/monkeyswim] water rules (b.swimming is set by the entity from its water traces)
local SW = (SpikeGmod and SpikeGmod.MonkeySwim) or dofile("addon/spikegmod/lua/spikegmod/core/monkey_swim.lua")
M.AI = AI

M.U = 0.25        -- GMod units per PSX unit (exporter scale)
M.TICK = 1 / 30   -- game logic tick (NOTES.md "Playback speed")
local U, TK = M.U, M.TICK

-- ---------------------------------------------------------------- detection (EXE 0x800405C4)
-- Per-monkey records (GAME DATA, Fossil Field, RAM *0x800B4CF0, stride 0x88): run = notice distance while Spike
-- runs (+0x0E), near = close radius (+0x1A). Records 1-3 are the same here; record 0 is the wary one.
-- type = record +0x00 (docs/monkeys_study.md: 0x00 armed fighter, 0x40 fast runner, 0x80 normal, 0xC0 timid, 0x100 /
-- 0x140 / 0x180 special); walk / flee = record +0x02 / +0x04 (speed, PSX per 8 ticks); idleChance = record +0x08 / 100
-- (chance to stop and idle when an action ends, EXE 0x80037AB8); all GAME DATA (disc entry 91 at 0xD1E0 for Fossil
-- Field, entry 83 for the whole monkey list).
-- groups = the record's action groups +0x1E + 8 * g: [g] = {count, chance %, min, max PSX} (GAME DATA; meaning in
-- core/monkey_attack.lua). Fossil Field: records 0-1 drop banana peels (g2) and rarely throw a tantrum (g7), record 2
-- only drops peels, record 3 never fights.
local FF_BANANA, FF_TANTRUM = {1, 10, 0, 2000}, {1, 1, 0, 600}
M.PROFILES = {
  fossil_0 = {run = 3000, near = 500, type = 0x80, walk = 80, flee = 150, idleChance = 0.30,       -- Noonan (record 0)
              groups = {[2] = FF_BANANA, [7] = FF_TANTRUM}},
  fossil_1 = {run = 2000, near = 350, type = 0x80, walk = 80, flee = 150, idleChance = 0.30,       -- Jorjy (record 1)
              groups = {[2] = FF_BANANA, [7] = FF_TANTRUM}},
  fossil_2 = {run = 2000, near = 350, type = 0x80, walk = 80, flee = 150, idleChance = 0.30,       -- Nati (record 2)
              groups = {[2] = FF_BANANA}},
  fossil_3 = {run = 2000, near = 350, type = 0xC0, walk = 80, flee = 150, idleChance = 0.30}, -- Shaq (3, timid type)
  -- Fast runner (type 0x40): entry 83 Mooshy / Runt: flee 350, +0x08 90, notice 3000 for run/jog/walk, near 350.
  runner   = {run = 3000, near = 350, type = 0x40, walk = 80, flee = 350, idleChance = 0.90,
              range = {[2] = 3000, [3] = 3000}, groups = {[2] = {1, 5, 0, 2000}, [7] = {1, 5, 0, 600}}},
  -- Monkeys that fight back (GAME DATA, disc entry 83 records, docs/monkeys_study.md section 8):
  -- Bong (#184, type 0x00, blue-grey armed fighter): machine gun, missiles, bombs, tantrum.
  gunner   = {run = 2500, near = 1000, type = 0x00, walk = 110, flee = 210, idleChance = 0.70,
              range = {[2] = 2500, [3] = 2500, [4] = 2000, [5] = 2000, [6] = 1000},
              groups = {[0] = {1, 13, 400, 3500}, [1] = {4, 5, 250, 2000}, [6] = {1, 15, 0, 2000}, [7] = {1, 99, 0, 450}}},
  -- Manic (#520, type 0x100): missile pack only, 6 per volley, 99 %.
  bomber   = {run = 3000, near = 350, type = 0x100, walk = 90, flee = 195, idleChance = 0.90,
              range = {[2] = 3000, [3] = 3000, [4] = 2000, [5] = 2000, [6] = 400},
              groups = {[1] = {6, 99, 0, 3500}}},
  -- Long (#305, type 0x140): machine gun (3 volleys), tantrum.
  brawler  = {run = 2500, near = 350, type = 0x140, walk = 90, flee = 210, idleChance = 0.60,
              range = {[2] = 2500, [3] = 2500, [4] = 1000, [5] = 1000, [6] = 400},
              groups = {[0] = {3, 28, 300, 2000}, [7] = {1, 99, 0, 800}}},
  -- Troopa (#127, type 0x80): blaster, peels, tantrum.
  pistol   = {run = 2000, near = 350, type = 0x80, walk = 80, flee = 170, idleChance = 0.30,
              range = {[2] = 2000, [3] = 1500},
              groups = {[2] = {1, 13, 0, 2000}, [5] = {3, 10, 400, 4000}, [7] = {1, 5, 0, 600}}},
  -- Maki (#63, type 0x80): rock thrower, tantrum.
  thrower  = {run = 3500, near = 350, type = 0x80, walk = 80, flee = 100, idleChance = 0.70,
              range = {[2] = 3500, [3] = 3500, [4] = 2000, [5] = 2000, [6] = 400},
              groups = {[4] = {3, 20, 600, 3000}, [7] = {1, 20, 0, 600}}},
}
M.DEFAULT_PROFILE = "fossil_1"
-- Fossil Field's four records in order (GAME DATA): our monkeys have no level record, so a spawn picks one (CHOICE).
M.PROFILE_MIX = {"fossil_0", "fossil_1", "fossil_2", "fossil_3"}
-- Notice distance by Spike's noise class (record +0x0C + 2*class, PSX units). Class 1 = profile.run, class 7 =
-- profile.near and skips the sight cone. GAME DATA (all four Fossil Field records agree on these).
M.RANGE_PSX = {[0] = 0, [2] = 2000, [3] = 1500, [4] = 400, [5] = 400, [6] = 400}
-- Spike's noise class comes from his current animation (EXE 0x80062CB8: anim table +4 bits 24-27 -> Spike +0x70).
-- GAME DATA (entry 8 tables at RAM 0x8012A45C / 0x8012C0C4 / 0x8012D0F0): idle 3, walk 3, jog (anims 3-4) 2,
-- run (5-7) 1, jump start (8) 1, jump (9-10) 2, club swing (club:5) 2, net swing (net:0) 2.
M.NOISE_CLASS = {
  idle = 3, walk = 3, jog = 2, run = 1, jump_start = 1, jump = 2,
  club_swing_1 = 2, club_swing_2 = 2, club_swing_3 = 2, club_swing_4 = 2, club_swing_5 = 2,
  net_swing_start = 2, net_swing = 2, net_swing_end = 2,
}
M.NOISE_DEFAULT = 3   -- GUESS: anything not listed (fidgets, crouch, swim, ladder) counts as idle/walk

-- Sight cones, degrees, bearing of Spike measured from the monkey's facing, counter-clockwise = to the monkey's
-- left (EXE 0x800406CC, jump table 0x800A4A98: 0x239 / 0x1C8 / 0x5C8 / 0x9C8, width 0x471, 4096 per turn).
-- front: idle, look starts and scratch head (mode 1); left/back/right: while that look is held (modes 2/3/4);
-- omni: an alerted monkey (mode 0).
M.CONES = {front = {-50, 50}, left = {40, 140}, back = {130, 230}, right = {220, 320}}
M.LOS_FREE = 250 * U    -- EXE 0x80040228: closer than 250 PSX needs no line-of-sight ray
M.LOOK_RANGE = 2000 * U -- EXE 0x8003E22C: inside 2000 PSX an idle look may turn toward Spike
M.LOOK_CHANCE = 0.3     -- EXE 0x8003E2BC: rand % 10 < 3, after rand % 2000 < 2000 - dist

-- Bearing (degrees, [0, 360)) of point (tx, ty) seen from (mx, my) facing yawDeg; counter-clockwise positive.
function M.bearing(mx, my, yawDeg, tx, ty)
  local a = (math.deg(math.atan2(ty - my, tx - mx)) - yawDeg) % 360
  if a < 0 then a = a + 360 end
  return a
end

function M.in_cone(mode, a)
  if mode == "omni" or a == nil then return true end
  local c = M.CONES[mode]
  if not c then return false end
  local lo, hi = c[1], c[2]
  if lo < 0 then return a < hi or a >= 360 + lo end
  return a >= lo and a < hi
end

function M.noise_class(animName)
  return M.NOISE_CLASS[animName] or M.NOISE_DEFAULT
end

-- Notice distance in GMod units for a noise class and a profile (name or table).
function M.notice_range(class, profile)
  local p = type(profile) == "table" and profile or M.PROFILES[profile or M.DEFAULT_PROFILE]
  local r
  if class == 1 then r = p.run elseif class == 7 then r = p.near
  else r = (p.range and p.range[class]) or M.RANGE_PSX[class] or M.RANGE_PSX[3] end
  return math.max(r, p.near) * U
end

-- ---------------------------------------------------------------- timing (ticks from EXE / disc ranges)
M.IDLE_WAIT_MIN, M.IDLE_WAIT_MAX = 22 * TK, 40 * TK -- EXE 0x80036340: 2*20 - (2r % 20) ticks (record +0x0A = 20)
M.LOOP_MIN, M.LOOP_MAX = 10 * TK, 29 * TK           -- EXE 0x8003F264: a look is held rand % 20 + 10 ticks
M.IDLE_LOOP = 29 * TK  -- GAME DATA: idle = range 0, 29 frames; a monkey that spots Spike in idle flees when it ends
M.ALERT_TIME = 12 * TK -- GAME DATA: alert = range 6, 12 frames (EXE 0x800357E0 sets it)
M.FLEE_LEN = {flee = 10 * TK, flee_2 = 40 * TK} -- GAME DATA: ranges 2 and 7
M.FLEE_2_CHANCE = 0.3  -- EXE 0x800377C4: rand % 100 < 30 picks the long cycle (never twice in a row)
M.CALM_CHECK = 300 * TK -- EXE 0x8003C77C: every 300 ticks (global) an alerted monkey checks, any direction
M.CALM_MISSES = 2       -- EXE 0x80033000 returns 2: two missed checks -> calm, 10-20 s after losing Spike
-- Stun after a normal club hit (attack type 0x24, EXE 0x80042110 -> anim 5): knock-back range 4 (15 frames),
-- dazed hold 5 ticks (EXE 0x800418E8), get-up range 5 (30 frames, EXE 0x80041948). Total 50 ticks = 1.67 s.
-- Sequence names are the exporter's defaults for those ranges (not named in NAMES yet).
M.STUN_PARTS = {{"anim_04", 15 * TK}, {"anim_28", 5 * TK}, {"anim_05", 30 * TK}}
M.STUN_TIME = 50 * TK
-- [helper/monkeys3] Long stun (attack type & 0xF0 = 0x30: the Magic Punch 0x836, the explosive Slingback 0xE36 and its
-- blast): 0x800420C4 -> state 0x41 (range 4 again, 15 frames, same handler 0x800417C4), then 0x800418F0 holds the dazed
-- pose (state 0x25, range 28) +0x92 = 0x28 = 40 ticks (5 for state 5), then get-up range 5 (30 frames): 85 ticks.
-- 0x80035C30: immunity +0xE2 = 0x5A = 90 ticks for 0x30 (30 for every other type). EXE.
M.STUN_LONG_PARTS = {{"anim_04", 15 * TK}, {"anim_28", 40 * TK}, {"anim_05", 30 * TK}}
M.STUN_LONG_TIME = 85 * TK
M.HIT_IMMUNE_LONG = 90 * TK
-- Flinch after a club SPIN hit (attack type 0x14; helper/flinch, EXE + GAME DATA, research/NOTES.md "Club spin
-- flinch"): 0x800420C4 maps type & 0xF0 = 0x10 to logical anim 0x40 = range 43 (14 frames, disc), played in place
-- (its handler 0x80041980 sets no velocity: no knock-back) until it ends, then the same exit as the stun: alerted ->
-- flee, calm -> idle with an immediate look toward Spike (0x800363A4). The hit does not alert a calm monkey (it
-- only records Spike's position, +0xBC). Model sequence "flinch" (builder NAMES, range 43).
M.FLINCH_SEQ = "flinch"
M.FLINCH_TIME = 14 * TK
-- Club immunity (EXE 0x80035C48 sets monkey +0xE2 = 30 on every accepted club hit, 0x80041EB0 counts it down each
-- tick, 0x80041FEC ignores club hits while it is non-zero) and the anim's hit class (table 0x800AE940 +4 & 3: 0 =
-- ignored; ranges 4, 28, 5 (stun) and 43 (flinch) are 0, everything else we play is 2 = full hit). The net is not
-- gated by either (0x80041F94 runs before them): a stunned or flinching monkey can still be netted.
M.HIT_IMMUNE = 30 * TK

-- Flee speed (EXE 0x8003BEAC + 0x8003C114): s = p/2 + p/2 * cos(min(d, 600) / 600 * 90 deg), p = record +0x04 = 150
-- (GAME DATA); the velocity is dir(Q12) * s >> 15 = s / 8 PSX units per tick. Calm walk: record +0x02 = 80.
M.FLEE_SPEED_PSX = 150
M.FLEE_SLOW_DIST = 600 * U
-- Calm walk (EXE 0x8003BF94: calm speed = record +0x02, same s / 8 per tick): 80 -> 75 u/s. While turning (+0x94 > 0)
-- vanilla walks at 1/5 of that (0x8003C0B4); not modelled (GMod's loco turns on its own).
M.WALK_SPEED = 80 / 8 * 30 * U
function M.walk_speed(profile)
  local p = type(profile) == "table" and profile or M.PROFILES[profile or M.DEFAULT_PROFILE]
  return (p and p.walk or 80) / 8 * 30 * U
end
function M.flee_speed(dist, profile)
  local p = type(profile) == "table" and profile or M.PROFILES[profile or M.DEFAULT_PROFILE]
  local d = math.min(math.max(dist or M.FLEE_SLOW_DIST, 0), M.FLEE_SLOW_DIST)
  local half = ((p and p.flee) or M.FLEE_SPEED_PSX) / 2
  local s = half + half * math.cos(d / M.FLEE_SLOW_DIST * math.pi / 2)
  return s / 8 * 30 * U  -- 140.6 u/s next to Spike, 70.3 u/s at 150 u and beyond
end

-- ---------------------------------------------------------------- calm cycle (EXE 0x80037908 "next action")
-- When a calm action ends (research/NOTES.md "Monkeys (vanilla, full)", docs/monkeys_study.md section 3):
--   look end (0x8003F4B4): rand % 6 == 0 -> idle, else next action
--   next action: [after a look or a walk segment] rand % 100 < record +0x08 (30) -> idle;
--                [after a walk segment] rand % 100 < 10 -> flip (range 29) or look_left_2 (range 30), rand & 1;
--                rand % 100 < 9 -> laugh (range 21, voice 70 30 ticks in, 0x8003641C); else walk one path segment.
--   laugh / flip / look_left_2 / flee_stop end -> next action (no idle roll: 0x80033B9C is true only for look ends).
-- MEASURED (research copy, 4 Fossil Field monkeys, 75 s, Spike far): idle 0.74-1.43 s then always a look; look end ->
-- walk 19 / idle 6 / laugh 1; walk end -> idle 18 / laugh 5 / flip 5 / look_left_2 4; laugh 2.0 s, flip 1.25 s,
-- look_left_2 1.0 s, then walk (or laugh).
M.LOOK_END_IDLE = 1 / 6    -- EXE 0x8003F4E0
M.TRICK_CHANCE = 0.10      -- EXE 0x80037BEC
M.LAUGH_CHANCE = 0.09      -- EXE 0x80037C9C
M.WALK_SEQ = "idle_2"      -- range 1 = the walk (EXE table 0x800AE940: state 2 -> range 1); builder name kept
M.TRICKS = {flip = 38 * TK, look_left_2 = 30 * TK}  -- GAME DATA: ranges 29 (594-631) and 30 (632-661)
M.LAUGH_SEQ, M.LAUGH_TIME = "laugh_bend", 60 * TK   -- GAME DATA: range 21 (386-445); MEASURED 2.0 s
M.LAUGH_VOICE_DELAY = 30 * TK                       -- EXE 0x80036444: QueueSe3D(70, 30)
-- Path segments: vanilla monkeys walk and flee along the level's path graph (nodes *0x800B4D00, 24 bytes; neighbour
-- lists at node +0x0C). GMod maps have none, so one "segment" is drawn from Fossil Field's edge lengths (GAME DATA, RAM
-- capture fossil_field_ram1.bin: 198 nodes, 307 edges; deciles below, PSX). The entity walks / flees a segment, then
-- the brain decides again as vanilla does at a node (CHOICE: segment = sampled length, direction picked by the entity).
M.SEG_DECILES_PSX = {32, 72, 226, 302, 385, 435, 480, 559, 611, 708, 1274}
function M.segment_len(r)
  local q = M.SEG_DECILES_PSX
  local x = math.min(math.max(r or 0, 0), 1) * (#q - 1)
  local i = math.min(math.floor(x), #q - 2)
  return (q[i + 1] + (q[i + 2] - q[i + 1]) * (x - i)) * U
end
-- Flee hop with chatter (EXE 0x80036F04 -> 0x80035A7C): fleeing in the short cycle (state 3), at a node, when the next
-- segment is 300..800 PSX (+0x218) and rand % 100 < 10: hop the WHOLE segment in one jump arc (state 4, range 3;
-- 0x800364BC, see "jumps" below: T = 11-17 ticks on level ground; helper/monkeys2), voice 68 queued at +3 ticks and
-- 69 at +20 (range 3's length, HOP_TIME). This is the vanilla "flee chatter". At the arc's end the monkey is at the
-- next node (0x8003F784 picks the one after).
M.HOP_SEQ, M.HOP_TIME, M.HOP_CHANCE = "anim_03", 20 * TK, 0.10
M.HOP_SEG_MIN, M.HOP_SEG_MAX = 300 * U, 800 * U

-- ---------------------------------------------------------------- turning (helper/monkeys2, EXE)
-- At every path node 0x8003C204 aims the move direction (+0x68) straight at the next node and plans the facing (+0x60)
-- turn: rate r per state (jump table 0x800A49B8: state 2 = calm walk 0x22, states 0x0C / 0x24 = crawl 0x16, every
-- other state, i.e. the flee cycles 3 / 8, 0xAA; 4096 units per turn), +0x94 = trunc(|diff| / r) ticks with
-- diff = new - old facing wrapped to [-2048, 2048], and a rotation of +-r about the vertical (+0x9C, 0x80030FA0).
-- Each tick the flee / walk handlers (0x8003CA98 / 0x8003DBCC) rotate the facing by it and count +0x94 down; at 0
-- the main update (0x800413C8 -> 0x80034834) snaps the facing onto the move direction. The body moves along +0x68
-- the whole time (not along its facing). While +0x94 > 0 the speed is cut (0x8003C068): calm x 1/5
-- (0x66666667 >> 1), alerted x 85 / 100. So a fleeing monkey turns 14.9 deg per tick, a walking one 3 deg.
M.TURN_RATE = {walk = 0x22, flee = 0xAA, crawl = 0x16}   -- units per tick (4096 = 360 deg)
M.TURN_SLOW_CALM, M.TURN_SLOW_ALERTED = 0.2, 0.85
local function units(deg) return math.floor(deg * 4096 / 360 + 0.5) end
local function wrapUnits(a)
  a = a % 4096
  if a > 2048 then a = a - 4096 end
  return a
end
-- A turn from facing fromDeg to the move direction toDeg at `rate` units per tick: {ticks, step (deg per tick,
-- signed), target, yaw}. Integer units as the EXE; the C division truncates.
function M.turn_plan(fromDeg, toDeg, rate)
  local diff = wrapUnits(units(toDeg) - units(fromDeg))
  local n = math.floor(math.abs(diff) / rate)
  return {ticks = n, step = (diff >= 0 and 1 or -1) * rate * 360 / 4096, target = toDeg, yaw = fromDeg}
end
-- One game tick of a turn: rotate by step while ticks remain, else snap onto the target. Returns the yaw.
function M.turn_tick(p)
  if p.ticks > 0 then p.yaw = p.yaw + p.step; p.ticks = p.ticks - 1 else p.yaw = p.target end
  return p.yaw
end
function M.turn_speed_factor(p, alerted)
  if not p or p.ticks <= 0 then return 1 end
  return alerted and M.TURN_SLOW_ALERTED or M.TURN_SLOW_CALM
end

-- [helper/monkeyface] Facing vs the way the body really moves. Vanilla's body moves exactly along +0x68 (velocity =
-- dir * s, set each tick, no acceleration: 0x8003C114), so "snap onto the move direction" (0x80034834) and "face
-- where it runs" are the same thing. In GMod the body is moved by the NextBot locomotion (PathFollower legs, Approach,
-- acceleration), so the move direction is taken from what the body did: its horizontal displacement over the last
-- 30 Hz tick (MOVE_MIN u or more, else none).
M.MOVE_MIN = 0.25   -- CHOICE (u per tick): below this the body stands (slowest gait, calm walk turning x 1/5, is 0.5)
-- The direction of a displacement (dx, dy) in degrees, or nil when shorter than minLen (default MOVE_MIN).
function M.move_yaw(dx, dy, minLen)
  minLen = minLen or M.MOVE_MIN
  if dx * dx + dy * dy < minLen * minLen then return nil end
  return math.deg(math.atan2(dy, dx))
end
-- One 30 Hz facing tick. face = yaw (deg), turn = a turn_plan or nil, moveDeg = the body's move direction this tick
-- (M.move_yaw) or nil, follow = the body is meant to be moving. A planned turn rotates at its rate; on its last tick
-- the facing snaps onto the move direction (the body's real one when known, else the plan's target); with no turn
-- the facing follows the move direction. Returns yaw, turn (nil once over).
function M.facing_tick(face, turn, moveDeg, follow)
  if turn and turn.ticks > 0 then return M.turn_tick(turn), turn end
  if turn then
    if moveDeg then turn.target = moveDeg end
    return M.turn_tick(turn), nil
  end
  if follow and moveDeg then return moveDeg, nil end
  return face, nil
end
-- [helper/monkeyface] The body's own step (vanilla 0x8003C114 sets the velocity outright: dir * s each tick, no
-- acceleration, and it stops on the node). From (mx, my) toward (tx, ty) by `step` u, never past the target and never
-- more than STEP_MAX. Returns nx, ny, arrived.
M.STEP_MAX = 40   -- u per server tick: more is a teleport (testplan monkeyface fails on one)
function M.step_toward(mx, my, tx, ty, step)
  local dx, dy = tx - mx, ty - my
  local len = math.sqrt(dx * dx + dy * dy)
  step = math.min(math.max(step, 0), M.STEP_MAX)
  if len <= step then return tx, ty, true end
  return mx + dx / len * step, my + dy / len * step, false
end
-- Angle between two yaws (deg, 0..180).
function M.yaw_diff(a, b) return math.abs((a - b + 180) % 360 - 180) end
-- [helper/monkeyface] (end)

-- Turning toward Spike while attacking (EXE 0x8003F100 -> 0x8003CC3C, every tick of the attack state): when Spike's
-- bearing is off the facing by at least r + 45 units the facing turns by r toward him, else it holds. r by state:
-- 0x21 gun, 0x38 blaster, 0x1C rock throw -> 0xAA; 0x37 tantrum -> 0x1FE. The missile (0x22) and peel / bomb
-- (0x23 / 0x39) states do not turn.
M.ATTACK_TURN = {[0] = 0xAA, [5] = 0xAA, [4] = 0xAA, [7] = 0x1FE}
function M.attack_turn(yawDeg, toDeg, rate)
  if not rate then return yawDeg end
  local diff = wrapUnits(units(toDeg) - units(yawDeg))
  if math.abs(diff) < rate + 0x2D then return yawDeg end
  return yawDeg + (diff >= 0 and 1 or -1) * rate * 360 / 4096
end

-- ---------------------------------------------------------------- jumps (helper/monkeys2, EXE)
-- Vanilla monkeys never fall: off the special edges their height is the level's height map under them every tick
-- (0x80041D50 -> 0x80043400; edge flag 0x2 follows the straight line between the two nodes instead, 0x80040CFC).
-- Height changes that need a jump are level edges with action flags (+0x228 from the list *0x800B4D1C; dispatcher
-- 0x80036CD0): flag 0x10000 = leap (0x80036964: state 0x2C range 33 in place to its end, 0x2D range 34 in the air
-- until the arc time, 0x2E range 35 in place to its end; voice 68 at +3 ticks, 69 at +12 = last - first of range 33),
-- flag 0x1 or the flee hop roll = hop (0x80035A7C: state 4, range 3, the WHOLE next segment in one arc). Both arcs
-- come from 0x800364BC (rise = PSX up to the target node, h = horizontal distance):
--   rise >= 0 or |rise| < 100: angle = (atan2(rise', h) + 90 deg) / 2 (rise' = 0 when |rise| < 100); h = 0 -> 90 deg
--   drop >= 100: angle = 0.70 * atan2(drop, h), at least 0x155 (30 deg)
--   angle >= 0x3EA (88 deg): straight up, T = 30 ticks, vy = (rise + 2700) / 30
--   else (Q12 sin / cos s, c; e = |c * rise - s * h|): vh = 1.2 * sqrt(1080000 c / (100 e)) * h / 60,
--        vy = sqrt((s * s / (100 c)) * (300 h * h / e)), T = 1.1 * sqrt(100 e / (300 c))
-- Flight (0x8003F530 / 0x8003F86C, t = ticks since the take-off): x = x0 + vh * t along the edge, height
-- y = y0 + vy * t - 3 t^2 (gravity 6 PSX per tick^2), never below the straight line from the take-off point to the
-- target (0x80040CFC(1)); the state ends when t reaches T. Club hits are ignored in states 4, 0x2C, 0x2D, 0x2E
-- (anim table 0x800AE940 +4 & 3 = 0); the net still catches.
-- Fossil Field's edge list (RAM capture, 103 entries) has only flags 0x2 / 0x200 / 0x1 (ramps, one-way, forced hops):
-- its monkeys never leap. GMod maps have no edges: the entity maps a step its path cannot walk (navmesh climb / gap /
-- drop segment, or a ledge found by a trace) onto a leap edge (CHOICE, spike_monkey.lua).
M.JUMP_GRAVITY = 6                                   -- PSX per tick^2 (y = ... - 3 t^2)
M.LEAP_SEQ = {"leap_start", "leap", "leap_land"}     -- ranges 33 / 34 / 35 (builder NAMES)
M.LEAP_START_TIME, M.LEAP_LAND_TIME = 13 * TK, 9 * TK   -- GAME DATA: 13 and 9 frames
M.LEAP_VOICES = {{3 * TK, "monkey_chatter_1"}, {12 * TK, "monkey_chatter_2"}}
local SQRT_T = {}
for i = 0, 191 do SQRT_T[i] = math.floor(4096 * math.sqrt((i + 64) / 64)) end   -- equals the EXE's table (checked)
-- 0x800303C0: the GTE square root (leading-zero count, 192-entry table); exact for the integers used here
local function psxSqrt(a)
  if a <= 0 then return 0 end
  local bits = 1
  while 2 ^ bits <= a do bits = bits + 1 end
  local lz = 32 - bits
  local t2 = lz - lz % 2
  local t1 = math.floor((31 - t2) / 2)
  local t4 = t2 >= 24 and a * 2 ^ (t2 - 24) or math.floor(a / 2 ^ (24 - t2))
  return math.floor(SQRT_T[t4 - 64] * 2 ^ t1 / 4096)
end
M.psx_sqrt = psxSqrt
local function tdiv(a, b)
  local q = math.floor(math.abs(a) / math.abs(b))
  if (a >= 0) ~= (b >= 0) then q = -q end
  return q
end
local function cosQ(a) return math.floor(4096 * math.cos(a * 2 * math.pi / 4096) + 0.5) end   -- = the rcos table
local function sinQ(a) return cosQ(a - 1024) end
-- ratan2 (0x800145D0) as a float atan2 rounded to units: GUESS that its table never differs by more than 1 unit
local function atanU(y, x) return math.floor(math.atan2(y, x) / (2 * math.pi) * 4096 + 0.5) % 4096 end
-- Arc for a rise (PSX, up positive) over a horizontal distance h (PSX): {T ticks, vh PSX/tick, vyQ (Q12 PSX per
-- tick, up positive), angle units}.
function M.jump_arc(rise, h)
  rise, h = math.floor(rise + 0.5), math.floor(math.max(h, 0) + 0.5)
  local s1, ang = rise, nil
  if s1 >= 0 or math.abs(s1) < 100 then
    if h == 0 then ang = 0x400 else
      if math.abs(s1) < 100 then s1 = 0 end
      ang = tdiv(atanU(s1, h) + 0x400, 2)
    end
  else
    if h == 0 then ang = 0x400 else
      ang = tdiv(atanU(-s1, h) * 70, 100)
      if ang < 0x155 then ang = 0x155 end
    end
  end
  if ang >= 0x3EA then return {T = 30, vh = 0, vyQ = tdiv((s1 + 2700) * 4096, 30), angle = ang} end
  local s, c = sinQ(ang), cosQ(ang)
  local e = math.abs(c * s1 - s * h)
  if e == 0 then return {T = 0, vh = 0, vyQ = 0, angle = ang} end
  local a0 = math.floor(((c * 1080000) % 4294967296) / (e * 100))
  local vh = tdiv(tdiv(psxSqrt(a0) * h, 60) * 120, 100)
  local vy = psxSqrt(tdiv(s * s, c * 100) * tdiv(h * 300 * h, e))
  local T = tdiv(psxSqrt(tdiv(e * 100, c * 300)) * 110, 100)
  return {T = T, vh = vh, vyQ = vy * 4096, angle = ang}
end
-- Position on the arc t ticks (may be fractional) after the take-off: PSX along the edge and PSX of height (up
-- positive) above the take-off point, never below the straight line to the target (rise over h).
function M.jump_pos(arc, t, rise, h)
  local x = arc.vh * t
  local y = arc.vyQ * t / 4096 - 3 * t * t
  if rise then
    local line = (h and h > 0) and rise * math.min(x / h, 1) or (t >= arc.T and rise or -math.huge)
    if y < line then y = line end
  end
  return x, y
end
-- Hop anim frame per tick (EXE 0x8003F530): frames 0..5 at the take-off (+0x172 = 5), held until T - 10 (half the
-- range's 20 frames, +0x170 / 2), then on toward the last frame.
M.HOP_FRAMES, M.HOP_HOLD = 20, 5
function M.hop_frame(f, t, T)
  if t < math.floor(T / 2) then
    if f < M.HOP_HOLD then f = f + 1 end
  elseif t >= T - M.HOP_FRAMES / 2 and f < M.HOP_FRAMES - 1 then f = f + 1 end
  return f
end

-- [helper/monkeys3] Running dust (EXE 0x80038F00): particle kind 9 at the feet + 32 PSX when the global game tick
-- (0x800AEB60) is a multiple of 3; called every tick of the flee cycles (states 3 / 8, 0x8003C6D4) and once at the
-- alert (0x800357E0), hop (0x80035A7C) and leap (0x80036964) starts. Skipped for stationary records (+0x04 = 0) and
-- the crawl / hide states. Returns how many dust ticks fall in (lastTick, nowTick].
M.DUST_EVERY, M.DUST_UP = 3, 32 * U
function M.dust_ticks(lastTick, nowTick)
  if not lastTick or nowTick <= lastTick then return 0 end
  return math.floor(nowTick / M.DUST_EVERY) - math.floor(lastTick / M.DUST_EVERY)
end
function M.dust_tick_now(tick) return tick % M.DUST_EVERY == 0 end

-- Helmet light (EXE 0x80039B90, colour index for the lamp CLUT row and the glow 0x8006ABF0): 0 = blue (calm),
-- 1 = yellow (alerted but missed a calm check, or "suspicious" = calm after a hit, bit 19 of +0x248),
-- 2 = red (alerted). Colours: docs/monkeys_study.md section 4.
-- [helper/lampred] Vanilla never leaves bit 19 set outside the calm looks: every tick (0x800423E8..0x8004242C) the
-- bit is cleared unless the state is idle or a look (0x80033B10: states 1, 0x0D-0x15, 0x3A-0x3C). So a "suspicious"
-- monkey that spots Spike (alert, flee, attack) is red from the next tick. Before, b.suspicious stayed set until the
-- next plain idle and the order below (suspicious before alerted, as vanilla's 0x80039B90) kept it YELLOW while it
-- fled: after a stun / flinch of a calm monkey and after every noise it noticed (monkeyai). Search (monkeyai) is a
-- calm look round here too.
M.SUSPICIOUS_STATES = {idle = true, burst = true, search = true}
function M.clear_suspicion(b)
  if b.suspicious and not M.SUSPICIOUS_STATES[b.state] then b.suspicious = false end
end
function M.light(b)
  if b.state == "search" then return 1 end   -- [helper/monkeyai] searching = cautious (yellow)
  if b.alerted and (b.misses or 0) >= 1 then return 1 end
  if b.suspicious and M.SUSPICIOUS_STATES[b.state] then return 1 end   -- [helper/lampred] cleared outside them
  if b.alerted then return 2 end
  return 0
end

-- Colour rows (EXE 0x80019BCC): every textured face of a monkey draws with CLUT row + light * 7 + type >> 6. The
-- builder writes each distinct row of a monkey material once as <material>_k<row> (builder/apeexport.py
-- write_clut_rows); a row that repeats an earlier one is not written. GAME DATA (disc entry 9): the lamp rows only
-- change with the light (rows 0 / 7 / 14) and the pants rows only with the type (rows 0-6), so the name for a row is
-- found by trying the row, then its light part, then its type part, then the base material.
function M.clut_row(light, mtype) return (light or 0) * 7 + math.floor((mtype or 0) / 64) % 7 end
function M.row_material(base, row, exists)
  for _, k in ipairs{row, row - row % 7, row % 7} do
    if k > 0 and exists(base .. "_k" .. k) then return base .. "_k" .. k end
  end
  return base
end

-- Burst fleeing (flag: brain.bursts, default off; the NextBot sets it from the spike_monkey_burst ConVar).
-- NOT VANILLA: the game's monkeys never stop to look back while alerted (EXE 0x80037550 always picks a flee
-- cycle); instead they slow to half speed once Spike is 150 u away. Kept because the user asked for it (s2).
M.BURST_MIN, M.BURST_MAX = 1.2, 1.8  -- s of running per burst. GUESS
M.PAUSE_MIN, M.PAUSE_MAX = 0.5, 0.8  -- s of look-back pause (whole start>loop>end). GUESS
M.PAUSE_LOOP_MIN = 0.1               -- s of look_back loop kept even if start+end fill the pause. GUESS

-- One-shot part durations in seconds. The NextBot overrides these from SequenceDuration. Disc frame counts at
-- 30 fps (builder Model.ranges, monkey set 0): look starts/ends 6-7 frames, flee_stop 60.
M.DUR = {
  look_left_start = 6 * TK, look_left_end = 7 * TK,
  look_right_start = 6 * TK, look_right_end = 6 * TK,
  look_back_start = 6 * TK, look_back_end = 6 * TK,
  scratch_head_start = 6 * TK, scratch_head_end = 6 * TK,
  flee_stop = 60 * TK,
}

-- Idle looks (EXE 0x8003E374: rand & 3 -> look left / right / back / scratch head) and the cone each one watches
-- while held (EXE 0x8003F340). Directed look (EXE 0x8003E2FC): Spike at [330, 30) -> scratch head, [30, 150) ->
-- left, [150, 240) -> back, [240, 330) -> right.
local LOOKS = {"look_left", "look_right", "look_back", "scratch_head"}
local CONE_OF = {look_left = "left", look_right = "right", look_back = "back", scratch_head = "front"}
M.CONE_OF = CONE_OF

function M.look_toward(a)
  if a == nil then return nil end
  if a >= 30 and a < 150 then return "look_left" end
  if a >= 150 and a < 240 then return "look_back" end
  if a >= 240 and a < 330 then return "look_right" end
  return "scratch_head"
end

local function dur(brain, name) return brain.dur[name] or M.DUR[name] end

local function enter(b, state)
  b.state, b.t = state, 0
  if state == "alert" then b.faced = false end   -- [helper/monkeys3] the alert's facing snap (EXE 0x80040170)
end

-- lookNow: the next look turns toward the threat at once and the light turns yellow (after a stun / flinch of a calm
-- monkey, EXE 0x800363A4 sets +0x248 bit 19). A plain idle (0x80036300) clears bit 19.
local function enterIdle(b, lookNow)
  enter(b, "idle")
  b.idleSeq = "idle"
  b.lookNow = lookNow and true or false
  b.suspicious = lookNow and true or false
  b.wait = lookNow and 0 or (M.IDLE_WAIT_MIN + b.rng() * (M.IDLE_WAIT_MAX - M.IDLE_WAIT_MIN))
end

local function enterBurst(b, see)
  enter(b, "burst")
  local kind
  local d, a = see.nearestDist, see.angle
  if b.lookNow and a ~= nil then
    kind = M.look_toward(a)
  elseif d and a ~= nil and d < M.LOOK_RANGE and b.rng() < (M.LOOK_RANGE - d) / M.LOOK_RANGE
      and b.rng() < M.LOOK_CHANCE then
    kind = M.look_toward(a)
  else
    kind = LOOKS[math.min(#LOOKS, math.floor(b.rng() * #LOOKS) + 1)]
  end
  b.lookNow = false
  b.kind = kind
  local loop = M.LOOP_MIN + b.rng() * (M.LOOP_MAX - M.LOOP_MIN)
  b.parts = {{kind .. "_start", dur(b, kind .. "_start"), "front"}, {kind, loop, CONE_OF[kind]},
             {kind .. "_end", dur(b, kind .. "_end"), nil}}
  b.part = 1
end

-- A calm walk along one path segment (state 2). b.walkSeg = one-shot event for the entity (segment length, u).
-- thenStop: the walk after calming down near Spike (state 0x19), which ends in flee_stop (EXE 0x80037AFC).
local function enterWalk(b, thenStop)
  enter(b, "walk")
  local len = M.segment_len(b.rng())
  b.walkLen = len / M.walk_speed(b.profile)
  b.walkEl = 0   -- [helper/monkeyface] walk time at full speed (b.moveScale: the turning slowdown, set by the entity)
  b.walkSeg = len
  b.thenStop = thenStop and true or false
end

-- A stationary record (walk = flee = 0, EXE 0x80037908 first branch) or brain.stay (feel-test layouts that must hold
-- their place, CHOICE) never walks when calm: every next action is an idle.
local function stationary(b) return b.stay or ((b.profile.walk or 0) == 0 and (b.profile.flee or 0) == 0) end

-- EXE 0x80037908 for a calm monkey. from = "look" | "walk" | "other" (laugh, flip, look_left_2, flee_stop).
local function nextAction(b, from)
  if stationary(b) then enterIdle(b); return end
  if (from == "look" or from == "walk") and b.rng() < (b.profile.idleChance or 0.30) then enterIdle(b); return end
  if from == "walk" and b.rng() < M.TRICK_CHANCE then
    local k = b.rng() < 0.5 and "flip" or "look_left_2"
    enter(b, "trick"); b.trick = k; b.spotted = false
    return
  end
  if b.rng() < M.LAUGH_CHANCE then enter(b, "laugh"); b.spotted = false; return end
  enterWalk(b)
end

-- First notice: reset the calm counter (EXE 0x800375C0) with a random phase against the global 300-tick clock.
local function alert(b)
  if not b.alerted then b.misses, b.calmT = 0, b.rng() * M.CALM_CHECK end
  b.alerted = true
end

local function newFleeSeg(b)
  b.segLeft = M.segment_len(b.rng())
  b.fleeSeg = b.segLeft          -- one-shot event: the entity picks the next flee target this far ahead
end

local function enterFlee(b)
  enter(b, "flee"); alert(b)
  b.phase, b.pt = "run", 0
  b.cycle, b.cycleT = "flee", 0
  b.hopT = nil
  newFleeSeg(b)
  b.runLen = M.BURST_MIN + b.rng() * (M.BURST_MAX - M.BURST_MIN)
end

local function enterLook(b)
  b.phase, b.pt = "look", 0
  local pause = M.PAUSE_MIN + b.rng() * (M.PAUSE_MAX - M.PAUSE_MIN)
  local s, e = dur(b, "look_back_start"), dur(b, "look_back_end")
  b.parts = {{"look_back_start", s}, {"look_back", math.max(M.PAUSE_LOOP_MIN, pause - s - e)}, {"look_back_end", e}}
  b.part = 1
end

-- Does the monkey notice the threat? mode = cone name or "omni".
-- see = {nearestDist, angle (deg, M.bearing), noise (class number), los (bool)}; a missing angle / noise / los
-- counts as "in the cone" / idle-walk class / clear line of sight.
function M.detects(b, see, mode)
  local d = see and see.nearestDist
  if not d then return false end
  local cls = see.noise or M.NOISE_DEFAULT
  local range = M.notice_range(cls, b.profile)
  local ok = d < range and (cls == 7 or M.in_cone(mode, see.angle)) and not (see.los == false and d >= M.LOS_FREE)
  -- [helper/monkeyai] improved sight on top (longer ahead, short behind, line of sight); remembers where Spike was
  if not ok and b.ai then ok = AI.sees(d, see.angle, range, see.los) end
  if ok and b.ai and see.spike then b.lastKnown = AI.copy_pos(see.spike) end
  return ok
end

-- opts.dur: optional table overriding M.DUR entries
-- opts.bursts: flee in bursts with look-back pauses (default off; may be changed later via brain.bursts)
-- opts.profile: name in M.PROFILES (default M.DEFAULT_PROFILE)
-- opts.stay: never walk when calm (feel-test layouts)
-- opts.fight: run the vanilla attack pickers (default off here; the NextBot turns it on, ConVar spike_monkey_attacks)
function M.new(rng, opts)
  local prof = (opts and opts.profile) or M.DEFAULT_PROFILE
  local b = {rng = rng, dur = (opts and opts.dur) or {}, t = 0, state = "idle",
             fight = (opts and opts.fight) and true or false, cooldown = 0, f2tick = 0, events = {},
             bursts = (opts and opts.bursts) and true or false,
             profileName = prof, profile = M.PROFILES[prof] or M.PROFILES[M.DEFAULT_PROFILE],
             alerted = false, calmT = 0, misses = 0, immune = 0, suspicious = false,
             stay = (opts and opts.stay) and true or false}
  b.groups = b.profile.groups
  enterIdle(b)
  return b
end

-- Calm down (EXE 0x80037908 with the alerted flag set): Spike beyond the run notice range (record +0x0E) -> flee_stop
-- (state 0x18, range 22); else one walk segment first (state 0x19), then flee_stop.
local enterSearch
local function calmDown(b, see)
  b.alerted, b.misses, b.calmT = false, 0, 0
  -- [helper/monkeyai] first go and check where Spike was last seen / heard, then calm down (enterSearch)
  if b.ai and b.lastKnown then enterSearch(b, true); return end
  local d = see and see.nearestDist
  if d and d <= b.profile.run * U then enterWalk(b, true) else enter(b, "flee_stop") end
end

local function fleeStep(b, dt, see)
  -- calm checks every CALM_CHECK s (omni: any direction, same distance gate)
  b.calmT = b.calmT + dt
  while b.calmT >= M.CALM_CHECK do
    b.calmT = b.calmT - M.CALM_CHECK
    if M.detects(b, see, "omni") then b.misses = 0 else b.misses = b.misses + 1 end
  end
  if b.misses >= M.CALM_MISSES then
    calmDown(b, see)
    return nil
  end
  -- a hop runs to its end (EXE 0x80035A7C, state 4)
  if b.hopT then
    b.hopEl = b.hopEl + dt
    b.hopT = b.hopT - dt
    if b.hopT > 0 then return M.HOP_SEQ, "hop" end
    b.hopT = nil
    newFleeSeg(b)                                    -- the hop covered the segment: next node
  end
  if b.phase == "look" and not b.bursts then b.phase, b.pt = "run", 0 end
  if b.phase == "look" then
    b.pt = b.pt + dt
    while b.phase == "look" and b.pt >= b.parts[b.part][2] do
      b.pt = b.pt - b.parts[b.part][2]
      b.part = b.part + 1
      if b.part > #b.parts then
        local carry = b.pt
        b.phase = "run"
        b.runLen = M.BURST_MIN + b.rng() * (M.BURST_MAX - M.BURST_MIN)
        b.pt = carry
      end
    end
    if b.phase == "look" then return b.parts[b.part][1], "look" end
  else
    b.pt = b.pt + dt
    if b.bursts and b.pt >= b.runLen then
      local carry = b.pt - b.runLen
      enterLook(b); b.pt = carry
      return b.parts[1][1], "look"
    end
  end
  -- path segments: at each "node" the next segment is drawn; in the short cycle a hop may start (EXE 0x80036F04)
  -- [helper/monkeyswim] in water the body moves at the swim speed (EXE 0x8003BF98: calm walk x2, also fleeing)
  local segV = b.swimming and SW.speed(M.walk_speed(b.profile)) or M.flee_speed(see.nearestDist, b.profile)
  b.segLeft = b.segLeft - segV * dt * (b.moveScale or 1)   -- [helper/monkeyface]
  if b.segLeft <= 0 then
    newFleeSeg(b)
    -- at a node in the short cycle (state 3): the angry roll (0x80032F24, in the node chooser) and picker A
    -- (0x80037550 -> 0x8003738C); a picked group starts its attack (EXE 0x8003710C)
    -- [helper/monkeyswim] not on a swim edge: its edge action (0x80036CD0 -> state 0x24) returns before the picker
    -- (EXE 0x80037700 -> 0x80037888), and the hop roll is only for unflagged edges
    if b.fight and b.profile.groups and b.cycle == "flee" and not b.swimming then
      A.node_angry(b, b.rng)
      local g = A.pick(b, "A", see.nearestDist and see.nearestDist / U, b.rng, see.spikeInvulnerable)
      if g then M.start_attack(b, g); return nil end
    end
    if b.cycle == "flee" and not b.swimming and b.segLeft >= M.HOP_SEG_MIN and b.segLeft <= M.HOP_SEG_MAX
        and b.rng() < M.HOP_CHANCE then
      M.set_hop_arc(b, M.jump_arc(0, b.segLeft / U), 0, b.segLeft / U)   -- level until the entity measures
      b.hopEl, b.hopSeg = 0, b.segLeft                    -- hopSeg: one-shot event (u) for the entity
      return M.HOP_SEQ, "hop"
    end
  end
  -- vanilla run cycles: flee (10 f) or, 30 % of the time after a short one, flee_2 (40 f)
  b.cycleT = b.cycleT + dt
  -- flee_2 (state 8): every 5th anim frame picker B (EXE 0x8003C9B4 -> 0x80037420); a peel / bomb drops at once
  -- (0x8003429C) and the cycle runs on (CHOICE: vanilla switches to state 0x23 / 0x39, which plays the same flee_2)
  if b.fight and b.profile.groups and b.cycle == "flee_2" and not b.dropped and not b.swimming then   -- [helper/monkeyswim] state 0x24 is not 8
    local f = math.floor(b.cycleT / TK)
    while b.f2tick <= f do
      if b.f2tick % 5 == 0 then
        local g = A.pick(b, "B", see.nearestDist and see.nearestDist / U, b.rng, see.spikeInvulnerable)
        if g then
          b.dropped = true
          b.events[#b.events + 1] = {kind = "drop", drop = A.GROUPS[g].drop, g = g}
          break
        end
      end
      b.f2tick = b.f2tick + 1
    end
  end
  while b.cycleT >= M.FLEE_LEN[b.cycle] do
    b.f2tick, b.dropped = 0, false
    b.cycleT = b.cycleT - M.FLEE_LEN[b.cycle]
    if b.cycle == "flee" and b.rng() < M.FLEE_2_CHANCE then b.cycle = "flee_2" else b.cycle = "flee" end
  end
  return b.cycle, "flee"
end

-- The hop's arc (the entity measures the landing height and calls this again): duration = the arc's T.
function M.set_hop_arc(b, arc, rise, h)
  b.hopArc, b.hopRise, b.hopH = arc, rise or 0, h
  local el = b.hopEl or 0
  b.hopT = math.max((arc.T > 0 and arc.T or 1) * TK - el, 0)
end
-- Hop anim frame t ticks into a hop of T ticks (EXE 0x8003F530, one step per tick from frame 0).
function M.hop_frame_at(t, T)
  local f = 0
  for k = 0, math.floor(t) - 1 do f = M.hop_frame(f, k, T) end
  return f
end

-- A leap (vanilla edge flag 0x10000, see "jumps"): the entity starts it when its way on needs one (CHOICE mapping).
-- Allowed while calm-walking or fleeing (the edge dispatcher 0x80036CD0 runs from the calm "next action" 0x80037908,
-- the flee entry / tick and the look end). Returns false when the monkey is busy.
function M.start_leap(b, arc, rise, h)
  if b.leap or b.hopT or (b.state ~= "walk" and b.state ~= "flee") then return false end
  b.leap = {arc = arc, rise = rise, h = h, phase = "start", pt = 0, airT = 0}
  return true
end
-- One leap step: phases start (13 ticks, in place) -> air (arc T ticks) -> land (9 ticks, in place). Returns seq or
-- nil when it is over. b.leap.airT = ticks in the air (the entity places the monkey on the arc from it).
local function leapStep(b, dt)
  local L = b.leap
  L.pt = L.pt + dt
  if L.phase == "start" then
    if L.pt < M.LEAP_START_TIME - 1e-9 then return M.LEAP_SEQ[1] end
    L.phase, L.pt = "air", L.pt - M.LEAP_START_TIME
  end
  if L.phase == "air" then
    L.airT = L.pt / TK
    if L.pt < L.arc.T * TK - 1e-9 then return M.LEAP_SEQ[2] end
    L.airT = L.arc.T
    L.phase, L.pt = "land", L.pt - L.arc.T * TK
  end
  if L.pt < M.LEAP_LAND_TIME - 1e-9 then return M.LEAP_SEQ[3] end
  b.leap = nil
  return nil
end

-- Starts the attack of group g (TryAction succeeded): +0x222 = repeat * count, the group's state and anim.
function M.start_attack(b, g)
  local r = b.profile.groups[g]
  enter(b, "attack")
  b.atkG, b.atkAcc = g, 0
  A.start(b, g, r and r[1] or 1)
  if A.GROUPS[g].voice then b.alertVoice = true end   -- g7: pickA voice queued at once (EXE 0x80037348)
end

-- One attack step: runs whole game ticks, collects the events (shots, blasts, sounds) in b.events. Returns seq,
-- cycle (0-1, the held aim pose for the guns) or nil when the attack is over.
local function attackStep(b, dt, see)
  local spec = A.GROUPS[b.atkG]
  b.atkAcc = b.atkAcc + dt
  local over = false
  local d = see.nearestDist and see.nearestDist / U
  while b.atkAcc >= TK - 1e-9 and not over do
    b.atkAcc = b.atkAcc - TK
    local ev
    ev, over = A.tick(b, b.profile.groups, see.mon or {x = 0, y = 0, z = 0}, see.spike or {x = 0, y = 0, z = 0}, d,
                      see.spikeVel)
    for _, e in ipairs(ev) do
      e.g = b.atkG
      if e.kind == "voice" then b.alertVoice = true else b.events[#b.events + 1] = e end
    end
  end
  if over then b.atk = nil; return nil end
  b.atkCycle = A.attack_cycle(b.atkG, b.atk.frame)   -- [helper/monkeyface] the compiled sequence's own frame mapping
  return spec.seq
end

-- One-shot attack events for the entity (it consumes them): {kind = "shot" | "pulse" | "sound" | "drop", ...}.
function M.take_events(b)
  local e = b.events
  b.events = {}
  return e
end

-- Can the club hit this monkey now? (immunity window and the anim's hit class, see M.HIT_IMMUNE)
function M.can_club(b)
  -- hop / leap: anim table 0x800AE940 +4 & 3 = 0 for states 4, 0x2C-0x2E, so the club misses (helper/monkeys2)
  return b.state ~= "caught" and b.state ~= "stunned" and b.state ~= "flinch" and (b.immune or 0) <= 1e-6
    and not b.leap and not b.hopT
end

-- A club hit: kind = "stun" (attack type 0x2x) or "flinch" (0x1x). Returns true when the monkey takes it (then the
-- caller plays the hit sound and sparks, as 0x80035BD0 does only for accepted hits); it starts on the next step.
function M.hit(b, kind)
  if not M.can_club(b) then return false end
  -- [helper/monkeyswim] swimming (range 11, hit class 1, EXE 0x8004209C): the flinch anim only, no immunity; the
  -- second result tells the caller to play no hit sound / effect
  if b.swimming then b.pending = "flinch"; return true, SW.HIT_CLASS end
  b.pending = (kind == "flinch") and "flinch" or (kind == "long_stun" and "long_stun") or "stun"
  b.immune = (kind == "long_stun") and M.HIT_IMMUNE_LONG or M.HIT_IMMUNE   -- EXE 0x80035C30 [helper/monkeys3]
  return true
end

-- Spotted during an idle-like one-shot (idle handler 0x8003DC7C runs for laugh / flip / look_left_2 too, jump table
-- 0x800A4AB0): alert voice now, flee when the anim ends (as idle's "flee when the idle cycle ends"). GUESS on the
-- detection branch for these states (the handler's node-flag branch was not traced).
-- [helper/monkeys3] (removed idleLikeSpot) The idle handler 0x8003DC7C runs for laugh / flip / look_left_2 / flee_stop
-- too, but its detection (0x8003E468) is gated on state == 1 (plain idle): these one-shots never notice Spike while they
-- play (EXE). The monkey decides again only when the anim ends (next action 0x80037908).

-- Returns sequence name, mode ("stand" | "flee" | "look" | "walk" | "hop" | "leap" | "attack").
-- events: caught, stunned / flinched (same as calling M.hit before the step).
-- One-shot fields for the entity (it clears them): alertVoice, walkSeg (u), fleeSeg (u).
-- [helper/monkeyai] Search (core/monkey_ai.lua): walk to b.lastKnown (mode "search": the entity moves it there and
-- sets b.searchArrived), then the vanilla looks left / right / back (their cones still spot Spike), then calm.
-- afterAlert: it came from an alert (ends in flee_stop, as vanilla calming down) or from a noticed noise (next action).
enterSearch = function(b, afterAlert)
  enter(b, "search")
  b.phase, b.searchArrived, b.searchSeg = "go", false, true   -- searchSeg: one-shot for the entity (turn plan)
  b.searchAfterAlert = afterAlert and true or false
  b.investigate = false
end
local function searchLook(b, i)
  local kind = AI.SEARCH_LOOKS[i]
  local loop = M.LOOP_MIN + b.rng() * (M.LOOP_MAX - M.LOOP_MIN)
  b.parts = {{kind .. "_start", dur(b, kind .. "_start"), "front"}, {kind, loop, CONE_OF[kind]},
             {kind .. "_end", dur(b, kind .. "_end"), nil}}
  b.part, b.lookI = 1, i
end
-- Hearing (core/monkey_ai.lua): see.heard = {kind, level = "alert" | "notice", pos, dist, angle}. Calm states that
-- watch (idle, looks, walk, flee_stop, search) react; laugh / tricks / stun / attack do not (as vanilla's sight).
local HEARS = {idle = true, burst = true, walk = true, flee_stop = true, search = true}
local function hearStep(b, h)
  if h.pos then b.lastKnown = AI.copy_pos(h.pos) end
  if b.alerted then b.misses = 0; return end           -- still hunted: the calm checks start over
  if not HEARS[b.state] then return end
  if h.level == "alert" then
    alert(b); enter(b, "alert")
    b.byScreech = h.kind == "screech"
    return
  end
  if b.state == "search" then                          -- a new noise: go there instead
    b.phase, b.t, b.searchArrived, b.searchSeg = "go", 0, false, true
    return
  end
  if b.state == "burst" and b.investigate then return end
  b.suspicious, b.lookNow, b.investigate = true, true, true
  enterBurst(b, {angle = h.angle, nearestDist = h.dist})   -- the vanilla directed look toward it, lamp yellow
end

function M.step(b, dt, see, events)
  see, events = see or {}, events or {}
  if b.state == "caught" then return "idle", "stand" end
  if events.caught then enter(b, "caught"); return "idle", "stand" end
  if (b.immune or 0) > 0 then b.immune = math.max(0, b.immune - dt) end
  if events.stunned then M.hit(b, "stun") elseif events.flinched then M.hit(b, "flinch") end
  if b.cooldown and b.cooldown > 0 and b.state ~= "attack" then
    b.cooldown = math.max(0, b.cooldown - dt / TK)                  -- g1's +0x174 counts down every tick
  end
  if b.pending then b.atk = nil end                                 -- a hit stops an attack (hit class 2)
  if b.pending == "stun" or b.pending == "long_stun" then
    enter(b, "stunned"); b.part, b.pt = 1, 0
    b.stunParts = (b.pending == "long_stun") and M.STUN_LONG_PARTS or M.STUN_PARTS   -- [helper/monkeys3]
  elseif b.pending == "flinch" then enter(b, "flinch") end
  b.pending = nil
  M.clear_suspicion(b)                                -- [helper/lampred] EXE 0x800423E8: bit 19 only in calm looks

  b.t = b.t + dt
  if b.leap then
    local seq = leapStep(b, dt)
    if seq then return seq, "leap" end
    if b.state == "walk" then return M.WALK_SEQ, "walk" end
  end
  if b.ai and see.heard then hearStep(b, see.heard) end   -- [helper/monkeyai]
  local s = b.state

  if s == "stunned" then
    b.pt = b.pt + dt
    local P = b.stunParts or M.STUN_PARTS
    while b.part <= #P and b.pt >= P[b.part][2] do
      b.pt = b.pt - P[b.part][2]
      b.part = b.part + 1
    end
    if b.part <= #P then return P[b.part][1], "stand" end
    -- EXE 0x80041A04: alerted -> back to fleeing, else calm with an immediate look toward Spike (0x800363A4)
    if b.alerted then enterFlee(b); s = "flee" else enterIdle(b, true); s = "idle" end
  end

  if s == "flinch" then
    if b.t < M.FLINCH_TIME then return M.FLINCH_SEQ, "stand" end
    -- EXE 0x80041980: same exit as the stun (alerted 0x800378C0 -> flee, calm 0x800363A4)
    if b.alerted then enterFlee(b); s = "flee" else enterIdle(b, true); s = "idle" end
  end

  if s == "idle" then
    if M.detects(b, see, "front") then
      -- [helper/monkeys3] EXE 0x8003E4B0 (ordinary nodes): spotted while idle (state 1, anim flag bit 6 set) ->
      -- 0x800357E0: pickA voice (heard from the "alert" sequence) and the alert anim (state 7, range 6), then flee.
      -- The old "voice, no pose, flee at the idle loop's end" was the node-flag-0x400 branch (0x8003DCE8), which
      -- GMod maps never have.
      alert(b); enter(b, "alert"); s = "alert"
    elseif b.t >= b.wait then
      enterBurst(b, see); s = "burst"
    else
      return b.idleSeq, "stand"
    end
  end

  if s == "alert_wait" then            -- kept for old callers only; the brain no longer enters it [helper/monkeys3]
    if b.t < (b.wait or 0) then return "idle", "stand" end
    enterFlee(b); s = "flee"
  end

  if s == "burst" then
    -- advance parts, checking the cone of the part being played (EXE 0x8003F1E0 / 0x8003F3A0)
    while true do
      local part = b.parts[b.part]
      if part[3] and M.detects(b, see, part[3]) then
        alert(b)
        enter(b, "alert"); s = "alert"
        break
      end
      if b.t < part[2] then return part[1], "stand" end
      b.t = b.t - part[2]
      b.part = b.part + 1
      if b.part > #b.parts then
        -- look end (EXE 0x8003F4B4): 1 in 6 idles, else the next action
        if b.investigate and b.ai and b.lastKnown then enterSearch(b, false)   -- [helper/monkeyai] go and check
        elseif b.rng() < M.LOOK_END_IDLE then enterIdle(b) else nextAction(b, "look") end
        b.investigate = false
        s = b.state
        break
      end
    end
  end

  -- [helper/monkeyai] search: go to the spot, look around, calm down
  if s == "search" then
    if b.phase == "go" then
      if M.detects(b, see, "front") then
        alert(b); enter(b, "alert"); s = "alert"
      elseif b.searchArrived or b.t >= AI.SEARCH_GO_MAX or not b.lastKnown then
        b.phase, b.t = "look", 0
        searchLook(b, 1)
      else
        return M.WALK_SEQ, "search"
      end
    end
    while s == "search" and b.phase == "look" do
      local part = b.parts[b.part]
      if part[3] and M.detects(b, see, part[3]) then
        alert(b); enter(b, "alert"); s = "alert"
        break
      end
      if b.t < part[2] then return part[1], "stand" end
      b.t = b.t - part[2]
      b.part = b.part + 1
      if b.part > #b.parts then
        if b.lookI < #AI.SEARCH_LOOKS then
          searchLook(b, b.lookI + 1)
        else
          b.lastKnown, b.suspicious = nil, false
          if b.searchAfterAlert then enter(b, "flee_stop") else nextAction(b, "look") end
          s = b.state
        end
      end
    end
  end

  if s == "walk" then
    -- calm walk (state 2): front-cone check (EXE 0x8003DA24, every 3 ticks); state 2 has anim flag bit 6, so a
    -- monkey that spots Spike while walking plays the alert anim, then flees (0x8003DA98 -> 0x800357E0)
    -- [helper/monkeyface] the segment is a distance (vanilla walks to the node): while the planned turn cuts the
    -- speed (x 1/5 calm, entity b.moveScale) the node is that much further away in time. Before: the segment ended on
    -- the clock at full speed, so a long calm turn (up to 60 ticks) never finished and the walk crawled at 15 u/s.
    b.walkEl = (b.walkEl or b.t - dt) + dt * (b.moveScale or 1)
    if M.detects(b, see, "front") then
      alert(b); enter(b, "alert"); s = "alert"
    elseif b.walkEl < b.walkLen then
      return M.WALK_SEQ, "walk"
    elseif b.thenStop then
      enter(b, "flee_stop"); s = "flee_stop"
    else
      nextAction(b, "walk"); s = b.state
      if s == "walk" then return M.WALK_SEQ, "walk" end
    end
  end

  if s == "laugh" or s == "trick" then
    local seq, len = M.LAUGH_SEQ, M.LAUGH_TIME
    if s == "trick" then seq, len = b.trick, M.TRICKS[b.trick] end
    if b.t < len then return seq, "stand" end
    nextAction(b, "other"); s = b.state
    if s == "walk" then return M.WALK_SEQ, "walk" end
    if s == "laugh" then return M.LAUGH_SEQ, "stand" end
    if s == "trick" then return b.trick, "stand" end
  end

  if s == "attack" then
    local seq = attackStep(b, dt, see)
    if seq then return seq, "attack" end
    enterFlee(b); s = "flee"                                        -- anim end with +0x222 = 0 -> 0x800378C0
  end

  if s == "alert" then
    -- [helper/monkeys3] EXE 0x80040170: on the alert's second frame (0x80033ACC: frame = first + 1) the facing +0x60 is
    -- set straight at Spike (x / z of Spike - monkey, normalised): the monkey snaps round to look at him. One-shot
    -- b.faceThreat for the entity.
    if not b.faced and b.t >= TK - 1e-9 then b.faced = true; b.faceThreat = true end
    if b.t < M.ALERT_TIME then return "alert", "stand" end
    -- [helper/aggression] NOT VANILLA (aggression >= 2, CHOICE): picker A runs once at the alert's end, so a monkey
    -- that can fight may attack before it starts to flee
    local g
    if b.fight and b.profile.groups and (b.aggr or 1) >= A.ALERT_PICK_MIN and not b.swimming then
      g = A.pick(b, "A", see.nearestDist and see.nearestDist / U, b.rng, see.spikeInvulnerable)
    end
    if g then
      M.start_attack(b, g)
      local seq = attackStep(b, 0, see)
      if seq then return seq, "attack" end
    end
    enterFlee(b); s = "flee"
  end

  if s == "flee" then
    local n, m = fleeStep(b, dt, see)
    if n then return n, m end
    s = b.state
    if s == "walk" then return M.WALK_SEQ, "walk" end
    if s == "search" then return M.WALK_SEQ, "search" end   -- [helper/monkeyai] calmed down into a search
    if s == "attack" then
      local seq = attackStep(b, 0, see)
      if seq then return seq, "attack" end
      enterFlee(b); return "flee", "flee"
    end
  end

  if s == "flee_stop" then
    if b.t < dur(b, "flee_stop") then return "flee_stop", "stand" end
    nextAction(b, "other"); s = b.state
    if s == "walk" then return M.WALK_SEQ, "walk" end
    if s == "laugh" then return M.LAUGH_SEQ, "stand" end
  end
  return b.idleSeq or "idle", "stand"
end

return M
