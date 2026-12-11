-- Spike for Garry's Mod: the RC Car (core/rccar.lua: the vanilla rules; the car: entities/spike_rccar_car.lua; the
-- remote: weapons/spike_rccar.lua; glue in input_sv.lua, input.lua, camera.lua, entities/spike_monkey.lua;
-- docs/rccar.md). Its own autorun file so the main loader stays untouched; it runs after spikegmod_init.lua (autorun
-- files load in name order).
local CORE = "spikegmod/core/rccar.lua"
if SERVER then AddCSLuaFile(CORE) end
SpikeGmod = SpikeGmod or {}
SpikeGmod.RCCar = include(CORE)
