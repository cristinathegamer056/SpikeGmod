-- Super Hoop server glue (spikegmod/input_sv.lua HoopTick) on the GMod stub (tests/lua/tb_stubs.lua). docs/hoop.md.
local Stubs = dofile("tests/lua/tb_stubs.lua")
local T = {}

local function setup()
  local W = Stubs.install("sv")
  local L = "addon/spikegmod/lua/spikegmod/"
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GadgetRules = dofile(L .. "core/gadget_rules.lua")
  SpikeGmod.Radar = dofile(L .. "core/radar.lua")
  SpikeGmod.Hoop = dofile(L .. "core/hoop.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.GestureOn = function() return true end
  W.hits, W.snd = {}, {}
  SpikeGmod.Catch = {HitTest = function() end, SlingHit = function(by, e, a) W.hits[#W.hits + 1] = {e, a} end}
  SpikeGmod.SoundEvents = {SendSounds = function(ply, pos, list) for _, s in ipairs(list) do W.snd[#W.snd + 1] = s end end}
  W.anim = "idle"
  SpikeGmod.Movement = {State = function() return {anim = W.anim} end, FacingYaw = function() return 0 end}
  local recv, rd = {}, {}
  util = {AddNetworkString = function() end}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  W.runs, W.hk = {}, {}
  hook.Run = function(ev, ...) W.runs[#W.runs + 1] = {ev, ...} end
  local add = hook.Add
  hook.Add = function(ev, id, fn) W.hk[ev] = fn; return add(ev, id, fn) end
  local find = ents.FindByClass
  ents.FindByClass = function(c)
    if c:sub(-1) ~= "*" then return find(c) end
    local o = {}
    for _, e in ipairs(ents.GetAll()) do if e.class:sub(1, #c - 1) == c:sub(1, -2) then o[#o + 1] = e end end
    return o
  end
  local IN = dofile(L .. "input_sv.lua")
  local p = W.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool, mt.SetNWEntity = mt.SetNWString, mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.GetNWEntity = mt.GetNWBool
  p.eye = {p = 0, y = 0, r = 0}
  p:Give("spike_hoop")
  -- one gesture message: held, spin flag, look yaw, |sum|, m
  local function msg(sum, m, look, spin)
    local flags = 1 + (spin and 2 or 0)
    rd = {1, flags, look or 0, look or 0, sum or 0, m or 0}
    recv["spikegmod_gesture"](0, p)
  end
  return W, IN, p, msg
end

local function ticks(W, n, every) for _ = 1, n do if every then every() end W.tick(1 / 30 + 1e-6) end end
local function monkey(W, x, y)
  local m = W.add_ent("spike_monkey", {SpikeMonkey = true})
  m.pos = {x = x, y = y, z = 0}
  m.GetCaught = function(s) return s.caught == true end
  return m
end
local function count(W, ev) local n = 0 for _, r in ipairs(W.runs) do if r[1] == ev then n = n + 1 end end return n end

function T.test_spin_charges_then_shield_hits_and_knocks()
  local W, IN, p, msg = setup()
  local n, cs = 0, {}
  repeat ticks(W, 1, function() msg(40, 127, 0, true) end); n = n + 1; cs[#cs + 1] = p.nw.SpikeHoopC
  until p.nw.SpikeHoopOn == true or n > 40
  -- 32 a tick (|sum| 40 - 8): the old counter reaches 352 >= 321, that tick charges and still adds: 384
  assert(p.nw.SpikeHoopOn == true and p.nw.SpikeHoopC == 384, p.nw.SpikeHoopC)
  assert(cs[#cs - 1] == 352 and cs[#cs - 2] == 320)
  assert(p.nw.SpikeHoopFirst == true)
  assert(p.nw.SpikeHoopOX == 63 * 0.25, p.nw.SpikeHoopOX)   -- stick at yaw 0: (4096 * 127) >> 13 = 63 PSX
  assert(p.nw.SpikeHoopPose == 140 and p.nw.SpikeSwingSeq == "hoop_spin", "spinning at idle: anim 140")
  assert(IN.Debug(p).hoop.bodies == 0, "the charging tick runs state 0 only")
  ticks(W, 1, function() msg(40, 127, 0, true) end)
  local d = IN.Debug(p)
  assert(d.hoop.st == 1 and d.hoop.bodies == 3 and d.hoop.c == 381, d.hoop.c)   -- no recharge: 384 - 3
  assert(count(W, "SpikeHoopCharge") >= 1)
  -- the dash hook (movement.lua on the first hoop-run tick): sound 39, +6 cleared
  W.hk.SpikeHoopDash(p)
  assert(p.nw.SpikeHoopFirst == false and W.snd[#W.snd] == "hoop_dash")
  -- a monkey within reach of the shield: flinch (attack 0x12) and Spike gets knocked next tick
  local m = monkey(W, 20, 0)
  ticks(W, 1, function() msg(0, 0, 0, false) end)
  assert(#W.hits >= 1 and W.hits[1][1] == m and W.hits[1][2] == 0x12)
  local c0 = p.nw.SpikeHoopC
  ticks(W, 1, function() msg(0, 0, 0, false) end)
  assert(p.SpikeHoopKnock and p.SpikeHoopKnock.vy == -0x8000)
  assert(p.nw.SpikeHoopC <= c0 - 63, "60 per touching body + 3")
end

function T.test_hurt_stops_the_charge_and_putting_it_away_clears()
  local W, IN, p, msg = setup()
  ticks(W, 5, function() msg(40, 127, 0, true) end)
  local c = p.nw.SpikeHoopC
  W.anim = "hurt"
  ticks(W, 3, function() msg(40, 127, 0, true) end)
  assert(p.nw.SpikeHoopC == c and p.nw.SpikeHoopOX == 0, "not allowed: counter kept, offset 0")
  W.anim = "idle"
  p:Give("spike_club")
  ticks(W, 1)
  assert(p.nw.SpikeHoopC == 0 and p.nw.SpikeHoopOn == false and p.nw.SpikeHoopPose == 0)
  assert(IN.Debug(p).hoop == nil)
end

function T.test_direction_pose_from_the_stick()
  local W, IN, p, msg = setup()
  ticks(W, 2, function() msg(0, 100, 180, false) end)       -- stick behind Spike (facing 0)
  assert(p.nw.SpikeHoopPose == 131 and p.nw.SpikeSwingSeq == "hoop_back_start", tostring(p.nw.SpikeHoopPose))
  W.anim = "hoop"
  local n = 0
  repeat ticks(W, 1, function() msg(0, 100, 180, false) end); n = n + 1 until p.nw.SpikeHoopPose ~= 131 or n > 10
  assert(p.nw.SpikeHoopPose == 132 and p.nw.SpikeSwingSeq == "hoop_back" and n <= 4, n)   -- 4-frame start
end

-- helper/rcblast: the shield's bodies (kind 6) blow up an RC car (the owner's own too) and Spike bounces off it
function T.test_shield_blows_up_an_rc_car_and_bounces()
  local W, IN, p, msg = setup()
  SpikeGmod.RCCar = dofile("addon/spikegmod/lua/spikegmod/core/rccar.lua")
  local car = W.add_ent("spike_rccar_car", {SpikeRCCar = true})
  car.pos = {x = 20, y = 0, z = 0}
  SpikeGmod.RCCars = function() return {car} end
  local srcs = {}
  SpikeGmod.Catch.SlingHit = function(by, e, a, o) W.hits[#W.hits + 1] = {e, a}; srcs[#srcs + 1] = o and o.source end
  local n = 0
  repeat ticks(W, 1, function() msg(40, 127, 0, true) end); n = n + 1 until p.nw.SpikeHoopOn == true or n > 40
  ticks(W, 1, function() msg(40, 127, 0, true) end)
  ticks(W, 1, function() msg(0, 0, 0, false) end)
  assert(#W.hits >= 1 and W.hits[1][1] == car and srcs[1] == "hoop", "the car takes the hoop body")
  ticks(W, 1, function() msg(0, 0, 0, false) end)
  assert(p.SpikeHoopKnock, "the body's contact word is set: Spike bounces (vanilla)")
  -- a car above the ring (flat test: vertical gap >= 32 + 8): not touched
  local W2, IN2, p2, msg2 = setup()
  SpikeGmod.RCCar = dofile("addon/spikegmod/lua/spikegmod/core/rccar.lua")
  local high = W2.add_ent("spike_rccar_car", {SpikeRCCar = true})
  high.pos = {x = 20, y = 0, z = 73}
  SpikeGmod.RCCars = function() return {high} end
  n = 0
  repeat ticks(W2, 1, function() msg2(40, 127, 0, true) end); n = n + 1 until p2.nw.SpikeHoopOn == true or n > 40
  ticks(W2, 3, function() msg2(0, 0, 0, false) end)
  assert(#W2.hits == 0, "out of the ring's reach")
end

-- helper/rcblast: the Sky Flyer's rotor body (EXE 0x800631F0): flying up faster than 7 PSX a tick, 64 u above Spike
function T.test_flyer_rotor_body_hits_what_is_above()
  local W, IN, p, msg = setup()
  SpikeGmod.RCCar = dofile("addon/spikegmod/lua/spikegmod/core/rccar.lua")
  local car = W.add_ent("spike_rccar_car", {SpikeRCCar = true})
  car.pos = {x = 30, y = 0, z = 50}
  local m = monkey(W, 0, 0); m.pos.z = 40
  SpikeGmod.RCCars = function() return {car} end
  local srcs = {}
  SpikeGmod.Catch.SlingHit = function(by, e, a, o) W.hits[#W.hits + 1] = {e, a}; srcs[e] = o and o.source end
  local st = {anim = "fly", vy = -8 * 4096}
  SpikeGmod.Movement.State = function() return st end
  local r = {}
  IN.FlyerBody(p, r)
  assert(r.flyBody and #W.hits == 2, #W.hits)
  assert(srcs[car] == "flyer" and srcs[m] == "flyer")
  for _, h in ipairs(W.hits) do assert(h[2] == 0x12, "attack 0x12: the monkey flinches") end
  W.hits = {}
  st.vy = -7 * 4096; IN.FlyerBody(p, r); assert(#W.hits == 0 and not r.flyBody, "not rising fast enough")
  st.vy = -12 * 4096; st.anim = "fly_takeoff"; IN.FlyerBody(p, r); assert(#W.hits == 0, "only anim 0x84")
  st.anim = "fly"; car.pos = {x = 30, y = 0, z = 0}; m.pos = {x = 60, y = 0, z = 0}
  IN.FlyerBody(p, r); assert(#W.hits == 0, "a car on Spike's own ground, a monkey 60 u away: no")
end

return T
