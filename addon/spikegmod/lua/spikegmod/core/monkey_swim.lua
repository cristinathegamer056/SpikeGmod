-- [helper/monkeyswim] Pipo Monkeys in water (vanilla, static disassembly of research/captures/fossil_field_ram1.bin;
-- docs/monkeys_study.md section 14). Pure rules: no GMod calls, tested by tests/lua/test_monkey_swim.lua.
--
-- Vanilla: a monkey swims on the flee / walk edges the level marks with flag 0x10 (edge action 0x80036CD0 ->
-- 0x80035F1C / 0x80035F54 -> state 0x24, or 0x0C while a turn runs). Both play anim range 11 (exported "swim", the
-- old "crawl" reading of the study was wrong: entering it splashes like the RC car entering water). No dive: the
-- monkey set has no underwater anim; the body stays at the edge's height (the water surface). Leaving a 0x10 edge for
-- any other edge splashes again (0x80037890 / 0x80037D38 -> 0x80039248). GMod has no edge flags: water is found
-- under the body (the entity's traces) and the depth decides (CHOICE values below).
local M = {}
local TK = 1 / 30
local U = 0.25            -- GMod units per PSX unit (model scale)

M.SEQ = "swim"            -- range 11 (anim_11, 29 frames, looped), states 0x0C / 0x24 (table 0x800AE940, GAME DATA)

-- Speed (EXE 0x8003BF98 -> 0x8003BFCC): in state 0x0C / 0x24 s = record +0x02 * 2, the calm walk speed doubled,
-- calm or fleeing (it replaces the flee speed); then the turn cut of 0x8003C068 as on land. 80 * 2 / 8 = 20 PSX per
-- tick = 150 u/s for the common record.
M.SPEED_X = 2
function M.speed(walkSpeed) return (walkSpeed or 75) * M.SPEED_X end

-- Turn rate while swimming: 0x16 = 22 units per tick (jump table 0x800A49B8, states 0x0C / 0x24) = MonkeyBrain
-- TURN_RATE.crawl. The node chooser's turn limit is doubled for these states (0x80033C00 callers): not modelled.
M.GAIT = "crawl"

-- Club in water (EXE 0x8004209C): range 11 has hit class 1 (table 0x800AE940 +4 & 3 = 1, flags 0x25): the flinch
-- anim only, with no hit sound, no hit effect and no club immunity. The net path (0x80041F94) runs before the class
-- test: the Time Net and the Water Net (same list-8 catch body) catch a swimming monkey.
M.HIT_CLASS = 1

-- Splash (EXE 0x80039248): particle script 0x100 at the monkey (the RC car's splash into water, 0x800998F0) + sound
-- 114 queued 3-D one tick later (QueueSe3D(0x72, 1)). On entering a swim edge (when not already swimming) and on
-- leaving one.
M.SPLASH_SOUND, M.SPLASH_DELAY = "monkey_splash", 1   -- delay in ticks
function M.splashes(was, now) return (was and true or false) ~= (now and true or false) end

-- Ripples (EXE 0x80041D70 -> 0x80039200): while swimming, effect 0x14 (the Water Net's water hit set, 0x8007C994)
-- at the monkey on every tick with global tick % 50 < 10.
M.RIPPLE_PERIOD, M.RIPPLE_TICKS = 50, 10
function M.ripple_now(tick) return tick % M.RIPPLE_PERIOD < M.RIPPLE_TICKS end
-- ripple ticks in (last, now] (global 30 Hz ticks)
function M.ripple_ticks(last, now)
  if not last or now <= last then return 0 end
  local n = 0
  for t = math.max(last + 1, now - 2 * M.RIPPLE_PERIOD), now do
    if M.ripple_now(t) then n = n + 1 end
  end
  return n
end

-- GMod water (no edge flags): CHOICE values.
M.SWIM_DEPTH = 24         -- CHOICE: start swimming where the water is at least this deep (the monkey's hips, 22 u)
M.LEAVE_DEPTH = 16        -- CHOICE: stop below this (hysteresis: no flicker on a sloped bank)
M.SINK = 12               -- GUESS: the origin this far under the surface (the swim pose's hips are 12-16 u above
                          -- the origin: the belly in the water, head and shoulders out; vanilla height = the edge's)
M.CLIMB = 32              -- CHOICE: a bank up to this far above the swimming origin is climbed out of (no leap;
                          -- the hull above it must stay > 0: body 40 u)
M.PROBE_UP = 128          -- CHOICE: water surfaces looked for up to this far above the body (the entity's trace)
M.ENTER_DROP = 64         -- CHOICE: a surface up to this far below the feet is swum into (no leap into water)

-- Does it swim? was = swimming before; depth = water depth (surface - floor, u) at the body, nil = no water.
function M.swims(was, depth)
  if not depth then return false end
  if was then return depth >= M.LEAVE_DEPTH end
  return depth >= M.SWIM_DEPTH
end

-- Origin height on a surface at z.
function M.body_z(surface) return surface - M.SINK end

-- Is a water surface at z usable from feet at fz? (up: wading deeper; down: a small drop into a pool)
function M.surface_ok(surface, fz, maxDrop)
  return surface - fz <= M.PROBE_UP and fz - surface <= (maxDrop or M.ENTER_DROP)
end

-- The sequence to play while swimming. Moving and standing modes swim (CHOICE for the standing ones: vanilla has no
-- treading anim and its monkeys only swim along edges); hit reactions keep theirs (the flinch, vanilla class 1).
local KEEP = {flinch = true, stunned = true, caught = true}
local KEEP_MODE = {leap = true, hop = true}   -- [helper/monkeydive] a dive's landing (leap_land) plays out, as vanilla
function M.seq(seq, mode, state)
  if KEEP[state] or KEEP_MODE[mode] then return seq end
  return M.SEQ
end

-- Play rate of the swim anim: 1 frame per tick (keyed range, step 3 GAME DATA = 30 fps); moving modes follow the
-- spike_monkey_speed multiplier like the walk / flee anims; standing ones half speed (CHOICE).
function M.rate(mode, speedMult)
  if mode == "flee" or mode == "walk" or mode == "search" then return speedMult or 1 end
  return 0.5
end

-- Segment clock factor while swimming: the brain's flee segments are distances eaten at the flee speed; in water the
-- body moves at the swim speed.
function M.clock_ratio(landSpeed, walkSpeed)
  if not landSpeed or landSpeed <= 0 then return 1 end
  return M.speed(walkSpeed) / landSpeed
end

-- [helper/monkeydive] Diving in from a bank. Vanilla has no dive anim or dive state: a monkey gets into water by
-- the level's edges. A leap edge (flag 0x10000: crouch 33, air 34 with its forward somersault, land 35;
-- 0x80036964 / 0x8003F86C) or a hop (0x80035A7C) ends at a node. If the next edge there is a swim edge, the node's
-- edge action (0x8003FA94 land end -> 0x8003B074 -> 0x800378C0 -> 0x80037550 / 0x80037908 -> 0x80036CD0)
-- sets state 0x24 and splashes (0x80035F1C -> 0x80039248). The land anim always plays first (0x8003F904).
-- GMod has no edges. The port leaps in, with the vanilla leap anims and arc (MonkeyBrain.start_leap / jump_arc), where
-- deep water lies just ahead of a bank. That is a CHOICE.
M.DIVE_REACH = 48         -- CHOICE: deep water this close ahead of the feet starts a dive
M.DIVE_MIN_DROP = 8       -- CHOICE: only from a bank (surface 8+ u under the feet); a beach or a low lip is walked into
M.DIVE_MAX_DROP = 256     -- CHOICE: = the deepest leap down (spike_monkey.lua LEAP_MAX_DOWN)
M.OPEN_ABOVE = 8          -- CHOICE: water counts only with nothing solid from its surface to 8 u over the feet
M.SEEK_STEP = 24          -- CHOICE: the water choice marches each heading in 24 u steps (and dives within this of its edge)
M.DIVE_OUT = 40           -- CHOICE: the landing this far past the first deep point (when still deep there)
function M.is_dive(surface, fz, depth)
  if not surface or not depth or depth < M.SWIM_DEPTH then return false end
  local drop = fz - surface
  return drop >= M.DIVE_MIN_DROP and drop <= M.DIVE_MAX_DROP
end

-- [helper/monkeydive] NOT VANILLA (user 2026-12-10: "have it be able to choose to dive into the water"). At a new
-- segment, a monkey on land with deep water about a segment away may pick the water as its next node: fleeing with
-- DIVE_SEEK_FLEE chance, if the water is not toward Spike (as the vanilla chooser keeps away from him), calm with
-- DIVE_SEEK_WALK. Vanilla chooses among the level's nodes only (0x80038A9C), so water is reached only where the level
-- has a swim edge.
M.DIVE_SEEK_FLEE = 0.5    -- CHOICE
M.DIVE_SEEK_WALK = 0.15   -- CHOICE
-- cands = water points {x, y, z}; me, spike = {x, y} (spike nil = calm). Returns a point or nil.
function M.pick_water(cands, me, spike, rng, chance)
  if not cands or #cands == 0 or rng() >= chance then return nil end
  local best, bestS
  for _, c in ipairs(cands) do
    local s
    if spike then
      local ax, ay = c.x - me.x, c.y - me.y
      local bx, by = me.x - spike.x, me.y - spike.y
      if ax * bx + ay * by > 0 then s = (c.x - spike.x) ^ 2 + (c.y - spike.y) ^ 2 end   -- away from him: farthest
    else
      s = rng()
    end
    if s and (not bestS or s > bestS) then best, bestS = c, s end
  end
  return best
end

M.TK, M.U = TK, U
return M
