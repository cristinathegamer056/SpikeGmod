-- helper/moves2: spikegmod/moves2.lua (GMod traces -> the core's vanilla inputs) on engine stubs.
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > tol then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

local G = {"SpikeGmod", "SERVER", "CLIENT", "CreateConVar", "Vector", "util", "MASK_PLAYERSOLID", "IsValid",
           "MOVETYPE_VPHYSICS", "ents", "bit", "IN_JUMP", "NULL", "FCVAR_ARCHIVE", "FCVAR_REPLICATED", "FCVAR_NOTIFY"}

local function vec()
  local V = {}
  V.__index = V
  V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
  V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
  V.__mul = function(a, k) if type(a) == "number" then a, k = k, a end return Vector(a.x * k, a.y * k, a.z * k) end
  function V:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
  return function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
end

-- World: floor z = 0 everywhere, a block x in [WX, WX + 64], top z = TOP (a ledge / wall), hull +-16, 0..72.
local function withWorld(opt, fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local ok, err = pcall(function()
    Vector = vec()
    bit = require("bit")
    SERVER, CLIENT, IN_JUMP, NULL, MASK_PLAYERSOLID, MOVETYPE_VPHYSICS = true, false, 2, {}, 0, 6
    FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY = 1, 2, 4
    local cv = {spike_push_mass = 250, spike_ledge_grab = 1}
    CreateConVar = function(n) return {GetFloat = function() return cv[n] end, GetBool = function() return cv[n] ~= 0 end} end
    IsValid = function(e) return e ~= nil and e ~= NULL and (type(e) ~= "table" or e.valid ~= false) end
    local WX, TOP, ENT, NZ = opt.wx or 40, opt.top or 64, opt.ent, opt.nz or 0
    local function solidAt(x, z) return x >= WX and x <= WX + 64 and z < TOP end
    util = {
      TraceHull = function(t)
        local a, b = t.start, t.endpos
        -- hull x extent +-16: blocked moving +x when the front face reaches WX
        if a.z < TOP and a.x + 16 <= WX and b.x + 16 > WX then
          local frac = (WX - (a.x + 16)) / (b.x - a.x)
          local h = math.sqrt(1 - NZ * NZ)
          return {Hit = true, Fraction = frac, HitPos = Vector(WX - 16, b.y, a.z), HitNormal = Vector(-h, 0, NZ),
                  Entity = ENT}
        end
        if a.x - 16 < WX + 64 and a.x + 16 > WX and a.z < TOP then return {Hit = true, StartSolid = true, Fraction = 0, HitPos = a} end
        if b.z < a.z then                             -- going down: floor at 0 or the block top
          local fz = (b.x + 16 > WX and b.x - 16 < WX + 64) and TOP or 0
          if b.z <= fz then return {Hit = true, Fraction = 0.5, HitPos = Vector(b.x, b.y, fz), HitNormal = Vector(0, 0, 1)} end
        end
        return {Hit = false, Fraction = 1, HitPos = b}
      end,
      TraceLine = function(t)
        local a, b = t.start, t.endpos
        local fz = solidAt(a.x, TOP - 1) and TOP or 0
        if a.z >= fz and b.z <= fz then return {Hit = true, HitPos = Vector(a.x, a.y, fz), HitNormal = Vector(0, 0, 1)} end
        return {Hit = false, Fraction = 1, HitPos = b}
      end}
    ents = {FindByClass = function() return opt.bars or {} end}
    SpikeGmod = {MoveCore = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")}
    local X = dofile("addon/spikegmod/lua/spikegmod/moves2.lua")
    fn(X, SpikeGmod.MoveCore)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function ply()
  return {GetHull = function() return Vector(-16, -16, 0), Vector(16, 16, 72) end}
end
local function mv(pos)
  local m = {o = pos, v = Vector(0, 0, 0), buttons = 0}
  function m:GetOrigin() return self.o end
  function m:SetOrigin(o) self.o = o end
  function m:SetVelocity(v) self.v = v end
  function m:GetButtons() return self.buttons end
  function m:SetButtons(b) self.buttons = b end
  function m:SetForwardSpeed() end
  function m:SetSideSpeed() end
  function m:SetUpSpeed() end
  return m
end

function T.front_wall_and_pushable_prop()
  local phys = {mass = 100, motion = true}
  local prop = {valid = true, IsWorld = function() return false end, IsPlayer = function() return false end,
                GetMoveType = function() return 6 end,
                GetPhysicsObject = function() return {IsMotionEnabled = function() return phys.motion end,
                                                      GetMass = function() return phys.mass end, valid = true} end}
  withWorld({wx = 17.5, ent = prop}, function(X, Core)
    local s = Core.new(0)
    local wall = X.Front(ply(), Vector(0, 0, 0), s)
    eq(wall ~= nil, true, "wall in front")
    near(wall.nx, -1, 1e-6); eq(wall.pushable, true)
    phys.mass = 300; eq(X.Front(ply(), Vector(0, 0, 0), s).pushable, false, "over spike_push_mass")
    phys.mass = 100; phys.motion = false; eq(X.Front(ply(), Vector(0, 0, 0), s).pushable, false, "frozen")
    s.face = 180; eq(X.Front(ply(), Vector(0, 0, 0), s), nil, "facing away")
  end)
end

function T.front_steep_face_bumps_only_when_moving_into_it()
  withWorld({wx = 17.5, nz = 0.1}, function(X, Core)
    local s = Core.new(0)
    local w, b = X.Front(ply(), Vector(0, 0, 0), s)
    eq(w, nil); eq(b, nil, "standing: no bump")
    s.vx = 20 * 4096
    w, b = X.Front(ply(), Vector(0, 0, 0), s)
    eq(w, nil); eq(b ~= nil, true); near(b.ux, 1, 1e-6, "uphill = into the face")
  end)
end

function T.ledge_grab_window_and_placement()
  for _, c in ipairs({{top = 64, grab = true}, {top = 78, grab = true}, {top = 50, grab = true},
                      {top = 82, grab = false}, {top = 40, grab = false}}) do
    withWorld({wx = 20, top = c.top}, function(X, Core)
      local s = Core.new(0); s.anim, s.vy = "fall", 5 * 4096
      local m = mv(Vector(0, 0, 0))
      local got = X.LedgeGrab(ply(), m, s)
      eq(got, c.grab, "top " .. c.top)
      if got then
        eq(s.anim, "ledge_hang")
        near(m.o.z, c.top + 0.1, 1e-6, "origin on the ledge top")
        near(m.o.x, 20 + 15.75, 1e-6, "63 PSX in from the edge")
      end
    end)
  end
end

function T.ledge_not_while_rising()
  withWorld({wx = 20, top = 64}, function(X, Core)
    local s = Core.new(0); s.anim, s.vy = "jump", -10 * 4096
    eq(X.LedgeGrab(ply(), mv(Vector(0, 0, 0)), s), false)
  end)
end

function T.ledge_ground_behind_and_drop()
  withWorld({wx = 20, top = 64}, function(X, Core)
    local s = Core.new(0); Core.ledgeGrab(s)
    local m = mv(Vector(35.75, 0, 64.1))
    local inp = {}
    X.Inputs(ply(), m, s, inp, true)
    eq(inp.groundBehind, false, "a 64 u drop behind is not 'ground behind'")
    s.ledgeDrop = true
    X.After(ply(), m, s, inp)
    near(m.o.x, 35.75 - 32, 1e-6); near(m.o.z, 0.1, 1e-6)
  end)
  withWorld({wx = 20, top = 12}, function(X, Core)
    local s = Core.new(0); Core.ledgeGrab(s)
    local inp = {}
    X.Inputs(ply(), mv(Vector(35.75, 0, 12.1)), s, inp, true)
    eq(inp.groundBehind, true, "12 u drop: climbs (cond 61)")
  end)
end

function T.bar_t_and_reach()
  withWorld({}, function(X)
    local p0, p1 = Vector(0, 0, 100), Vector(100, 0, 100)
    eq(X.BarT(Vector(25, 0, 36), p0, p1), 3072, "a quarter along: P0 weight 0.75")
    eq(X.BarT(Vector(25, 15, 36), p0, p1) ~= nil, true)
    eq(X.BarT(Vector(25, 17, 36), p0, p1), nil, "17 u off the line")
    eq(X.BarT(Vector(25, 0, 55), p0, p1), nil, "too high")
    eq(X.BarT(Vector(-5, 0, 36), p0, p1), nil, "past the end")
    local h = X.BarPoint(p0, p1, 4096); eq(h.x, 0); eq(h.z, 36)
  end)
end

function T.bar_move_eases_and_jumps_off()
  local bar = {valid = true}
  function bar:GetBarEnds() return Vector(0, 0, 100), Vector(100, 0, 100) end
  withWorld({bars = {bar}}, function(X, Core)
    local p = ply()
    local s = Core.new(0); s.vy = 3 * 4096
    local m = mv(Vector(50, 4, 40))
    eq(X.BarStart(p, m, s, false), true); eq(s.anim, "bar_grab"); eq(s.barT, 2048)
    local saved = 0
    local function save() saved = saved + 1 end
    for _ = 1, 30 do X.BarMove(p, m, s, {dx = 0, dy = 0, m = 0, class = 0}, save, 1 / 30) end
    near(m.o.y, 0, 1e-3, "eased onto the line"); near(m.o.z, 36, 1e-3, "64 u below")
    eq(s.anim, "bar_hang")
    s.jumpPending = true
    eq(X.BarMove(p, m, s, {dx = 0, dy = 0, m = 0, class = 0}, save, 1 / 30), nil, "jump: back to the normal move")
    eq(s.anim, "djump_start"); near(m.v.z, 480, 1e-6, "64 PSX/tick up = 480 u/s")
    eq(p.SpikeBar, nil)
  end)
end

function T.push_prop_gets_spike_velocity()
  local set
  local phys = {valid = true}
  function phys:GetVelocity() return Vector(0, 0, -3) end
  function phys:SetVelocity(v) set = v end
  function phys:Wake() end
  local prop = {valid = true, GetPhysicsObject = function() return phys end}
  withWorld({}, function(X, Core)
    local s = Core.new(0); s.anim = "push"; s.vx = 15 * 4096
    X.After(ply(), mv(Vector(0, 0, 0)), s, {wall = {pushable = true, ent = prop}})
    near(set.x, 112.5, 1e-6, "15 PSX/tick"); eq(set.z, -3)
  end)
end

return T
