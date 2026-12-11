-- Monkey Radar server glue (spikegmod/input_sv.lua RadarTick) and the slingback ammo pickups (IN.AddSlingAmmo) on
-- the GMod stub (tests/lua/tb_stubs.lua). docs/radar.md.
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
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.GestureOn = function() return true end
  SpikeGmod.Catch = {HitTest = function() end}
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
  p:Give("spike_radar")
  local function msg(held, look) rd = {1, held and 1 or 0, look, look}; recv["spikegmod_gesture"](0, p) end
  return W, IN, p, msg
end

local function ticks(W, n, every) for _ = 1, n do if every then every() end W.tick(1 / 30 + 1e-6) end end
local function monkey(W, x, y)
  local m = W.add_ent("spike_monkey", {SpikeMonkey = true})
  m.pos = {x = x, y = y, z = 0}
  m.GetCaught = function(s) return s.caught == true end
  return m
end

function T.test_beam_turns_signals_and_remembers()
  local W, IN, p, msg = setup()
  local m = monkey(W, 0, 400)                              -- 90 deg left of Spike (facing 0)
  ticks(W, 2)
  assert(not p.nw.SpikeRadarOn and (p.nw.SpikeRadarN or 0) == 0)
  ticks(W, 4, function() msg(true, 90) end)                -- stick toward the monkey
  assert(p.nw.SpikeRadarOn == true)
  assert(p.nw.SpikeRadarYaw == 90, p.nw.SpikeRadarYaw)      -- 30 deg per tick, then snapped
  assert(p.nw.SpikeRadarN > 0 and p.nw.SpikeRadarTarget == m)
  local d = IN.Debug(p)
  assert(d.radar.on and d.radar.n == p.nw.SpikeRadarN)
  -- rumble: first signal tick starts sound 38 (no rumble), the next ones re-pitch it and rumble 40 + 4 n
  local rumbles = {}
  for _, r in ipairs(W.runs) do if r[1] == "SpikeRadarSignal" then rumbles[#rumbles + 1] = r[3] end end
  assert(#rumbles >= 1 and rumbles[#rumbles] == 40 + 4 * p.nw.SpikeRadarN, #rumbles)
  -- released: beam off, n 0, monkey still remembered, beam turns back toward the facing
  ticks(W, 1, function() msg(false, 90) end)
  assert(p.nw.SpikeRadarOn == false and p.nw.SpikeRadarN == 0 and p.nw.SpikeRadarTarget == m)
  assert(math.abs(p.nw.SpikeRadarYaw - (90 - SpikeGmod.Radar.TURN_DEG)) < 1e-6)
  -- caught: forgotten
  m.caught = true
  ticks(W, 1)
  assert(p.nw.SpikeRadarTarget == nil)
end

function T.test_no_swing_while_holding_the_radar_and_put_away_clears()
  local W, IN, p, msg = setup()
  monkey(W, 400, 0)
  IN.InjectFlick(p, 90, 2)
  ticks(W, 10, function() msg(true, 0) end)
  assert((p.nw.SpikeSwingSeq or "") == "" and p.nw.SpikeRadarN > 0)
  p:Give("spike_club")
  ticks(W, 1)
  assert(p.nw.SpikeRadarOn == false and p.nw.SpikeRadarN == 0)
end

-- EXE 0x8007CA48: no beam in the hurt / knockdown / trip anims (27-33, 47 / 48 = movement core states)
function T.test_no_beam_while_hurt_knocked_or_tripped()
  local W, IN, p, msg = setup()
  monkey(W, 400, 0)
  local anim = "idle"
  SpikeGmod.Movement = {State = function() return {anim = anim} end, FacingYaw = function() return 0 end}
  ticks(W, 3, function() msg(true, 0) end)
  assert(p.nw.SpikeRadarOn == true and p.nw.SpikeRadarN > 0)
  for _, a in ipairs({"hurt_2", "hurt", "knock", "knock_air", "knock_land", "knock_lie", "knock_getup", "trip",
                      "trip_end"}) do
    anim = a
    ticks(W, 1, function() msg(true, 0) end)
    assert(p.nw.SpikeRadarOn == false and p.nw.SpikeRadarN == 0, a)
  end
  anim = "crawl"
  ticks(W, 1, function() msg(true, 0) end)
  assert(p.nw.SpikeRadarOn == true, "other states keep it")
  SpikeGmod.Movement = nil
end

function T.test_ammo_pickups_add_one_up_to_the_cap()
  local W, IN, p = setup()
  W.cvar = 0
  local a = IN.SlingAmmo(p)
  assert(a[1] == 0 and a[2] == 0)
  assert(IN.AddSlingAmmo(p, 1) and a[1] == 1 and p.nw.SpikeSlingAmmo1 == 1)
  assert(IN.AddSlingAmmo(p, 2) and a[2] == 1 and p.nw.SpikeSlingAmmo2 == 1)
  for _ = 1, 20 do IN.AddSlingAmmo(p, 1) end
  assert(a[1] == 9 and IN.AddSlingAmmo(p, 1) == false)     -- cap G+0x154 = 9 (MEASURED)
  assert(IN.AddSlingAmmo(p, 3) == false)
  a[2] = 12                                                -- above the cap (spike_sling_ammo_start): kept
  assert(IN.AddSlingAmmo(p, 2) == false and a[2] == 12)
  local _ = W
end

return T
