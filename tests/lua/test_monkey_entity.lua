-- [helper/monkeys3] spike_monkey.lua glue on a minimal stub: long stun, hit-effect height, running dust, the alert's
-- facing snap and the calm walk's node chooser. Loads the entity file in its own environment (no GMod).
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg) if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return vec(a.x * b, a.y * b, a.z * b) end
function V.Length2D(a) return math.sqrt(a.x * a.x + a.y * a.y) end
function V.Distance2D(a, b) return (a - b):Length2D() end
function V.Distance(a, b) local d = a - b return math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z) end
function V.GetNormalized(a) local l = math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) return vec(a.x / l, a.y / l, a.z / l) end

local function load(now)
  local effects, hooks = {}, {}
  local env = setmetatable({}, {__index = _G})
  env.SERVER, env.CLIENT = true, false
  env.ENT = {}
  env.AddCSLuaFile = function() end
  env.Vector, env.Angle = vec, function(p, y, r) return {p = p, y = y, r = r} end
  env.CurTime = function() return now[1] end
  env.IsValid = function(e) return e ~= nil and e ~= false end
  env.EffectData = function()
    local d = {}
    function d:SetOrigin(p) self.origin = p end
    function d:SetMagnitude(m) self.magnitude = m end   -- [helper/catchfx]
    function d:SetEntity(e) self.entity = e end
    function d:SetFlags(f) self.flags = f end
    function d:SetScale(s) self.scale = s end   -- [helper/monkeyswim]
    return d
  end
  env.util = {Effect = function(name, d) effects[#effects + 1] = {name, d.origin, d} end,
              TraceLine = function() return {Hit = false, Fraction = 1} end}   -- [helper/monkeyswim] no water
  env.MASK_WATER, env.MASK_NPCSOLID_BRUSHONLY, env.MASK_SOLID = 32, 1, 2
  env.hook = {Run = function(name, ...) hooks[#hooks + 1] = name end, Add = function() end}
  -- the stub server runs at vanilla speed (spike_monkey_speed 1) so the speed tests measure Ape Escape's numbers
  env.CreateConVar, env.GetConVar = function() end, function(n)
    if n == "spike_monkey_speed" then return {GetFloat = function() return 1 end} end
  end
  env.SpikeGmod = {MonkeyBrain = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua"),
                   Flee = dofile("addon/spikegmod/lua/spikegmod/core/flee.lua"), MODELS = {}, Log = function() end}
  env.SpikeGmod.MonkeyAttack = env.SpikeGmod.MonkeyBrain.Attack
  env.SpikeGmod.MonkeySwim = dofile("addon/spikegmod/lua/spikegmod/core/monkey_swim.lua")   -- [helper/monkeyswim]
  local chunk = assert(loadfile("addon/spikegmod/lua/entities/spike_monkey.lua"))
  setfenv(chunk, env)
  chunk()
  return env, effects, hooks
end

local function monkey(env, pos)
  local m = setmetatable({pos = pos or vec(0, 0, 0)}, {__index = env.ENT})
  function m:GetPos() return self.pos end
  function m:SetAngles(a) self.ang = a end
  function m:GetAngles() return self.ang or {y = 0} end
  return m
end

function T.long_stun_takes_the_brain_long_stun_and_sparks_at_32u()
  local env, fx, hooks = load({0})
  local m = monkey(env, vec(10, 20, 5))
  m.brain = env.SpikeGmod.MonkeyBrain.new(function() return 0.5 end)
  assert(m:StunLong())
  eq(m.brain.pending, "long_stun"); near(m.brain.immune, 3)
  eq(hooks[1], "SpikeMonkeyStunned"); eq(fx[1][1], "spikegmod_stun"); near(fx[1][2].z, 5 + 32)
  assert(not m:Stun(), "immune for 90 ticks")
end

function T.running_dust_every_third_tick_and_once_only_on_a_third()
  local now = {0}
  local env, fx = load(now)
  local m = monkey(env)
  now[1] = 1.0; m:DustRun(); eq(#fx, 0, "first call only sets the clock")
  now[1] = 1.0 + 3 / 30 + 1e-6; m:DustRun(); eq(#fx, 1); eq(fx[1][1], "spikegmod_dust"); near(fx[1][2].z, 8)
  now[1] = now[1] + 1 / 30; m:DustRun(); assert(#fx <= 2)
  local fx0 = #fx
  now[1] = 31 / 30 + 1e-6; m:DustOnce(); eq(#fx, fx0, "tick 31: no dust")
  now[1] = 33 / 30 + 1e-6; m:DustOnce(); eq(#fx, fx0 + 1, "tick 33: dust")
end

function T.calm_walk_takes_the_most_away_of_a_nodes_neighbours()
  local env = load({0})
  local m = monkey(env, vec(0, 0, 0))
  local ring = {}
  for i = 0, 11 do local a = i * math.pi / 6; ring[#ring + 1] = {x = 100 * math.cos(a), y = 100 * math.sin(a), z = 0} end
  function m:NavCandidates() return ring end
  function m:PlanTurn(goal) self.planned = goal end
  local ply = {GetPos = function() return vec(-300, 0, 0) end}
  local oldRandom = math.random
  math.random = function(a, b) if a then return a end return 0.99 end   -- no early pick; degree 7
  local ok, err = pcall(function()
    local B = env.SpikeGmod.MonkeyBrain
    m:NewWalkTarget(100, ply)
    -- 7 of the 12 directions; the chosen one is the most away from Spike (at -x) among them
    local F = env.SpikeGmod.Flee
    local sample = F.sample_neighbours(ring, F.node_degree(0.99), function() return 0.99 end)
    local best = F.pick_flee({x = 0, y = 0, z = 0}, {x = -300, y = 0, z = 0}, sample, function() return 0.99 end)
    near(m.walkGoal.x, best.x); near(m.walkGoal.y, best.y)
    assert(m.walkGoal.x > 0, "walks away from Spike")
  end)
  math.random = oldRandom
  assert(ok, err)
end

-- [helper/monkeyface] facing vs running direction over a zig-zag flee. The body is moved by a stand-in for GMod's
-- ground loco (velocity accelerates toward the leg at `accel` u/s^2, GUESS: the engine's NextBotGroundLocomotion);
-- nodes every 0.15-1.0 s alternate left / right of "away" (helper/monkeys3's sampled neighbours), and with `bend`
-- the path's leg is 40 deg off the straight line to the node for the whole segment (a PathFollower corner). Returns
-- the share of server ticks whose facing is > 15 deg off the velocity: all ticks, and outside planned turns.
local function zigzag(opt)
  local now = {0}
  local env = load(now)
  local B = env.SpikeGmod.MonkeyBrain
  local m = monkey(env, vec(0, 0, 0))
  m.brain = {alerted = true}
  m.faceYaw = 180                                       -- starts facing Spike (the alert), Spike at -x
  local vel, desired = vec(0, 0, 0), 0
  m.loco = {SetDesiredSpeed = function(_, v) desired = v end, GetVelocity = function() return vel end}
  local s = 12345
  local function rnd() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
  local DT, TOTAL = 1 / 66, 20
  local segLeft, side, leg, goal, legT, fresh = 0, 1, nil, nil, 0, false
  local bad, badOut, n, nOut = 0, 0, 0, 0
  local turnAcc, lastMove = 0, 0
  local function oldTick(dt)                            -- the facing before the fix (helper/monkeys2)
    turnAcc = math.min(turnAcc + dt, 0.5)
    while turnAcc >= B.TICK do
      turnAcc = turnAcc - B.TICK
      if m.turn and m.turn.ticks > 0 then m.faceYaw = B.turn_tick(m.turn)
      elseif m.turn then m.faceYaw = B.turn_tick(m.turn); m.turn = nil
      elseif not opt.staleVel and vel:Length2D() > 5 then m.faceYaw = math.deg(math.atan2(vel.y, vel.x)) end
    end
    m:SetAngles({y = m.faceYaw})
  end
  local t = 0
  while t < TOTAL do
    if segLeft <= 0 then                                -- a node: the next goal, then the planned turn
      side = -side
      local a = math.rad(side * (30 + 50 * rnd()))
      local dir = vec(math.cos(a), math.sin(a), 0)
      goal = m.pos + dir * 200
      local b = opt.bend and a + math.rad(side * 40) or a
      leg = m.pos + vec(math.cos(b), math.sin(b), 0) * 300
      segLeft = 0.15 + 0.85 * rnd()
      legT = segLeft                                    -- the path's leg the whole segment (the node is past a corner)
      m:PlanTurn(goal, "flee")
      fresh = true
    end
    t = t + DT; now[1] = t
    if opt.old then
      local dt = DT
      if t - lastMove >= 0.1 then lastMove = t; dt = 0 end   -- each 0.1 s MoveToward call started with dt = 0
      oldTick(dt)
    else
      m:TickFacing(nil, true)
      if fresh then m:AimTurnAtLeg(leg); fresh = false end
    end
    local target = legT > 0 and leg or goal
    legT = legT - DT
    local d = target - m.pos; d.z = 0
    local len = d:Length2D()
    local want = len > 1 and d * (desired * B.turn_speed_factor(m.turn, true) / len) or vec(0, 0, 0)
    if len <= 1 then target = goal end
    local dv = want - vel
    local dl = dv:Length2D()
    local maxd = opt.accel * DT
    if dl > maxd then dv = dv * (maxd / dl) end
    vel = vel + dv
    m.pos = m.pos + vel * DT
    desired = 140
    segLeft = segLeft - DT
    if vel:Length2D() > 20 then
      local off = B.yaw_diff(m.ang.y, math.deg(math.atan2(vel.y, vel.x)))
      n = n + 1
      if off > 15 then bad = bad + 1 end
      if not m.turn then nOut = nOut + 1; if off > 15 then badOut = badOut + 1 end end
    end
  end
  return bad / n, badOut / math.max(nOut, 1), n
end

function T.zigzag_flee_faces_where_it_runs()
  -- vanilla reference: velocity set outright (no acceleration), the body on the straight line to the node
  local van, vanOut = zigzag({accel = 1e9})
  -- loco models (GUESS, not seen in GMod): acceleration 400 (GMod default, MOVE_ACCEL) or more; PathFollower corners;
  -- loco:GetVelocity() not carrying the Approach / path motion (staleVel)
  local models = {{accel = 1e9, bend = true}, {accel = 400, bend = true}, {accel = 20000, bend = true},
                  {accel = 20000, bend = true, staleVel = true}, {accel = 400, bend = true, staleVel = true}}
  print(string.format("    zig-zag, share of ticks facing > 15 deg off the run (all / outside planned turns):"
                      .. " vanilla %.0f / %.0f %%", van * 100, vanOut * 100))
  for _, o in ipairs(models) do
    local new, newOut = zigzag(o)
    o.old = true
    local old, oldOut = zigzag(o)
    print(string.format("    accel %-6s bend %-5s staleVel %-5s: fixed %2.0f / %2.0f %%, before %2.0f / %2.0f %%",
                        o.accel >= 1e9 and "inst" or tostring(o.accel), tostring(o.bend), tostring(o.staleVel or false),
                        new * 100, newOut * 100, old * 100, oldOut * 100))
    do                                                  -- any loco model: the facing follows the real motion
      assert(newOut <= 0.1, "outside turn windows the facing is on the run")
      assert(new <= van + 0.2, "off about as often as vanilla's planned turns")
    end
    if o.staleVel then assert(oldOut >= 0.3, "reproduces the report (before the fix, loco velocity not the motion)") end
  end
end

function T.facing_clock_runs_on_across_move_calls()
  local now = {0}
  local env = load(now)
  local B = env.SpikeGmod.MonkeyBrain
  local m = monkey(env, vec(0, 0, 0))
  m.faceYaw = 0
  m:PlanTurn(vec(-100, 1, 0), "flee")                  -- ~180 deg: 12 ticks
  eq(m.turn.ticks, 12)
  -- 0.4 s of server ticks (66 Hz) with a call boundary every 0.1 s: 12 game ticks all counted
  local t = 0
  for i = 1, 27 do t = t + 1 / 66; now[1] = t; m:TickFacing(nil, true) end
  assert(m.turn == nil or m.turn.ticks <= 1, "turn done in 0.4 s (ticks left " .. tostring(m.turn and m.turn.ticks) .. ")")
  now[1] = t + 1; m:TickFacing(nil, true)              -- after a long gap: restarts, no burst of ticks
  eq(m.turnAcc, 0)
end

function T.turn_reaimed_at_the_paths_first_leg()
  local env = load({0})
  local m = monkey(env, vec(0, 0, 0))
  m.faceYaw = 0
  m:PlanTurn(vec(100, 100, 0), "flee")                -- straight line 45 deg
  near(m.turn.target, 45)
  m:AimTurnAtLeg(vec(0, 50, 0))                         -- the path goes round: first leg 90 deg
  near(m.turn.target, 90); eq(m.turn.ticks, 6)
  m:AimTurnAtLeg(vec(50, 0, 0)); near(m.turn.target, 90, 1e-6, "only once per plan")
end

-- [helper/monkeyface] regression: MOVE_ACCEL 20000 teleported monkeys ~215 u back and forth across their goal every
-- NextBot update (MEASURED by the conductor on gm_construct: jump ~ accel * dt^2 with dt = 0.105 s, loco velocity
-- flipping sign). The loco's extra step per update must stay well under the walk arrival radius (8 u) and a jump of
-- 40 u is never allowed (the testplan step monkeyface fails on one).
function T.loco_accel_cannot_teleport()
  local env = load({0})
  local a, dt = env.ENT.MoveAccel, env.ENT.NBInterval
  assert(a and dt, "MoveAccel / NBInterval exported")
  near(20000 * dt * dt, 220, 10, "the measured teleport (~213-222 u) is accel * dt^2")
  assert(a * dt * dt < 8, "step per update " .. a * dt * dt .. " u: over the 8 u arrival radius ping-pongs")
  assert(a * dt * dt < 40)
end

-- [helper/monkeyface] the body's own step at the vanilla speed (ENT:MoveToward / StepBody, no navmesh, flat ground at
-- z = 0, no walls): over a zig-zag flee the speed outside planned turns is the vanilla flee speed (140.6 u/s next to
-- Spike), never more, no step over 40 u, and the facing stays on the run. MEASURED before (conductor, gm_construct):
-- 67-113 u/s fleeing near Spike, calm walk 15 u/s (loco acceleration 400 + the zig-zag).
function T.zigzag_flee_runs_at_vanilla_speed()
  local now = {0}
  local env = load(now)
  local B = env.SpikeGmod.MonkeyBrain
  env.vector_origin = vec(0, 0, 0)
  env.engine = {TickInterval = function() return 1 / 66 end}
  env.MASK_NPCSOLID = 0
  env.util.TraceHull = function(t)
    if t.endpos.z < t.start.z then return {Hit = true, HitPos = vec(t.endpos.x, t.endpos.y, 0), Fraction = 0.5} end
    return {Hit = false, Fraction = 1}
  end
  local m = monkey(env, vec(0, 0, 0))
  m.brain = {alerted = true, state = "flee"}
  m.loco = {SetVelocity = function() end, SetDesiredSpeed = function() end}
  function m:GetCaught() return false end
  function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  function m:DustRun() end
  m.faceYaw = 180
  local vanilla = B.flee_speed(0)
  near(vanilla, 140.625, 1e-3)
  m.baseSpeed = vanilla
  local s = 777
  local function rnd() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
  local DT, t, side = 1 / 66, 0, 1
  local dist, time, maxStep, maxSpeed, bad, n = 0, 0, 0, 0, 0, 0
  for _ = 1, 30 do                                      -- 30 nodes
    side = -side
    local a = math.rad(side * (30 + 50 * rnd()))
    local goal = m.pos + vec(math.cos(a), math.sin(a), 0) * 400
    m:PlanTurn(goal, "flee")
    local segEnd = t + 0.15 + 0.85 * rnd()
    while t < segEnd do
      local co = coroutine.create(function() while true do m:MoveToward(goal) end end)   -- as RunBehaviour
      while coroutine.status(co) ~= "dead" and t < segEnd do
        local before = vec(m.pos.x, m.pos.y, 0)
        local turning = m.turn ~= nil
        assert(coroutine.resume(co))
        local step = (m.pos - before):Length2D()
        maxStep = math.max(maxStep, step)
        if not turning and m.turn == nil then
          dist, time = dist + step, time + DT
          maxSpeed = math.max(maxSpeed, step / DT)
          local off = B.yaw_diff(m.ang.y, math.deg(math.atan2(m.pos.y - before.y, m.pos.x - before.x)))
          n = n + 1; if off > 15 then bad = bad + 1 end
        end
        t = t + DT; now[1] = t
      end
    end
  end
  local avg = dist / time
  print(string.format("    zig-zag flee: %.1f u/s outside turns (vanilla %.1f), max %.1f u/s, max step %.2f u, "
                      .. "facing off > 15 deg %d / %d ticks", avg, vanilla, maxSpeed, maxStep, bad, n))
  assert(avg >= 0.95 * vanilla, "average speed outside turns >= 95 % of vanilla")
  assert(maxSpeed <= vanilla * 1.001 + 1e-6, "never faster than vanilla (no overshoot)")
  assert(maxStep <= 40, "no teleport")
  assert(bad <= 0.05 * n, "faces where it runs")
end

function T.step_body_stops_on_the_goal_and_slides_on_walls()
  local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
  local x, y, arrived = B.step_toward(0, 0, 3, 4, 2); near(x, 1.2); near(y, 1.6); eq(arrived, false)
  x, y, arrived = B.step_toward(0, 0, 3, 4, 10); near(x, 3); near(y, 4); eq(arrived, true)   -- never past the node
  x = B.step_toward(0, 0, 1000, 0, 500); near(x, 40)                                          -- STEP_MAX
end

function T.speed_setting_scales_and_clamps()
  local env = load({0})
  env.GetConVar = function() return nil end
  eq(env.ENT.SpeedMult(), 2)                         -- no ConVar: the mod's default (user: 2; 1 = vanilla)
  for _, c in ipairs({{"2", 2}, {"10", 4}, {"0.1", 0.25}, {"0", 2}, {"1", 1}}) do
    env.GetConVar = function(n) if n == "spike_monkey_speed" then return {GetFloat = function() return tonumber(c[1]) end} end end
    near(env.ENT.SpeedMult(), c[2])
  end
end

function T.speed_setting_is_server_replicated_and_set_nowhere_else()
  local src = assert(io.open("addon/spikegmod/lua/entities/spike_monkey.lua")):read("*a")
  assert(src:find('CreateConVar%("spike_monkey_speed", "2", {FCVAR_ARCHIVE, FCVAR_REPLICATED'), "host-only: server ConVar, replicated")
  for _, f in ipairs({"spikegmod/input.lua", "spikegmod/player.lua", "spikegmod/shared.lua", "spikegmod/camera.lua"}) do
    local s = assert(io.open("addon/spikegmod/lua/" .. f)):read("*a")
    assert(not s:find("spike_monkey_speed", 1, true), f .. " must not set spike_monkey_speed (host-only rule)")
  end
end

-- [helper/monkeyface] regression (user 2026-12-10, gm_construct): every plain monkey frozen "running in place", its
-- loco NULL ("Tried to use a NULL CLuaLocomotion!") and BehaveThread nil (base_nextbot drops the thread on an error).
local function nullLoco()
  return setmetatable({}, {__index = function() return function() error("Tried to use a NULL CLuaLocomotion!") end end})
end
local function flatWorld(env)
  env.vector_origin = vec(0, 0, 0)
  env.engine = {TickInterval = function() return 1 / 66 end}
  env.MASK_NPCSOLID = 0
  env.util.TraceHull = function(t)
    if t.endpos.z < t.start.z then return {Hit = true, HitPos = vec(t.endpos.x, t.endpos.y, 0), Fraction = 0.5} end
    return {Hit = false, Fraction = 1}
  end
end

function T.null_loco_still_moves()
  local now = {1}
  local env = load(now)
  flatWorld(env)
  local m = monkey(env, vec(0, 0, 0))
  m.loco = nullLoco()
  function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  eq(m:SafeLoco(), nil, "a NULL loco is not used")
  m:StepBody(vec(100, 0, 0), 66)                        -- first call: one tick (1/66 s) at 66 u/s
  near(m.pos.x, 1, 1e-6)
  now[1] = 1 + 1 / 66; m:StepBody(vec(100, 0, 0), 66)
  near(m.pos.x, 2, 1e-6)
  local good = {SetVelocity = function() end, GetVelocity = function() return vec(0, 0, 0) end}
  m.loco = good; assert(m:SafeLoco() == good)
end

function T.behaviour_error_is_logged_and_the_monkey_goes_on()
  local now = {0}
  local env = load(now)
  local logs = {}
  env.SpikeGmod.Log = function(msg) logs[#logs + 1] = msg end
  env.coroutine = setmetatable({wait = function() coroutine.yield() end}, {__index = coroutine})
  local m = monkey(env, vec(0, 0, 0))
  function m:GetCaught() return false end
  local calls = 0
  function m:BehaveTick()
    calls = calls + 1
    if calls == 2 then error("boom") end
    coroutine.yield()                                   -- yields inside the xpcall (LuaJIT allows it)
  end
  local co = coroutine.create(function() m:RunBehaviour() end)
  for i = 1, 6 do now[1] = i; assert(coroutine.resume(co)) end
  eq(coroutine.status(co), "suspended", "the behaviour goes on after the error")
  assert(calls >= 4, "steps after the error: " .. calls)
  eq(#logs, 1); assert(logs[1]:find("boom"), logs[1])
end

function T.behave_update_restarts_a_dropped_thread()
  local now = {10}
  local env = load(now)
  local logs = {}
  env.SpikeGmod.Log = function(msg) logs[#logs + 1] = msg end
  local m = monkey(env, vec(0, 0, 0))
  function m:GetCaught() return false end
  local runs = 0
  function m:RunBehaviour() runs = runs + 1; coroutine.yield(); error("dies") end
  m:BehaveUpdate(0.1)                                    -- no thread yet: started (no log)
  eq(runs, 1); eq(#logs, 0)
  m:BehaveUpdate(0.1)                                    -- resumes -> errors: thread dropped, logged
  eq(m.BehaveThread, nil); eq(#logs, 1)
  m:BehaveUpdate(0.1); eq(runs, 1, "restart waits 1 s")
  now[1] = 11.5; m:BehaveUpdate(0.1)
  eq(runs, 2, "restarted"); assert(logs[2]:find("restarted"), logs[2])
  function m:GetCaught() return true end
  m.BehaveThread = nil; now[1] = 20; m:BehaveUpdate(0.1); eq(runs, 2, "a caught monkey is not restarted")
end

function T.catch_removes_even_when_a_hook_errors()
  local env = load({0})
  local timers, logs, removed = {}, {}, false
  env.timer = {Simple = function(_, f) timers[#timers + 1] = f end}
  env.hook.Run = function() error("sound hook broke") end
  env.SpikeGmod.Log = function(m) logs[#logs + 1] = m end
  local m = monkey(env, vec(0, 0, 0))
  local caught = false
  function m:GetCaught() return caught end
  function m:SetCaught(v) caught = v end
  function m:Remove() removed = true end
  assert(m:Catch(nil))
  eq(#timers, 1); timers[1](); assert(removed, "removed despite the hook error")
  eq(#logs, 1); assert(logs[1]:find("sound hook broke"))
end

-- [s12] User: the caught monkey vanished at once and never struggled in the net. Live probe: the client got the
-- capture effect with an INVALID entity (the removal queued with delay 0 landed in the same network update), so no
-- copy was made. The caught NextBot stays CATCH_REMOVE_DELAY s, hidden and not solid, then goes.
function T.catch_keeps_the_monkey_long_enough_for_the_clients_copy()
  local env = load({0})
  local timers = {}
  env.timer = {Simple = function(d, f) timers[#timers + 1] = {d, f} end}
  local m = monkey(env, vec(0, 0, 0))
  local caught, removed, nodraw, notsolid = false, false, false, false
  function m:GetCaught() return caught end
  function m:SetCaught(v) caught = v end
  function m:Remove() removed = true end
  function m:SetNoDraw(v) nodraw = v end
  function m:SetNotSolid(v) notsolid = v end
  env.ENT = nil                                         -- GMod: ENT exists only while the entity file loads
  local ok, res = pcall(m.Catch, m, nil)
  assert(ok, "Catch must not touch the global ENT at run time: " .. tostring(res))
  assert(res)
  assert(nodraw and notsolid, "hidden and not solid at once")
  local rm
  for _, t in ipairs(timers) do if t[1] >= 0.2 then rm = t end end
  assert(rm, "removal waits at least 0.2 s (several network updates)")
  assert(not removed); rm[2](); assert(removed)
end

-- [helper/catchfx] the capture effect: feet origin, a 16-bit seed, the monkey + flag 1 (the client's capture copy),
-- sent before the sound hook and still sent when that hook errors; the removal stays queued.
function T.catch_sends_the_capture_effect_with_the_copy_flag()
  local env, fx = load({0})
  local timers = {}
  env.timer = {Simple = function(_, f) timers[#timers + 1] = f end}
  env.hook.Run = function() error("sound hook broke") end
  local m = monkey(env, vec(3, 4, 5))
  local caught = false
  function m:GetCaught() return caught end
  function m:SetCaught(v) caught = v end
  function m:Remove() end
  assert(m:Catch(nil))
  eq(#fx, 1); eq(fx[1][1], "spikegmod_catch")
  local d = fx[1][3]
  eq(d.origin.x, 3); eq(d.origin.z, 5); eq(d.entity, m); eq(d.flags, 1)
  assert(d.magnitude >= 0 and d.magnitude <= 65535 and d.magnitude == math.floor(d.magnitude), "16-bit seed")
  eq(#timers, 1, "removal queued")
  assert(not m:Catch(nil), "once")
  eq(#fx, 1)
end

function T.set_seq_starts_every_anim_at_frame_0()
  local env = load({0})
  local m = monkey(env, vec(0, 0, 0))
  local cycle, reset = 0.63, nil
  function m:LookupSequence(n) return n == "anim_38" and 5 or 1 end
  function m:ResetSequence(s) reset = s end           -- Source keeps the cycle when the old sequence loops
  function m:SetCycle(c) cycle = c end
  m.curSeq = "flee"
  m:SetSeq("anim_38")
  eq(reset, 5); near(cycle, 0)
  cycle = 0.4; m:SetSeq("anim_38"); near(cycle, 0.4, 1e-9, "same anim: not restarted")
end

-- [helper/aggression] host only, as spike_monkey_speed: a server ConVar (replicated) that only the host-checked Monkey
-- Hunt settings handler writes; no client file mentions it beyond reading it.
function T.aggression_setting_is_host_only()
  local src = assert(io.open("addon/spikegmod/lua/entities/spike_monkey.lua")):read("*a")
  assert(src:find('CreateConVar%("spike_monkey_aggression", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED'), "server ConVar, replicated")
  for _, f in ipairs({"spikegmod/input.lua", "spikegmod/player.lua", "spikegmod/shared.lua", "spikegmod/camera.lua"}) do
    local s = assert(io.open("addon/spikegmod/lua/" .. f)):read("*a")
    assert(not s:find("spike_monkey_aggression", 1, true), f .. " must not touch spike_monkey_aggression")
  end
  local init = assert(io.open("addon/spikegmod/gamemodes/monkeyhunt/gamemode/init.lua")):read("*a")
  local fn = init:match("function MH%.ApplySettings.-\nend")
  assert(fn and fn:find("spike_monkey_aggression", 1, true), "set in ApplySettings")
  assert(fn:find("IsHost") < fn:find("spike_monkey_aggression", 1, true), "after the host check")
  local _, n = init:gsub('GetConVar%("spike_monkey_aggression"%)', "")
  eq(n, 1, "written nowhere else in the gamemode server")
  local menu = assert(io.open("addon/spikegmod/gamemodes/monkeyhunt/gamemode/cl_menu.lua")):read("*a")
  assert(not menu:find("RunConsoleCommand", 1, true), "the menu only sends a request (net mh_settings)")
  local env = load({0})
  env.SpikeGmod.MonkeyAttack = dofile("addon/spikegmod/lua/spikegmod/core/monkey_attack.lua")
  env.GetConVar = function(n) if n == "spike_monkey_aggression" then return {GetFloat = function() return 7 end} end end
  eq(env.ENT.Aggression(), 3)
  env.GetConVar = function() return nil end
  eq(env.ENT.Aggression(), 1)
end

-- [helper/monkeyswim] a pool at x >= 100: surface z = -4, floor z = -60; land at z = 0 elsewhere. A monkey running
-- into it swims on the surface (never on the floor) with a splash, at the swim speed; running back out splashes again
-- and stands on the land.
local function poolWorld(env)
  flatWorld(env)
  env.MASK_WATER = 32
  env.util.TraceLine = function(t)
    local x = t.start.x
    if t.mask == env.MASK_WATER then
      if x < 100 then return {Hit = false, Fraction = 1} end
      if t.start.z <= -4 then return {Hit = true, StartSolid = true, HitPos = t.start, Fraction = 0} end
      if t.endpos.z < -4 then return {Hit = true, HitPos = vec(x, t.start.y, -4), Fraction = 0.5} end
      return {Hit = false, Fraction = 1}
    end
    if t.endpos.z > t.start.z then return {Hit = false, Fraction = 1} end   -- open sky over the pool
    return {Hit = true, HitPos = vec(x, t.start.y, x >= 100 and -60 or 0), Fraction = 0.5}
  end
end
function T.monkey_swims_into_a_pool_and_climbs_out()
  local now = {1}
  local env, fx = load(now)
  poolWorld(env)
  local timers = {}
  env.timer = {Simple = function(d, f) timers[#timers + 1] = {d, f} end}
  local sounds = {}
  env.SpikeGmod.MonkeySound = function(e, pos, name) sounds[#sounds + 1] = name end
  local SW = env.SpikeGmod.MonkeySwim
  local m = monkey(env, vec(90, 0, 0))
  m.brain = env.SpikeGmod.MonkeyBrain.new(function() return 0.5 end)
  m.loco = {SetVelocity = function() end, GetVelocity = function() return vec(0, 0, 0) end}
  function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  function m:GetCaught() return false end
  local netSwim
  function m:SetSwimming(v) netSwim = v end
  m:SwimHere()                                           -- spawned on land: no splash
  eq(m.swimming, false); eq(#fx, 0)
  for i = 1, 66 do now[1] = 1 + i / 66; m:StepBody(vec(400, 0, 0), 150) end
  assert(m.pos.x > 150, "moved on: " .. m.pos.x)
  eq(m.swimming, true); eq(netSwim, true); eq(m.brain.swimming, true)
  near(m.pos.z, -4 - SW.SINK, 1e-9, "on the surface, not on the floor")
  local splashes = 0
  for _, f in ipairs(fx) do if f[1] == "watersplash" then splashes = splashes + 1 end end
  eq(splashes, 1, "one splash going in")
  eq(#timers, 1); near(timers[1][1], 1 / 30); timers[1][2](); eq(sounds[1], "monkey_splash")
  local x0 = m.pos.x
  for i = 1, 66 do now[1] = 2 + i / 66; m:StepBody(vec(-400, 0, 0), 150) end
  assert(m.pos.x < 100 and m.pos.x < x0, "back on land: " .. m.pos.x)
  eq(m.swimming, false); near(m.pos.z, 0, 1e-9)
  splashes = 0
  for _, f in ipairs(fx) do if f[1] == "watersplash" then splashes = splashes + 1 end end
  eq(splashes, 2, "and one coming out")
end
function T.swimming_monkey_speed_hit_and_no_dust()
  local now = {1}
  local env, fx, hooks = load(now)
  poolWorld(env)
  env.timer = {Simple = function() end}
  local m = monkey(env, vec(200, 0, -12))
  m.brain = env.SpikeGmod.MonkeyBrain.new(function() return 0.5 end)
  function m:SetSwimming() end
  function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  m:SwimHere()
  eq(m.swimming, true)
  assert(m:Stun(), "the club reaches it")
  eq(m.brain.pending, "flinch"); eq(#hooks, 0, "no hit sound (class 1)"); eq(#fx, 0, "no sparks")
  assert(m:Stun(), "no immunity in class 1")
  m:Dust(); eq(#fx, 0, "no dust in the water")
  m:PlanTurn(vec(200, 300, -12), "flee")
  near(math.abs(m.turn.step), 0x16 * 360 / 4096, 1e-9, "turns at 0x16 per tick (crawl rate) in water")
end
-- [helper/monkeydive] a bank at x = 100: land z = 0 before it, water (surface -40, floor -200) past it.
local function bankWorld(env)
  flatWorld(env)
  local function ground(x) return x < 100 and 0 or -200 end
  env.util.TraceLine = function(t)
    local x = t.start.x
    if t.mask == env.MASK_WATER then
      if x < 100 then return {Hit = false, Fraction = 1} end
      if t.start.z <= -40 then return {Hit = true, StartSolid = true, HitPos = t.start, Fraction = 0} end
      if t.endpos.z < -40 then return {Hit = true, HitPos = vec(x, t.start.y, -40), Fraction = 0.5} end
      return {Hit = false, Fraction = 1}
    end
    if t.endpos.z > t.start.z then return {Hit = false, Fraction = 1} end   -- open sky over the water
    return {Hit = true, HitPos = vec(x, t.start.y, ground(x)), Fraction = 0.5}
  end
  env.util.TraceHull = function(t)
    local g = ground(t.endpos.x)
    if t.endpos.z < g then return {Hit = true, HitPos = vec(t.endpos.x, t.endpos.y, g), Fraction = 0.5} end
    return {Hit = false, Fraction = 1}
  end
end
local function diver(env, now, x)
  env.timer = {Simple = function() end}
  local m = monkey(env, vec(x, 0, 0))
  m.brain = env.SpikeGmod.MonkeyBrain.new(function() return 0.5 end)
  m.brain.state = "walk"
  function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  function m:GetCaught() return false end
  function m:SetSwimming() end
  function m:DustOnce() end
  return m
end
function T.dive_from_a_bank_arcs_into_the_water_splashes_once_and_swims()
  local now = {1}
  local env, fx = load(now)
  bankWorld(env)
  local SW, B = env.SpikeGmod.MonkeySwim, env.SpikeGmod.MonkeyBrain
  local m = diver(env, now, 80)
  m:SwimHere(); eq(m.swimming, false)
  assert(m:DiveAhead(vec(1, 0, 0)), "deep water 32 u ahead of a 40 u bank: dive")
  assert(m.brain.leap and m.jump and m.jump.kind == "leap", "the vanilla leap (anims 33-35)")
  near(m.jump.from.x + m.jump.h * B.U, 112 + SW.DIVE_OUT, 1e-6, "lands DIVE_OUT past the edge")
  near(m.jump.rise * B.U, -40 - SW.SINK, 1e-6, "down to the swim height")
  m.brain.leap.phase = "air"
  local co
  local minZ, maxZ, landed = 0, 0, false
  for i = 1, 200 do
    now[1] = 1 + i / 66
    if m.jump and m.jump.done then m.brain.leap.phase = "land" end
    if not co or coroutine.status(co) == "dead" then co = coroutine.create(function() m:Airborne() end) end
    local ok, err = coroutine.resume(co)
    assert(ok, tostring(err))
    minZ, maxZ = math.min(minZ, m.pos.z), math.max(maxZ, m.pos.z)
    if not m.jump or m.jump.landed then landed = true; break end   -- SetSwim(true) drops the jump
  end
  assert(landed, "landed")
  assert(maxZ > 0, "arcs up off the bank first: " .. maxZ)
  assert(m.pos.x >= 100, "in the water: " .. m.pos.x)
  near(m.pos.z, -40 - SW.SINK, 1e-9, "on the surface")
  eq(m.swimming, true)
  local n = 0
  for _, f in ipairs(fx) do if f[1] == "watersplash" then n = n + 1 end end
  eq(n, 1, "one splash")
  for i = 1, 30 do now[1] = 5 + i / 66; m:StepBody(vec(400, 0, 0), 150) end
  eq(m.swimming, true, "then swims"); near(m.pos.z, -40 - SW.SINK, 1e-9)
  n = 0
  for _, f in ipairs(fx) do if f[1] == "watersplash" then n = n + 1 end end
  eq(n, 1, "still one splash")
end
function T.no_dive_from_a_low_lip_or_shallows_or_while_swimming()
  local now = {1}
  local env = load(now)
  poolWorld(env)                                         -- surface only 4 u under the land: walked into
  local m = diver(env, now, 90)
  eq(m:DiveAhead(vec(1, 0, 0)), false); eq(m.brain.leap, nil)
  bankWorld(env)
  local f = diver(env, now, 10)
  eq(f:DiveAhead(vec(1, 0, 0)), false, "no water within DIVE_REACH")
  eq(f:DiveAhead(vec(-1, 0, 0)), false)
  local s = diver(env, now, 200); s.pos = vec(200, 0, -52); s:SwimHere(); eq(s.swimming, true)
  eq(s:DiveAhead(vec(1, 0, 0)), false, "a swimmer has no bank under it")
  eq(#s:WaterCandidates(100) >= 0, true)
end
function T.flee_and_walk_choose_nearby_water_as_the_goal()
  local now = {1}
  local env = load(now)
  bankWorld(env)
  local m = diver(env, now, 60)
  function m:NavCandidates() return {{x = -40, y = 0, z = 0}} end
  function m:PlanTurn(goal, mode) self.planned = {goal, mode} end
  local c = m:WaterCandidates(100)
  assert(#c >= 1, "water east")
  for _, w in ipairs(c) do assert(w.x >= 100, "only deep water"); eq(w.z, -40) end
  local rnd = math.random
  local ok, err = pcall(function()
  math.random = function(a) if a then return 1 end return 0 end      -- chance met
  local ply = {GetPos = function() return vec(-200, 0, 0) end}         -- Spike to the west
  m:NewFleeTarget(ply, 100)
  assert(m.fleeGoal.x >= 100, "flees into the water: " .. m.fleeGoal.x); eq(m.planned[2], "flee")
  local ply2 = {GetPos = function() return vec(400, 0, 0) end}         -- Spike beyond the water
  m:NewFleeTarget(ply2, 100)
  assert(m.fleeGoal.x < 100, "never toward Spike: " .. m.fleeGoal.x)
  m:NewWalkTarget(100, nil)
  assert(m.walkGoal.x >= 100, "calm: a swim"); eq(m.planned[2], "walk")
  math.random = function(a) if a then return 1 end return 0.99 end   -- chance not met
  m:NewWalkTarget(100, nil)
  eq(m.walkGoal.x, -40, "else the usual walk")
  end)
  math.random = rnd
  assert(ok, tostring(err))
end
-- [helper/monkeyswim fix] live bug: standing in the water (idle / burst / look), the body sank to the pool floor under
-- the loco's gravity and snapped back every ~2.5 s. Now Think holds it on the surface line every tick, gravity 0.
function T.standing_swimmer_holds_the_surface_every_tick()
  local now = {1}
  local env = load(now)
  poolWorld(env)
  env.timer = {Simple = function() end}
  local SW = env.SpikeGmod.MonkeySwim
  for _, state in ipairs({"idle", "burst", "look"}) do
    local m = monkey(env, vec(200, 0, -30))
    m.brain = env.SpikeGmod.MonkeyBrain.new(function() return 0.5 end)
    m.brain.state = state
    function m:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
    function m:SetSwimming() end
    function m:GetCaught() return false end
    function m:NextThink() end
    local grav, vel = 1000, vec(0, 0, 0)
    m.loco = {SetVelocity = function(_, v) vel = vec(v.x, v.y, v.z) end, GetVelocity = function() return vel end,
              SetGravity = function(_, g) grav = g end, GetGravity = function() return grav end}
    m:SwimHere()
    eq(m.swimming, true); eq(grav, 0, "no gravity while swimming")
    local lo, hi = 1e9, -1e9
    for i = 1, 300 do
      vel = vel + vec(0, 0, -grav / 66)                     -- what the loco would do in a tick
      m.pos = m.pos + vel * (1 / 66)
      assert(m:Think() == true)
      lo, hi = math.min(lo, m.pos.z), math.max(hi, m.pos.z)
    end
    near(lo, -4 - SW.SINK, 1e-9, state .. ": never sinks"); near(hi, -4 - SW.SINK, 1e-9, state)
    eq(m.pos.x, 200, state .. ": no x drift"); eq(m.pos.y, 0)
    for i = 1, 90 do now[1] = 10 + i / 66; m:StepBody(vec(-400, 0, 0), 150) end
    eq(m.swimming, false); eq(grav, 1000, "gravity back on land")
  end
end
-- [helper/monkeydive fix] live bug: a monkey on a floor over water dived THROUGH the floor. A world of land (z 0),
-- water (spec.water(x, y): surface -40, floor -200) and solid slabs {x0, x1, y0, y1, z0, z1}; hulls are 20 x 20 x 40.
local function slabWorld(env, spec)
  flatWorld(env)
  local slabs = spec.slabs or {}
  local function wet(x, y) return spec.water(x, y) end
  local function base(x, y) return wet(x, y) and -200 or 0 end
  local function slabsAt(x, y, pad)
    local out = {}
    for _, b in ipairs(slabs) do
      if x >= b[1] - pad and x <= b[2] + pad and y >= b[3] - pad and y <= b[4] + pad then out[#out + 1] = b end
    end
    return out
  end
  local function topUnder(x, y, z, pad)                  -- highest solid top at or under z
    local best = base(x, y)
    for _, b in ipairs(slabsAt(x, y, pad)) do if b[6] <= z + 1e-6 and b[6] > best then best = b[6] end end
    return best
  end
  local function boxHits(x, y, z, h)                     -- a 20 x 20 x h box at (x, y, z) in a solid?
    for _, b in ipairs(slabsAt(x, y, 10)) do if z < b[6] - 1e-6 and z + h > b[5] + 1e-6 then return true end end
    return z < base(x, y) - 1e-6
  end
  env.util.TraceLine = function(t)
    local x, y = t.start.x, t.start.y
    if t.mask == env.MASK_WATER then
      if not wet(x, y) then return {Hit = false, Fraction = 1} end
      if t.start.z <= -40 then return {Hit = true, StartSolid = true, HitPos = t.start, Fraction = 0} end
      if t.endpos.z < -40 then return {Hit = true, HitPos = vec(x, y, -40), Fraction = 0.5} end
      return {Hit = false, Fraction = 1}
    end
    if t.endpos.z > t.start.z then
      for _, b in ipairs(slabsAt(x, y, 0)) do
        if b[6] > t.start.z and b[5] < t.endpos.z then return {Hit = true, HitPos = vec(x, y, b[5]), Fraction = 0.5} end
      end
      return {Hit = false, Fraction = 1}
    end
    return {Hit = true, HitPos = vec(x, y, topUnder(x, y, t.start.z, 0)), Fraction = 0.5}
  end
  env.util.TraceHull = function(t)
    local h = (t.maxs and t.maxs.z or 40) - (t.mins and t.mins.z or 0)
    local a, e = t.start, t.endpos
    if math.abs(a.x - e.x) < 1e-6 and math.abs(a.y - e.y) < 1e-6 and e.z < a.z then   -- straight down: the ground
      local g = topUnder(e.x, e.y, a.z, 8)
      if g >= e.z then return {Hit = true, HitPos = vec(e.x, e.y, g), Fraction = 0.5} end
      return {Hit = false, Fraction = 1}
    end
    for i = 1, 8 do
      local f = i / 8
      local q = a + (e - a) * f
      if boxHits(q.x, q.y, q.z, h) then return {Hit = true, HitPos = q, Fraction = (i - 1) / 8} end
    end
    return {Hit = false, Fraction = 1}
  end
end
local function walker(env, now, pos)
  local m = diver(env, now, 0)
  m.pos = pos
  m.loco = {SetVelocity = function() end, GetVelocity = function() return vec(0, 0, 0) end,
            SetGravity = function() end, GetGravity = function() return 600 end}
  m.SpeedMult = function() return 1 end
  m.baseSpeed = 75
  return m
end
-- MoveToward (no navmesh: straight line) over `secs`; returns the path's z / swimming / leap record.
local function walkTo(m, now, goal, secs)
  local co
  local rec = {swam = false, leapFrom = nil, minZ = 1e9}
  local t0 = now[1]
  while now[1] < t0 + secs do
    now[1] = now[1] + 1 / 66
    if m.jump then
      rec.leapFrom = rec.leapFrom or m.jump.from
      break
    end
    if not co or coroutine.status(co) == "dead" then co = coroutine.create(function() m:MoveToward(goal) end) end
    local ok, err = coroutine.resume(co)
    assert(ok, tostring(err))
    rec.swam = rec.swam or m.swimming == true
    rec.minZ = math.min(rec.minZ, m.pos.z)
  end
  return rec
end
function T.floor_over_water_no_dive_no_swim()
  local now = {1}
  local env = load(now)
  slabWorld(env, {water = function(x) return x >= 100 end, slabs = {{100, 1000, -1000, 1000, -10, 0}}})
  local m = walker(env, now, vec(150, 0, 0))
  eq(m:WaterAt(vec(200, 0, 0), 0, 256), nil, "water under the floor is not water")
  m:SwimHere(); eq(m.swimming, false)
  eq(m:DiveAhead(vec(1, 0, 0)), false, "no dive through the floor")
  eq(#m:WaterCandidates(300), 0, "no water to choose")
  local r = walkTo(m, now, vec(500, 0, 0), 3)
  eq(r.swam, false); eq(r.leapFrom, nil); near(r.minZ, 0, 1e-9, "stays on the floor")
  assert(m.pos.x > 300, "walked on: " .. m.pos.x)
end
function T.opening_200u_away_walks_there_then_dives()
  local now = {1}
  local env = load(now)
  slabWorld(env, {water = function(x) return x >= 0 end, slabs = {{0, 250, -1000, 1000, -10, 0}}})
  local m = walker(env, now, vec(50, 0, 0))
  eq(m:DiveAhead(vec(1, 0, 0)), false, "under the floor: no dive here")
  local c = m:WaterCandidates(300)
  assert(#c >= 1, "the opening")
  for _, w in ipairs(c) do
    assert(w.x > 250 and w.edge.x <= 250 and w.edge.x > 200, "only the opening, from its edge: " .. w.edge.x)
  end
  local rnd = math.random
  local ok, err = pcall(function()
    math.random = function(a) if a then return 1 end return 0 end
    m:NewWalkTarget(300, nil)
  end)
  math.random = rnd
  assert(ok, tostring(err))
  assert(m.walkGoal.x > 250 and m.diveEdge, "the water is the goal, by its edge")
  local r = walkTo(m, now, m.walkGoal, 6)
  assert(r.leapFrom, "dived")
  assert(r.leapFrom.x > 200 and r.leapFrom.x <= 250, "from the opening's edge: " .. r.leapFrom.x)
  near(r.minZ, 0, 1e-9, "walked on the floor to it")
  eq(r.swam, false)
end
function T.bridge_over_a_river_walks_across()
  local now = {1}
  local env = load(now)
  slabWorld(env, {water = function(x) return x >= 100 and x <= 300 end, slabs = {{90, 310, -50, 50, -10, 0}}})
  local m = walker(env, now, vec(50, 0, 0))
  local r = walkTo(m, now, vec(450, 0, 0), 6)
  eq(r.leapFrom, nil, "no dive through the bridge"); eq(r.swam, false)
  near(r.minZ, 0, 1e-9); assert(m.pos.x > 300, "across: " .. m.pos.x)
end
function T.no_dive_when_the_flight_is_blocked()
  local now = {1}
  local env = load(now)
  -- a bank at x = 100 with a low roof over the water's edge (z 12-30): open water, but the arc would hit the roof
  slabWorld(env, {water = function(x) return x >= 100 end, slabs = {{100, 200, -1000, 1000, 12, 30}}})
  local m = walker(env, now, vec(80, 0, 0))
  eq(m:DiveAhead(vec(1, 0, 0)), false, "the arc hits the roof")
  slabWorld(env, {water = function(x) return x >= 100 end})
  assert(m:DiveAhead(vec(1, 0, 0)), "no roof: dives")
end
return T
