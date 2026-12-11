local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")

local function eq(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e) if math.abs(a - b) > (e or 1e-6) then error("expected " .. b .. " got " .. a, 2) end end
local function fixed(v) return function() return v end end
local function lcg(seed)
  local s = seed
  return function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
end
local FAR = {nearestDist = nil}
local NONE = {}
local NEAR = {nearestDist = 300}  -- inside the walk notice range (375), no angle = in every cone
-- advance n seconds in 0.1 s steps; returns last seq, mode
local function run(b, secs, see, ev)
  local n, m
  for _ = 1, math.floor(secs * 10 + 0.5) do n, m = B.step(b, 0.1, see or FAR, ev or NONE) end
  return n, m
end
local function toFlee(b) run(b, 0.5, NEAR); eq(b.state, "flee") end   -- alert 12 ticks, then flee

local T = {}

-- ---------------------------------------------------------------- vanilla constants
function T.vanilla_detection_numbers()
  near(B.notice_range(3), 375)               -- idle / walk: 1500 PSX
  near(B.notice_range(2), 500)               -- jog / swing / jump: 2000
  near(B.notice_range(1, "fossil_1"), 500)   -- run, records 1-3: 2000
  near(B.notice_range(1, "fossil_0"), 750)   -- run, record 0: 3000
  near(B.notice_range(0), 87.5)              -- class 0 still has the near radius (350)
  near(B.notice_range(0, "fossil_0"), 125)   -- record 0 near radius 500
  near(B.notice_range(4), 100)
  near(B.notice_range(7), 87.5)
  near(B.LOS_FREE, 62.5); near(B.LOOK_RANGE, 500)
end
function T.vanilla_timing_numbers()
  near(B.IDLE_LOOP, 29 / 30); near(B.ALERT_TIME, 12 / 30)
  near(B.FLEE_LEN.flee, 10 / 30); near(B.FLEE_LEN.flee_2, 40 / 30)
  near(B.CALM_CHECK, 10); eq(B.CALM_MISSES, 2)
  near(B.STUN_TIME, 50 / 30)
  local sum = 0
  for _, p in ipairs(B.STUN_PARTS) do sum = sum + p[2] end
  near(sum, B.STUN_TIME)
  near(B.IDLE_WAIT_MIN, 22 / 30); near(B.IDLE_WAIT_MAX, 40 / 30)
end
function T.flee_speed_vanilla()
  near(B.flee_speed(0), 140.625)      -- 150 / 8 PSX per tick * 30 * 0.25
  near(B.flee_speed(150), 70.3125)    -- half speed from 600 PSX
  near(B.flee_speed(1000), 70.3125)
  near(B.flee_speed(75), 70.3125 + 70.3125 * math.cos(math.pi / 4))
  local last = math.huge
  for d = 0, 200, 5 do local v = B.flee_speed(d); assert(v <= last + 1e-9); last = v end
  -- vanilla Spike's run (28.7 PSX/tick, research/NOTES.md) is faster than a fleeing monkey: running catches up
  assert(28.7 * 30 * 0.25 > B.flee_speed(0))
  near(B.WALK_SPEED, 75)
end
function T.noise_classes()
  eq(B.noise_class("idle"), 3); eq(B.noise_class("walk"), 3); eq(B.noise_class("jog"), 2)
  eq(B.noise_class("run"), 1); eq(B.noise_class("jump_start"), 1); eq(B.noise_class("jump"), 2)
  eq(B.noise_class("club_swing_1"), 2); eq(B.noise_class("net_swing_start"), 2)
  eq(B.noise_class("idle_fidget_1"), B.NOISE_DEFAULT)
end
function T.bearing_and_cones()
  near(B.bearing(0, 0, 0, 10, 0), 0); near(B.bearing(0, 0, 0, 0, 10), 90)    -- left is +90
  near(B.bearing(0, 0, 0, -10, 0), 180); near(B.bearing(0, 0, 0, 0, -10), 270)
  near(B.bearing(0, 0, 90, 10, 0), 270); near(B.bearing(5, 5, -180, 0, 5), 0)
  assert(B.in_cone("front", 0) and B.in_cone("front", 49) and B.in_cone("front", 311))
  assert(not B.in_cone("front", 51) and not B.in_cone("front", 309))
  assert(B.in_cone("left", 90) and not B.in_cone("left", 39) and not B.in_cone("left", 141))
  assert(B.in_cone("back", 180) and B.in_cone("back", 130) and not B.in_cone("back", 231))
  assert(B.in_cone("right", 270) and not B.in_cone("right", 219))
  assert(B.in_cone("omni", 180) and B.in_cone("front", nil))
  eq(B.look_toward(0), "scratch_head"); eq(B.look_toward(90), "look_left")
  eq(B.look_toward(180), "look_back"); eq(B.look_toward(300), "look_right"); eq(B.look_toward(335), "scratch_head")
end
function T.detects_rules()
  local b = B.new(fixed(0))
  assert(B.detects(b, {nearestDist = 370}, "front"))
  assert(not B.detects(b, {nearestDist = 380}, "front"))
  assert(B.detects(b, {nearestDist = 480, noise = 1}, "front"))
  assert(not B.detects(b, {nearestDist = 100, angle = 180}, "front"))
  assert(B.detects(b, {nearestDist = 100, angle = 180}, "omni"))
  -- class 7 skips the cone inside the near radius
  assert(B.detects(b, {nearestDist = 80, angle = 180, noise = 7}, "front"))
  assert(not B.detects(b, {nearestDist = 90, angle = 180, noise = 7}, "front"))
  -- line of sight: blocked counts only from 62.5 out
  assert(not B.detects(b, {nearestDist = 100, los = false}, "front"))
  assert(B.detects(b, {nearestDist = 60, los = false}, "front"))
  assert(not B.detects(b, FAR, "omni"))
end

-- ---------------------------------------------------------------- idle and looks
function T.starts_idle()
  local b = B.new(fixed(0))
  eq(b.state, "idle"); eq(b.profileName, "fossil_1")
  local n, m = B.step(b, 0.1, FAR, NONE)
  eq(n, "idle"); eq(m, "stand")
end
function T.burst_after_vanilla_wait()
  local b = B.new(fixed(0)) -- wait 22 ticks
  run(b, 0.7); eq(b.state, "idle")
  run(b, 0.1); eq(b.state, "burst")
end
function T.burst_plays_start_loop_end()
  local b = B.new(fixed(0)) -- first burst kind = look_left
  local seen = {}
  for _ = 1, 400 do
    local n = B.step(b, 0.05, FAR, NONE)
    if seen[#seen] ~= n then seen[#seen + 1] = n end
    if #seen >= 5 then break end
  end
  eq(table.concat(seen, ","), "idle,look_left_start,look_left,look_left_end,idle")
end
-- [helper/monkeys3] EXE 0x8003E4B0: spotted while idle (ordinary node) -> 0x800357E0 = pickA voice + the alert anim
-- (12 ticks), then flee. (The old "voice, no pose, flee when the idle loop ends" was the node-flag-0x400 branch.)
function T.idle_notice_plays_the_alert_anim_then_flees()
  local b = B.new(fixed(0))
  local n, m = B.step(b, 0.1, NEAR, NONE)
  eq(b.state, "alert"); eq(n, "alert"); eq(m, "stand"); eq(b.alerted, true)
  assert(not b.alertVoice, "the voice comes from the alert sequence, not the idle event")
  run(b, 0.2, NEAR); eq(b.state, "alert")
  n, m = run(b, 0.2, NEAR); eq(b.state, "flee"); eq(m, "flee")
end
-- EXE 0x80040170: the alert's second frame turns the monkey to face Spike (one-shot faceThreat for the entity)
function T.alert_faces_the_threat_once_on_its_second_tick()
  local b = B.new(fixed(0))
  B.step(b, 0.01, NEAR, NONE); eq(b.state, "alert"); assert(not b.faceThreat, "not on the first tick")
  B.step(b, 1 / 30, NEAR, NONE); eq(b.faceThreat, true)
  b.faceThreat = nil
  B.step(b, 0.1, NEAR, NONE); assert(not b.faceThreat, "raised twice")
end
function T.look_notice_plays_the_alert_anim_without_the_event()
  local b = B.new(fixed(0))
  local see = {nearestDist = 300, angle = 180}
  for _ = 1, 40 do B.step(b, 0.05, see, NONE); if b.state == "alert" then break end end
  eq(b.state, "alert"); assert(not b.alertVoice, "look path must not raise the idle event")
end
function T.not_noticed_beyond_walk_range()
  local b = B.new(fixed(0))
  run(b, 5, {nearestDist = 380}); assert(not b.alerted, b.state)
  run(b, 1.1, {nearestDist = 380, noise = 2}); eq(b.state, "flee") -- jogging at the same spot is heard
end
function T.unseen_from_behind_without_look_back()
  local b = B.new(fixed(0.99)) -- random looks only, and they pick scratch_head (front cone)
  run(b, 30, {nearestDist = 100, angle = 180, noise = 1}); eq(b.alerted, false)
end
function T.look_back_spots_spike_then_alert()
  -- fixed(0): the look turns toward Spike (chance (500-300)/500 * 0.3 passes), Spike behind -> look_back
  local b = B.new(fixed(0))
  local see = {nearestDist = 300, angle = 180}
  local seen, n = {}
  for _ = 1, 40 do
    n = B.step(b, 0.05, see, NONE)
    if seen[#seen] ~= n then seen[#seen + 1] = n end
    if b.state == "alert" then break end
  end
  -- the back cone is checked as soon as the look is held (the same tick look_back would start)
  eq(table.concat(seen, ","), "idle,look_back_start,alert")
  run(b, 0.3, see); eq(b.state, "alert")
  local _, m = run(b, 0.2, see); eq(b.state, "flee"); eq(m, "flee")
end
function T.directed_look_needs_range_and_chance()
  local b = B.new(fixed(0))
  run(b, 0.8, {nearestDist = 600, angle = 180}); eq(b.kind, "look_left") -- beyond 500: random look
  local c = B.new(fixed(0.35))  -- chance roll 0.35 >= 0.3: random look (LOOKS[2])
  run(c, 1.2, {nearestDist = 100, angle = 180}); eq(c.kind, "look_right")
end
function T.side_look_watches_its_side()
  local b = B.new(fixed(0))
  local see = {nearestDist = 300, angle = 90}  -- to the monkey's left
  for _ = 1, 40 do B.step(b, 0.05, see, NONE); if b.state == "alert" then break end end
  eq(b.state, "alert"); eq(b.kind, "look_left")
end

-- ---------------------------------------------------------------- flee and calm down
function T.flee_cycles_vanilla()
  local b = B.new(lcg(5)); toFlee(b)
  local seq, prev, counts = {}, nil, {flee = 0, flee_2 = 0}
  for _ = 1, 600 do
    local n, m = B.step(b, 1 / 30, NEAR, NONE); eq(m, "flee")
    if n ~= prev then seq[#seq + 1] = n; counts[n] = (counts[n] or 0) + 1; prev = n end
  end
  assert(counts.flee > 0 and counts.flee_2 > 0)
  for i = 2, #seq do assert(not (seq[i] == "flee_2" and seq[i - 1] == "flee_2")) end
end
function T.calm_down_after_two_missed_checks()
  local b = B.new(fixed(0)); toFlee(b)
  run(b, 19.7, FAR); eq(b.state, "flee")   -- checks at 10 s and 20 s of fleeing (toFlee already fled 0.1 s)
  run(b, 0.4, FAR); eq(b.state, "flee_stop"); eq(b.alerted, false)
  local n, m = run(b, 0.1, FAR); eq(n, "flee_stop"); eq(m, "stand")
  -- flee_stop (60 ticks) ends in the next action (EXE 0x80037908, no idle roll): fixed(0) -> laugh (9 %)
  run(b, 1.9, FAR); eq(b.state, "laugh"); eq(b.alerted, false)
end
function T.calm_down_near_walks_first()
  local b = B.new(fixed(0)); toFlee(b)
  -- Spike still inside the run notice range (500 u for fossil_1) but unseen behind a wall: one walk, then flee_stop
  local hidden = {nearestDist = 450, los = false}
  for _ = 1, 300 do B.step(b, 0.1, hidden, NONE); if not b.alerted then break end end
  eq(b.state, "walk"); eq(b.thenStop, true)
  local n, m = B.step(b, 0.1, hidden, NONE); eq(n, "idle_2"); eq(m, "walk")
  run(b, 5, hidden); assert(b.state ~= "walk")
end
function T.calm_check_resets_when_seen()
  local b = B.new(fixed(0)); toFlee(b)
  run(b, 9.5, FAR); run(b, 1.0, NEAR) -- check at 10 s sees Spike
  run(b, 15, FAR); eq(b.state, "flee")  -- miss at 20, still fleeing until 30
  run(b, 5.5, FAR); eq(b.state, "flee_stop")
end
function T.alerted_ignores_cone()
  local b = B.new(fixed(0)); toFlee(b)
  run(b, 25, {nearestDist = 300, angle = 180}); eq(b.state, "flee") -- checks are omni
end

-- ---------------------------------------------------------------- calm cycle (EXE 0x80037908, MEASURED)
-- rng that returns the listed values in order, then `rest`
local function seq(list, rest) local i = 0; return function() i = i + 1; return list[i] or rest end end
local function toLookEnd(b)
  for _ = 1, 400 do B.step(b, 1 / 30, FAR, NONE); if b.state == "burst" then break end end
  for _ = 1, 400 do B.step(b, 1 / 30, FAR, NONE); if b.state ~= "burst" then return end end
end
function T.calm_cycle_numbers()
  near(B.LOOK_END_IDLE, 1 / 6); near(B.TRICK_CHANCE, 0.10); near(B.LAUGH_CHANCE, 0.09)
  near(B.LAUGH_TIME, 2.0); near(B.TRICKS.flip, 38 / 30); near(B.TRICKS.look_left_2, 1.0)
  near(B.LAUGH_VOICE_DELAY, 1.0); near(B.HOP_TIME, 20 / 30); near(B.HOP_CHANCE, 0.10)
  near(B.HOP_SEG_MIN, 75); near(B.HOP_SEG_MAX, 200)
  near(B.segment_len(0), 8); near(B.segment_len(0.5), 108.75); near(B.segment_len(1), 318.5)
  eq(B.WALK_SEQ, "idle_2"); eq(B.HOP_SEQ, "anim_03"); eq(B.LAUGH_SEQ, "laugh_bend")
  near(B.walk_speed("fossil_1"), 75); near(B.flee_speed(0, "runner"), 328.125)
end
function T.look_end_one_in_six_idles()
  local b = B.new(fixed(0)); toLookEnd(b); eq(b.state, "idle")
end
function T.look_end_walks_laughs_or_idles()
  -- after the look: rand 0.5 (not 1/6) -> idle roll 0.5 (>= 0.30) -> laugh roll 0.5 (>= 0.09) -> walk
  local b = B.new(fixed(0.5)); toLookEnd(b); eq(b.state, "walk")
  local n, m = B.step(b, 0.1, FAR, NONE); eq(n, "idle_2"); eq(m, "walk")
  assert(b.walkSeg and b.walkSeg > 0, "walk segment event")
end
function T.laugh_runs_two_seconds_then_next_action()
  local b = B.new(fixed(0)); b.state = "laugh"; b.t = 0; b.spotted = false
  b.rng = fixed(0.05)       -- the laugh repeats (9 %) ...
  local n = B.step(b, 1.0, FAR, NONE); eq(n, "laugh_bend")
  n = B.step(b, 1.05, FAR, NONE); eq(b.state, "laugh")
  b.rng = fixed(0.5); B.step(b, 2.1, FAR, NONE); eq(b.state, "walk")   -- ... else walk (no idle roll)
end
function T.walk_end_rolls_idle_trick_laugh()
  local function after(vals)
    local b = B.new(fixed(0.5)); toLookEnd(b); eq(b.state, "walk")
    b.rng = seq(vals, 0.5)
    for _ = 1, 200 do B.step(b, 0.05, FAR, NONE); if b.state ~= "walk" then break end end
    return b
  end
  eq(after({0.1}).state, "idle")                         -- 30 % idle
  local t = after({0.5, 0.05, 0.2}); eq(t.state, "trick"); eq(t.trick, "flip")
  t = after({0.5, 0.05, 0.7}); eq(t.trick, "look_left_2")
  eq(after({0.5, 0.5, 0.05}).state, "laugh")
end
function T.walk_spots_spike_plays_alert()
  local b = B.new(fixed(0.5)); toLookEnd(b); eq(b.state, "walk")
  B.step(b, 0.05, NEAR, NONE); eq(b.state, "alert")
end
-- [helper/monkeys3] EXE 0x8003E468: only state 1 (idle) detects in the idle handler; a laugh plays to its end unseen
function T.laugh_does_not_notice_until_it_ends()
  local b = B.new(fixed(0.5)); b.state = "laugh"; b.t = 0
  B.step(b, 0.1, NEAR, NONE); eq(b.state, "laugh"); eq(b.alerted, false); assert(not b.alertVoice)
  run(b, 1.8, NEAR); eq(b.state, "laugh"); eq(b.alerted, false)
end
function T.stationary_profile_never_walks()
  B.PROFILES.test_still = {run = 2000, near = 350, type = 0x80, walk = 0, flee = 0, idleChance = 0.3}
  local b = B.new(fixed(0.5), {profile = "test_still"})
  for _ = 1, 600 do B.step(b, 0.1, FAR, NONE); assert(b.state == "idle" or b.state == "burst", b.state) end
  B.PROFILES.test_still = nil
end
function T.stay_never_walks_but_still_flees()
  local b = B.new(fixed(0.5), {stay = true})
  for _ = 1, 600 do B.step(b, 0.1, FAR, NONE); assert(b.state == "idle" or b.state == "burst", b.state) end
  toFlee(b)
end
function T.helmet_light_states()
  local b = B.new(fixed(0)); eq(B.light(b), 0)
  toFlee(b); eq(B.light(b), 2)
  run(b, 10.5, FAR); eq(b.misses, 1); eq(B.light(b), 1)   -- one missed calm check: yellow
  run(b, 10, FAR); eq(b.alerted, false); eq(B.light(b), 0)
  local c = B.new(fixed(0)); B.step(c, 1 / 30, FAR, {flinched = true})
  run(c, 0.5, FAR); eq(c.suspicious, true); eq(B.light(c), 1)  -- calm after a hit: yellow (bit 19)
  for _ = 1, 400 do B.step(c, 1 / 30, FAR, NONE); if c.state == "idle" and c.wait > 0 then break end end
  eq(B.light(c), 0)                                           -- a plain idle clears it
end
function T.flee_hops_with_chance_on_mid_segments()
  local b = B.new(fixed(0)); toFlee(b)
  b.rng = fixed(0.5)        -- segment 108.75 u (inside 75..200) but the hop roll 0.5 fails
  for _ = 1, 60 do local n = B.step(b, 0.05, NEAR, NONE); assert(n ~= "anim_03") end
  b.rng = seq({0.5, 0.05}, 0.5); b.segLeft = 0.01; b.cycle = "flee"
  local n, m = B.step(b, 0.05, NEAR, NONE); eq(n, "anim_03"); eq(m, "hop")
  -- the hop is one vanilla jump arc over the whole segment (EXE 0x80035A7C -> 0x800364BC): 435 PSX level = 13 ticks
  local len = b.hopSeg; assert(len and len > 0); near(len, B.segment_len(0.5))
  eq(b.hopArc.T, B.jump_arc(0, len / B.U).T); eq(b.hopArc.T, 13)
  eq(B.can_club(b), false)                                 -- state 4: the club misses (anim table +4 & 3 = 0)
  run(b, 0.3, NEAR); eq(b.hopT ~= nil, true)
  run(b, 0.2, NEAR); eq(b.hopT, nil)                       -- 13 ticks = 0.43 s
  assert(b.segLeft and b.segLeft > 0)                      -- next node: a new segment
  b.rng = seq({0.0, 0.05}, 0.5); b.segLeft = 0.01; b.cycle = "flee"  -- an 8 u segment: never a hop
  n = B.step(b, 0.05, NEAR, NONE); assert(n ~= "anim_03")
end
function T.hop_arc_set_by_entity_and_frames()
  local b = B.new(fixed(0)); toFlee(b)
  b.rng = seq({0.5, 0.05}, 0.5); b.segLeft = 0.01; b.cycle = "flee"
  B.step(b, 0.05, NEAR, NONE)
  B.set_hop_arc(b, B.jump_arc(200, b.hopSeg / B.U), 200, b.hopSeg / B.U)   -- landing 50 u higher
  near(b.hopT, b.hopArc.T / 30)
  -- frames (EXE 0x8003F530): up to frame 5 at once, held, then on from T - 10
  eq(B.hop_frame_at(0, 13), 0); eq(B.hop_frame_at(5, 13), 5); eq(B.hop_frame_at(3, 13), 3)
  eq(B.hop_frame_at(6, 13), 5)                             -- t 3..5: 4, 5, 5 (held), t 6 is past T/2 and >= T-10
  eq(B.hop_frame_at(13, 13), 12)
end
function T.flee_segment_event_and_profile_speed()
  local b = B.new(fixed(0.5)); toFlee(b)
  assert(b.fleeSeg and b.fleeSeg > 0)
  near(B.flee_speed(0, "fossil_1"), 140.625); near(B.flee_speed(1000, "runner"), 164.0625)
end

function T.clut_rows_pick_the_vanilla_colours()
  eq(B.clut_row(0, 0x80), 2); eq(B.clut_row(2, 0x80), 16); eq(B.clut_row(1, 0x00), 7); eq(B.clut_row(0, 0x180), 6)
  -- what the builder writes for the monkey (distinct rows only): lamp k7, k14; pants k1..k6
  local have = {lamp_k7 = true, lamp_k14 = true, pants_k1 = true, pants_k2 = true, pants_k3 = true,
                pants_k4 = true, pants_k5 = true, pants_k6 = true}
  local ex = function(n) return have[n] end
  eq(B.row_material("lamp", B.clut_row(0, 0x80), ex), "lamp")          -- calm: blue (base row)
  eq(B.row_material("lamp", B.clut_row(1, 0x80), ex), "lamp_k7")       -- yellow
  eq(B.row_material("lamp", B.clut_row(2, 0x80), ex), "lamp_k14")      -- red
  eq(B.row_material("pants", B.clut_row(2, 0x80), ex), "pants_k2")     -- type 0x80 pants at any light
  eq(B.row_material("pants", B.clut_row(0, 0x80), ex), "pants_k2")
  eq(B.row_material("pants", B.clut_row(1, 0x00), ex), "pants")        -- type 0x00 = base row
end

-- ---------------------------------------------------------------- stun and catch
function T.stun_vanilla_sequence()
  local b = B.new(fixed(0))
  local n, m = B.step(b, 1 / 30, FAR, {stunned = true})
  eq(b.state, "stunned"); eq(n, "anim_04"); eq(m, "stand")
  local seen = {n}
  for _ = 1, 60 do
    n = B.step(b, 1 / 30, FAR, NONE)
    if seen[#seen] ~= n then seen[#seen + 1] = n end
    if b.state ~= "stunned" then break end
  end
  -- a calm monkey looks round at once (EXE 0x800363A4)
  eq(table.concat(seen, ","), "anim_04,anim_28,anim_05,look_left_start")
  eq(b.state, "burst")
end
function T.stun_length_and_alerted_resumes_flee()
  local b = B.new(fixed(0)); toFlee(b)
  B.step(b, 0.05, NEAR, {stunned = true}); eq(b.state, "stunned")
  run(b, 1.5, NEAR); eq(b.state, "stunned")
  local _, m = run(b, 0.2, NEAR); eq(b.state, "flee"); eq(m, "flee")
end
-- ---------------------------------------------------------------- flinch (club spin, attack type 0x14)
function T.flinch_vanilla_numbers()
  near(B.FLINCH_TIME, 14 / 30); near(B.HIT_IMMUNE, 30 / 30); eq(B.FLINCH_SEQ, "flinch")
end
function T.flinch_vanilla_sequence_calm()
  local b = B.new(fixed(0))
  local n, m = B.step(b, 1 / 30, FAR, {flinched = true})
  eq(b.state, "flinch"); eq(n, "flinch"); eq(m, "stand")
  local ticks = 1
  while true do
    n, m = B.step(b, 1 / 30, FAR, NONE)
    if n ~= "flinch" then break end
    eq(m, "stand"); ticks = ticks + 1
  end
  eq(ticks, 14)                               -- range 43, 14 frames, in place
  eq(n, "look_left_start"); eq(b.state, "burst") -- calm: immediate look toward Spike (EXE 0x800363A4)
  eq(b.alerted, false)                        -- the hit itself does not alert
end
function T.flinch_alerted_resumes_flee()
  local b = B.new(fixed(0)); toFlee(b)
  B.step(b, 0.05, NEAR, {flinched = true}); eq(b.state, "flinch")
  run(b, 0.3, NEAR); eq(b.state, "flinch")
  local _, m = run(b, 0.2, NEAR); eq(b.state, "flee"); eq(m, "flee")
end
function T.hit_api_and_club_immunity()
  local b = B.new(fixed(0))
  assert(B.can_club(b))
  eq(B.hit(b, "flinch"), true)
  eq(B.hit(b, "stun"), false)                 -- 30-tick immunity (EXE +0xE2)
  B.step(b, 1 / 30, FAR, NONE); eq(b.state, "flinch")
  B.step(b, 1 / 30, FAR, {stunned = true}); eq(b.state, "flinch")  -- ignored while flinching
  for _ = 1, 20 do B.step(b, 1 / 30, FAR, NONE) end
  assert(b.state ~= "flinch")                 -- flinch over after 14 ticks
  eq(B.hit(b, "stun"), false)                 -- ...but still immune (22 ticks since the hit)
  for _ = 1, 8 do B.step(b, 1 / 30, FAR, NONE) end
  eq(B.can_club(b), true)                     -- 30 ticks: hittable again
  eq(B.hit(b, "stun"), true); B.step(b, 1 / 30, FAR, NONE); eq(b.state, "stunned")
  eq(B.hit(b, "flinch"), false)               -- stun anims have hit class 0
end
function T.stun_not_restarted_by_a_second_hit()
  local b = B.new(fixed(0))
  B.step(b, 1 / 30, FAR, {stunned = true})
  for _ = 1, 40 do B.step(b, 1 / 30, FAR, NONE) end
  local n = B.step(b, 1 / 30, FAR, {stunned = true})   -- tick 42 of 50: still the get-up, not a new knock-back
  eq(b.state, "stunned"); eq(n, "anim_05")
end
-- [helper/monkeys3] long stun (attack 0x3x, EXE 0x800420C4 -> state 0x41): 15 + 40 + 30 ticks, 90-tick immunity
function T.long_stun_holds_forty_ticks()
  near(B.STUN_LONG_TIME, 85 / 30)
  local sum = 0
  for _, p in ipairs(B.STUN_LONG_PARTS) do sum = sum + p[2] end
  near(sum, B.STUN_LONG_TIME); near(B.HIT_IMMUNE_LONG, 3)
  local b = B.new(fixed(0.5))
  eq(B.hit(b, "long_stun"), true); near(b.immune, 3)
  local seq = B.step(b, 1 / 30, FAR, NONE); eq(b.state, "stunned"); eq(seq, "anim_04")
  local seen = {}
  for _ = 1, 100 do local n = B.step(b, 1 / 30, FAR, NONE); seen[n] = (seen[n] or 0) + 1 end
  assert(seen.anim_28 >= 39 and seen.anim_28 <= 41, seen.anim_28)
  local c = B.new(fixed(0.5)); B.hit(c, "long_stun")
  run(c, 2.9); assert(c.state ~= "stunned", c.state)
end
-- [helper/monkeys3] flee dust every third global tick (EXE 0x80038F00)
function T.dust_every_third_tick()
  eq(B.dust_ticks(0, 3), 1); eq(B.dust_ticks(2, 3), 1); eq(B.dust_ticks(3, 5), 0); eq(B.dust_ticks(0, 9), 3)
  eq(B.dust_ticks(5, 5), 0); eq(B.dust_ticks(nil, 9), 0)
  assert(B.dust_tick_now(6) and not B.dust_tick_now(7)); near(B.DUST_UP, 8)
end
function T.caught_takes_no_club_hit()
  local b = B.new(fixed(0))
  B.step(b, 0.1, FAR, {caught = true})
  eq(B.hit(b, "flinch"), false); eq(B.can_club(b), false)
end
function T.caught_is_terminal()
  local b = B.new(fixed(0))
  B.step(b, 0.1, FAR, {caught = true}); eq(b.state, "caught")
  run(b, 30, {nearestDist = 100}, {stunned = true}); eq(b.state, "caught")
  local _, m = B.step(b, 0.1, FAR, NONE); eq(m, "stand")
end
function T.profiles()
  local b = B.new(fixed(0), {profile = "fossil_0"})
  eq(b.profileName, "fossil_0")
  assert(B.detects(b, {nearestDist = 700, noise = 1}, "front"))
  local c = B.new(fixed(0))
  assert(not B.detects(c, {nearestDist = 700, noise = 1}, "front"))
  eq(#B.PROFILE_MIX, 4)
end

function T.only_known_sequence_names()
  local known = {}
  for n in ([[alert flee flee_2 flee_stop idle look_back look_back_end look_back_start look_left look_left_end
    look_left_start look_right look_right_end look_right_start scratch_head scratch_head_end scratch_head_start
    anim_04 anim_28 anim_05 flinch idle_2 laugh_bend flip look_left_2 anim_03]]):gmatch("%S+") do known[n] = true end
  local seen = {}
  for seed = 1, 30 do
    local b = B.new(lcg(seed), {bursts = seed % 2 == 0})
    for i = 1, 6000 do
      local t = i * 0.1
      local see = {nearestDist = (math.floor(t / 40) % 2 == 0) and (t % 40 > 25 and 300 or 1200) or nil,
                   angle = (t * 37) % 360}
      local ev = NONE
      if i % 2500 == 0 then ev = {stunned = true} elseif i % 1700 == 0 then ev = {flinched = true} end
      local n = B.step(b, 0.1, see, ev)
      assert(known[n], "unknown sequence " .. tostring(n))
      seen[b.state] = true; seen[n] = true
    end
  end
  for _, s in ipairs{"burst", "alert", "flee", "flee_2", "flee_stop", "stunned", "anim_28", "flinch",
                     "look_right", "look_back", "scratch_head", "walk", "laugh", "trick", "anim_03"} do assert(seen[s], "never reached " .. s) end
end
function T.deterministic()
  local function trace()
    local b, out = B.new(lcg(7)), {}
    for i = 1, 2000 do out[#out + 1] = (B.step(b, 0.1, i % 300 < 100 and {nearestDist = 200} or FAR, NONE)) end
    return table.concat(out, ",")
  end
  eq(trace(), trace())
end

-- ---------------------------------------------------------------- burst fleeing (flag, NOT vanilla)
local function burstBrain(rng) return B.new(rng or fixed(0), {bursts = true}) end
local LOOKS = {look_back_start = true, look_back = true, look_back_end = true}

function T.burst_flag_defaults_off()
  local b = B.new(fixed(0)); eq(b.bursts, false)
  toFlee(b)
  for _ = 1, 80 do local _, m = B.step(b, 0.1, NEAR, NONE); eq(m, "flee") end -- 8 s, never pauses
end
function T.burst_pause_burst_cycle()
  local b = burstBrain(); toFlee(b)
  local modes, last = {}, nil
  for _ = 1, 160 do
    local _, m = B.step(b, 0.05, NEAR, NONE)
    if m ~= last then modes[#modes + 1] = m; last = m end
  end
  eq(table.concat(modes, ","):sub(1, 27), "flee,look,flee,look,flee,lo")
  eq(b.state, "flee")
end
function T.pause_plays_look_back_chain()
  local b = burstBrain(); toFlee(b)
  local seen = {}
  for _ = 1, 80 do
    local n, m = B.step(b, 0.05, NEAR, NONE)
    if m == "look" then
      assert(LOOKS[n], "pause seq " .. tostring(n))
      if seen[#seen] ~= n then seen[#seen + 1] = n end
    elseif #seen > 0 then break end
  end
  eq(table.concat(seen, ","), "look_back_start,look_back,look_back_end")
end
function T.burst_and_pause_lengths_in_range()
  for seed = 1, 20 do
    local b = burstBrain(lcg(seed)); toFlee(b)
    local runs, looks, cur, curLen = {}, {}, nil, 0
    for _ = 1, 400 do
      local _, m = B.step(b, 0.01, NEAR, NONE)
      if m == "hop" then m = "flee" end   -- a hop is part of the run (mode "hop" since helper/monkeys2)
      if m ~= cur then
        if cur == "flee" then runs[#runs + 1] = curLen elseif cur == "look" then looks[#looks + 1] = curLen end
        cur, curLen = m, 0
      end
      curLen = curLen + 0.01
    end
    -- a hop (20 ticks) can finish after the burst ran out: it is never cut (EXE 0x80035A7C)
    for i = 2, #runs do assert(runs[i] >= B.BURST_MIN - 0.02 and runs[i] <= B.BURST_MAX + B.HOP_TIME + 0.02, "run " .. runs[i]) end
    for _, l in ipairs(looks) do assert(l >= B.PAUSE_MIN - 0.02 and l <= B.PAUSE_MAX + 0.02, "look " .. l) end
    assert(#looks >= 1)
  end
end
function T.groups_do_not_move_in_lockstep()
  local a, c = burstBrain(lcg(3)), burstBrain(lcg(11))
  toFlee(a); toFlee(c)
  local diff = 0
  for _ = 1, 100 do
    local _, ma = B.step(a, 0.1, NEAR, NONE); local _, mc = B.step(c, 0.1, NEAR, NONE)
    if ma ~= mc then diff = diff + 1 end
  end
  assert(diff > 0, "two seeds paused in lockstep")
end
-- 1-D chase with the vanilla flee speed. The chaser moves at `speed` u/s (helper/movement owns Spike's speeds:
-- the tests use vanilla walk/run from research/NOTES.md only as examples).
local function chase(bursts, speed, secs)
  local b = B.new(fixed(0.5), {bursts = bursts}); toFlee(b)
  local px, mx, dt = 0, 300, 0.05
  local minGap = mx - px
  for _ = 1, math.floor(secs / dt) do
    local d = mx - px
    local _, m = B.step(b, dt, {nearestDist = d}, NONE)
    if m == "flee" then mx = mx + B.flee_speed(d) * dt end
    px = math.min(px + speed * dt, mx - 1)
    if mx - px < minGap then minGap = mx - px end
  end
  return minGap
end
function T.chase_gap_settles_where_speeds_match()
  -- vanilla run (215 u/s) catches a fleeing monkey; 100 u/s settles near 108 u (flee_speed(108) = 100);
  -- 60 u/s (slower than the monkey's 70 u/s floor) never gets inside 150
  assert(chase(false, 215, 12) < 5)
  local g = chase(false, 100, 20); assert(g > 95 and g < 120, g)
  assert(chase(false, 60, 12) > 150)
end
function T.bursts_help_a_slow_chaser()
  assert(chase(true, 60, 15) < chase(false, 60, 15))
end
function T.stun_interrupts_pause()
  local b = burstBrain(); toFlee(b)
  local m repeat _, m = B.step(b, 0.05, NEAR, NONE) until m == "look"
  eq(b.phase, "look")
  local n; n, m = B.step(b, 0.05, NEAR, {stunned = true})
  eq(b.state, "stunned"); eq(n, "anim_04"); eq(m, "stand")
  run(b, 1.5, NEAR); eq(b.state, "stunned")
  run(b, 0.2, NEAR); eq(b.state, "flee"); eq(b.phase, "run")
  local _, m2 = B.step(b, 0.05, NEAR, NONE); eq(m2, "flee")
end
function T.caught_during_pause_and_burst()
  for _, phase in ipairs{"run", "look"} do
    local b = burstBrain(); toFlee(b)
    while b.phase ~= phase do B.step(b, 0.05, NEAR, NONE) end
    local _, m = B.step(b, 0.05, NEAR, {caught = true}); eq(b.state, "caught"); eq(m, "stand")
    run(b, 5, NEAR, {stunned = true}); eq(b.state, "caught")
  end
end
function T.calm_down_when_far_with_bursts()
  local b = burstBrain(); toFlee(b)
  run(b, 20.1, FAR); eq(b.state, "flee_stop")
  run(b, 2.1, FAR); assert(b.state == "laugh" or b.state == "walk", b.state)
end
function T.flag_off_mid_pause_resumes_running()
  local b = burstBrain(); toFlee(b)
  local m repeat _, m = B.step(b, 0.05, NEAR, NONE) until m == "look"
  b.bursts = false
  local _, m2 = B.step(b, 0.05, NEAR, NONE); eq(m2, "flee")
end

-- ---------------------------------------------------------------- helper/monkeys2: turning, jumps, leaps (EXE)
function T.turn_rates_per_gait_vanilla()
  eq(B.TURN_RATE.walk, 34); eq(B.TURN_RATE.flee, 170); eq(B.TURN_RATE.crawl, 22)   -- table 0x800A49B8
  near(B.TURN_SLOW_CALM, 0.2); near(B.TURN_SLOW_ALERTED, 0.85)                       -- 0x8003C068
  -- a fleeing monkey turns 14.94 deg per tick, a walking one 2.99: 180 deg = 12 ticks running, 60 ticks walking
  local p = B.turn_plan(0, 180, B.TURN_RATE.flee); eq(p.ticks, 12); near(p.step, 170 * 360 / 4096)
  local w = B.turn_plan(0, 180, B.TURN_RATE.walk); eq(w.ticks, 60)
  local r = B.turn_plan(10, -80, B.TURN_RATE.flee); eq(r.ticks, 6); assert(r.step < 0)  -- the short way round
  local q = B.turn_plan(350, 20, B.TURN_RATE.flee); eq(q.ticks, 2); assert(q.step > 0)  -- across 0
end
function T.turn_ticks_then_snaps_and_slows()
  local p = B.turn_plan(0, 90, B.TURN_RATE.flee)                 -- 1024 / 170 = 6 ticks (+ snap)
  eq(p.ticks, 6)
  near(B.turn_speed_factor(p, true), 0.85); near(B.turn_speed_factor(p, false), 0.2)
  for _ = 1, 6 do B.turn_tick(p) end
  near(p.yaw, 6 * 170 * 360 / 4096)                              -- 89.6 deg
  near(B.turn_speed_factor(p, true), 1)
  B.turn_tick(p); near(p.yaw, 90)                                -- 0x80034834 snaps onto the move direction
  near(B.turn_speed_factor(nil, false), 1)
end
function T.attack_turn_dead_zone_and_rate()
  eq(B.ATTACK_TURN[0], 170); eq(B.ATTACK_TURN[7], 510); eq(B.ATTACK_TURN[1], nil); eq(B.ATTACK_TURN[2], nil)
  near(B.attack_turn(0, 18, 170), 0)                             -- inside 170 + 45 units (18.9 deg): hold
  near(B.attack_turn(0, 30, 170), 170 * 360 / 4096)
  near(B.attack_turn(0, -100, 510), -510 * 360 / 4096)
  near(B.attack_turn(0, 100, nil), 0)
end
function T.jump_arc_matches_the_exe_port()
  -- values from a Python port of 0x800364BC (scratch arc.py): {rise, h} -> angle, T, vh, vy (Q12)
  local cases = {{0, 300, 512, 11, 36, 118784}, {0, 500, 512, 13, 39, 151552}, {200, 400, 663, 13, 31, 212992},
                 {-400, 400, 358, 15, 31, 65536}, {-50, 600, 512, 15, 48, 167936}, {0, 0, 1024, 30, 0, 368640},
                 {3000, 10, 1023, 30, 0, 778240}, {256, 120, 881, 9, 14, 225280}, {-1000, 400, 543, 23, 15, 77824}}
  for _, c in ipairs(cases) do
    local a = B.jump_arc(c[1], c[2])
    eq(a.angle, c[3]); eq(a.T, c[4]); eq(a.vh, c[5]); eq(a.vyQ, c[6])
  end
  eq(B.psx_sqrt(12345), 110); eq(B.psx_sqrt(1000000), 999); eq(B.psx_sqrt(100), 10)
end
function T.jump_pos_reaches_the_target_and_never_dips_under_the_line()
  local a = B.jump_arc(256, 120)                                  -- a 64 u step 30 u ahead
  local x, y = B.jump_pos(a, a.T, 256, 120)
  assert(math.abs(x - 120) <= 10 and math.abs(y - 256) <= 10, x .. " " .. y)
  local peak = 0
  for t = 0, a.T do local _, yy = B.jump_pos(a, t, 256, 120); peak = math.max(peak, yy) end
  assert(peak >= 256 - 5)
  local d = B.jump_arc(-400, 400)
  local _, y2 = B.jump_pos(d, d.T, -400, 400); near(y2, -400)  -- the 0x80040CFC(1) clamp lands it on the line
  local _, y3 = B.jump_pos(B.jump_arc(0, 300), 11, 0, 300); near(y3, 0)
end
function T.leap_phases_and_club_immunity()
  local b = B.new(fixed(0.5)); toFlee(b)
  local a = B.jump_arc(256, 120)
  eq(B.start_leap(b, a, 256, 120), true)
  eq(B.start_leap(b, a, 256, 120), false)                         -- one at a time
  eq(B.can_club(b), false)                                        -- states 0x2C-0x2E ignore the club
  local n, m = B.step(b, 1 / 30, NEAR, NONE); eq(n, "leap_start"); eq(m, "leap")
  for _ = 1, 12 do n = B.step(b, 1 / 30, NEAR, NONE) end
  eq(n, "leap"); eq(b.leap.phase, "air")
  for _ = 1, a.T do n = B.step(b, 1 / 30, NEAR, NONE) end
  eq(n, "leap_land")
  for _ = 1, 9 do n, m = B.step(b, 1 / 30, NEAR, NONE) end
  eq(b.leap, nil); eq(m, "flee"); eq(B.can_club(b), true)
  local c = B.new(fixed(0.5))                                     -- idle: no leap
  eq(B.start_leap(c, a, 256, 120), false)
  local caught = B.new(fixed(0.5)); toFlee(caught); B.start_leap(caught, a, 256, 120)
  eq(select(1, B.step(caught, 1 / 30, NEAR, {caught = true})), "idle"); eq(caught.state, "caught")  -- net still works
end
function T.leap_while_walking_returns_to_the_walk()
  local b = B.new(fixed(0.5)); b.state = "walk"; b.walkLen = 100; b.t = 0
  eq(B.start_leap(b, B.jump_arc(0, 200), 0, 200), true)
  local m
  for _ = 1, 13 + 9 + B.jump_arc(0, 200).T do _, m = B.step(b, 1 / 30, FAR, NONE) end
  eq(m, "walk"); eq(b.leap, nil)
end
-- [helper/monkeyface] facing vs the body's real move direction
function T.move_yaw_from_displacement()
  near(B.move_yaw(1, 0), 0); near(B.move_yaw(0, -2), -90); near(B.move_yaw(-1, 1), 135)
  eq(B.move_yaw(0.1, 0.1), nil)                                  -- under MOVE_MIN: standing
  eq(B.move_yaw(0.3, 0, 0.5), nil)
end
function T.facing_tick_snaps_onto_the_real_move_direction()
  local p = B.turn_plan(0, 90, B.TURN_RATE.flee)                 -- 6 ticks then the snap
  local y, t = 0, p
  for _ = 1, 6 do y, t = B.facing_tick(y, t, 120, true); assert(t, "turn still running") end
  near(y, 6 * 170 * 360 / 4096)                                  -- the planned ticks ignore the move direction
  y, t = B.facing_tick(y, t, 120, true)                          -- the snap: onto where the body goes (0x80034834)
  near(y, 120); eq(t, nil)
  y = B.facing_tick(y, nil, -30, true); near(y, -30)            -- then it follows the move direction
  y = B.facing_tick(y, nil, nil, true); near(y, -30)            -- standing: holds
  y = B.facing_tick(y, nil, 50, false); near(y, -30)            -- not following: holds
  local q = B.turn_plan(0, 90, B.TURN_RATE.flee); q.ticks = 0
  y, t = B.facing_tick(0, q, nil, true); near(y, 90); eq(t, nil) -- no move seen: the plan's target
  near(B.yaw_diff(350, 10), 20); near(B.yaw_diff(-170, 170), 20); near(B.yaw_diff(0, 180), 180)
end
-- [helper/monkeyface] (end)
-- [helper/monkeyface] the walk segment is a distance: the calm turning slowdown (x 1/5) stretches it in time
function T.walk_segment_stretched_by_the_turn_slowdown()
  local function steps(scale)
    local b = B.new(fixed(0.5)); b.state = "walk"; b.walkLen = 1; b.walkEl = 0; b.t = 0
    local n = 0
    while true do
      b.moveScale = scale
      local _, m = B.step(b, 1 / 30, FAR, NONE)
      if b.state ~= "walk" or m ~= "walk" then return n end
      if b.walkEl == 0 then return n end
      n = n + 1
      if n > 1000 then return n end
    end
  end
  local full, slow = steps(1), steps(0.2)
  assert(full >= 28 and full <= 31, "1 s at full speed: " .. full)
  assert(slow >= 145 and slow <= 151, "5 s at 1/5 speed: " .. slow)
end
-- [helper/lampred] the lamp turns red as soon as a monkey spots Spike, from every calm state (vanilla 0x80039B90 +
-- bit 19 cleared outside the calm looks, 0x800423E8)
function T.lamp_red_on_sight_from_calm()
  local b = B.new(fixed(0.5)); eq(B.light(b), 0)
  B.step(b, 1 / 30, NEAR, NONE); eq(b.state, "alert"); eq(B.light(b), 2, "spotted: red at once")
end
function T.lamp_red_when_a_suspicious_monkey_spots_spike()
  local c = B.new(fixed(0.5)); B.step(c, 1 / 30, FAR, {flinched = true})
  run(c, 0.5, FAR); assert(c.state == "idle" or c.state == "burst", c.state); eq(B.light(c), 1, "calm after a hit: yellow (bit 19)")
  B.step(c, 1 / 30, NEAR, NONE); eq(c.state, "alert"); eq(B.light(c), 2, "spotted: red (was yellow)")
  run(c, 1, NEAR); eq(c.state, "flee"); eq(c.suspicious, false); eq(B.light(c), 2, "fleeing: red")
end
function T.lamp_after_a_missed_check_is_vanilla()
  -- vanilla: alerted with +0x249 >= 1 is yellow until a calm check (every 300 ticks, 0x8003C7AC) sees Spike again
  local b = B.new(fixed(0)); toFlee(b)
  run(b, 10.5, FAR); eq(b.misses, 1); eq(B.light(b), 1)
  run(b, 1, NEAR); eq(B.light(b), 1, "seen between checks: still yellow (vanilla)")
  run(b, 10, NEAR); eq(b.misses, 0); eq(B.light(b), 2, "the next calm check sees him: red")
end
function T.lamp_red_when_stunned_while_alerted_and_on_attack()
  local b = B.new(fixed(0)); toFlee(b)
  B.step(b, 1 / 30, NEAR, {flinched = true}); run(b, 1, NEAR)
  eq(b.state, "flee"); eq(B.light(b), 2, "alerted flinch: back to the flee, red")
  b.state = "attack"; eq(B.light(b), 2, "attacking while alerted: red")
end

return T
