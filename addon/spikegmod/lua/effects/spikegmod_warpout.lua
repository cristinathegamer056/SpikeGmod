-- [helper/victory-warp] The exit warp at a winner: the end of vanilla's stage clear (game mode 13, core/spawn_fx.lua
-- newExit; docs/victory.md). Made on each client by spikegmod/victory.lua when a winner's victory reaches its exit
-- (tick WARP_AT), from the networked start time, so every client runs it on the same ticks. Data:
--   origin    = the winner's feet where he is frozen (the effect centre is 128 PSX = 32 u above, EXE 0x80069C54)
--   magnitude = a 16-bit seed for the vanilla LCG (every client draws the same rings and sparks)
--   entity    = the winner (his own client hears the sounds 2-D, everyone else 3-D at him)
-- Its tick 0 = the exit counter t = 0 (victory tick FX_AT): list 0x112 at 0 and 4; rings, sphere, glow and sound 12
-- at 1; 40 sparks, the column ring and sound 10 at 7. Drawn like the spawn warp (GadgetDraw.Later, additive, unlit).
-- Spike's own stretch and hiding are spikegmod/victory.lua's (PrePlayerDraw), driven by the same start time.
local S = SpikeGmod and SpikeGmod.SpawnFxCore
local U = 0.25                      -- PSX -> GMod units (exporter scale)
local TICK = 1 / 30                 -- vanilla logic tick

function EFFECT:Init(data)
  S = S or (SpikeGmod and SpikeGmod.SpawnFxCore)
  local V = SpikeGmod and SpikeGmod.VictoryCore
  self.Origin = data:GetOrigin()
  self.Born = CurTime()
  if not (S and V) then return end
  self.Who = data:GetEntity()
  -- the clock: the winner's networked start + FX_AT ticks (a late Think does not shift it)
  local t0 = IsValid(self.Who) and self.Who.GetNWFloat and self.Who:GetNWFloat("SpikeVictoryStart", 0) or 0
  if t0 > 0 then self.Born = t0 + V.FX_AT * TICK end
  self.Centre = self.Origin + Vector(0, 0, V.CENTRE_UP * U)
  self.Sim = S.newExit(math.floor(data:GetMagnitude() or 0))
  self.NextSound = 0
  self.A = S.step(self.Sim)
  self.B = S.step(self.Sim)
  local big = Vector(300, 300, 320)
  self:SetRenderBoundsWS(self.Centre - big, self.Centre + big)
  SpikeGmod.WarpOutLast = {born = self.Born, seed = self.Sim.seed, ended = false, sounds = {}, sprites = 0,
                           who = IsValid(self.Who) and self.Who:EntIndex() or 0}   -- testplan step "victory"
  self.Debug = SpikeGmod.WarpOutLast
end

function EFFECT:PlaySounds(k)
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  local mine = IsValid(self.Who) and LocalPlayer and self.Who == LocalPlayer()
  while self.NextSound <= k and self.NextSound < S.EXIT_FX do
    for _, name in ipairs(S.exitSoundsAt(self.NextSound) or {}) do
      if SE and SE.Play then SE.Play(name, {pos = self.Centre, self2d = mine}) end
      if self.Debug then self.Debug.sounds[#self.Debug.sounds + 1] = name end
    end
    self.NextSound = self.NextSound + 1
  end
end

function EFFECT:Think()
  if not self.Sim then return false end
  local now = (CurTime() - self.Born) / TICK
  if now < 0 then return true end
  self:PlaySounds(math.floor(now))
  while self.B and now >= self.B.tick do
    self.A = self.B
    self.B = (not S.done(self.Sim)) and S.step(self.Sim) or nil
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
  if now < 0 then return end
  local s = S.blend(self.A, self.B, math.Clamp(now - self.A.tick, 0, 1))
  local D = SpikeGmod and SpikeGmod.FxDraw
  if D then D.DrawSnap(self.Centre, s) end
end

function EFFECT:Render()
  if not self.A then return end
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  if D and D.Later then D.Later(function() self:DrawFx() end) else self:DrawFx() end
end
