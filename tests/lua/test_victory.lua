-- [helper/victory] core/victory.lua (the stage-clear victory, vanilla), its sparkle kinds in core/catch_fx.lua, the
-- glue spikegmod/victory.lua and effects/spikegmod_victory.lua on GMod stubs, the anim pick, the music jingle, and the
-- gamemode hooks (Spike Race first finisher, Monkey Hunt winners per mode).
local F = dofile("addon/spikegmod/lua/spikegmod/core/catch_fx.lua")
local savedSG = SpikeGmod
SpikeGmod = {CatchFx = F}
local C = dofile("addon/spikegmod/lua/spikegmod/core/victory.lua")
SpikeGmod = savedSG
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

-- ---------------------------------------------------------------- timeline (EXE camera scripts, 0x8009546C)
function T.timeline_follows_the_camera_scripts()
  eq(C.ANIM_AT, 20, "last_monkey_get: 6 x (18 3) + (18 2) = 20 ticks")
  eq(C.SPARKLE_AT, 23, "stage_clear: 18 3 -90 then 22 3")
  eq(C.IDLE_AT, 103, "request 0x14 83 ticks after 0x13")
  eq(C.LENGTH, C.IDLE_AT)
  eq(C.BLUR_TICKS, 24)
  eq(C.ANIM_FRAMES, 75)
  eq(C.ANIM, "victory")
  eq(C.SPARKLE_LIST, 0x119)
  eq(table.concat(C.soundsAt(0), " "), "spawn_9 spawn_10")
  assert(C.soundsAt(1) == nil)
end

function T.phase_by_tick()
  local p = C.at(0)
  assert(p and not p.anim and not p.locked and p.blur == 1 and not p.jingle, "tick 0: blur, free")
  p = C.at(19)
  assert(not p.anim and not p.locked, "he can still move until tick 20 (vanilla)")
  p = C.at(20)
  assert(p.anim and p.locked and p.jingle, "tick 20: pose, lock, jingle")
  near(p.blur, 4 / 24, 1e-9)
  p = C.at(24)
  assert(p.blur == nil, "blur over after 24")
  p = C.at(102)
  assert(p.anim and p.locked and not p.jingle)
  assert(C.at(103) == nil and C.at(-1) == nil and C.at(nil) == nil)
end

function T.tick_and_remaining()
  eq(C.tick(10, 10), 0)
  eq(C.tick(10, 10 + 20 / 30), 20, "exact tick boundary")
  assert(C.tick(0, 5) == nil and C.tick(10, 9) == nil and C.tick(nil, 1) == nil)
  near(C.remaining(10, 10), 103 / 30, 1e-9)
  near(C.remaining(10, 11), 103 / 30 - 1, 1e-9)
  eq(C.remaining(10, 10 + 4), 0)
  eq(C.remaining(0, 4), 0)
end

-- ---------------------------------------------------------------- the sparkle (list 0x119)
local function run(seed)
  local st, out = C.new(seed or 4321), {}
  for _ = 1, 400 do
    out[#out + 1] = C.step(st)
    if C.done(st) then return out, st end
  end
  error("the sparkle never ends")
end

function T.sparkle_list_is_gold_blue_pink()
  local l = F.LISTS[0x119]
  eq(#l, 6)
  local kinds = {}
  for _, e in ipairs(l) do kinds[#kinds + 1] = string.format("%X:%d", e[1], e[2]) end
  eq(table.concat(kinds, " "), "2C:5 2A:5 2E:5 2D:2 2B:2 2F:2", "GAME DATA 0x800B1728")
  for _, k in ipairs({0x2C, 0x2D, 0x2E, 0x2F}) do assert(F.SCRIPTS[k], "script " .. k) end
  for _, t in ipairs({"spark_gold", "spark_pink", "puff_gold", "puff_pink"}) do assert(F.TEX[t], t) end
end

function T.sparkle_appears_at_tick_23_and_ends()
  local out = run(4321)
  -- spawned at tick 23, drawn from 24 (a particle is drawn before its update, EXE 0x80069C5C: its size comes then)
  for i = 1, C.SPARKLE_AT + 1 do eq(#out[i].sprites, 0, "nothing before 24 (tick " .. (i - 1) .. ")") end
  local first = out[C.SPARKLE_AT + 2]
  eq(first.tick, C.SPARKLE_AT + 1)
  local n = {}
  for _, s in ipairs(first.sprites) do n[s.tex] = (n[s.tex] or 0) + 1 end
  eq(n.spark_gold, 5); eq(n.spark, 5); eq(n.spark_pink, 5)
  eq(n.puff_gold, 2); eq(n.puff, 2); eq(n.puff_pink, 2)
  assert(#out < C.SPARKLE_AT + 40, "short: sparks live 10-15 ticks, puffs ~ 12-20 (" .. #out .. ")")
end

function T.same_seed_same_sparkle()
  local a, b, c = run(7), run(7), run(8)
  local function key(o) local s = o[C.SPARKLE_AT + 2].sprites[1] return s.pos[1] .. "," .. s.pos[2] .. "," .. s.w end
  eq(key(a), key(b))
  assert(key(a) ~= key(c), "another seed differs")
end

-- ---------------------------------------------------------------- jingle and label (CHOICE)
function T.jingle_once_then_resume()
  local js, act = C.jingleStart(nil, 10)
  eq(act, "start")
  local js2, act2 = C.jingleStart(js, 12)
  eq(act2, "busy"); assert(js2 == js)
  local _, a3 = C.jingleTick(js, 16)
  assert(a3 == nil)
  local js4, a4 = C.jingleTick(js, 10 + C.JINGLE_SOUND)
  eq(a4, "resume"); assert(js4 == nil)
end

function T.label()
  eq(C.label({"Ann"}), "Ann wins!")
  eq(C.label({"Ann", "Bob"}), "Ann and Bob win!")
  eq(C.label({"A", "B", "C"}), "A, B and C win!")
  eq(C.label({"A", "B", "C", "D", "E"}), "A, B and 3 more win!")
  eq(C.label({}), "")
end

-- ---------------------------------------------------------------- the anim pick
function T.victory_pose_wins_every_other_anim()
  local AS = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")
  local base = function() return "idle", 1, true end
  local n, r, l = AS.pick({victory = true, stunned = true, gait = "idle", onGround = true}, base)
  eq(n, "victory"); eq(r, 1); eq(l, true)
  n = AS.pick({victory = true, hold = true, gait = "idle", onGround = true}, base)
  eq(n, "victory", "holding the radar / punch: still the pose")
  n = AS.pick({victory = false, gait = "idle", onGround = true, speed = 0}, base)
  assert(n ~= "victory")
end

-- ---------------------------------------------------------------- the glue on stubs
local G = {"SpikeGmod", "SERVER", "CLIENT", "hook", "util", "net", "concommand", "CurTime", "IsValid", "player", "bit",
           "Vector", "math", "include", "IN_FORWARD", "IN_JUMP", "IN_ATTACK", "IN_DUCK", "IN_USE", "EffectData"}
local VM = {}
VM.__index = VM
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VM) end

local function glue(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local env = {hooks = {}, now = 100, sent = {}, players = {}, runs = {}}
  local ok, err = pcall(function()
    SERVER, CLIENT = true, false
    bit = require("bit")
    IN_FORWARD, IN_JUMP, IN_ATTACK, IN_DUCK, IN_USE = 8, 2, 1, 4, 32
    Vector = vec
    hook = {Add = function(name, id, f) env.hooks[name] = f end, Run = function(n, x) env.runs[#env.runs + 1] = {n, x} end}
    util = {AddNetworkString = function() end}
    concommand = {Add = function() end}
    local cur
    net = {Start = function(n) cur = {name = n, vals = {}} end,
           WriteUInt = function(v) cur.vals[#cur.vals + 1] = v end, WriteEntity = function(v) cur.vals[#cur.vals + 1] = v end,
           WriteVector = function(v) cur.vals[#cur.vals + 1] = v end, WriteString = function(v) cur.vals[#cur.vals + 1] = v end,
           Broadcast = function() env.sent[#env.sent + 1] = cur end}
    CurTime = function() return env.now end
    IsValid = function(e) return e ~= nil end
    player = {GetAll = function() return env.players end}
    include = nil
    SpikeGmod = {VictoryCore = C}
    local M = dofile("addon/spikegmod/lua/spikegmod/victory.lua")
    fn(M, env)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function ply(name, alive)
  local p = {name = name, nw = {}, alive = alive ~= false, pos = vec(1, 2, 3)}
  function p:IsPlayer() return true end
  function p:Nick() return self.name end
  function p:Alive() return self.alive end
  function p:GetPos() return self.pos end
  function p:GetNWFloat(k, d) return self.nw[k] or d end
  function p:SetNWFloat(k, v) self.nw[k] = v end
  return p
end

function T.play_networks_the_start_and_holds_the_controls()
  glue(function(M, env)
    local a, b, dead = ply("Ann"), ply("Bob"), ply("Cy", false)
    env.players = {a, b, dead}
    eq(M.Play({a, dead}), 1, "the dead one gets no pose")
    eq(a.nw[M.NW], 100); assert(dead.nw[M.NW] == nil and b.nw[M.NW] == nil)
    eq(#env.sent, 1)
    local v = env.sent[1].vals
    eq(env.sent[1].name, "spikegmod_victory")
    eq(v[1], 1); assert(v[2] == a); eq(v[3].z, 3)
    eq(v[#v], "Ann and Cy win!", "the dead one stays in the line")
    -- tick 0..19: free; 20..102: locked and posing
    assert(not M.Locked(a) and not M.AnimActive(a))
    env.now = 100 + 20 / 30
    assert(M.Locked(a) and M.AnimActive(a))
    assert(not M.Locked(b), "not a winner")
    near(M.Remaining(env.now), 83 / 30, 1e-6)
    env.now = 100 + 103 / 30 + 1e-6
    assert(not M.Locked(a) and not M.AnimActive(a), "control back at the idle (CHOICE)")
    eq(M.Remaining(env.now), 0)
    a.alive = false
    env.now = 100 + 1
    assert(not M.Locked(a), "a dead winner is not held")
    -- a single player and custom names
    M.Play(b, {names = {"Blue team"}})
    eq(env.sent[2].vals[#env.sent[2].vals], "Blue team wins!")
    env.hooks.PlayerSpawn(b)
    eq(b.nw[M.NW], 0, "a respawn ends it")
  end)
end

function T.lock_move_strips_input_and_horizontal_speed()
  glue(function(M, env)
    local mv = {b = 2 + 8 + 1 + 64, vel = vec(100, 50, -30)}
    function mv:SetForwardSpeed(v) self.f = v end
    function mv:SetSideSpeed(v) self.s = v end
    function mv:SetUpSpeed(v) self.u = v end
    function mv:GetButtons() return self.b end
    function mv:SetButtons(v) self.b = v end
    function mv:GetVelocity() return self.vel end
    function mv:SetVelocity(v) self.vel = v end
    M.LockMove(mv)
    eq(mv.f, 0); eq(mv.s, 0); eq(mv.b, 64, "jump / forward / attack stripped, others kept")
    eq(mv.vel.x, 0); eq(mv.vel.y, 0); eq(mv.vel.z, -30, "gravity stays (CHOICE)")
  end)
end

function T.glue_is_wired_into_movement_input_player_and_init()
  local function src(p) local f = assert(io.open(p, "rb")) local s = f:read("*a") f:close() return s end
  local L = "addon/spikegmod/lua/"
  assert(src(L .. "spikegmod/movement.lua"):find("VI.Locked(ply)", 1, true), "movement holds")
  assert(src(L .. "spikegmod/input_sv.lua"):find("SpikeGmod.Victory.Locked(ply)", 1, true), "gadgets held")
  assert(src(L .. "spikegmod/player.lua"):find("SpikeGmod.Victory.AnimActive(ply)", 1, true), "pose picked")
  local init = src(L .. "autorun/spikegmod_init.lua")
  assert(init:find('VictoryCore = "spikegmod/core/victory.lua"', 1, true))
  assert(init:find("SpikeGmod.Victory = include(VICTORY)", 1, true))
  assert(init:find("AddCSLuaFile(VICTORY)", 1, true))
end

-- ---------------------------------------------------------------- the effect (client)
function T.effect_plays_the_warp_sounds_and_the_sparkle()
  local saved = {}
  for _, k in ipairs({"SpikeGmod", "EFFECT", "CurTime", "Vector", "IsValid", "LocalPlayer", "math"}) do saved[k] = _G[k] end
  local ok, err = pcall(function()
    local now = 50
    local played, drawn = {}, 0
    local me = {EntIndex = function() return 3 end, GetPos = function() return vec(0, 0, 10) end}
    Vector = vec
    VM.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
    VM.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
    CurTime = function() return now end
    IsValid = function(e) return e ~= nil end
    LocalPlayer = function() return {} end   -- someone else won: 3-D sounds
    math = setmetatable({Clamp = function(x, a, b) return math.min(math.max(x, a), b) end}, {__index = saved.math})
    SpikeGmod = {VictoryCore = C, CatchFx = F,
                 SoundEvents = {Play = function(n, o) played[#played + 1] = n .. (o.self2d and "/2d" or "/3d") end},
                 FxDraw = {DrawSnap = function(_, s) drawn = drawn + #s.sprites end}}
    EFFECT = {}
    dofile("addon/spikegmod/lua/effects/spikegmod_victory.lua")
    local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = EFFECT})
    fx:Init({GetOrigin = function() return vec(0, 0, 10) end, GetMagnitude = function() return 99 end,
             GetEntity = function() return me end})
    near(fx.Centre.z, 10 + 32, 1e-9, "centre 128 PSX up")
    local alive = true
    for i = 0, 600 do
      now = 50 + i / 60
      alive = fx:Think()
      fx:Render()
      if not alive then break end
    end
    assert(not alive, "ends")
    eq(table.concat(played, " "), "spawn_9/3d spawn_10/3d")
    assert(drawn > 0, "sprites drawn")
    assert(SpikeGmod.VictoryFxLast.ended and SpikeGmod.VictoryFxLast.sprites == 21, "21 particles: " ..
      tostring(SpikeGmod.VictoryFxLast.sprites))
  end)
  for k, v in pairs(saved) do _G[k] = v end
  VM.__add, VM.__sub = nil, nil
  if not ok then error(err, 0) end
end

-- ---------------------------------------------------------------- the gamemodes
local GM = "addon/spikegmod/gamemodes/"
function T.race_first_finisher_only_and_results_wait()
  local R = dofile(GM .. "spikerace/gamemode/core/sr_race.lua")
  local st = R.new()
  assert(R.start(st, 0, {grace = 30}, {{id = "a", name = "A"}, {id = "b", name = "B"}}, 1))
  R.tick(st, 10)
  eq(R.pass(st, "b", 1, 12), "finish")
  assert(R.is_winner(st, "b") and not R.is_winner(st, "a"))
  eq(R.pass(st, "a", 1, 13), "finish")
  assert(R.is_winner(st, "b") and not R.is_winner(st, "a"), "the second finisher gets nothing")
  eq(R.tick(st, 14, 2.5), "end")
  near(st.t_end, 14 + R.RESULTS_TIME + 2.5, 1e-9, "results stay the victory's remaining time longer")
  local st2 = R.new()
  R.start(st2, 0, {grace = 30}, {{id = "a", name = "A"}}, 1)
  assert(not R.is_winner(st2, "a"), "a new race clears the winner")
end

function T.monkeyhunt_victors_per_mode()
  local R = dofile(GM .. "monkeyhunt/gamemode/core/mh_round.lua")
  local rows = {{id = "a", n = 3, team = 1}, {id = "b", n = 3, team = 2}, {id = "c", n = 1, team = 1},
                {id = "d", n = 0, team = 2}}
  eq(table.concat(R.victors({mode = "ffa", rows = rows}), ","), "a,b", "ffa: the top score, a tie shares")
  eq(#R.victors({mode = "ffa", rows = {{id = "a", n = 0}}}), 0, "nobody wins with 0")
  eq(table.concat(R.victors({mode = "teams", rows = rows, win_team = 2}), ","), "b,d", "teams: the whole team")
  eq(#R.victors({mode = "teams", rows = rows, win_team = 0}), 0, "draw: nobody")
  eq(#R.victors({mode = "coop", rows = rows, reason = "all"}), 4, "coop: everyone when all caught")
  eq(#R.victors({mode = "coop", rows = rows, reason = "time", new_best = true}), 4, "or a new best")
  eq(#R.victors({mode = "coop", rows = rows, reason = "time"}), 0)
  eq(#R.victors(nil), 0)
  local st = {state = "results", t_end = 20}
  R.hold_results(st, 3)
  eq(st.t_end, 23)
  st.state = "lobby"; R.hold_results(st, 3)
  eq(st.t_end, 23, "only during the results")
end

function T.gamemodes_call_the_victory()
  local function src(p) local f = assert(io.open(p, "rb")) local s = f:read("*a") f:close() return s end
  local sr = src(GM .. "spikerace/gamemode/init.lua")
  assert(sr:find("R.is_winner(ST, id)", 1, true) and sr:find("SpikeGmod.Victory.Play(ply)", 1, true))
  assert(sr:find("SpikeGmod.Victory.Remaining(now)", 1, true))
  local mh = src(GM .. "monkeyhunt/gamemode/init.lua")
  assert(mh:find("R.victors(r)", 1, true) and mh:find("V.Play(plys", 1, true) and mh:find("R.hold_results", 1, true))
  for _, p in ipairs({"spikerace/gamemode/cl_hud.lua", "monkeyhunt/gamemode/cl_hud.lua"}) do
    assert(src(GM .. p):find("SpikeGmod.Victory.Busy()", 1, true), p .. ": results wait")
  end
end

return T
