-- Vanilla death for Spike players (both realms). core/death.lua has the rules (EXE / GAME DATA, docs/death.md).
-- Server: no GMod ragdoll for a dying Spike (DoPlayerDeath: DMG_REMOVENORAGDOLL, so GMod's own DoPlayerDeath still
-- counts deaths and frags); instead a spike_corpse entity with his model, at the spot and facing where he died, plays
-- anim 34 then holds 35 (in water 73 -> 74). It is removed when he respawns (the respawn timing is health.lua's).
-- The player NW entity "SpikeCorpse" points at it: the camera (spikegmod/camera.lua) keeps the vanilla camera on it.
-- Client: the dead player himself is not drawn (the corpse is his body).
local Core = SpikeGmod.DeathCore or include("spikegmod/core/death.lua")
local M = {Core = Core}
M.CLASS = "spike_corpse"
M.NW = "SpikeCorpse"

local cvOn = CreateConVar and CreateConVar("spike_death_anim", "1", (FCVAR_ARCHIVE or 128) + (FCVAR_REPLICATED or 8192),
  "1 = a Spike player dies like in Ape Escape (falls on his back, no ragdoll, Spike's camera stays on him); 0 = GMod's ragdoll")
function M.On() return cvOn == nil or cvOn:GetBool() end

local function isSpike(ply)
  return IsValid(ply) and ply:IsPlayer() and SpikeGmod.IsSpike ~= nil and SpikeGmod.IsSpike(ply)
end
function M.Managed(ply) return M.On() and isSpike(ply) end

-- The corpse of a (dead) player, or nil.
function M.Corpse(ply)
  if not IsValid(ply) then return nil end
  local c = ply:GetNWEntity(M.NW, NULL)
  if IsValid(c) then return c end
  return nil
end

if SERVER then
  function M.Remove(ply)
    local c = ply.SpikeCorpseEnt
    ply.SpikeCorpseEnt = nil
    if IsValid(c) then c:Remove() end
    if ply.SetNWEntity then ply:SetNWEntity(M.NW, NULL) end
  end

  local function facingYaw(ply)
    local mv = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw and SpikeGmod.Movement.FacingYaw(ply)
    if mv then return mv end
    return ply:EyeAngles().y               -- spike_move 0: the yaw he was drawn with (camera.lua facing fallback)
  end

  local function inWater(ply)
    local Mv = SpikeGmod.Movement
    if Mv and Mv.WaterFeetDepth then return Mv.WaterFeetDepth(ply:GetPos()) > 0 end
    return ply:WaterLevel() >= 1
  end

  -- Creates the corpse for ply (called while he is dying: his position, facing and model are still his).
  function M.Spawn(ply)
    M.Remove(ply)
    local c = ents.Create(M.CLASS)
    if not IsValid(c) then return nil end
    local water = inWater(ply)
    c.SpikeModel = ply:GetModel()
    c.set = Core.pick(water)
    c.inWater = water
    c.vz = math.min(ply:GetVelocity().z, 0)
    c:SetPos(ply:GetPos())
    c:SetAngles(Angle(0, facingYaw(ply), 0))
    c:Spawn()
    c:SetSkin(ply:GetSkin())
    for i = 0, (ply:GetNumBodyGroups() or 1) - 1 do c:SetBodygroup(i, ply:GetBodygroup(i)) end
    c:SetSpikeOwner(ply)
    ply.SpikeCorpseEnt = c
    ply:SetNWEntity(M.NW, c)
    return c
  end

  hook.Add("DoPlayerDeath", "spikegmod_death", function(ply, attacker, dmg)
    if not M.Managed(ply) or not dmg then return end
    -- GMod's DoPlayerDeath skips ply:CreateRagdoll() for this flag and still does the deaths / frags
    dmg:SetDamageType(bit.bor(dmg:GetDamageType(), DMG_REMOVENORAGDOLL))
    M.Spawn(ply)
  end)

  hook.Add("PlayerDeath", "spikegmod_death", function(ply)
    if not M.Managed(ply) then return end
    -- belt and braces: a ragdoll made anyway (another addon's DoPlayerDeath) goes
    local rag = ply.GetRagdollEntity and ply:GetRagdollEntity()
    if IsValid(rag) then rag:Remove() end
    if not IsValid(ply.SpikeCorpseEnt) then M.Spawn(ply) end
  end)

  hook.Add("PlayerSpawn", "spikegmod_death", function(ply) M.Remove(ply) end)
  hook.Add("PlayerDisconnected", "spikegmod_death", function(ply) M.Remove(ply) end)

  function M.Debug(ply)
    local c = IsValid(ply) and ply.SpikeCorpseEnt
    if not IsValid(c) then return {corpse = false} end
    local p = c:GetPos()
    return {corpse = true, id = c:EntIndex(), seq = c:GetSequenceName(c:GetSequence()), cycle = c:GetCycle(),
            pos = {p.x, p.y, p.z}, yaw = c:GetAngles().y, model = c:GetModel(), water = c.inWater == true}
  end
  return M
end

-- ============================================================================================ client
-- The dead player entity is not drawn: the corpse is his body (GMod would draw nothing for a dead player with a
-- ragdoll; with Spike's camera on, ShouldDrawLocalPlayer is true).
hook.Add("PrePlayerDraw", "spikegmod_death_hide", function(ply)
  if not ply:Alive() and M.Managed(ply) then return true end
end)

return M
