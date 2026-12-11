-- [helper/catchfx] The Time Net capture effect, vanilla (core/catch_fx.lua; research/NOTES.md "Capture effect").
-- Dispatched by the server (util.Effect reaches every client near the catch):
--   origin    = the caught thing's feet (the effect centre is 64 PSX = 16 u above, EXE 0x8006C6B8)
--   magnitude = a 16-bit seed for the vanilla LCG (every client draws the same rings / sparks)
--   entity    = the caught monkey; flags bit 1 = draw its capture copy (vanilla object 0x800F50B0): a clientside
--               model playing "idle" for 38 ticks that squashes, stretches and spins over the last 8, then is gone.
-- The NextBot itself is removed by the server at once (ENT:Catch): the copy never keeps a monkey alive.
-- Drawn in the translucent pass (GadgetDraw.Later), additive, unlit, no shadow (meshes, not models; the copy has its
-- shadow off: CHOICE).
local F = SpikeGmod and SpikeGmod.CatchFx
local U = 0.25                      -- PSX -> GMod units (exporter scale)
local TICK = 1 / 30                 -- vanilla logic tick
local FLAG_COPY = 1

-- [helper/spawnfx] the drawers live in spikegmod/fx_draw.lua (shared with the level-entry warp).
local D = SpikeGmod and SpikeGmod.FxDraw

-- ---------------------------------------------------------------- the monkey's capture copy
local function makeCopy(ent)
  if not IsValid(ent) then return nil end
  local mdl = ent:GetModel()
  if not mdl or mdl == "" then return nil end
  local c = ClientsideModel(mdl, RENDERGROUP_OPAQUE)
  if not IsValid(c) then return nil end
  c:SetPos(ent:GetPos())
  c:SetAngles(ent:GetAngles())
  c:SetSkin(ent:GetSkin() or 0)
  for _, bg in ipairs(ent:GetBodyGroups() or {}) do c:SetBodygroup(bg.id, ent:GetBodygroup(bg.id)) end
  for i = 0, #(ent:GetMaterials() or {}) - 1 do
    local sm = ent:GetSubMaterial(i)
    if sm and sm ~= "" then c:SetSubMaterial(i, sm) end
  end
  c:SetColor(ent:GetColor())
  c:DrawShadow(false)
  local seq = c:LookupSequence("idle")     -- vanilla: logical anim 0 (EXE 0x8007BEE0: +0x5E = 0), looped
  if seq and seq >= 0 then c:ResetSequence(seq); c:SetCycle(0) end
  c.SpikeCatchYaw = ent:GetAngles().y
  ent:SetNoDraw(true)                     -- the NextBot is already being removed: only the copy shows
  return c
end

local function removeCopy(self)
  if IsValid(self.Copy) then self.Copy:Remove() end
  self.Copy = nil
end

function EFFECT:Init(data)
  F = F or (SpikeGmod and SpikeGmod.CatchFx)
  self.Origin = data:GetOrigin()
  self.Born = CurTime()
  if not F then return end
  self.Centre = self.Origin + Vector(0, 0, F.CENTRE_UP * U)
  self.Sim = F.new(math.floor(data:GetMagnitude() or 0))
  self.A = F.step(self.Sim)
  self.B = F.step(self.Sim)
  local big = Vector(300, 300, 320)
  self:SetRenderBoundsWS(self.Centre - big, self.Centre + big)
  if bit.band(data:GetFlags() or 0, FLAG_COPY) ~= 0 then
    local ok, c = pcall(makeCopy, data:GetEntity())
    if ok and IsValid(c) then
      self.Copy = c
      timer.Simple(F.TICKS * TICK + 1, function() if IsValid(c) then c:Remove() end end)   -- safety net
    end
  end
  -- the last capture, for tools/gmod_testplan.py step "catchfx" (read only)
  SpikeGmod.CatchFxLast = {born = self.Born, seed = self.Sim.seed, copy = IsValid(self.Copy), ended = false}
  self.Debug = SpikeGmod.CatchFxLast
end

function EFFECT:Think()
  if not self.Sim then removeCopy(self); return false end
  local now = (CurTime() - self.Born) / TICK
  while self.B and now >= self.B.tick do
    self.A = self.B
    self.B = (not F.done(self.Sim)) and F.step(self.Sim) or nil
  end
  -- the copy: idle loop; the last 8 ticks squash (c/9, c/9, 2 - c/9) and turn 2c/9 (EXE 0x8007C02C)
  local m = F.monkey(math.floor(now))
  if not m then removeCopy(self)
  elseif IsValid(self.Copy) then
    local c = self.Copy
    local dur = c:SequenceDuration(c:GetSequence())
    if dur and dur > 0 then c:SetCycle(((CurTime() - self.Born) / dur) % 1) end
    if m.sxz ~= 1 or m.sy ~= 1 then
      local mx = Matrix()
      mx:Scale(Vector(m.sxz, m.sxz, m.sy))
      c:EnableMatrix("RenderMultiply", mx)
      c:SetAngles(Angle(0, c.SpikeCatchYaw + m.turn * 360, 0))   -- turn direction: GUESS
    end
  end
  if self.Debug then
    self.Debug.tick, self.Debug.copyAlive = self.A and self.A.tick, IsValid(self.Copy)
    if m and m.sxz ~= 1 then self.Debug.squashed = true end
  end
  if not self.B and (not self.A or now >= self.A.tick + 1) then
    removeCopy(self)
    if self.Debug then self.Debug.ended, self.Debug.copyAlive = true, false end
    return false
  end
  return true
end

function EFFECT:DrawFx()
  if not self.A then return end
  local now = (CurTime() - self.Born) / TICK
  local s = F.blend(self.A, self.B, math.Clamp(now - self.A.tick, 0, 1))
  D = D or (SpikeGmod and SpikeGmod.FxDraw)
  if D then D.DrawSnap(self.Centre, s) end
end

function EFFECT:Render()
  if not self.A then return end
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  if D and D.Later then D.Later(function() self:DrawFx() end) else self:DrawFx() end
end
