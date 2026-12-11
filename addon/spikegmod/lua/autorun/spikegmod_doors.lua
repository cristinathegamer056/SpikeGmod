-- Spike for Garry's Mod: doors open by themselves for Spike (spikegmod/doors.lua). Server only, own autorun file.
if not SERVER then return end
SpikeGmod = SpikeGmod or {}
SpikeGmod.DoorsCore = include("spikegmod/core/doors.lua")
SpikeGmod.Doors = include("spikegmod/doors.lua")
