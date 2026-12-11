-- [helper/spawnfx] Spike's level-entry warp effect (core/spawn_fx.lua; research/NOTES.md "Level-entry warp").
-- NOT VANILLA as used: vanilla plays it once at a stage start; the port plays it on every spawn of a Spike-type player
-- (spikegmod/spawn_fx.lua, ConVar spike_spawn_fx). Dispatched by the server (util.Effect):
--   origin    = the player's feet where he is held (the effect centre is 128 PSX = 32 u above, EXE 0x80069C54)
--   magnitude = a 16-bit seed for the vanilla LCG (every client draws the same bolts / rings / sparks)
--   entity    = the player (his own client hears the sounds 2-D, everyone else 3-D at the centre)
-- Drawn in the translucent pass (GadgetDraw.Later), additive, unlit, no shadow (meshes). Spike's own hiding and
-- stretching is spikegmod/spawn_fx.lua (PrePlayerDraw), driven by the networked start time, not by this effect.
local C = SpikeGmod and SpikeGmod.SpawnFxCore
local U = 0.25                      -- PSX -> GMod units (exporter scale)
local TICK = 1 / 30                 -- vanilla logic tick

function EFFECT:Init(data)
  C = C or (SpikeGmod and SpikeGmod.SpawnFxCore)
  self.Origin = data:GetOrigin()
  self.Born = CurTime()
  if not C then return end
  self.Centre = self.Origin + Vector(0, 0, C.CENTRE_UP * U)
  self.Who = data:GetEntity()
  self.Sim = C.new(math.floor(data:GetMagnitude() or 0))
  self.NextSound = 0
  self.A = C.step(self.Sim)
  self.B = C.step(self.Sim)
  local big = Vector(300, 300, 320)
  self:SetRenderBoundsWS(self.Centre - big, self.Centre + big)
  -- the last warp, for tools/gmod_testplan.py step "spawnfx" (read only)
  SpikeGmod.SpawnFxLast = {born = self.Born, seed = self.Sim.seed, ended = false, sounds = {}, bolts = 0,
                           who = IsValid(self.Who) and self.Who:EntIndex() or 0}
  self.Debug = SpikeGmod.SpawnFxLast
end

-- Sounds of every tick up to k (EXE PlaySe, 2-D): 2-D for the warping player, 3-D at the centre for the others.
function EFFECT:PlaySounds(k)
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  local mine = IsValid(self.Who) and LocalPlayer and self.Who == LocalPlayer()
  while self.NextSound <= k and self.NextSound < C.TICKS do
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
  self:PlaySounds(math.floor(now))
  while self.B and now >= self.B.tick do
    self.A = self.B
    self.B = (not C.done(self.Sim)) and C.step(self.Sim) or nil
  end
  if self.Debug then
    self.Debug.tick = self.A and self.A.tick
    if self.A and #self.A.bolts > self.Debug.bolts then self.Debug.bolts = #self.A.bolts end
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
