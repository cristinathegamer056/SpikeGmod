-- Spike for Garry's Mod: the Super Hoop (core/hoop.lua; glue in input_sv.lua, core/movement.lua hoop block,
-- weapons/spike_hoop.lua; docs/hoop.md). Its own autorun file so the main loader stays untouched; it runs after
-- spikegmod_init.lua (autorun files load in name order).
local CORE = "spikegmod/core/hoop.lua"
if SERVER then AddCSLuaFile(CORE) end
SpikeGmod = SpikeGmod or {}
SpikeGmod.Hoop = include(CORE)
