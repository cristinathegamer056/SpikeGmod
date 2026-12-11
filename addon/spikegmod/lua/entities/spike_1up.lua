-- 1-Up (Ape Escape pickup, spikegmod/health.lua): +1 life. Base: spike_pickup.lua.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "spike_pickup"
ENT.PrintName = "1-Up"
ENT.Category = "Ape Escape"
ENT.Spawnable = true
ENT.PICKUP = "life"
ENT.MODEL = "models/spikegmod/pickup_life.mdl"
