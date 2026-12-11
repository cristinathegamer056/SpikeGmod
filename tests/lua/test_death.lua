-- core/death.lua (vanilla death anims, EXE 0x80062BA8 / 0x80066094, rows 34 -> 35, 73 -> 74) and spikegmod/death.lua
-- (server hooks: no GMod ragdoll, spike_corpse at the spot and facing, removed at the respawn) on stubs.
local D = dofile("addon/spikegmod/lua/spikegmod/core/death.lua")
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

function T.vanilla_pairs()
  eq(D.pick(false).anim, "death"); eq(D.pick(false).lie, "death_lie"); eq(D.pick(false).frames, 50)
  eq(D.pick(true).anim, "death_water"); eq(D.pick(true).lie, "death_water_lie"); eq(D.pick(true).frames, 69)
end

function T.plays_34_then_holds_35()
  local set = D.pick(false)
  eq(D.at(set, 0), "death"); eq(D.at(set, 49 / 30), "death", "frame 49 = the last of 34")
  eq(D.at(set, 50 / 30), "death_lie", "tick 50: 35")
  eq(D.at(set, 60), "death_lie", "held")
  eq(math.floor(D.lieAfter(set) * 30 + 0.5), 50)
  local w = D.pick(true)
  eq(D.at(w, 68 / 30), "death_water"); eq(D.at(w, 69 / 30), "death_water_lie")
end

function T.corpse_falls_to_the_floor()
  local z, vz, landed = D.fall(100, 0, 0.1, 600, 0)
  assert(z < 100 and vz < 0 and not landed, "falls")
  for _ = 1, 50 do z, vz, landed = D.fall(z, vz, 0.1, 600, 0) if landed then break end end
  eq(z, 0); eq(vz, 0); eq(landed, true)
  eq(select(3, D.fall(0, 0, 0.1, 600, 0)), true, "on the floor: landed at once")
  local z2 = D.fall(50, 0, 0.1, 600, nil)
  assert(z2 < 50, "no floor below: keeps falling")
end

-- ------------------------------------------------------------------------------------------ server glue (stubbed)
local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateConVar", "IsValid", "ents", "Angle", "Vector", "NULL",
           "bit", "DMG_REMOVENORAGDOLL"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, created = {}, {}
  local ok, err = pcall(function()
    SERVER, CLIENT = true, false
    hooks = {}
    hook = {Add = function(name, id, f) hooks[name] = hooks[name] or {}; hooks[name][id] = f end}
    CreateConVar = function() return {GetBool = function() return true end} end
    IsValid = function(e) return e ~= nil and e ~= NULL and e.valid ~= false end
    NULL = {valid = false}
    Angle = function(p, y, r) return {p = p, y = y, r = r} end
    Vector = function(x, y, z) return {x = x, y = y, z = z} end
    DMG_REMOVENORAGDOLL = 4194304
    bit = {bor = function(a, b) return a + ((a % (2 * b) >= b) and 0 or b) end}
    ents = {Create = function(cls)
      local e = {cls = cls, valid = true, bg = {}}
      function e:SetPos(p) self.pos = p end
      function e:SetAngles(a) self.ang = a end
      function e:Spawn() self.spawned = true end
      function e:SetSkin(s) self.skin = s end
      function e:SetBodygroup(i, v) self.bg[i] = v end
      function e:SetSpikeOwner(p) self.owner = p end
      function e:Remove() self.valid = false end
      created[#created + 1] = e
      return e
    end}
    SpikeGmod = {IsSpike = function(p) return p.spike end, DeathCore = D,
                 Movement = {FacingYaw = function(p) return p.face end,
                             WaterFeetDepth = function(pos) return pos.wet and 40 or 0 end}}
    local M = dofile("addon/spikegmod/lua/spikegmod/death.lua")
    fn(M, hooks, created)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function newPlayer(spike)
  local p = {spike = spike ~= false, nw = {}, pos = {x = 10, y = 20, z = 30}, face = 135, valid = true}
  function p:IsPlayer() return true end
  function p:GetPos() return self.pos end
  function p:GetVelocity() return {z = -300} end
  function p:EyeAngles() return {y = 7} end
  function p:GetModel() return "models/spikegmod/spike.mdl" end
  function p:GetSkin() return 0 end
  function p:GetNumBodyGroups() return 2 end
  function p:GetBodygroup(i) return i end
  function p:SetNWEntity(k, v) self.nw[k] = v end
  function p:GetNWEntity(k, d) local v = self.nw[k]; if v == nil then return d end return v end
  function p:GetRagdollEntity() return self.rag end
  return p
end

local function dmgInfo(t)
  local d = {t = t or 0}
  function d:GetDamageType() return self.t end
  function d:SetDamageType(v) self.t = v end
  return d
end

function T.death_has_no_ragdoll_and_a_corpse_at_the_spot()
  withStubs(function(M, hooks, created)
    local p = newPlayer()
    local d = dmgInfo(0)
    hooks.DoPlayerDeath.spikegmod_death(p, nil, d)
    assert(d.t >= DMG_REMOVENORAGDOLL, "DMG_REMOVENORAGDOLL set: GMod's DoPlayerDeath makes no ragdoll")
    eq(#created, 1); local c = created[1]
    eq(c.cls, "spike_corpse"); eq(c.spawned, true)
    eq(c.pos, p.pos, "where he died"); eq(c.ang.y, 135, "facing as drawn (movement core)"); eq(c.ang.p, 0)
    eq(c.SpikeModel, p:GetModel()); eq(c.set, D.LAND); eq(c.owner, p); eq(c.bg[1], 1)
    eq(c.vz, -300, "keeps falling if he died in the air")
    eq(M.Corpse(p), c, "the camera finds it through the NW entity")
    -- PlayerDeath: no second corpse; a ragdoll made by someone else is removed
    p.rag = {valid = true, Remove = function(self) self.valid = false end}
    hooks.PlayerDeath.spikegmod_death(p)
    eq(#created, 1); eq(p.rag.valid, false)
    -- respawn removes it
    hooks.PlayerSpawn.spikegmod_death(p)
    eq(c.valid, false); eq(M.Corpse(p), nil)
  end)
end

function T.death_in_water_plays_73()
  withStubs(function(M, hooks, created)
    local p = newPlayer(); p.pos.wet = true
    hooks.DoPlayerDeath.spikegmod_death(p, nil, dmgInfo(0))
    eq(created[1].set, D.WATER); eq(created[1].inWater, true)
  end)
end

function T.non_spike_players_keep_gmod_death()
  withStubs(function(M, hooks, created)
    local p = newPlayer(false)
    local d = dmgInfo(0)
    hooks.DoPlayerDeath.spikegmod_death(p, nil, d)
    hooks.PlayerDeath.spikegmod_death(p)
    eq(#created, 0); eq(d.t, 0, "ragdoll left alone")
  end)
end

function T.second_death_replaces_the_old_corpse()
  withStubs(function(M, hooks, created)
    local p = newPlayer()
    hooks.DoPlayerDeath.spikegmod_death(p, nil, dmgInfo(0))
    hooks.DoPlayerDeath.spikegmod_death(p, nil, dmgInfo(0))
    eq(#created, 2); eq(created[1].valid, false); eq(M.Corpse(p), created[2])
    hooks.PlayerDisconnected.spikegmod_death(p)
    eq(created[2].valid, false)
  end)
end

return T
