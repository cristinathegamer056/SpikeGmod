-- [helper/monkeyai] improved monkey AI (core/monkey_ai.lua + its use in core/monkey_brain.lua). NOT VANILLA.
local AI = dofile("addon/spikegmod/lua/spikegmod/core/monkey_ai.lua")
local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e) if math.abs(a - b) > (e or 1e-6) then error("expected " .. b .. " got " .. a, 2) end end
local function fixed(v) return function() return v end end

-- a heard noise as the entity hands it to the brain (spikegmod/monkey_ai_sv.lua + ENT:BehaveTick)
local function heard(kind, d, blocked, angle)
  local level = AI.hear(d, kind, blocked)
  if not level then return nil end
  return {kind = kind, level = level, dist = d, angle = angle or 180, pos = {x = -d, y = 0, z = 0}}
end
local FAR = {}   -- Spike not seen (no distance)

function T.noise_radii_and_wall()
  local r = AI.noise_radius("step_run")
  eq(AI.hear(r - 1, "step_run", false), "notice")
  eq(AI.hear(r * 0.4, "step_run", false), "alert")              -- close: alerted at once
  eq(AI.hear(r + 1, "step_run", false), nil)
  eq(AI.hear(r * 0.6, "step_run", true), nil, "behind a wall only half the range")
  eq(AI.hear(r * 0.45, "step_run", true), "notice")
  eq(AI.hear(AI.noise_radius("explosion") - 1, "explosion", false), "alert")   -- loud: alerts in its whole reach
  eq(AI.hear(10, "nonsense", false), nil)
  assert(AI.needs_trace(r * 0.7, "step_run")); assert(not AI.needs_trace(r * 0.3, "step_run"))
  assert(not AI.needs_trace(r * 1.2, "step_run"))
  assert(AI.noise_radius("land_hard") > AI.noise_radius("land"))
  eq(AI.land_noise(800), "land_hard"); eq(AI.land_noise(300), "land")
end

function T.sneaking_is_quiet_running_is_not()
  eq(AI.step_noise("run"), "step_run"); eq(AI.step_noise("jog"), "step_jog"); eq(AI.step_noise("walk"), "step_walk")
  eq(AI.step_noise("crawl"), nil); eq(AI.step_noise("crouch"), nil); eq(AI.step_noise("idle"), nil)
  eq(AI.step_noise("run", 300, true), nil, "crouching")
  eq(AI.step_noise(nil, 300), "step_run"); eq(AI.step_noise(nil, 60), "step_walk"); eq(AI.step_noise(nil, 0), nil)
  assert(AI.noise_radius("step_walk") < AI.noise_radius("step_jog"))
end

function T.sight_long_ahead_short_behind_needs_los()
  near(AI.sight_range(100, 0), 150); near(AI.sight_range(100, 350), 150)
  near(AI.sight_range(100, 90), 100); near(AI.sight_range(100, 180), AI.BACK_RANGE)
  assert(AI.sees(140, 10, 100, true)); assert(not AI.sees(140, 10, 100, false), "wall / prop in the way")
  assert(AI.sees(50, 10, 100, false), "this close no line of sight is needed")
  assert(not AI.sees(120, 180, 100, true)); assert(AI.sees(80, 180, 100, true))
end

function T.warning_once_per_alert_no_chain()
  local w = {}
  eq(AI.warn_step(w, true, 10.0), false)
  eq(AI.warn_step(w, true, 10.2), false)
  eq(AI.warn_step(w, true, 10.0 + AI.WARN_DELAY), true, "screeches after the delay")
  eq(AI.warn_step(w, true, 12), false, "once per alert")
  eq(AI.warn_step(w, false, 20), false)                            -- calmed down
  AI.warn_step(w, true, 30); eq(AI.warn_step(w, true, 31), true, "a new alert warns again")
  local q = {}
  AI.warn_step(q, true, 0, true); eq(AI.warn_step(q, true, 5, true), false, "alerted by a screech: stays quiet")
end

-- ---------------------------------------------------------------- in the brain
local function brain(ai) local b = B.new(fixed(0.5), {profile = "fossil_1"}); b.ai = ai; return b end

function T.running_spike_behind_is_heard_crawling_is_not()
  -- Spike 300 u behind an idle monkey: out of its sight (behind), out of vanilla's front cone
  local d = 300
  local b = brain(true)
  B.step(b, 0.1, {nearestDist = d, angle = 180, los = true, heard = heard("step_run", d)}, {})
  eq(b.state, "burst", "turned to look toward the noise"); eq(b.kind, "look_back"); eq(B.light(b), 1)
  assert(b.lastKnown and b.lastKnown.x == -d)
  local c = brain(true)
  local h = heard(AI.step_noise("crawl") or "none", d)
  eq(h, nil, "crawling makes no noise")
  B.step(c, 0.1, {nearestDist = d, angle = 180, los = true, heard = h}, {})
  eq(c.state, "idle"); eq(B.light(c), 0)
  local v = brain(false)                                           -- spike_monkey_ai 0: vanilla ignores noises
  B.step(v, 0.1, {nearestDist = d, angle = 180, los = true, heard = heard("step_run", d)}, {})
  eq(v.state, "idle")
end

function T.noise_behind_a_wall_is_heard_only_at_half_range()
  local r = AI.noise_radius("swing_club")
  local b = brain(true)
  eq(heard("swing_club", r * 0.6, true), nil)
  B.step(b, 0.1, {heard = heard("swing_club", r * 0.6, true)}, {}); eq(b.state, "idle")
  B.step(b, 0.1, {heard = heard("swing_club", r * 0.4, true)}, {}); eq(b.state, "burst")
  local c = brain(true)
  B.step(c, 0.1, {heard = heard("swing_club", r * 0.6, false)}, {}); eq(c.state, "burst")
end

function T.close_or_loud_noise_alerts_then_flees()
  local b = brain(true)
  B.step(b, 0.1, {heard = heard("explosion", 900)}, {})
  eq(b.state, "alert"); assert(b.alerted); eq(B.light(b), 2)
  local s = brain(true)
  B.step(s, 0.1, {heard = heard("screech", 200)}, {})
  eq(s.state, "alert"); eq(s.byScreech, true)
end

function T.search_goes_to_the_spot_looks_and_gives_up()
  local b = brain(true)
  B.step(b, 0.1, {heard = heard("step_run", 300, false, 180)}, {})   -- noticed: directed look
  eq(b.state, "burst")
  local seq, mode
  for _ = 1, 40 do seq, mode = B.step(b, 0.1, FAR, {}); if b.state == "search" then break end end
  eq(b.state, "search"); eq(mode, "search"); eq(seq, B.WALK_SEQ); eq(b.searchSeg, true)
  eq(B.light(b), 1)
  for _ = 1, 5 do _, mode = B.step(b, 0.1, FAR, {}) end
  eq(mode, "search", "still walking there")
  b.searchArrived = true                                         -- the entity reached the spot
  local looks = {}
  for _ = 1, 200 do
    seq, mode = B.step(b, 0.1, FAR, {})
    if b.state ~= "search" then break end
    looks[seq] = true
  end
  assert(looks.look_left and looks.look_right and looks.look_back, "looked around")
  assert(b.state ~= "search", "gave up"); eq(b.lastKnown, nil); eq(b.alerted, false); eq(B.light(b), 0)
end

function T.search_gives_up_walking_after_a_while()
  local b = brain(true)
  b.lastKnown = {x = 1000, y = 0, z = 0}
  B.step(b, 0.1, {heard = heard("step_run", 300)}, {})
  for _ = 1, 40 do B.step(b, 0.1, FAR, {}); if b.state == "search" then break end end
  eq(b.state, "search")
  for _ = 1, AI.SEARCH_GO_MAX * 10 + 2 do B.step(b, 0.1, FAR, {}) end
  eq(b.phase, "look", "never arrived: looks around anyway")
end

function T.after_losing_spike_it_searches_before_calming()
  local b = brain(true)
  b.lastKnown = {x = 50, y = 0, z = 0}
  b.state, b.alerted, b.misses, b.calmT = "flee", true, B.CALM_MISSES - 1, B.CALM_CHECK - 0.05
  b.phase, b.pt, b.cycle, b.cycleT, b.segLeft = "run", 0, "flee", 0, 100
  local _, m = B.step(b, 0.1, FAR, {})
  eq(b.state, "search"); eq(m, "search"); eq(b.alerted, false); eq(b.searchAfterAlert, true)
  local v = brain(false)
  v.state, v.alerted, v.misses, v.calmT = "flee", true, B.CALM_MISSES - 1, B.CALM_CHECK - 0.05
  v.phase, v.pt, v.cycle, v.cycleT, v.segLeft = "run", 0, "flee", 0, 100
  B.step(v, 0.1, FAR, {})
  eq(v.state, "flee_stop", "vanilla calms straight down")
end

function T.better_sight_sees_far_ahead_and_remembers()
  local b, v = brain(true), brain(false)
  local base = B.notice_range(3, b.profile)
  local see = {nearestDist = base * 1.3, angle = 10, los = true, noise = 3, spike = {x = 1, y = 2, z = 3}}
  assert(B.detects(b, see, "front")); assert(not B.detects(v, see, "front"))
  eq(b.lastKnown.y, 2)
  see.los = false
  assert(not B.detects(b, see, "front"), "blocked")
end


function T.lamp_wide_while_searching_looks()
  local L = dofile("addon/spikegmod/lua/spikegmod/core/monkey_lamp.lua")
  eq(L.state_wide("search", "look"), true); eq(L.state_wide("search", "go"), false)
end
-- [helper/lampred] heard / warned / searching, then sees Spike: red (the noticed noise left b.suspicious set: it kept
-- the lamp yellow through the whole flee before)
function T.noticed_noise_then_sight_turns_red()
  local b = brain(true)
  B.step(b, 0.1, {nearestDist = 300, angle = 180, los = true, heard = heard("step_run", 300)}, {})
  eq(b.state, "burst"); eq(B.light(b), 1, "heard only: yellow, a cautious look (CHOICE, as vanilla's bit 19 look)")
  for _ = 1, 60 do B.step(b, 0.1, {nearestDist = 100, angle = 0, los = true}, {}); if b.alerted then break end end
  assert(b.alerted, "spotted"); eq(B.light(b), 2, "sees him: red")
  for _ = 1, 10 do B.step(b, 0.1, {nearestDist = 100, angle = 0, los = true}, {}) end
  eq(b.state, "flee"); eq(B.light(b), 2, "fleeing: red")
end
function T.searching_monkey_sees_spike_turns_red()
  local b = brain(true)
  B.step(b, 0.1, {heard = heard("step_run", 300, false, 180)}, {})
  for _ = 1, 40 do B.step(b, 0.1, FAR, {}); if b.state == "search" then break end end
  eq(b.state, "search"); eq(B.light(b), 1)
  B.step(b, 0.1, {nearestDist = 100, angle = 0, los = true}, {})
  eq(b.state, "alert"); eq(B.light(b), 2, "search -> sees him: red")
end
function T.warned_by_a_screech_is_red()
  local b = brain(true)
  B.step(b, 0.1, {heard = heard("step_run", 300, false, 180)}, {})   -- suspicious first
  B.step(b, 0.1, {heard = heard("screech", 200)}, {})
  eq(b.state, "alert"); eq(B.light(b), 2, "warned (alert by a screech): red")
end

return T
