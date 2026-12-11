-- Spike for Garry's Mod: pad vibration (spikegmod/rumble.lua). Its own autorun file so the main loader stays
-- untouched; it runs after spikegmod_init.lua (autorun files load in name order) and only reads SpikeGmod lazily.
if SERVER then
  AddCSLuaFile("spikegmod/core/rumble.lua")
  AddCSLuaFile("spikegmod/rumble.lua")
end
SpikeGmod = SpikeGmod or {}
SpikeGmod.Rumble = include("spikegmod/rumble.lua")
