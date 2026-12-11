-- spikegmod/health.lua (server hooks) on a small engine stub: GMod damage -> vanilla HP, health = HP * 20,
-- invulnerability blocks (EntityTakeDamage returns true), falls always cost 1 HP, death -> lives - 1, pickups.
local T = {}

local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateConVar", "IsValid", "CurTime", "util", "net", "timer",
           "player", "FCVAR_ARCHIVE", "FCVAR_REPLICATED"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, sent, timers = {}, {}, {}
  local now = 100
  local ok, err = pcall(function()
    SERVER, CLIENT = true, false
    hook = {Add = function(name, id, f) hooks[name] = f end, Run = function() end}
    CreateConVar = function() return {GetBool = function() return true end} end
    IsValid = function(e) return e ~= nil and e.valid ~= false end
    CurTime = function() return now end
    util = {AddNetworkString = function() end}
    net = {Start = function(n) sent[#sent + 1] = {n} end, WriteEntity = function() end,
           WriteUInt = function(v) sent[#sent][2] = v end, WriteBool = function(v) sent[#sent][3] = v end,
           Broadcast = function() end}
    timer = {Create = function(n, d, r, f) timers[n] = {d = d, f = f} end, Simple = function(d, f) f() end}
    player = {GetAll = function() return {} end}
    SpikeGmod = {IsSpike = function(p) return p.spike end,
                 HealthCore = dofile("addon/spikegmod/lua/spikegmod/core/health.lua")}
    local M = dofile("addon/spikegmod/lua/spikegmod/health.lua")
    fn(M, hooks, {set = function(t) now = t end, sent = sent, timers = timers})
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function newPlayer(spike)
  local p = {spike = spike ~= false, health = 100, max = 100, alive = true, nw = {}, killed = false}
  function p:IsPlayer() return true end
  function p:Alive() return self.alive end
  function p:Health() return self.health end
  function p:SetHealth(h) self.health = h end
  function p:SetMaxHealth(h) self.max = h end
  function p:HasGodMode() return false end
  function p:GetNWInt(k, d) local v = self.nw[k]; if v == nil then return d end return v end
  function p:SetNWInt(k, v) self.nw[k] = v end
  function p:Kill() self.killed = true; self.alive = false end
  function p:EntIndex() return 1 end
  return p
end

local function dmgInfo(amount, fall)
  local d = {amount = amount, fall = fall}
  function d:GetDamage() return self.amount end
  function d:SetDamage(v) self.amount = v end
  function d:IsFallDamage() return self.fall == true end
  return d
end

-- what the engine does: EntityTakeDamage, then (if not blocked) health -= damage, then PostEntityTakeDamage
local function hit(hooks, ply, amount, fall)
  local d = dmgInfo(amount, fall)
  local blocked = hooks.EntityTakeDamage(ply, d) == true
  if not blocked then
    ply.health = ply.health - d.amount
    if ply.health <= 0 then ply.alive = false end
  end
  if hooks.PostEntityTakeDamage then hooks.PostEntityTakeDamage(ply, d, not blocked) end
  return blocked, d.amount
end

function T.spawn_sets_five_hp()
  withStubs(function(M, hooks)
    local p = newPlayer()
    p.health = 37
    hooks.PlayerSpawn(p)
    assert(p.health == 100 and p.max == 100 and p.nw.SpikeHP == 5, "HP 5 = health 100")
  end)
end

function T.hits_become_vanilla_damage()
  withStubs(function(M, hooks, clock)
    local p = newPlayer(); hooks.PlayerSpawn(p)
    local blocked, amount = hit(hooks, p, 7)
    assert(not blocked and amount == 20 and p.health == 80 and p.nw.SpikeHP == 4, "any hit = Damage(1)")
    blocked = hit(hooks, p, 50)
    assert(blocked and p.health == 80, "blocked during the 60 invulnerable ticks")
    blocked = hit(hooks, p, 20, true)
    assert(not blocked and p.health == 60 and p.nw.SpikeHP == 3, "a fall still costs 1 HP")
    clock.set(100 + 2.05)
    hit(hooks, p, 3)
    assert(p.health == 40, "after 2 s hits land again")
    clock.set(110)
    hit(hooks, p, 250)
    assert(p.health == 0 and not p.alive, "big hit = Damage(5): death")
  end)
end

function T.zero_damage_is_no_hit()
  withStubs(function(M, hooks)
    local p = newPlayer(); hooks.PlayerSpawn(p)
    local blocked, amount = hit(hooks, p, 0, true)
    assert(not blocked and amount == 0 and p.health == 100 and p.nw.SpikeHP == 5, "a soft landing costs nothing")
  end)
end

function T.non_spike_untouched()
  withStubs(function(M, hooks)
    local p = newPlayer(false); hooks.PlayerSpawn(p)
    local blocked, amount = hit(hooks, p, 7)
    assert(not blocked and amount == 7 and p.health == 93, "GMod health for other players")
  end)
end

function T.health_kit_is_followed()
  withStubs(function(M, hooks)
    local p = newPlayer(); hooks.PlayerSpawn(p)
    hit(hooks, p, 5); hit(hooks, p, 5, true)            -- 60
    p.health = 85                                         -- a health kit
    M.Sync(p)
    assert(p.nw.SpikeHP == 5, "ceil(85 / 20) = 5")
  end)
end

function T.death_lives_and_respawn_timer()
  withStubs(function(M, hooks, clock)
    local p = newPlayer(); hooks.PlayerSpawn(p)
    hit(hooks, p, 500)
    hooks.PlayerDeath(p)
    assert(p.nw.SpikeLives == 4, "lives 5 -> 4")
    local t = clock.timers["spikegmod_respawn_1"]
    assert(t and math.abs(t.d - 123 / 30) < 1e-9, "auto respawn after 123 ticks")
  end)
end

function T.pickups()
  withStubs(function(M, hooks, clock)
    local p = newPlayer(); hooks.PlayerSpawn(p)
    hit(hooks, p, 5)
    assert(M.Pickup(p, "cookie") and p.health == 100 and p.nw.SpikeHP == 5, "cookie: +1 HP")
    assert(clock.sent[1][2] == 1, "net id 1 = cookie")
    assert(M.Pickup(p, "chip_big") and p.nw.SpikeChips == 5)
    assert(M.Pickup(p, "life") and p.nw.SpikeLives == 6)
    assert(clock.sent[3][3] == true, "life flag sent")
    assert(not M.Pickup(newPlayer(false), "cookie"), "non-Spike players do not take pickups")
  end)
end

return T
