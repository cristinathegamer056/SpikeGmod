-- Magic Punch server glue (spikegmod/input_sv.lua PunchTick) on the GMod stub (tests/lua/tb_stubs.lua). docs/punch.md.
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
  SpikeGmod.Punch = dofile(L .. "core/punch.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.GestureOn = function() return true end
  W.hits, W.snd = {}, {}
  SpikeGmod.Catch = {HitTest = function() end, SlingHit = function(by, e, a, o) W.hits[#W.hits + 1] = {e, a, o} end}
  SpikeGmod.SoundEvents = {SendSounds = function(ply, pos, list) for _, s in ipairs(list) do W.snd[#W.snd + 1] = s end end}
  W.anim = "idle"
  SpikeGmod.Movement = {State = function() return {anim = W.anim} end, FacingYaw = function() return 0 end}
  W.near = {}
  SpikeGmod.NpcDamage = {Near = function() return W.near end, HoopHit = function() end}
  local recv, rd = {}, {}
  util = {AddNetworkString = function() end}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  W.runs = {}
  hook.Run = function(ev, ...) W.runs[#W.runs + 1] = {ev, ...} end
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
  p:Give("spike_punch")
  -- one gesture message: push counter, held, flick, look yaw, m
  local seq = 0
  local function msg(push, flick, held, look, m)
    if push then seq = seq + 1 end
    local flags = (held and 1 or 0) + (flick and 32 or 0)
    rd = {seq, flags, look or 0, look or 0, 0, m or 0}
    recv["spikegmod_gesture"](0, p)
  end
  W.tick(1 / 30 + 1e-6)                    -- the input Think's first call only starts its clock
  return W, IN, p, msg
end

local function ticks(W, n, every) for _ = 1, n do if every then every() end W.tick(1 / 30 + 1e-6) end end
local function count(W, ev) local n = 0 for _, r in ipairs(W.runs) do if r[1] == ev then n = n + 1 end end return n end

function T.test_flick_punches_networks_and_long_stuns_a_monkey()
  local W, IN, p, msg = setup()
  local m = W.add_ent("spike_monkey", {SpikeMonkey = true})
  m.pos = {x = 110, y = 0, z = 0}          -- 440 PSX ahead: inside the glove body only once it is out
  ticks(W, 1, function() msg(true, true, true, 0, 125) end)
  local d = IN.Debug(p)
  assert(d.punch.anim == 128 and d.punch.st == 1 and d.punch.bodies == 2, "flick from idle: anim 128, bodies")
  assert(p.nw.SpikeSwingSeq == "punch" and p.nw.SpikeSwingLock == true and p.nw.SpikeSwingKind == "punch")
  assert(p.nw.SpikePunchE == 2512, p.nw.SpikePunchE)
  ticks(W, 3, function() msg(false, false, true, 0, 125) end)
  assert(#W.hits == 1 and W.hits[1][1] == m and W.hits[1][2] == 0x836, "attack 0x836: the long stun")
  ticks(W, 5, function() msg(false, false, true, 0, 125) end)
  assert(#W.hits == 1, "each target once per punch")
  assert(#W.snd == 0 and count(W, "SpikePunchHit") == 0, "a monkey does not stop the glove")
end

function T.test_prop_contact_sound_rumble_and_state_2()
  local W, IN, p, msg = setup()
  local prop = W.add_ent("prop_physics", {})
  W.near = {{ent = prop, x = 60, y = 0, z = 28, r = 10, gmod = true, npc = false}}
  ticks(W, 1, function() msg(true, true, true, 0, 125) end)
  ticks(W, 1, function() msg(false, false, true, 0, 125) end)
  assert(W.snd[1] == "punch_hit" and count(W, "SpikePunchHit") == 1, "glove body on a prop: sound 28 + rumble")
  local d = IN.Debug(p)
  assert(d.punch.st == 2 and d.punch.target == 0x400 and d.punch.contacts == 1)
  assert(W.hits[1][1] == prop and W.hits[1][3].dtype == "club", "the prop takes the hit too (npc_damage)")
  ticks(W, 1, function() msg(false, false, false, 0, 0) end)
  assert(IN.Debug(p).punch.st == 0, "stick idle: state 0")
end

function T.test_npc_is_hit_but_no_contact()
  local W, IN, p, msg = setup()
  local npc = W.add_ent("npc_citizen", {})
  W.near = {{ent = npc, x = 60, y = 0, z = 28, r = 10, gmod = true, npc = true}}
  ticks(W, 2, function() msg(true, true, true, 0, 125) end)
  assert(W.hits[1][1] == npc and #W.snd == 0 and count(W, "SpikePunchHit") == 0)
end

function T.test_gating_walk_and_hurt_and_switch_clears()
  local W, IN, p, msg = setup()
  W.anim = "walk"
  ticks(W, 1, function() msg(true, true, true, 0, 125) end)
  assert(IN.Debug(p).punch.anim == nil and (p.nw.SpikeSwingSeq or "") == "", "no row from walk")
  W.anim = "crawl"
  ticks(W, 1, function() msg(true, true, true, 0, 125) end)
  assert(p.nw.SpikeSwingSeq == "punch_crouch", "crouch / crawl: anim 129")
  p:Give("spike_club")
  ticks(W, 1)
  assert(IN.Debug(p).punch == nil and p.nw.SpikePunchE == 0)
end

function T.test_slow_push_is_the_recover_pose()
  local W, IN, p, msg = setup()
  ticks(W, 1, function() msg(true, false, true, 0, 127) end)
  assert(p.nw.SpikeSwingSeq == "punch_recover")
  ticks(W, 1, function() msg(false, false, false, 0, 0) end)
  assert(p.nw.SpikeSwingSeq == "" and p.nw.SpikeSwingLock == false)
end

-- helper/rcblast: the glove bodies (kinds 13 / 12, the club's tester) blow up an RC car; it is no contact (class 6,
-- not the world-object class 0xA)
function T.test_glove_blows_up_an_rc_car_without_contact()
  local W, IN, p, msg = setup()
  SpikeGmod.RCCar = dofile("addon/spikegmod/lua/spikegmod/core/rccar.lua")
  local car = W.add_ent("spike_rccar_car", {SpikeRCCar = true})
  car.pos = {x = 60, y = 0, z = 0}
  SpikeGmod.RCCars = function() return {car} end
  ticks(W, 4, function() msg(true, true, true, 0, 125) end)
  assert(#W.hits == 1 and W.hits[1][1] == car and W.hits[1][3].source == "punch")
  assert(#W.snd == 0 and count(W, "SpikePunchHit") == 0, "no contact: the glove goes on")
end

return T
