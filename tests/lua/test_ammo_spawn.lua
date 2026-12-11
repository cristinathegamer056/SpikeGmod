-- Slingback ammo from the spawn menu goes straight to a Spike player (spike_pickup.lua SpawnFunction + GiveTo).
local T = {}
local function load(path, base)
  local env = setmetatable({}, {__index = _G})
  local ENT = setmetatable({}, {__index = base})
  env.ENT = ENT
  local f = assert(loadfile(path, "t", env))
  f()
  return ENT
end

local function setup()
  local made, added, sounds = {}, {}, {}
  _G.AddCSLuaFile = function() end
  _G.SERVER, _G.CLIENT = true, false
  _G.file = {Exists = function() return true end}
  _G.IsValid = function(x) return x ~= nil end
  _G.hook = {Run = function() end, Add = function() end}
  _G.ents = {Create = function(cls) local e = {cls = cls}
    function e:SetPos(p) self.pos = p end function e:Spawn() end function e:Activate() end
    made[#made + 1] = e return e end}
  _G.SpikeGmod = {IsSpike = function(p) return p.spike end,
    InputSV = {AddSlingAmmo = function(p, kind, n) added[#added + 1] = {p, kind, n} end},
    SoundEvents = {SendSounds = function(_, _, list) sounds[#sounds + 1] = list[1] end}}
  return made, added, sounds
end

local function ply(spike, alive)
  local p = {spike = spike}
  function p:IsPlayer() return true end
  function p:Alive() return alive end
  function p:GetPos() return {x = 0, y = 0, z = 0} end
  return p
end

function T.spawn_menu_ammo_goes_to_spike()
  local made, added, sounds = setup()
  local base = load("addon/spikegmod/lua/entities/spike_pickup.lua", {})
  local tr = {Hit = true, HitPos = {x = 0}, HitNormal = {x = 0}}
  _G.Vector = function() return {} end
  for kind, f in ipairs({"explosive", "homing"}) do
    local ENT = load("addon/spikegmod/lua/entities/spike_ammo_" .. f .. ".lua", base)
    local r = ENT:SpawnFunction(ply(true, true), tr, "spike_ammo_" .. f)
    assert(r == nil and #made == 0, "no entity for a Spike player")
    assert(added[#added][2] == kind and added[#added][3] == 1, "+1 of the right kind")
    assert(sounds[#sounds] == "pickup_generic")
  end
end

function T.non_spike_or_dead_player_still_gets_the_entity()
  local made, added = setup()
  local base = load("addon/spikegmod/lua/entities/spike_pickup.lua", {})
  local tr = {Hit = true, HitPos = setmetatable({}, {__add = function() return {} end}),
    HitNormal = setmetatable({}, {__mul = function() return {} end})}
  local ENT = load("addon/spikegmod/lua/entities/spike_ammo_explosive.lua", base)
  ENT:SpawnFunction(ply(false, true), tr, "spike_ammo_explosive")
  ENT:SpawnFunction(ply(true, false), tr, "spike_ammo_explosive")
  assert(#made == 2 and #added == 0)
end
return T
