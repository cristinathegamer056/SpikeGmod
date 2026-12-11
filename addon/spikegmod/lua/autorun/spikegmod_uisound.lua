-- Spike for Garry's Mod: Ape Escape menu sounds in our own menus (helper/uisounds; spikegmod/ui_sound.lua). Client only.
local F = "spikegmod/ui_sound.lua"
if SERVER then AddCSLuaFile(F) return end
SpikeGmod = SpikeGmod or {}
SpikeGmod.UISound = include(F)
