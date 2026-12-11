-- Spike for Garry's Mod: the Magic Punch (core/punch.lua: the vanilla machine, extension and hit bodies; glue in
-- input_sv.lua, core/movement.lua, core/anim_state.lua, weapons/spike_punch.lua; docs/punch.md). Its own autorun file so
-- the main loader stays untouched; it runs after spikegmod_init.lua (autorun files load in name order).
local CORE = "spikegmod/core/punch.lua"
if SERVER then AddCSLuaFile(CORE) end
SpikeGmod = SpikeGmod or {}
SpikeGmod.Punch = include(CORE)
