-- helper/moves2: a hand-over-hand bar for the sandbox. Vanilla bars are level collision prims (EXE 0x80076E80 /
-- 0x80066E8C: a segment Spike hangs under, Spike mode 6 = 0x800681E4); GMod maps have none, so this entity is the bar
-- (CHOICE). The model is GMod's own PHX block (not Ape Escape content, no vanilla bar model exists as an object);
-- the bar line = the block's long axis through its centre. Spawned frozen, 128 u above the aimed point (CHOICE:
-- reachable with a held jump, apex 95.5 u, and the hang origin 64 u under the line). Rules: spikegmod/moves2.lua.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Hand-over-hand bar"
ENT.Category = "Ape Escape"
ENT.Spawnable = true
ENT.AdminOnly = false
ENT.MODEL = "models/hunter/blocks/cube025x4x025.mdl"   -- GMod base content (PHX), 12 x 190 x 12 u
ENT.HEIGHT = 128                                       -- CHOICE

function ENT:SpawnFunction(ply, tr, cls)
  if not tr.Hit then return end
  local e = ents.Create(cls)
  e:SetPos(tr.HitPos + Vector(0, 0, self.HEIGHT))
  local yaw = IsValid(ply) and ply:EyeAngles().y or 0
  e:SetAngles(Angle(0, yaw, 0))                        -- the bar runs left-right in front of the spawner
  e:Spawn()
  e:Activate()
  return e
end

function ENT:Initialize()
  self:SetModel(self.MODEL)
  if SERVER then
    self:PhysicsInit(SOLID_VPHYSICS)
    self:SetMoveType(MOVETYPE_VPHYSICS)
    self:SetSolid(SOLID_VPHYSICS)
    local phys = self:GetPhysicsObject()
    if IsValid(phys) then phys:EnableMotion(false) end
  end
end

-- World-space ends of the bar line (long local axis through the box centre).
function ENT:GetBarEnds()
  local mins, maxs = self:OBBMins(), self:OBBMaxs()
  local c = (mins + maxs) * 0.5
  local ax = "y"
  if maxs.x - mins.x > maxs.y - mins.y then ax = "x" end
  local a, b = Vector(c.x, c.y, c.z), Vector(c.x, c.y, c.z)
  a[ax], b[ax] = mins[ax], maxs[ax]
  return self:LocalToWorld(a), self:LocalToWorld(b)
end
