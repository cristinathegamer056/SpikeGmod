-- [helper/victory] The stage-clear effect at one winner (core/victory.lua; docs/victory.md). Made on each client by
-- spikegmod/victory.lua when the server's victory message arrives (not util.Effect from the server: every client gets
-- it wherever the winner is). Data:
--   origin    = the winner's feet when the victory started (the sparkle centre is 128 PSX = 32 u above his feet at
--               the sparkle tick, EXE 0x80069C54; he is held still by then)
--   magnitude = a 16-bit seed for the vanilla LCG (every client draws the same sparks)
--   entity    = the winner (his own client hears the sounds 2-D, everyone else 3-D at him)
-- Tick 0: sounds 9 + 10 (EXE 0x8004BC38). Ticks 20, 25 .. 100 ([helper/victorysparkle]): the pose's bursts, list
-- 0x103 (twinkling gold stars, gold streaks, a soft glow) round a point circling him. Tick 22 (after the particle
-- update; drawn from 24): effect list 0x119 (gold, blue, pink sparks and puffs). The effect ends when the last burst has faded (~tick 130, during the warp-out). Drawn in
-- the translucent pass (GadgetDraw.Later), additive, unlit, no shadow (spikegmod/fx_draw.lua).
local C = SpikeGmod and SpikeGmod.VictoryCore
local U = 0.25                      -- PSX -> GMod units (exporter scale)
local TICK = 1 / 30                 -- vanilla logic tick

function EFFECT:Init(data)
  C = C or (SpikeGmod and SpikeGmod.VictoryCore)
  self.Origin = data:GetOrigin()
  self.Born = CurTime()
  if not C then return end
  self.Who = data:GetEntity()
  self.Centre = self.Origin + Vector(0, 0, C.CENTRE_UP * U)
  self.Sim = C.new(math.floor(data:GetMagnitude() or 0))
  self.NextSound = 0
  self.A = C.step(self.Sim)
  self.B = C.step(self.Sim)
  local big = Vector(200, 200, 220)
  self:SetRenderBoundsWS(self.Centre - big, self.Centre + big)
  SpikeGmod.VictoryFxLast = {born = self.Born, seed = self.Sim.seed, ended = false, sounds = {}, sprites = 0,
                             who = IsValid(self.Who) and self.Who:EntIndex() or 0}   -- testplan step "victory"
  self.Debug = SpikeGmod.VictoryFxLast
end

-- The sparkle centre follows the winner until the pose (he can still move for 20 ticks, vanilla; from tick 20 he is
-- held still, so the bursts and list 0x119 all spawn round one centre: CHOICE, vanilla uses his position each burst).
function EFFECT:Follow()
  if IsValid(self.Who) and self.Who.GetPos then self.Centre = self.Who:GetPos() + Vector(0, 0, C.CENTRE_UP * U) end
end

function EFFECT:PlaySounds(k)
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  local mine = IsValid(self.Who) and LocalPlayer and self.Who == LocalPlayer()
  while self.NextSound <= k and self.NextSound <= C.SPARKLE_AT do
    for _, name in ipairs(C.soundsAt(self.NextSound) or {}) do
      if SE and SE.Play then SE.Play(name, {pos = self.Centre, self2d = mine}) end
      if self.Debug then self.Debug.sounds[#self.Debug.sounds + 1] = name end
    end
    self.NextSound = self.NextSound + 1
  end
end

function EFFECT:Think()
  if not self.Sim then return false end
  local now = (CurTime() - self.Born) / TICK
  if now < C.ANIM_AT then self:Follow() end
  self:PlaySounds(math.floor(now))
  while self.B and now >= self.B.tick do
    self.A = self.B
    self.B = (not C.done(self.Sim)) and C.step(self.Sim) or nil
  end
  if self.Debug then
    self.Debug.tick = self.A and self.A.tick
    if self.A and #self.A.sprites > self.Debug.sprites then self.Debug.sprites = #self.A.sprites end
  end
  if not self.B and (not self.A or now >= self.A.tick + 1) then
    if self.Debug then self.Debug.ended = true end
    return false
  end
  return true
end

function EFFECT:DrawFx()
  if not self.A then return end
  local now = (CurTime() - self.Born) / TICK
  local s = C.blend(self.A, self.B, math.Clamp(now - self.A.tick, 0, 1))
  local D = SpikeGmod and SpikeGmod.FxDraw
  if D then D.DrawSnap(self.Centre, s) end
end

function EFFECT:Render()
  if not self.A then return end
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  if D and D.Later then D.Later(function() self:DrawFx() end) else self:DrawFx() end
end
