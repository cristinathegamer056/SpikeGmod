-- Energy Chip (Ape Escape pickup, spikegmod/health.lua): +1 energy chip; 100 = 1-up. Base: spike_pickup.lua.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "spike_pickup"
ENT.PrintName = "Energy Chip"
ENT.Category = "Ape Escape"
ENT.Spawnable = true
ENT.PICKUP = "chip"
ENT.MODEL = "models/spikegmod/pickup_chip.mdl"
