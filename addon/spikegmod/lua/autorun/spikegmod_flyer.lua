-- Spike for Garry's Mod: the Sky Flyer (core/flyer.lua: sounds and model choice; the flight is core/movement.lua's
-- flyer block; glue in input_sv.lua, movement.lua, weapons/spike_flyer.lua; docs/flyer.md). Its own autorun file so the
-- main loader stays untouched; it runs after spikegmod_init.lua (autorun files load in name order).
local CORE = "spikegmod/core/flyer.lua"
if SERVER then AddCSLuaFile(CORE) end
SpikeGmod = SpikeGmod or {}
SpikeGmod.Flyer = include(CORE)
