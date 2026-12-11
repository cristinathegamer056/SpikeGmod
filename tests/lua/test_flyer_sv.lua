-- Sky Flyer glue: spikegmod/input_sv.lua (FlyerTick: the right stick's conds as NW vars) on the GMod stub
-- (tests/lua/tb_stubs.lua), and spikegmod/movement.lua (the Move hook reads them, flies, persists the counter, fires
-- SpikeFlyerRumble). docs/flyer.md.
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
  SpikeGmod.Catch = {HitTest = function() end, SlingHit = function() end}
  SpikeGmod.SoundEvents = {SendSounds = function() end}
  SpikeGmod.Movement = {State = function() return {anim = "idle"} end, FacingYaw = function() return 0 end}
  local recv, rd = {}, {}
  util = {AddNetworkString = function() end}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  hook.Run = function() end
  local IN = dofile(L .. "input_sv.lua")
  local p = W.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool, mt.SetNWEntity = mt.SetNWString, mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.GetNWEntity = mt.GetNWBool
  p.eye = {p = 0, y = 0, r = 0}
  p:Give("spike_flyer")
  -- one gesture message: seq, flags (1 held, 2 / 4 spin), push aim, look, |sum|, m, activity
  local function msg(sum, act, spin, held)
    local flags = (held == false and 0 or 1) + (spin and 2 or 0)
    rd = {1, flags, 0, 0, sum or 0, 127, act or 0}
    recv["spikegmod_gesture"](0, p)
  end
  return W, IN, p, msg
end
local function ticks(W, n, every) for _ = 1, n do if every then every() end W.tick(1 / 30 + 1e-6) end end

function T.test_flyer_conds_go_to_nw()
  local W, IN, p, msg = setup()
  ticks(W, 2, function() msg(30, 1500, true) end)
  assert(p.nw.SpikeFlyOn == true and p.nw.SpikeFlySpin == true)
  assert(p.nw.SpikeFlySum == 30 and p.nw.SpikeFlyAct == 1500, tostring(p.nw.SpikeFlySum))
  local d = IN.Debug(p).fly
  assert(d and d.spin and d.sum == 30 and d.act == 1500)
  assert(IN.Debug(p).phase == "none", "no swing machine for the flyer")
  ticks(W, 1, function() msg(0, 900, false) end)
  assert(p.nw.SpikeFlySpin == false and p.nw.SpikeFlySum == 0 and p.nw.SpikeFlyAct == 900, "activity alone (cond 62)")
  ticks(W, 1, function() msg(25, 900, true, false) end)
  assert(p.nw.SpikeFlySpin == false and p.nw.SpikeFlySum == 0, "stick released: no spin, no sum")
end

function T.test_silent_client_activity_goes_stale()
  local W, IN, p, msg = setup()
  ticks(W, 2, function() msg(0, 1200, false) end)     -- (the first Think only starts the 30 Hz clock)
  assert(p.nw.SpikeFlyAct == 1200)
  ticks(W, 30)                                    -- 1 s without a message (IN.STALE 0.5 s, GUESS)
  assert(p.nw.SpikeFlyAct == 0, tostring(p.nw.SpikeFlyAct))
end

function T.test_put_away_or_death_clears()
  local W, IN, p, msg = setup()
  ticks(W, 2, function() msg(30, 1500, true) end)
  assert(p.nw.SpikeFlyOn == true)
  p:Give("spike_club")
  ticks(W, 1)
  assert(p.nw.SpikeFlyOn == false and p.nw.SpikeFlySpin == false and p.nw.SpikeFlyAct == 0)
  assert(IN.Debug(p).fly == nil)
  p:Give("spike_flyer")
  ticks(W, 1, function() msg(30, 1500, true) end)
  assert(p.nw.SpikeFlyOn == true)
  p.alive = false
  ticks(W, 1)
  assert(p.nw.SpikeFlyOn == false, "HP 0: cleared")
end

function T.test_injected_stick_measures_activity()
  local W, IN, p = setup()
  local G = SpikeGmod.Gesture
  IN.Inject(p, G.circleSamples(12, 120, 1))
  ticks(W, 40)
  local d = IN.Debug(p).fly
  assert(d and d.act >= 801, "a fast circle is active: " .. tostring(d and d.act))
end

-- ------------------------------------------------------------------ movement.lua (the Move hook)
local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateConVar", "GetConVar", "FrameTime", "Vector", "NULL",
           "IsValid", "IN_JUMP", "IN_FORWARD", "IN_BACK", "IN_MOVELEFT", "IN_MOVERIGHT", "IN_WALK", "IN_SPEED",
           "MOVETYPE_WALK", "OBS_MODE_NONE", "bit", "util", "CONTENTS_WATER", "MOVETYPE_LADDER", "MASK_PLAYERSOLID",
           "IN_DUCK", "IN_RELOAD", "DamageInfo", "game", "DMG_DROWN", "include", "AddCSLuaFile"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, runs = {}, {}
  local ok, err = pcall(function()
    bit = require("bit")
    include, AddCSLuaFile = nil, nil
    SERVER, CLIENT = true, false
    _G.IN_JUMP, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT, IN_WALK, IN_SPEED = 2, 8, 16, 512, 1024, 262144, 131072
    MOVETYPE_WALK, OBS_MODE_NONE = 2, 0
    NULL = {}
    hook = {Add = function(name, id, f) hooks[name] = f end, Run = function(ev, ...) runs[#runs + 1] = {ev, ...} end}
    local cvars = {sv_gravity = 600, sv_friction = 8, sv_stopspeed = 100, spike_move = 1, spike_dive = 1}
    local function cvobj(n) return {GetBool = function() return (cvars[n] or 0) ~= 0 end,
                                     GetFloat = function() return cvars[n] or 0 end} end
    CreateConVar = function(n) return cvobj(n) end
    GetConVar = function(n) return cvobj(n) end
    FrameTime = function() return 1 / 66 end
    local V = {}
    V.__index = V
    V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
    V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
    V.__mul = function(a, k) if type(a) == "number" then a, k = k, a end return Vector(a.x * k, a.y * k, a.z * k) end
    function V:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
    Vector = function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
    CONTENTS_WATER, MOVETYPE_LADDER, MASK_PLAYERSOLID, IN_DUCK, DMG_DROWN = 32, 9, 0x201400B, 4, 16384
    IN_RELOAD = 8192
    util = {PointContents = function() return 0 end,
            TraceHull = function(t) return {HitPos = t.endpos, Fraction = 1} end}
    IsValid = function(e) return e ~= nil and e ~= NULL end
    SpikeGmod = {IsSpike = function() return true end,
                 MoveCore = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")}
    local M = dofile("addon/spikegmod/lua/spikegmod/movement.lua")
    fn(M, hooks, runs)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function newPlayer()
  local p = {dtf = {}, dti = {}, nw = {}, z = 0, vz = 0, old = 0, ground = true}
  function p:GetDTFloat(i) return self.dtf[i] or 0 end
  function p:SetDTFloat(i, v) self.dtf[i] = v end
  function p:GetDTInt(i) return self.dti[i] or 0 end
  function p:SetDTInt(i, v) self.dti[i] = v end
  function p:Alive() return true end
  function p:InVehicle() return false end
  function p:GetObserverMode() return 0 end
  function p:GetMoveType() return 2 end
  function p:WaterLevel() return 0 end
  function p:OnGround() return self.ground end
  function p:SetGroundEntity() self.ground = false end
  function p:Crouching() return false end
  function p:GetNWBool(k, d) local v = self.nw[k] if v == nil then return d end return v end
  function p:GetNWInt(k, d) return self.nw[k] or d end
  function p:GetNWString(_, d) return d end
  function p:GetNWFloat(_, d) return d end
  function p:GetInfoNum(_, d) return d end
  function p:GetGravity() return 1 end
  function p:GetHull() return Vector(-12, -12, 0), Vector(12, 12, 50) end
  function p:GetViewOffset() return Vector(0, 0, 44) end
  function p:GetPos() return Vector(0, 0, self.z) end
  return p
end

local function command(hooks, p, buttons)
  local mv = {buttons = buttons, old = p.old, vel = Vector(0, 0, p.vz)}
  function mv:GetButtons() return self.buttons end
  function mv:SetButtons(b) self.buttons = b end
  function mv:KeyDown(k) return bit.band(self.buttons, k) ~= 0 end
  function mv:KeyPressed(k) return bit.band(self.buttons, k) ~= 0 and bit.band(self.old, k) == 0 end
  function mv:GetVelocity() return self.vel end
  function mv:GetOrigin() return Vector(0, 0, p.z) end
  function mv:SetOrigin(o) p.z = o.z end
  function mv:SetVelocity(v) self.vel = v end
  function mv:GetForwardSpeed() return 0 end
  function mv:GetSideSpeed() return 0 end
  function mv:SetForwardSpeed() end
  function mv:SetSideSpeed() end
  function mv:SetUpSpeed() end
  function mv:GetMoveAngles() return {y = 0} end
  function mv:GetAngles() return {y = 0} end
  local own = hooks.Move(p, mv)
  local dt, g = 1 / 66, 600
  if own then p.vz = mv.vel.z; p.old = mv.buttons; return end
  if not p.ground then
    local vz = mv.vel.z - g * dt / 2
    p.z = p.z + vz * dt
    vz = vz - g * dt / 2
    if p.z <= 0 and vz <= 0 then p.z, vz, p.ground = 0, 0, true end
    mv.vel.z = vz
  else
    mv.vel.z = 0
  end
  p.vz = mv.vel.z
  hooks.FinishMove(p, mv)
  p.old = mv.buttons
end

local function spin(p) p.nw.SpikeFlyOn, p.nw.SpikeFlySpin, p.nw.SpikeFlySum, p.nw.SpikeFlyAct = true, true, 30, 1500 end

function T.test_move_hook_flies_269_units_and_rumbles()
  withStubs(function(M, hooks, runs)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    spin(p)
    local top, anims, prevZ, glide, flagged = 0, {}, 0, nil, false
    for i = 1, 66 * 3 do                          -- 3 s: lands at ~3.1 s
      command(hooks, p, 0)
      if p.z > top then top = p.z end
      anims[M.State(p).anim] = true
      if i == 66 * 2 then prevZ = p.z; flagged = bit.band(p.dti[30] or 0, 0x40000000) ~= 0 end
      if i == 66 * 2 + 33 then glide = (prevZ - p.z) * 2 end   -- u/s over 0.5 s, 0.8 s after the top
    end
    assert(anims.fly_spin and anims.fly_takeoff and anims.fly, "spin -> take-off -> flying")
    -- vanilla rise 1077 PSX (MEASURED L_6_fly.json) = 269.25 u; the stub engine's half-tick steps give slack
    assert(math.abs(top - 269.25) < 8, "rise " .. top)
    -- glide 20 PSX/tick = 150 u/s
    assert(math.abs(glide - 150) < 8, "glide " .. glide)
    assert(flagged, "counter >= FLY_T persisted in DT int 30 bit 30 (no second lift after a reload)")
    local names = {}
    for _, r in ipairs(runs) do if r[1] == "SpikeFlyerRumble" then names[r[3]] = (names[r[3]] or 0) + 1 end end
    assert(names.flyer_lift == 1, "one lift rumble")
    assert((names.flyer_glide or 0) > 50, "glide rumble every command while flying")
    assert(names.flyer_takeoff == nil, "action 6's rumble is replaced in its own tick")
  end)
end

function T.test_move_hook_stop_spinning_falls()
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    spin(p)
    for _ = 1, 66 do command(hooks, p, 0) end
    assert(M.State(p).anim == "fly")
    p.nw.SpikeFlySpin, p.nw.SpikeFlySum, p.nw.SpikeFlyAct = false, 0, 0
    for _ = 1, 4 do command(hooks, p, 0) end
    assert(M.State(p).anim == "fall", M.State(p).anim)
    p.nw.SpikeFlyOn = nil
    for _ = 1, 66 * 4 do command(hooks, p, 0) end
    assert(p.ground and M.State(p).anim ~= "fly_land", "no flyer: lands as a fall")
  end)
end

return T
