-- Spike for Garry's Mod: the vanilla cookie dispenser (core/dispenser.lua, entities/spike_cookie_dispenser.lua,
-- docs/dispenser.md). Its own autorun file so the main loader stays untouched (autorun files load in name order: this
-- one runs after spikegmod_init.lua). The bob / squash table is written by the builder (builder/dispenser.py) from the
-- player's disc: dispenser_data.lua is absent without a build (the dispenser is then drawn still).
local CORE = "spikegmod/core/dispenser.lua"
local DATA = "spikegmod/dispenser_data.lua"
if SERVER then
  AddCSLuaFile(CORE)
  if file.Exists(DATA, "LUA") then AddCSLuaFile(DATA) end
end
SpikeGmod = SpikeGmod or {}
SpikeGmod.DispenserCore = include(CORE)
if CLIENT then SpikeGmod.DispenserData = file.Exists(DATA, "LUA") and include(DATA) or nil end

if SERVER then
  -- Every dispenser on the map.
  function SpikeGmod.Dispensers()
    local out = {}
    for _, e in ipairs(ents.FindByClass("spike_cookie_dispenser")) do
      if IsValid(e) then out[#out + 1] = e end
    end
    return out
  end

  -- An attack of `source` (core/dispenser.lua HIT_BY keys) by `by` touched dispenser ent. Returns true when it
  -- dispensed (the attacker must be a player within the vanilla trigger radius: core/dispenser.lua triggers).
  function SpikeGmod.DispenserHit(by, ent, source)
    if not IsValid(ent) or ent.SpikeDispenser ~= true or not ent.GadgetHit then return false end
    return ent:GadgetHit(by, source) == true
  end

  -- An attack body att = {x, y, z, r} (GMod) this tick: every dispenser it touches gets the hit. done = set of
  -- entities this attack already hit (filled). Returns the number that dispensed.
  function SpikeGmod.DispenserAttack(by, att, source, done)
    local D, n = SpikeGmod.DispenserCore, 0
    for _, e in ipairs(SpikeGmod.Dispensers()) do
      if not (done and done[e]) then
        local p = e:GetPos()
        if D.touches(att, {x = p.x, y = p.y, z = p.z}) then
          if done then done[e] = true end
          if SpikeGmod.DispenserHit(by, e, source) then n = n + 1 end
        end
      end
    end
    return n
  end
end
