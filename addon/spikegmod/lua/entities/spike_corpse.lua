-- A dead Spike (vanilla death, spikegmod/death.lua): his own model at the spot and facing where he died, playing
-- anim 34 then holding 35 (in water 73 -> 74). Replaces GMod's ragdoll for Spike players; removed at the respawn.
-- Server-side and networked so every player sees the same body; the eyes (spikegmod/eyes.lua) read it as HP 0.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Spike (dead)"
ENT.Spawnable = false
ENT.AutomaticFrameAdvance = true
ENT.RenderGroup = RENDERGROUP_OPAQUE
ENT.SpikeCorpse = true                -- spikegmod/eyes.lua: a dead Spike (HP 0, half-closed eyes)

local Core = (SpikeGmod and SpikeGmod.DeathCore) or include("spikegmod/core/death.lua")

function ENT:SetupDataTables()
  self:NetworkVar("Entity", 0, "SpikeOwner")
end

function ENT:Initialize()
  if self.SpikeModel then self:SetModel(self.SpikeModel) end
  if SERVER then
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    -- helper/shadow: the vanilla blob shadow (spikegmod/shadow.lua) replaces GMod's; GMod's only when switched off
    local sh = SpikeGmod and SpikeGmod.Shadow
    self:DrawShadow(not (sh and sh.On()))
    self.set = self.set or Core.LAND
    self.born = CurTime()
    self.vz = self.vz or 0
    self:Play(self.set.anim)
  end
end

if SERVER then
  function ENT:Play(name)
    local id = self:LookupSequence(name)
    if not id or id < 0 then return false end
    self:ResetSequence(id)
    self:SetCycle(0)
    self:SetPlaybackRate(1)
    self.seqName = name
    return true
  end

  -- Ground height under the corpse, or nil (world brushes only, like the camera; GUESS).
  function ENT:FloorZ()
    local p = self:GetPos()
    local tr = util.TraceLine({start = p + Vector(0, 0, 1), endpos = p - Vector(0, 0, 4096),
                               mask = MASK_PLAYERSOLID_BRUSHONLY})
    if not tr.Hit or tr.StartSolid then return nil end
    return tr.HitPos.z
  end

  function ENT:Think()
    local now = CurTime()
    local dt = now - (self.lastThink or now)
    self.lastThink = now
    if not self.landed and not self.inWater and dt > 0 then
      local p = self:GetPos()
      local g = GetConVar("sv_gravity") and GetConVar("sv_gravity"):GetFloat() or 600
      local z, vz, landed = Core.fall(p.z, self.vz, dt, g, self:FloorZ())
      self.vz, self.landed = vz, landed
      if z ~= p.z then self:SetPos(Vector(p.x, p.y, z)) end
    end
    local want = Core.at(self.set, now - self.born)
    if want ~= self.seqName then self:Play(want) end
    self:NextThink(now)
    return true
  end
end
