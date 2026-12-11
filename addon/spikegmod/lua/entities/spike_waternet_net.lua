-- [helper/sounds2] The flying Water Net (vanilla 0x8007C6CC draws entry 8 block 0 item 13 at the net, scaled by W+6 /
-- 0x1000 and faded after t = 10; docs/waternet.md). Moved and tested by the server (spikegmod/waternet.lua); this
-- entity only carries the position, angles, t and scale to every client. Model: builder/gadgetmodels.py WATERNET
-- (waternet_shot.mdl, from the player's own disc); without it nothing is drawn.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Water Net"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_OPAQUE
ENT.MODEL = "models/spikegmod/waternet_shot.mdl"

function ENT:SetupDataTables()
  self:NetworkVar("Int", 0, "T")
  self:NetworkVar("Float", 0, "Scale")
end

function ENT:Initialize()
  self:DrawShadow(false)
  if SERVER then
    if file.Exists(self.MODEL, "GAME") then self:SetModel(self.MODEL) else self:SetModel("models/hunter/plates/plate.mdl") end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    self:SetNotSolid(true)
  else
    self:SetRenderBounds(Vector(-80, -80, -80), Vector(80, 80, 80))   -- the bowl grows to ~5x (14 u x 5)
  end
end

if SERVER then return end

function ENT:Draw()
  if self:GetModel() ~= self.MODEL then return end
  local W = SpikeGmod.WaterNetCore
  local t = self:GetT()
  local s = self:GetScale()
  if s <= 0 then s = 0x600 / 4096 end
  local m = Matrix()
  m:Scale(Vector(s, s, s))
  self:EnableMatrix("RenderMultiply", m)
  -- vanilla colour 255 - 51 (t - 10) after t = 10 (0x80015D58(2, c, c, c); GUESS: a colour multiply)
  local c = W and W.colour(t) / 255 or 1
  render.SetColorModulation(c, c, c)
  self:DrawModel()
  render.SetColorModulation(1, 1, 1)
end
