-- spikegmod/reactions.lua on stubs: GMod events -> the knock code queued for the Move hook, the health protection
-- and the client blink.
local T = {}
local G = {"SpikeGmod", "SERVER", "CLIENT", "hook", "IsValid", "bit", "DMG_DROWN", "DMG_BLAST", "CurTime"}

local function vec(x, y, z)
  return {x = x, y = y, z = z or 0, LengthSqr = function(v) return v.x * v.x + v.y * v.y + v.z * v.z end}
end

local function load(server, state)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks = {}
  local ok, res = pcall(function()
    bit = require("bit")
    SERVER, CLIENT = server, not server
    DMG_DROWN, DMG_BLAST = 16384, 64
    CurTime = function() return 100 end
    IsValid = function(e) return e ~= nil and e.valid ~= false end
    hook = {Add = function(ev, id, f) hooks[ev] = f end}
    local core = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
    local hst = {invUntil = 0}
    SpikeGmod = {MoveCore = core, HealthCore = dofile("addon/spikegmod/lua/spikegmod/core/health.lua"),
                 IsSpike = function() return true end,
                 Movement = {State = function() return state end, FacingYaw = function() return 90 end},
                 Health = {Managed = function() return true end, State = function() return hst end}}
    local M = dofile("addon/spikegmod/lua/spikegmod/reactions.lua")
    return {M = M, hooks = hooks, hst = hst, core = core}
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(res, 0) end
  return res
end

local function ent(x, y, extra)
  local e = {valid = true, pos = vec(x, y)}
  function e:GetPos() return self.pos end
  function e:IsPlayer() return self.player == true end
  function e:Alive() return true end
  function e:IsWorld() return false end
  function e:EyeAngles() return {y = 0} end
  for k, v in pairs(extra or {}) do e[k] = v end
  return e
end
local function dmg(att, inf, typ, fall)
  return {GetAttacker = function() return att end, GetInflictor = function() return inf end,
          GetDamageType = function() return typ or 0 end, IsFallDamage = function() return fall == true end,
          GetDamagePosition = function() return vec(0, 0) end}
end
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function withGlobals(fn)
  -- the hooks read IsValid / bit / constants at call time
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  bit = require("bit"); DMG_DROWN, DMG_BLAST = 16384, 64
  IsValid = function(e) return e ~= nil and e.valid ~= false end
  CurTime = function() return 100 end
  local ok, err = pcall(fn)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

function T.codes()
  local R = load(true, {anim = "idle"})
  eq(R.M.CodeFor({monkey = true}), 0x200)
  eq(R.M.CodeFor({monkey = true, pulse = true}), 0x201)
  eq(R.M.CodeFor({}), 0x200)
  eq(R.M.CodeFor({blast = true}), 0x201)
end

function T.monkey_shot_and_pulse()
  local R = load(true, {anim = "idle"})
  withGlobals(function()
    SpikeGmod = {MoveCore = R.core, IsSpike = function() return true end,
                 Movement = {State = function() return {anim = "idle"} end, FacingYaw = function() return 90 end}}
    local ply = ent(0, 0, {player = true, SpikeHitSounds = {}})
    local monkey, shot = ent(100, 0), ent(50, 50)
    R.hooks.PostEntityTakeDamage(ply, dmg(monkey, shot), true)
    eq(ply.SpikeReactPending.code, 0x200); eq(ply.SpikeReactPending.dx, 1); eq(ply.SpikeReactPending.dz, 0)
    ply.SpikeReactPending = nil
    R.hooks.PostEntityTakeDamage(ply, dmg(monkey, monkey), true)
    eq(ply.SpikeReactPending.code, 0x201, "tantrum blast")
    -- not taken / a fall / drowning: nothing
    local q = ent(0, 0, {player = true})
    R.hooks.PostEntityTakeDamage(q, dmg(monkey, monkey), false)
    R.hooks.PostEntityTakeDamage(q, dmg(monkey, monkey, 0, true), true)
    R.hooks.PostEntityTakeDamage(q, dmg(monkey, monkey, 16384), true)
    eq(q.SpikeReactPending, nil)
    R.hooks.PostEntityTakeDamage(q, dmg(ent(0, -10), ent(0, -10), 64), true)
    eq(q.SpikeReactPending.code, 0x201, "blast"); eq(q.SpikeReactPending.dz, -1)
    -- bump and trip
    local b = ent(0, 0, {player = true})
    R.hooks.SpikeBumped(b, ent(-5, 0))
    eq(b.SpikeReactPending.code, 0x102); eq(b.SpikeReactPending.dx, -1)
    local t = ent(0, 0, {player = true})
    R.hooks.SpikeTripped(t, ent(1, 1))
    eq(t.SpikeReactPending.trip, true)
  end)
end

function T.protect_keeps_health_invulnerable()
  local R = load(true, {anim = "idle"})
  withGlobals(function()
    SpikeGmod = {Health = {Managed = function() return true end, State = function() return R.hst end}}
    R.M.Protect({}, {anim = "idle", blink = 0})
    eq(R.hst.invUntil, 0, "not protected")
    R.M.Protect({}, {anim = "knock_lie", blink = 0})
    assert(R.hst.invUntil > 100, "class D keeps the invulnerability")
    R.hst.invUntil = 0
    R.M.Protect({}, {anim = "idle", blink = 4})
    assert(R.hst.invUntil > 100, "blink keeps it")
  end)
end

function T.client_blink_hides_odd()
  local st = {anim = "idle", blink = 0}
  local R = load(false, st)
  withGlobals(function()
    SpikeGmod = {HealthCore = dofile("addon/spikegmod/lua/spikegmod/core/health.lua"),
                 Movement = {State = function() return st end}}
    local draw = R.hooks.PrePlayerDraw
    eq(draw({}), nil)
    st.blink = 15; eq(draw({}), true, "odd: hidden")
    st.blink = 14; eq(draw({}), nil, "even: drawn")
  end)
end

return T
