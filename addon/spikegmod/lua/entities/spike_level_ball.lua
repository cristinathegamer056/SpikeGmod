-- Stadium Attack's swinging spike ball (docs/stadium.md "Spike balls"): the post + chain + ball model the builder
-- compiles from the player's disc (builder/levels/actors.py), placed by autorun/spikegmod_levels.lua on the map only.
-- The swing is the model's own 100-frame animation; every client poses it from the shared clock (GetGlobal2Float
-- "SpikeBallT0", CurTime is synced), so all players see the same frame. The server tests the hits from the same
-- clock (levels/spikeballs.lua), so what hurts is what is drawn. Not solid (vanilla: an attack sphere only, no body
-- to stand on; the post's kind-4 body r 100 h 128 pushes Spike out: GUESS not ported, see docs).
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Spike ball (Stadium Attack)"
ENT.Spawnable = false
ENT.AutomaticFrameAdvance = false
ENT.RenderGroup = RENDERGROUP_OPAQUE

function ENT:SetupDataTables()
  self:NetworkVar("Int", 0, "BallIndex")     -- index in the level data's spikeballs list
end

function ENT:Initialize()
  if SERVER then
    self:SetSolid(SOLID_NONE)
    self:SetMoveType(MOVETYPE_NONE)
  end
  self:DrawShadow(false)
end

-- frame (fractional) of this ball now; nil without level data
function ENT:BallFrame()
  local B, data = SpikeGmod and SpikeGmod.SpikeBalls, SpikeGmod and SpikeGmod.LevelData
  local ball = data and data.spikeballs and data.spikeballs[self:GetBallIndex()]
  if not (B and ball) then return nil end
  local t0 = GetGlobal2Float("SpikeBallT0", 0)
  return B.frameF(ball, (CurTime() - t0) * 30)
end

if CLIENT then
  function ENT:Draw()
    local f = self:BallFrame()
    if f then
      if self:GetSequence() ~= self:LookupSequence("spin") then self:ResetSequence("spin") end
      self:SetCycle(f / 100)   -- the sequence holds 101 frames (frame 0 again at the end): cycle 1 = 100 ticks
      self:SetPlaybackRate(0)
      self:InvalidateBoneCache()
    end
    self:DrawModel()
  end
end
