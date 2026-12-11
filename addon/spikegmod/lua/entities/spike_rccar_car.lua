-- The RC Car's car (vanilla object 0x800F5A20; docs/rccar.md). The rules are pure: SpikeGmod.RCCar (core/rccar.lua,
-- every number cited there), run at the game's 30 ticks per second. Put down / recalled by spikegmod/input_sv.lua
-- (IN.RCCarPut), never from the menu. Driven by its owner's right stick while he holds the remote (weapons/
-- spike_rccar.lua). Model: builder/gadgetmodels.py RCCAR (entry 8 block 0 item 11, from the player's own disc);
-- without it a small box stands in.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "RC Car"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_OPAQUE
ENT.SpikeRCCar = true          -- monkeys (entities/spike_monkey.lua) and their shots know it by this

local TICK = 1 / 30
local MODEL = "models/spikegmod/rccar_car.mdl"
local U = 4                    -- PSX units per GMod unit
-- World body: the EXE's cylinder r 64 / h 64 PSX (+0x44 / +0x46) as a box of 16 u. The ground probe 0x80072DCC looks
-- from h / 2 above the new position (EXE 0x80072E2C..0x80072E48), so anything lower than h / 2 = 8 u is ground (a
-- step the car climbs at once) and the wall box starts there.
local R_U, H_U = 64 / U, 64 / U
local HULL_MIN, HULL_MAX = Vector(-R_U, -R_U, H_U / 2), Vector(R_U, R_U, H_U)
local RISE_MAX = 255 / U       -- EXE 0x80072EA8: more than 255 PSX up in a tick -> back where it was and gone
local KILL_Z = -16384          -- CHOICE: fell out of the world

function ENT:SetupDataTables()
  self:NetworkVar("Entity", 0, "Spike")
  self:NetworkVar("Bool", 0, "Motor")       -- the motor loop runs (core/rccar.lua motor)
  self:NetworkVar("Float", 0, "Pitch")      -- its pitch word (4096 = the sample's own pitch)
  self:NetworkVar("Vector", 0, "PsxVel")    -- velocity, PSX units a tick (x, PSX z, PSX y): the camera's lead point
end

local function hasFile(p) return p and file.Exists(p, "GAME") end

function ENT:Initialize()
  if SERVER then
    if hasFile(MODEL) then self:SetModel(MODEL) else self:SetModel("models/hunter/blocks/cube025x025x025.mdl") end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    self:SetCollisionBounds(Vector(-R_U, -R_U, 0), Vector(R_U, R_U, H_U))
    self:SetCollisionGroup(COLLISION_GROUP_WEAPON)   -- GUESS: players walk through it, bullets still hit it
    self.nextTick = CurTime() + TICK      -- GUESS: the first update on the next tick
    self.tickN = 0
    self.book = {}
  end
  self:DrawShadow(true)   -- the RTT shadow of GMod (helper/rttshadow decides the vanilla look)
end

-- Monkeys use it as a "Spike" (entities/spike_monkey.lua NearestPlayer): the few player calls they make.
function ENT:Alive() return self.car == nil or self.car.active == true end
function ENT:Crouching() return false end

if SERVER then
  local function R() return SpikeGmod.RCCar end

  -- Traces: the world, props and NPCs block; players, monkeys, shots and other cars do not (CHOICE: vanilla walls
  -- are terrain only, other actors are bodies).
  local function solidFilter(self)
    return function(ent)
      if ent == self or ent:IsPlayer() or ent.SpikeMonkey == true or ent.SpikeRCCar == true then return false end
      local c = ent:GetClass()
      if c == "spike_slingback_shot" or c == "spike_attack_shot" then return false end
      return true
    end
  end

  -- Ground under p, looked for from `from` (GMod z) down: z and normal, or nil (EXE probe 0x80043400).
  function ENT:Ground(p, from)
    local tr = util.TraceLine({start = Vector(p.x, p.y, from), endpos = Vector(p.x, p.y, from - 4096), mask = MASK_SOLID,
                               filter = solidFilter(self)})
    if not tr.Hit or tr.StartSolid then return nil end
    return tr.HitPos.z, tr.HitNormal
  end

  -- Horizontal move with the wall box, sliding along walls; the car's velocity is not changed (EXE: the collision
  -- pass pushes the position out of the wall cells, 0x80072738). Returns the new position, or nil when stuck inside
  -- something (stands for the EXE's push-out of more than 96 PSX in a tick -> gone, 0x80072FE4).
  function ENT:Slide(pos, d)
    for _ = 1, 3 do
      if d:LengthSqr() < 1e-8 then break end
      local tr = util.TraceHull({start = pos, endpos = pos + d, mins = HULL_MIN, maxs = HULL_MAX, mask = MASK_SOLID,
                                 filter = solidFilter(self)})
      if tr.StartSolid then return nil end
      pos = tr.HitPos
      if not tr.Hit then break end
      local n = Vector(tr.HitNormal.x, tr.HitNormal.y, 0)
      if n:LengthSqr() < 1e-6 then break end
      n:Normalize()
      local rest = d * (1 - tr.Fraction)
      d = rest - n * rest:Dot(n)
    end
    return pos
  end

  -- The owner's driving input (input_sv.lua IN.RCCarStick).
  function ENT:CarInput(ply)   -- not "Input": Entity:Input is an engine method (it won, every tick errored)
    local held = IsValid(ply) and ply:Alive() and IsValid(ply:GetActiveWeapon())
      and ply:GetActiveWeapon():GetClass() == "spike_rccar"
    local m, look = 0, nil
    if held and SpikeGmod.InputSV and SpikeGmod.InputSV.RCCarStick then m, look = SpikeGmod.InputSV.RCCarStick(ply) end
    local yaw = IsValid(ply) and (SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw(ply)
      or ply:GetNWFloat("SpikeFacing", ply:EyeAngles().y)) or 0
    return {held = held == true, allowed = IsValid(ply) and ply:Alive() and SpikeGmod.IsSpike(ply), m = m,
            stickYaw = look, spikeYaw = yaw}
  end

  local function sounds(self, list, pos)
    if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.SendSounds then
      -- 2-D for the owner (vanilla), 3-D for everyone else (as Spike's other sounds)
      SpikeGmod.SoundEvents.SendSounds(self, pos or self:GetPos(), list, self:GetSpike())
    end
  end

  local function effect(name, pos, scale)
    local fx = EffectData(); fx:SetOrigin(pos); fx:SetScale(scale or 1); fx:SetMagnitude(1)
    util.Effect(name, fx, true, true)
  end

  -- An attack touched the car: the next tick blasts it (EXE 0x80099978, +0x50 >> 28 == 0xB). Which attacks: core/
  -- rccar.lua BLOWN_BY (helper/rcblast).
  function ENT:EnemyHit() self.pendingHit = true end
  -- GMod damage (bullets, explosions, NPCs, other weapons): from anyone but its owner (CHOICE, helper/rccar). Spike's
  -- own gadgets never come through here: they hit the car through GadgetHit (the vanilla bodies, below), and his
  -- explosive's blast must not (vanilla kind 17 never reaches the car).
  function ENT:OnTakeDamage(dmg)
    local a = dmg:GetAttacker()
    if IsValid(a) and a == self:GetSpike() then return end
    self:EnemyHit()
  end
  -- [helper/rcblast] A gadget's or a monkey's attack body touched the car (source = a core/rccar.lua BLOWN_BY key).
  -- Vanilla: any kind 6 / 7 / 12 / 13 attack but the car's own, its owner's included (EXE 0x80078088). Returns true
  -- when the car will blow up.
  function ENT:GadgetHit(by, source)
    if self.gone or not R().BLOWN_BY[source] then return false end
    self:EnemyHit()
    return true
  end

  -- [helper/rcblast] Every live car, for the attack tests (they looked only for monkeys / players / NPCs).
  function SpikeGmod.RCCars()
    local out = {}
    for _, e in ipairs(ents.FindByClass("spike_rccar_car")) do
      if IsValid(e) and not e.gone and e.car and e.car.active then out[#out + 1] = e end
    end
    return out
  end

  -- [helper/rcblast] An attack body att = {x, y, z, r} (GMod: centre, radius) this tick: every car it touches (the
  -- vanilla flat body test, core/rccar.lua touches) gets the hit. skip = a car to leave out (the attacker itself),
  -- done = set of entities this attack already hit (filled). Returns the number of cars hit.
  function SpikeGmod.RCCarAttack(by, att, source, skip, done)
    local n = 0
    for _, car in ipairs(SpikeGmod.RCCars()) do
      if car ~= skip and not (done and done[car]) then
        local p = car:GetPos()
        if R().touches(att, {x = p.x, y = p.y, z = p.z}) and car:GadgetHit(by, source) then
          if done then done[car] = true end
          n = n + 1
        end
      end
    end
    return n
  end

  -- The fast car's attack body (EXE 0x800997C0: list 6, radius 80, attack 0x22 = stun). Monkeys: the club's stun;
  -- players (spike_pvp): the club's freeze; GMod NPCs / props: npc_damage's stun hit (DMG_CLUB, CHOICE: 20 x
  -- spike_gadget_damage), pushed along the car. Every target once per 30 ticks (CHOICE, the hoop ring's rule).
  function ENT:BodyHits(body, pos)
    local G, N = SpikeGmod.GadgetRules, SpikeGmod.NpcDamageCore
    local owner = self:GetSpike()
    local c = pos + Vector(0, 0, body.up / U)
    local r = body.r / U
    local v = self.car
    local dir = Vector(v.vx, v.vz, 0)
    -- [helper/hitshape] the vanilla flat body test (GadgetRules.flat_hit) on the vanilla / AABB bodies
    -- (SpikeGmod.HitBody); was a 3-D distance between centres
    for _, ent in ipairs(ents.FindInSphere(c, r + 96)) do
      if IsValid(ent) and ent ~= self and ent ~= owner and (not N or N.ready(self.book, ent, CurTime())) then
        local ok = false
        if ent.SpikeMonkey == true then ok = not (ent.GetCaught and ent:GetCaught())
        elseif ent:IsPlayer() then ok = ent:Alive()
        elseif SpikeGmod.NpcDamage and SpikeGmod.NpcDamage.Kind(ent, owner) then ok = true end
        local hb = nil
        if ok then
          if SpikeGmod.HitBody then hb = SpikeGmod.HitBody(ent)
          elseif ent.SpikeMonkey == true then local p = ent:GetPos(); hb = G.monkey_body({x = p.x, y = p.y, z = p.z})
          else hb = G.aabb_body(ent:WorldSpaceAABB()) end
        end
        local bc = hb and Vector(hb.x, hb.y, hb.z)
        if hb and G.flat_hit({x = c.x, y = c.y, z = c.z, r = r}, hb) then
          if N then N.mark(self.book, ent, CurTime(), N.HOOP_IMMUNE) end
          if SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
            SpikeGmod.Catch.SlingHit(owner, ent, body.attack, {dtype = "club", dir = dir, pos = bc})
          end
        end
      end
    end
    -- [helper/rcblast] another player's car in the way: the fast body is a kind-6 attack owned by this car, so it hits
    -- any other car body (EXE 0x80078088; vanilla has one car only: CHOICE for GMod)
    SpikeGmod.RCCarAttack(owner, {x = c.x, y = c.y, z = c.z, r = r}, "car", self)
  end

  function ENT:Gone(blast)
    if self.gone then return end
    self.gone = true
    local pos = self:GetPos()
    local owner = self:GetSpike()
    sounds(self, {R().SND_POOF}, pos)
    effect("Explosion", pos, 0.5)                -- effect 0x102 (as the monkey shots' explosion: GUESS look)
    if blast and SpikeGmod.SpawnSlingShot then
      -- EXE 0x80085630(pos, 0, 6): a kind-6 blast, the explosive pellet's (attack 0xE36, owner Spike)
      local e = SpikeGmod.SpawnSlingShot(owner, 2, {x = pos.x, y = pos.y, z = pos.z + 8}, {x = 0, y = 0, z = 1})
      if IsValid(e) then SpikeGmod.GadgetRules.sling_end(e.shot, {}) end
    end
    self:Remove()
  end

  function ENT:Tick()
    local RC, s = R(), self.car
    local owner = self:GetSpike()
    local pos = self:GetPos()
    self.tickN = self.tickN + 1
    local inp = self:CarInput(owner)
    local gz, n = self:Ground(pos, pos.z + H_U / 2)
    inp.grounded = gz ~= nil and pos.z <= gz + 0.01
    inp.normal = inp.grounded and n and {x = n.x, y = n.y, z = n.z} or nil
    if inp.grounded then self.tilt = n end                  -- +0x68 is only set on the ground
    inp.water = bit.band(util.PointContents(pos + Vector(0, 0, 1)), CONTENTS_WATER) ~= 0
    inp.hit = self.pendingHit == true; self.pendingHit = nil
    inp.tick = self.tickN
    local ev = RC.step(s, inp)
    if s.body then self:BodyHits(s.body, pos) end
    for _, e in ipairs(ev) do
      if e == "splash" then sounds(self, {RC.SND_SPLASH}, pos); effect("watersplash", pos, 8)
      elseif e == "ripple" then effect("waterripple", pos, 8)
      elseif e == "dust" and inp.grounded then effect("WheelDust", pos, 1)   -- effect 4 (GUESS look)
      end
    end
    if not s.active then self:Gone(table.HasValue(ev, "blast")) return end
    -- the move (the collision pass after the update): x / z through the walls, then y onto the ground
    local dx, dy, dz = RC.delta(s)
    local p = self:Slide(pos, Vector(dx, dy, 0))
    if not p then self:Gone(false) return end
    local newz = p.z + dz
    local g2 = self:Ground(p, newz + H_U / 2)
    if g2 and g2 > newz then
      RC.land(s, (g2 - p.z) * U)                           -- EXE 0x80072E70: vy = ground - y, y = ground
      newz = g2
    end
    if newz - pos.z > RISE_MAX then self:Gone(false) return end
    p.z = newz
    if p.z < KILL_Z or not util.IsInWorld(p + Vector(0, 0, 1)) then self:Gone(false) return end
    self:SetPos(p)
    -- facing and tilt: the model's nose (-Y, PSX -Z) along the facing, its up along the ground normal
    local up = self.tilt or Vector(0, 0, 1)
    local f = Vector(math.cos(math.rad(s.yaw)), math.sin(math.rad(s.yaw)), 0)
    f = f - up * f:Dot(up)
    local ang = f:AngleEx(up)
    ang:RotateAroundAxis(ang:Up(), 90)
    self:SetAngles(ang)
    -- the motor (EXE 0x80072A14)
    RC.motor(s)
    self:SetMotor(s.motor)
    self:SetPitch(s.pitch)
    self:SetPsxVel(Vector(s.vx, s.vz, s.vy))
  end

  function ENT:Think()
    if not self.car then self:Remove() return end
    local owner = self:GetSpike()
    if not IsValid(owner) or not SpikeGmod.IsSpike(owner) then self:Remove() return end   -- CHOICE
    local n = 0
    while CurTime() >= self.nextTick and n < 4 and IsValid(self) and not self.gone do
      self.nextTick = self.nextTick + TICK
      n = n + 1
      self:Tick()
    end
    if CurTime() > self.nextTick + 1 then self.nextTick = CurTime() end
    if not IsValid(self) or self.gone then return end
    self:NextThink(CurTime())
    return true
  end

  -- Put a car down at Spike's feet facing his way (EXE 0x80099360). Returns the car.
  function SpikeGmod.SpawnRCCar(ply, pitch)
    local e = ents.Create("spike_rccar_car")
    if not IsValid(e) then return nil end
    local p = ply:GetPos()
    local yaw = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw(ply) or ply:GetNWFloat("SpikeFacing", ply:EyeAngles().y)
    e:SetPos(p)
    e:SetSpike(ply)
    e:SetOwner(ply)
    e.car = SpikeGmod.RCCar.new({x = p.x, y = p.y, z = p.z}, yaw, pitch)
    e:Spawn()
    e:SetMotor(true)
    e:SetPitch(e.car.pitch)
    local a = Angle(0, yaw + 90, 0)
    e:SetAngles(a)
    return e
  end
  return
end

-- ------------------------------------------------------------------------------------------------ client
-- The motor loop 22 at the car (3-D, vanilla 0x80087B34 with volume 0x1000), its pitch = the car's pitch word; at
-- each start the rev (the script's first key) and the loop 0.1 s later (script time 48 / 480); sound 23 at the car
-- when it stops. Muted with spike_sound 0.
local cvSound
local function muted()
  if cvSound == nil and GetConVar then cvSound = GetConVar("spike_sound") or false end
  return cvSound and not cvSound:GetBool()
end

-- [helper/sounds2] the rev (one-shot) through SoundEvents.Play and the motor loop through SoundEvents.LoopStart: the
-- PlayFile backend every heard sound uses. Was CreateSound (Source's sound system), never heard in game (user
-- 2026-12-10: RC Car silent). Both 3-D at the car (SoundEvents mixes the vanilla fade; vanilla 0x80087B34).
local function E() return SpikeGmod.SoundEvents end

local function smoothCar(self)   -- helper/smooth (moved up by helper/sounds2, see below)
  local SD = SpikeGmod.SmoothDraw
  if SD and SD.ApplyEntity then SD.ApplyEntity(self, SD.CAR) end
end

function ENT:StopMotor()
  if self.loop then self.loop:Stop(); self.loop = nil end
  self.loopAt = nil
end

function ENT:Think()
  local RC = SpikeGmod.RCCar
  if not RC then return end
  local on = self:GetMotor() and not muted()
  local rate = math.Clamp(RC.pitchPercent(self:GetPitch()), 1, 255) / 100
  if on and not self.wasOn then
    if E() and E().Play then E().Play(RC.SND_REV, {ent = self, pos = self:GetPos()}) end
    self.loopAt = CurTime() + RC.MOTOR_DELAY
  elseif not on and self.wasOn then
    self:StopMotor()
    if self:GetMotor() == false and not muted() and E() and E().Play then
      E().Play(RC.SND_STOP, {ent = self, pos = self:GetPos()})
    end
  end
  self.wasOn = on
  if on and self.loopAt and CurTime() >= self.loopAt then
    self.loopAt = nil
    self.loop = E() and E().LoopStart and E().LoopStart(RC.SND_MOTOR, {ent = self, rate = rate}) or nil
  end
  if self.loop then self.loop:Update(nil, rate) end
  smoothCar(self)   -- helper/smooth
  self:SetNextClientThink(CurTime())
  return true
end

function ENT:OnRemove()
  self:StopMotor()
end

-- helper/smooth (begin): the car moves once a 30 Hz tick on the server; drawn blended between ticks (render origin
-- / angles, spikegmod/smooth_draw.lua Entity). Set in the client Think too (every frame) so the RTT shadow follows.
-- ([helper/sounds2] smoothCar is defined above ENT:Think now: defined after it, Think called a nil global.)
function ENT:Draw()
  smoothCar(self)
  self:DrawModel()
end
-- helper/smooth (end)
