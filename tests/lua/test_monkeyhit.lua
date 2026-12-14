-- helper/monkeyhit: Spike held by a monkey's tantrum (vanilla, MEASURED in the research copy: docs/monkeyhit.md) and
-- monkey bodies that block every monkey class (spikegmod/monkey_push.lua).
local A = dofile("addon/spikegmod/lua/spikegmod/core/monkey_attack.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
local C = dofile("addon/spikegmod/lua/spikegmod/core/controls.lua")
local P = dofile("addon/spikegmod/lua/spikegmod/core/monkey_push.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function run(yaw)
  local r = math.rad(yaw or 0)
  return {dx = math.cos(r), dy = math.sin(r), m = 125, class = 8}
end
local T = {}

-- The monkey side, tick by tick (the tantrum anim 38 = 8 frames, 3 plays): bumps on frames 3 and 7, the blast one
-- tick after the third play (MEASURED t4: bumps reach Spike every 4 ticks, the knockdown 1 tick after the last one;
-- the monkey is in state 0x37 for 25 ticks).
local function tantrum(count)
  local st, groups = {}, {[7] = {1, 99, 0, 600}}
  A.start(st, 7, count or 1)
  local out, over, t = {}, false, 0
  while not over and t < 200 do
    local ev; ev, over = A.tick(st, groups, {x = 0, y = 0, z = 0}, {x = 20, y = 0, z = 0}, 100)
    t = t + 1
    for _, e in ipairs(ev) do if e.kind == "pulse" then out[#out + 1] = {t = t, hit = e.hit} end end
  end
  return out, t
end

function T.tantrum_timeline_is_the_measured_one()
  local p, t = tantrum(1)
  eq(t, 25, "25 ticks in the tantrum")
  eq(#p, 7)
  for i = 1, 6 do eq(p[i].hit, false, "bump " .. i); eq(p[i].t, 4 * i, "bump " .. i .. " tick") end
  eq(p[7].hit, true); eq(p[7].t, 25, "the blast one tick after the last bump")
end

-- The player side: the bumps (0x102) and the blast (0x201) through Spike's contact rules with the stick held the
-- whole time, one contact per tick as spikegmod/reactions.lua queues them. MEASURED t3 / t4: anim 27 from the first
-- bump to the blast with velocity 0 (frames 406-410 again and again), +0xEF counting 0, 1, 2, ..., then anim 29 with
-- (-12, -20.8) PSX/tick, HP - 1; the held stick never moved him.
local function hold(count)
  local p = tantrum(count)
  local at = {}
  for _, e in ipairs(p) do at[e.t] = e end
  local s = Mv.new(0)
  for _ = 1, 8 do Mv.tick(s, {grounded = true, stick = run(0)}) end   -- running toward the monkey
  local log, x = {}, 0
  for t = 1, p[#p].t + 2 do
    local e = at[t]
    if e then Mv.react(s, 1, 0, e.hit and 0x201 or 0x102) end
    Mv.tick(s, {grounded = true, stick = run(0), swing = true})        -- stick held, a gadget push too
    x = x + s.vx / 4096
    log[t] = {anim = s.anim, vx = s.vx, vz = s.vz, bumps = s.bumps}
  end
  return p, log, x
end

function T.held_in_place_until_the_blast()
  local p, log = hold(1)
  local first, blast = p[1].t, p[#p].t
  for t = first, blast - 1 do
    eq(log[t].anim, "hurt_2", "tick " .. t)
    eq(log[t].vx, 0, "no move, tick " .. t); eq(log[t].vz, 0)
  end
  eq(log[blast].anim, "knock", "the blast knocks him down")
  eq(log[blast].bumps, 6, "+0xEF counted every bump in 27 (MEASURED 0..5, then the blast)")
  assert(log[blast].vx < 0, "thrown back from the monkey")
end

function T.longer_tantrum_seventh_bump_knocks_down()
  -- a count-2 tantrum (6 plays, 12 bumps): a hit in 27 with +0xEF already 6 becomes knock 0x202 (EXE 0x80067414,
  -- not measured): the 8th bump (the first one entered 27 with +0xEF = 0)
  local p, log = hold(2)
  eq(#p, 13)
  eq(log[p[7].t].anim, "hurt_2", "7th bump")
  eq(log[p[8].t].anim, "knock", "8th bump")
end

function T.reaction_names_match_the_core()
  for k in pairs(Mv.REACT) do eq(C.REACTION[k], true, k) end
  eq(C.REACTION.swim_hurt, true)
  local n = 0
  for k in pairs(C.REACTION) do n = n + 1; assert(Mv.REACT[k] or k == "swim_hurt", k) end
  eq(C.reacting("hurt_2"), true); eq(C.reacting("idle"), false); eq(C.reacting(nil), false)
  eq(C.gadgetStart("net", "hurt_2"), nil, "no start while hurt")
end

-- ---------------------------------------------------------------- input_sv: the running swing ends on a reaction
local Stubs = dofile("tests/lua/tb_stubs.lua")
local function setup()
  local W = Stubs.install("sv")
  local L = "addon/spikegmod/lua/spikegmod/"
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GestureOn = function() return true end
  local hits = {}
  SpikeGmod.Catch = {HitTest = function(ply, kind, opts) hits[#hits + 1] = {kind = kind, opts = opts} end}
  local recv = {}
  util = {AddNetworkString = function() end}
  local rd = {}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  local IN = dofile(L .. "input_sv.lua")
  local p = W.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool = mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  p.eye = Angle(0, 90, 0)
  p:Give("spike_net")
  return W, IN, p, hits, function(...) rd = {...}; recv["spikegmod_gesture"](0, p) end
end
local function ticks(W, n, p, log, every)
  for _ = 1, n do
    if every then every() end
    W.tick(1 / 30 + 1e-6)
    if log then log[#log + 1] = p.nw.SpikeSwingSeq or "" end
  end
end

function T.a_bump_ends_the_net_swing_no_catch()
  local W, IN, p, hits = setup()
  local anim = "idle"
  SpikeGmod.Movement = {State = function() return {anim = anim} end, FacingYaw = function() return 90 end}
  ticks(W, 2, p)
  IN.InjectFlick(p, 0, 2)
  local log = {}
  for _ = 1, 12 do ticks(W, 1, p, log); if log[#log] ~= "" then break end end
  assert(log[#log] ~= "", "the net swing started: " .. table.concat(log, ","))
  anim = "hurt_2"                                             -- the tantrum bump lands
  local n0 = #hits
  log = {}
  ticks(W, 20, p, log)
  for _, v in ipairs(log) do eq(v, "", "no gadget anim while hurt: " .. table.concat(log, ",")) end
  eq(#hits, n0, "no hit test (no catch) while held")
  eq(p.nw.SpikeSwingLock == true, false, "swing lock released")
  anim = "idle"
  ticks(W, 3, p, log)
  SpikeGmod.Movement = nil
end

function T.a_push_while_hurt_waits_for_idle()
  local W, IN, p, _, msg = setup()
  local anim = "hurt_2"
  SpikeGmod.Movement = {State = function() return {anim = anim} end, FacingYaw = function() return 90 end}
  ticks(W, 1, p)
  local held = function() msg(1, 1, 45, 45) end
  local log = {}
  ticks(W, 6, p, log, held)
  for _, v in ipairs(log) do eq(v, "", "no swing while hurt") end
  assert(IN.Debug(p).pending, "the push waits")
  anim = "idle"
  log = {}
  ticks(W, 4, p, log, held)
  assert(table.concat(log, ","):find("net", 1, true), "starts once free (MEASURED: on the tick anim 0 came back): "
    .. table.concat(log, ","))
  SpikeGmod.Movement = nil
end

-- ---------------------------------------------------------------- monkey bodies: every monkey class pushes
local function vec(x, y, z) return {x = x, y = y, z = z} end
local function glue(world)
  local hooks = {}
  _G.SpikeGmod = {MonkeyPush = P}
  _G.CreateConVar = function() return {GetBool = function() return true end} end
  _G.engine = {TickCount = function() world.tick = (world.tick or 0) + 1; return world.tick end}
  _G.ents = {FindByClass = function(c) world.pattern = c; return world.ents end}
  _G.IsValid = function(e) return e ~= nil end
  _G.Vector = vec
  _G.MOVETYPE_WALK = 2
  _G.MASK_PLAYERSOLID, _G.COLLISION_GROUP_PLAYER_MOVEMENT = 1, 8
  _G.util = {TraceHull = function(t)
    world.lastTrace = t
    return {HitPos = vec(t.endpos.x, t.endpos.y, t.endpos.z), StartSolid = false}
  end}
  _G.hook = {Add = function(ev, name, fn) hooks[ev .. "/" .. name] = fn end}
  dofile("addon/spikegmod/lua/spikegmod/monkey_push.lua")
  return hooks["FinishMove/spikegmod_monkey_push"]
end
local function body(x, monkey)
  return {SpikeMonkey = monkey, GetPos = function() return vec(x, 0, 0) end, GetCaught = function() return false end}
end
local function player(duck)
  return {Alive = function() return true end, GetMoveType = function() return 2 end,
          Crouching = function() return duck end,
          GetHull = function() return vec(-13, -13, 0), vec(13, 13, 50) end,
          GetHullDuck = function() return vec(-13, -13, 0), vec(13, 13, 30) end,
          OBBMins = function() return vec(-99, -99, 0) end, OBBMaxs = function() return vec(99, 99, 99) end}
end
local function mv(x)
  local o = vec(x, 0, 0)
  return {GetOrigin = function() return o end, SetOrigin = function(_, v) o = v end, o = function() return o end}
end

function T.variant_monkeys_push_too()
  -- spike_monkey_gunner / _brawler / ... derive from spike_monkey (ENT.SpikeMonkey = true)
  local world = {ents = {body(0, true)}}
  local fm = glue(world)
  local m = mv(5); fm(player(false), m)
  eq(world.pattern, "spike_monkey*", "every monkey class")
  assert(m.o().x >= P.U * (P.SPIKE_R + P.MONKEY_R) - 1e-9, "pushed out: " .. m.o().x)
  -- the wall test sweeps the movement hull, not the model bounds
  eq(world.lastTrace.mins.x, -13); eq(world.lastTrace.maxs.z, 50)
  m = mv(5); fm(player(true), m)
  eq(world.lastTrace.maxs.z, 30, "ducked hull")
end

function T.other_entities_of_a_matching_class_do_not_push()
  local world = {ents = {body(0, nil)}}                       -- a class named spike_monkey_* that is not a monkey
  local fm = glue(world)
  local m = mv(5); fm(player(false), m)
  eq(m.o().x, 5)
end

-- MEASURED p1 (Spike run into a still monkey, slot 7): the horizontal gap held at 128-132 PSX (= r 64 + 64) while he
-- slid round it; the monkey never moved. The pure push keeps the same gap.
function T.walk_into_a_monkey_slides_round_at_128_psx()
  local m = {x = 0, y = 0, z = 0}
  local p = {x = -60, y = 4, z = 0}
  local minGap = math.huge
  for _ = 1, 40 do
    p.x = p.x + 3                                              -- walking at it, slightly off centre
    local x, y = P.push_all(p, {m})
    p.x, p.y = x, y
    minGap = math.min(minGap, math.sqrt(p.x * p.x + p.y * p.y) / P.U)
  end
  assert(minGap >= 128 - 1e-6 and minGap < 133, "gap " .. minGap)
  eq(m.x, 0)
end

-- the GMod stub sets globals (include, ...) that later test files must not see
for _, name in ipairs({"a_bump_ends_the_net_swing_no_catch", "a_push_while_hurt_waits_for_idle"}) do
  local fn = T[name]
  T[name] = function()
    local keep = {}
    for k, v in pairs(_G) do keep[k] = v end
    local ok, err = pcall(fn)
    for k in pairs(_G) do if keep[k] == nil then _G[k] = nil end end
    for k, v in pairs(keep) do _G[k] = v end
    if not ok then error(err, 0) end
  end
end

return T
