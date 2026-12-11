-- A monkey's shot: machine-gun / blaster bullet, homing missile, thrown rock, banana peel or bomb. The flight rules are
-- SpikeGmod.MonkeyAttack.shot_tick (vanilla kinds 1 / 2 / 6 / 7 / 5 / 10, EXE 0x80059FA4), run at the game's 30 ticks
-- per second. Models: builder/monkeyattack.py (from the player's own disc, entry 8 block 0x8E18); without them the
-- shot is drawn as a sprite. Spawned by spike_monkey (ENT:Fire), not from the menu.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Monkey shot"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH

local TICK = 1 / 30

function ENT:SetupDataTables()
  self:NetworkVar("String", 0, "Kind")
  self:NetworkVar("Int", 0, "Frame")      -- banana peel spin frame 0-7
  self:NetworkVar("Bool", 0, "Blink")     -- banana peel in its last 30 ticks (blinks, EXE 0x8005A1F0)
end

local function hasFile(p) return p and file.Exists(p, "GAME") end

function ENT:Initialize()
  self:DrawShadow(false)
  if SERVER then
    local A = SpikeGmod.MonkeyAttack
    local path = A.MODELS[(A.SHOTS[self:GetKind()] or {}).model or ""]
    if hasFile(path) then self:SetModel(path) else self:SetModel("models/hunter/plates/plate.mdl") end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    self.nextTick = CurTime()
  end
end

if SERVER then
  -- s: MonkeyAttack.new_shot(...) state; owner: the monkey; target: the player it was aimed at.
  function SpikeGmod.SpawnMonkeyShot(kind, origin, vel, owner, target)
    local e = ents.Create("spike_attack_shot")
    if not IsValid(e) then return end
    e:SetKind(kind)
    e:SetPos(Vector(origin.x, origin.y, origin.z))
    e:SetOwner(owner)
    e.Monkey, e.Target = owner, target
    e.shot = SpikeGmod.MonkeyAttack.new_shot(kind, origin, vel)
    e.shot.rand = math.random
    e:Spawn()
    if vel.x ~= 0 or vel.y ~= 0 then e:SetAngles(Vector(vel.x, vel.y, vel.z):Angle()) end
    return e
  end

  local function groundZ(self)
    return function(p)
      local tr = util.TraceLine({start = Vector(p.x, p.y, p.z + 16), endpos = Vector(p.x, p.y, p.z - 4096),
                                 mask = MASK_SOLID_BRUSHONLY})
      return tr.Hit and tr.HitPos.z or nil
    end
  end

  local function vecT(v) return {x = v.x, y = v.y, z = v.z} end
  -- [helper/hitshape] a player as a shot target: feet + movement class for Spike (vanilla body and postures), the AABB
  -- cylinder for other models (catch.lua SpikeGmod.HitTarget, CHOICE)
  local function tgtOf(ply)
    if SpikeGmod.HitTarget then return SpikeGmod.HitTarget(ply) end
    return vecT(ply:GetPos())
  end

  -- Other players in the shot's body (the brain aims at one player; every player can be hit: CHOICE).
  local function othersHit(self, s)
    local A = SpikeGmod.MonkeyAttack
    for _, ply in ipairs(player.GetAll()) do
      if ply ~= self.Target and ply:Alive() and A.hits(s, tgtOf(ply)) then return ply end
    end
  end

  -- [helper/rcblast] An RC car in the shot's body (vanilla: every monkey shot body is a kind-6 attack, EXE 0x80059AE4,
  -- and kind 6 reaches the car's body, 0x80078088; the car's flat body test, core/rccar.lua touches). GUESS: the
  -- missile's / rock's body counts all the time (vanilla makes it only near Spike).
  local function carHit(self, s, radius)
    local RC = SpikeGmod.RCCar
    if not RC or not SpikeGmod.RCCars then return nil end
    local spec = SpikeGmod.MonkeyAttack.SHOTS[s.kind]
    local att = {x = s.pos.x, y = s.pos.y, z = s.pos.z + (spec.up or 0), r = radius or spec.radius}
    for _, car in ipairs(SpikeGmod.RCCars()) do
      local p = car:GetPos()
      if RC.touches(att, {x = p.x, y = p.y, z = p.z}) then return car end
    end
  end

  function ENT:Think()
    local A, s = SpikeGmod.MonkeyAttack, self.shot
    if not s then self:Remove() return end
    local target = IsValid(self.Target) and self.Target:Alive() and self.Target or nil
    local ground = groundZ(self)
    while CurTime() >= self.nextTick and not s.dead do
      self.nextTick = self.nextTick + TICK
      local spike = target and tgtOf(target)          -- helper/hitshape: feet + posture / body
      local vel = target and vecT(target:GetVelocity() * TICK)
      for _, e in ipairs(A.shot_tick(s, spike, vel, ground)) do self:OnShotEvent(e, target) end
      local spec = A.SHOTS[s.kind]
      if not s.hit and spec.damage > 0 then
        local other = othersHit(self, s) or carHit(self, s)             -- helper/rcblast: cars too
        if other then s.hit = true; self:OnShotEvent("hit", other) end
      end
    end
    self:SetPos(Vector(s.pos.x, s.pos.y, s.pos.z))
    if s.vel.x ~= 0 or s.vel.y ~= 0 or s.vel.z ~= 0 then
      if s.kind ~= "banana" then self:SetAngles(Vector(s.vel.x, s.vel.y, s.vel.z):Angle()) end
    end
    if s.kind == "banana" then
      self:SetFrame(s.frame)
      self:SetBlink(s.landed and s.t >= 60 and not s.flying)
    end
    if s.dead then self:Remove() return end
    self:NextThink(CurTime())
    return true
  end

  function ENT:OnShotEvent(e, ply)
    local A, s = SpikeGmod.MonkeyAttack, self.shot
    local pos = Vector(s.pos.x, s.pos.y, s.pos.z)
    if e == "hit" and IsValid(ply) then
      SpikeGmod.MonkeyHurt(ply, self.Monkey, self, s.kind, pos)
      local snd = A.END_SOUNDS[s.kind]
      if snd and snd.hit then SpikeGmod.MonkeySound(self, pos, snd.hit) end
      if s.kind == "bullet" or s.kind == "bullet2" then s.dead = true end
    elseif e == "trip" and IsValid(ply) then
      SpikeGmod.MonkeyTrip(ply, self)
      -- helper/rcblast: the trip is a kind-6 body at the peel (r 128 PSX, code 0x600, 0x8005A23C): a car in it blows up
      if SpikeGmod.RCCarAttack then
        SpikeGmod.RCCarAttack(self.Monkey, {x = pos.x, y = pos.y, z = pos.z + A.PEEL_TRIP_UP, r = A.PEEL_TRIP_R}, "peel_trip")
      end
    elseif e == "boom" then
      -- explosion effect 0x102 + sound 77 + camera shake (EXE 0x8005A43C); the shake is CHOICE-scaled
      local fx = EffectData(); fx:SetOrigin(pos); fx:SetScale(0.5); fx:SetMagnitude(1)
      util.Effect("Explosion", fx, true, true)
      SpikeGmod.MonkeySound(self, pos, "monkey_boom")
      util.ScreenShake(pos, 4, 20, 0.5, 300)
      if s.kind == "bomb" and not s.hit then
        -- the bomb's body is live while it flies (r 64 PSX); its blast on the ground hits too (GUESS: same radius)
        for _, p in ipairs(player.GetAll()) do
          if p:Alive() and A.hits(s, tgtOf(p)) then
            SpikeGmod.MonkeyHurt(p, self.Monkey, self, "bomb", pos)
          end
        end
        local car = carHit(self, s)                                     -- helper/rcblast (same GUESS radius)
        if car then car:GadgetHit(self.Monkey, "monkey_shot") end
      end
    elseif e == "ground" then                       -- a bullet on the floor or a wall (its life running out is silent)
      local snd = A.END_SOUNDS[s.kind]
      if snd and snd.ground then SpikeGmod.MonkeySound(self, pos, snd.ground) end
    elseif e == "dust" then
      local fx = EffectData(); fx:SetOrigin(pos); fx:SetScale(8)
      util.Effect("ThumperDust", fx, true, true)
    end
  end
  return
end

-- ------------------------------------------------------------------------------------------------ client
-- Sprites: bullets are the vanilla particle colour sets 1 / 2 (not decoded: GUESS orange / blue-white); the banana
-- peel is its 8-frame strip (builder: materials/spikegmod/attack/banana_<n>.vmt) or a yellow dot without the build.
local GLOW = Material("sprites/light_glow02_add")
local BULLET_COL = {bullet = Color(255, 170, 60), bullet2 = Color(160, 200, 255)}
local banana = {}
local function bananaMat(i)
  if banana[i] == nil then
    local name = "spikegmod/attack/banana_" .. i
    banana[i] = file.Exists("materials/" .. name .. ".vmt", "GAME") and Material(name) or false
  end
  return banana[i]
end

-- the server picks the disc model or a stand-in (no build): only the disc model is drawn
local function hasModel(self) return string.find(self:GetModel() or "", "spikegmod/", 1, true) ~= nil end
function ENT:Draw()
  if hasModel(self) then self:DrawModel() end
end

function ENT:DrawTranslucent()
  local kind = self:GetKind()
  local pos = self:GetPos()
  if kind == "bullet" or kind == "bullet2" then
    render.SetMaterial(GLOW)
    render.DrawSprite(pos, 12, 12, BULLET_COL[kind])
  elseif kind == "banana" then
    if self:GetBlink() and math.floor(CurTime() * 15) % 2 == 1 then return end
    local m = bananaMat(self:GetFrame())
    local size = 31 * 0.25 * 2       -- vanilla sprite size 31 (scaled as the 3-D world; GUESS on the x2 sprite scale)
    if m then render.SetMaterial(m); render.DrawSprite(pos + Vector(0, 0, size / 2), size, size, color_white)
    else render.SetMaterial(GLOW); render.DrawSprite(pos + Vector(0, 0, 4), 12, 12, Color(255, 230, 60)) end
  elseif not hasModel(self) then
    render.SetMaterial(GLOW)
    render.DrawSprite(pos, 16, 16, kind == "bomb" and Color(255, 60, 30) or Color(200, 200, 200))
  end
end
