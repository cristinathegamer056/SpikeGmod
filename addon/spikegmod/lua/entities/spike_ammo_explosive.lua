-- Explosive Slingback Ammo (Ape Escape pickup kind 6): +1 explosive slingback shot, up to 9 (vanilla Pickup(6) EXE 0x80078A18 ->
-- counter 0x800F51C1; input_sv.lua IN.AddSlingAmmo). Model: entry 8 block 0x8E18 item 18 (builder/pickups.py; EXE draw
-- switch 0x80084454). Sound 122 (pickup_generic), as Spike's own 2-D sound. Base: spike_pickup.lua.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "spike_pickup"
ENT.PrintName = "Explosive Slingback Ammo"
ENT.Category = "Ape Escape"
ENT.Spawnable = true
ENT.AMMO = 1
ENT.MODEL = "models/spikegmod/pickup_ammo_explosive.mdl"
ENT.SPAWN_GIVES = true   -- spawn menu click: straight to Spike (spike_pickup.lua SpawnFunction)

-- +1 shot, the pickup sound and the hook (touch or spawn menu). Static method: self may be the entity table.
function ENT:GiveTo(ply)
  local IN = SpikeGmod.InputSV
  if SERVER and IN and IN.AddSlingAmmo then
    IN.AddSlingAmmo(ply, self.AMMO, 1)
    if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.SendSounds then
      SpikeGmod.SoundEvents.SendSounds(ply, ply:GetPos(), {"pickup_generic"}, ply)
    end
    hook.Run("SpikeAmmoPickup", ply, self.AMMO)
  end
end

if SERVER then
  -- Vanilla takes the pickup even when the counter is full (the counter just stays at its cap). Only Spike players
  -- take it (CHOICE, as the other pickups).
  function ENT:StartTouch(ent)
    if self.Taken or not IsValid(ent) or not ent:IsPlayer() or not SpikeGmod.IsSpike(ent) or not ent:Alive() then return end
    local IN = SpikeGmod.InputSV
    if not IN or not IN.AddSlingAmmo then return end
    self:GiveTo(ent)
    self.Taken = true
    self:Remove()
  end
end
