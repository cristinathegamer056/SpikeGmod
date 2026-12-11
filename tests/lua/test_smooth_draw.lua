-- helper/smooth: spikegmod/smooth_draw.lua, the drawn gadget / body / entity values blended between 30 Hz ticks.
local L = "addon/spikegmod/lua/spikegmod/"
local T = {}
local TICK = 1 / 30

local function near(a, b, eps, what)
  if a == nil or b == nil or math.abs(a - b) > (eps or 1e-6) then
    error(string.format("%s: %s ~= %s", what or "value", tostring(a), tostring(b)), 2)
  end
end

local G = {"SpikeGmod", "CLIENT", "SERVER", "Vector", "Angle", "CurTime", "UnPredictedCurTime", "GetConVar",
           "CreateClientConVar"}
local function vec(x, y, z) return {x = x or 0, y = y or 0, z = z or 0} end
local function ang(p, y, r) return {p = p or 0, y = y or 0, r = r or 0} end

-- A fake player / entity: NW values and networked origin / angles the test sets per tick.
local function newEnt()
  local e = {nw = {}, origin = vec(), angles = ang(), calls = {}}
  function e:GetNWInt(k, d) local v = self.nw[k] if v == nil then return d end return v end
  e.GetNWFloat = e.GetNWInt
  e.GetNWBool = e.GetNWInt
  function e:GetNetworkOrigin() return self.origin end
  function e:GetNetworkAngles() return self.angles end
  function e:SetRenderOrigin(p) self.renderOrigin = p end
  function e:SetRenderAngles(a) self.renderAng = a end
  function e:InvalidateBoneCache() self.calls.bones = (self.calls.bones or 0) + 1 end
  return e
end

local function with(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local clock = {t = 100}
  local ok, err = pcall(function()
    CLIENT, SERVER = true, false
    Vector, Angle = vec, ang
    CurTime = function() return clock.t end
    UnPredictedCurTime = CurTime
    GetConVar = function() return nil end
    SpikeGmod = {}
    SpikeGmod.Smooth = dofile(L .. "core/smooth.lua")
    SpikeGmod.Smooth.force = true
    SpikeGmod.Punch = dofile(L .. "core/punch.lua")
    SpikeGmod.Hoop = dofile(L .. "core/hoop.lua")
    SpikeGmod.Radar = dofile(L .. "core/radar.lua")
    SpikeGmod.MonkeyBrain = {HOP_FRAMES = 9}
    SpikeGmod.Swing = dofile(L .. "core/swing.lua")
    local SD = dofile(L .. "smooth_draw.lua")
    SpikeGmod.SmoothDraw = SD
    fn(SD, clock, SpikeGmod.Smooth)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

-- Draw at `fps` for `ticks` ticks; set(k) puts tick k's logic values in place; read() = the drawn value.
local function frames(clock, fps, ticks, set, read)
  local t0 = clock.t
  local out, lastK = {}, nil
  for i = 0, math.floor(ticks * TICK * fps) - 1 do
    clock.t = t0 + i / fps
    local k = math.floor((clock.t - t0) / TICK + 1e-9)
    if k ~= lastK then set(k); lastK = k end
    out[#out + 1] = read()
  end
  return out
end

local function heldFrames(out)
  local n = 0
  for i = 2, #out do if out[i] == out[i - 1] then n = n + 1 end end
  return n
end

function T.punch_e_moves_every_frame_and_hits_each_tick_value()
  with(function(SD, clock)
    local p = newEnt()
    -- e halves toward 4000 each tick (core/punch.lua: e = (e + target) / 2)
    local es, e = {}, 1024
    for k = 0, 8 do es[k] = e; e = math.floor((e + 4000) / 2) end
    local out = frames(clock, 144, 8, function(k) p.nw.SpikePunchE = es[k] end, function() return SD.PunchE(p) end)
    if heldFrames(out) > 5 then error("e held on " .. heldFrames(out) .. " frames") end
    -- one tick after tick k's value arrived the drawn e is that value (~one frame of slack)
    clock.t = clock.t + TICK                    -- no new tick value: the last one (tick 7) is reached and held
    near(SD.PunchE(p), es[7], 1e-6, "settles on the tick value")
  end)
end

-- [helper/clubglow] the club blade: the flick curve (core/swing.lua) drawn every frame, the reset snaps
function T.club_blade_moves_every_frame_and_snaps_on_a_new_swing()
  with(function(SD, clock)
    local p = newEnt()
    local Ls = {[0] = 0, 400, 736, 1008, 1216, 1360, 1440, 1456, 1408}
    local out = frames(clock, 144, 8, function(k) p.nw.SpikeBlade = Ls[k] end, function() return SD.ClubBlade(p) end)
    if heldFrames(out) > 5 then error("blade held on " .. heldFrames(out) .. " frames") end
    clock.t = clock.t + TICK
    near(SD.ClubBlade(p), (1456 + 2048) / 4096, 1e-6, "settles on the tick value")
    clock.t = clock.t + TICK; p.nw.SpikeBlade = 0           -- a new swing: L back to 0 at once
    near(SD.ClubBlade(p), 0.5, 1e-6, "snap")
    p.nw.SpikeBlade = 2912
    clock.t = clock.t + TICK
    local s = SD.ClubBlade(p)
    if s > 1.0 + 1e-9 then error("clamped at 0x800: " .. s) end
  end)
end

function T.punch_e_zero_is_rest()
  with(function(SD)
    local p = newEnt()
    p.nw.SpikePunchE = 0
    near(SD.PunchE(p), 0x400)
  end)
end

function T.punch_off_is_the_raw_value()
  with(function(SD, clock, Sm)
    Sm.force = false
    local p = newEnt()
    p.nw.SpikePunchE = 1024; SD.PunchE(p)
    clock.t = clock.t + TICK; p.nw.SpikePunchE = 2512
    near(SD.PunchE(p), 2512)
  end)
end

function T.shadow_and_draw_see_the_same_e_in_a_frame()
  with(function(SD, clock)
    local p = newEnt()
    p.nw.SpikePunchE = 1024; SD.PunchE(p)
    clock.t = clock.t + TICK; p.nw.SpikePunchE = 2512; SD.PunchE(p)
    clock.t = clock.t + TICK / 3
    local a, b = SD.PunchE(p), SD.PunchE(p)
    near(a, b, 1e-12); near(a, 1024 + (2512 - 1024) / 3, 1e-6)
  end)
end

function T.hoop_charge_and_offset_blend()
  with(function(SD, clock)
    local p = newEnt()
    p.nw.SpikeHoopC = 0; p.nw.SpikeHoopOX = 0; p.nw.SpikeHoopOY = 0
    SD.HoopC(p); SD.HoopOffset(p)
    clock.t = clock.t + TICK; p.nw.SpikeHoopC = 64; p.nw.SpikeHoopOX = 4; p.nw.SpikeHoopOY = -2
    SD.HoopC(p); SD.HoopOffset(p)
    clock.t = clock.t + TICK / 2
    near(SD.HoopC(p), 32); local o = SD.HoopOffset(p); near(o.x, 2); near(o.y, -1)
  end)
end

function T.ring_spins_at_the_fractional_counter()
  with(function(SD, clock)
    local H = SpikeGmod.Hoop
    clock.t = 300 * TICK
    near(SD.RingYaw() % 360, H.ringYaw(300) % 360, 1e-6, "on a tick: vanilla's angle")
    clock.t = 300.5 * TICK
    local a, b = H.ringYaw(300), H.ringYaw(301)
    local mid = SpikeGmod.Smooth.lerp(a, b, 0.5, {period = 360})
    near(SD.RingYaw(), mid, 1e-6, "half way between two ticks")
  end)
end

function T.radar_yaw_short_way_and_snap()
  with(function(SD, clock)
    local p = newEnt()
    p.nw.SpikeRadarYaw = 170; SD.RadarYaw(p)
    clock.t = clock.t + TICK; p.nw.SpikeRadarYaw = -160; SD.RadarYaw(p)   -- +30 deg across 180
    clock.t = clock.t + TICK / 2
    near(SD.RadarYaw(p), 185, 1e-6)
    clock.t = clock.t + TICK; p.nw.SpikeRadarYaw = 20                      -- an about-turn: snap
    near(SD.RadarYaw(p), 20, 1e-6)
  end)
end

function T.radar_screens_and_beam()
  with(function(SD, clock)
    clock.t = 31.5 * TICK
    near(SD.RadarScreenAngle(false), 0)
    near(SD.RadarScreenAngle(true), 4096 - 64, 1e-6, "one turn per 32 ticks, wraps smoothly")
    local u, v = SD.BeamUV(5)
    near(u, 0); near(v, 31.5, 1e-6)
    local u0 = SD.BeamUV(0)
    near(u0, 32)
  end)
end

function T.flash_fades_between_its_ticks()
  with(function(SD)
    near(SD.FlashValue(0), 200); near(SD.FlashValue(0.5), 170); near(SD.FlashValue(2.5), 40)
    if SD.FlashValue(3) ~= nil then error("over after 3 ticks") end
  end)
end

function T.body_yaw_blends_turn_steps_and_snaps_about_turns()
  with(function(SD, clock)
    local p = newEnt()
    SD.BodyAngles(p, 0, 0, true)
    clock.t = clock.t + TICK
    local _, y = SD.BodyAngles(p, 30, 0, true)                -- a vanilla turn step (29.97 deg)
    near(y, 0, 1e-9)
    clock.t = clock.t + TICK / 2
    _, y = SD.BodyAngles(p, 30, 0, true); near(y, 15, 1e-6)
    clock.t = clock.t + TICK
    _, y = SD.BodyAngles(p, 210, 0, true); near(y, 210, 1e-6, "180 in a tick (punch snap): drawn at once")
    _, y = SD.BodyAngles(p, 77, 0, false); near(y, 77, 1e-9, "not tick driven: as is")
  end)
end

function T.car_blends_between_ticks_and_snaps_a_teleport()
  with(function(SD, clock)
    local car = newEnt()
    car.origin = vec(0, 0, 0); car.angles = ang(0, 90, 0)
    SD.ApplyEntity(car, SD.CAR)
    clock.t = clock.t + TICK; car.origin = vec(10.5, 0, 0); car.angles = ang(0, 100, 0)
    SD.ApplyEntity(car, SD.CAR)
    near(car.renderOrigin.x, 0, 1e-9)
    clock.t = clock.t + TICK / 2
    SD.ApplyEntity(car, SD.CAR)
    near(car.renderOrigin.x, 5.25, 1e-6); near(car.renderAng.y, 95, 1e-6)
    if (car.calls.bones or 0) < 3 then error("bones redone for each draw") end
    clock.t = clock.t + TICK; car.origin = vec(500, 0, 0)
    SD.ApplyEntity(car, SD.CAR)
    near(car.renderOrigin.x, 500, 1e-9, "a jump past CAR_SNAP is drawn at once")
  end)
end

function T.car_off_clears_the_render_overrides()
  with(function(SD, clock, Sm)
    local car = newEnt()
    SD.ApplyEntity(car, SD.CAR)
    Sm.force = false
    SD.ApplyEntity(car, SD.CAR)
    if car.renderOrigin ~= nil or car.renderAng ~= nil then error("render overrides not cleared") end
  end)
end

function T.monkey_yaw_only_and_hop_frame()
  with(function(SD, clock)
    local m = newEnt()
    m.angles = ang(0, 10, 0)
    SD.ApplyEntity(m, SD.MONKEY)
    if m.renderOrigin ~= nil then error("monkey position is left to GMod") end
    m.nw.SpikeHopF = -1
    if SD.MonkeyHopCycle(m, 9) ~= nil then error("not hopping") end
    m.nw.SpikeHopF = 2; near(SD.MonkeyHopCycle(m, 9), 2 / 8)
    clock.t = clock.t + TICK; m.nw.SpikeHopF = 3; SD.MonkeyHopCycle(m, 9)
    clock.t = clock.t + TICK / 2
    near(SD.MonkeyHopCycle(m, 9), 2.5 / 8, 1e-6, "between held frames 2 and 3")
  end)
end

return T
