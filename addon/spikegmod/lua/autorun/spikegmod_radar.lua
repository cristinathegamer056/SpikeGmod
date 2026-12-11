-- Spike for Garry's Mod: the Monkey Radar (core/radar.lua; glue in input_sv.lua, camera.lua, weapons/spike_radar.lua;
-- docs/radar.md). Its own autorun file so the main loader stays untouched; it runs after spikegmod_init.lua (autorun
-- files load in name order). The radar's 2-D data (sprite atlas, monkey records) is written by the builder
-- (builder/radar.py) from the player's disc: radar_data.lua is absent without a build.
local CORE = "spikegmod/core/radar.lua"
local DATA = "spikegmod/radar_data.lua"
if SERVER then
  AddCSLuaFile(CORE)
  if file.Exists(DATA, "LUA") then AddCSLuaFile(DATA) end
end
SpikeGmod = SpikeGmod or {}
SpikeGmod.Radar = include(CORE)
if CLIENT then SpikeGmod.RadarData = file.Exists(DATA, "LUA") and include(DATA) or nil end
