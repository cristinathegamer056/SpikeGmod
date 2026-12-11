-- A Slingback Shooter pellet (vanilla kinds 1 normal / 2 explosive / 3 homing). The flight rules are pure:
-- SpikeGmod.GadgetRules.sling_tick (core/gadget_rules.lua, every number cited there: EXE 0x80084C94 projectile,
-- 0x800856FC pellet ends), run at the game's 30 ticks per second. Spawned by spikegmod/input_sv.lua (IN.SlingFire),
-- not from the menu. Models: builder/gadgetmodels.py (entry 8 block 0x8E18 items 0 / 11 / 1, from the player's own
-- disc); without them the pellet is drawn as a small grey sprite. docs/slingback.md.
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Slingback pellet"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH

local TICK = 1 / 30
ENT.MODELS = {
  [1] = "models/spikegmod/sling_shot.mdl",    -- block 0x8E18 item 0 (normal, and the ricochet)
  [2] = "models/spikegmod/sling_shot2.mdl",   -- item 11 (explosive)
  [3] = "models/spikegmod/sling_shot3.mdl",   -- item 1 (homing)
}

function ENT:SetupDataTables()
  self:NetworkVar("Int", 0, "Kind")
  self:NetworkVar("Bool", 0, "Blast")   -- the explosive's blast is running (nothing to draw but the effect)
end

local function hasFile(p) return p and file.Exists(p, "GAME") end

function ENT:Initialize()
  self:DrawShadow(false)
  if SERVER then
    local path = self.MODELS[self:GetKind()] or self.MODELS[1]
    if hasFile(path) then self:SetModel(path) else self:SetModel("models/hunter/plates/plate.mdl") end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    self.nextTick = CurTime()
  end
end

-- model +Y (PSX +z, the homing pellet's nose: GUESS from 0x8001484C building the matrix from the velocity) along v
local function velAngle(v)
  local a = Vector(v.x, v.y, v.z):Angle()
  a:RotateAroundAxis(a:Up(), -90)
  return a
end

if SERVER then
  -- owner = the Spike player, target = the locked entity for a homing pellet (or nil).
  function SpikeGmod.SpawnSlingShot(owner, kind, origin, dir, target)
    local e = ents.Create("spike_slingback_shot")
    if not IsValid(e) then return nil end
    e:SetKind(kind)
    e:SetPos(Vector(origin.x, origin.y, origin.z))
    e:SetOwner(owner)
    e.Spike, e.Target = owner, target
    e.shot = SpikeGmod.GadgetRules.sling_new(kind, origin, dir, target ~= nil)
    e.done = {}
    e:Spawn()
    e:SetAngles(velAngle(e.shot.vel))
    return e
  end

  -- helper/npcdmg: kinds = which GMod entities also count ("npc" for the pellet body, "npc" + "prop" for the blast)
  local function npcKind(self, ent)
    local D = SpikeGmod.NpcDamage
    return D and D.Kind(ent, self.Spike) or nil
  end

  local function isTarget(self, ent, props)
    if not IsValid(ent) or ent == self.Spike then return false end
    if ent.SpikeMonkey == true then return not (ent.GetCaught and ent:GetCaught()) end
    if ent:IsPlayer() then return ent:Alive() and GetConVar("spike_pvp"):GetBool() end
    local k = npcKind(self, ent)                                   -- helper/npcdmg
    return k == "npc" or (props == true and k == "prop")
  end

  -- [helper/hitshape] the body as the game sees it (catch.lua SpikeGmod.HitBody: vanilla monkey / Spike bodies, the
  -- AABB cylinder for GMod-only targets) and the vanilla flat test (core/gadget_rules.lua flat_hit: kind 7 through
  -- 0x80078088, the blast's kind 17 through 0x80077EE8, both flat). Was a 3-D distance between centres.
  local function bodyOf(ent)
    if SpikeGmod.HitBody then return SpikeGmod.HitBody(ent) end
    local G = SpikeGmod.GadgetRules
    local mn, mx = ent:WorldSpaceAABB()
    return G.aabb_body(mn, mx)
  end
  local function touches(pos, radius, b)
    return SpikeGmod.GadgetRules.flat_hit({x = pos.x, y = pos.y, z = pos.z, r = radius}, b)
  end

  local function touching(self, pos, radius)
    local th = self.traceHit; self.traceHit = nil                  -- helper/npcdmg: the move's trace ran into an NPC
    if IsValid(th) and not self.done[th] then return th end
    for _, ent in ipairs(ents.FindInSphere(pos, radius + 64)) do
      if isTarget(self, ent) and not self.done[ent] then
        if touches(pos, radius, bodyOf(ent)) then return ent end
      end
    end
    -- [helper/rcblast] an RC car (any player's, Spike's own too: EXE 0x80078088 has no owner test; the pellet is a
    -- kind-7 attack): the vanilla flat body test (core/rccar.lua touches). The blast (kind 17) never reaches it.
    local RC = SpikeGmod.RCCar
    if RC and SpikeGmod.RCCars then
      for _, car in ipairs(SpikeGmod.RCCars()) do
        local p = car:GetPos()
        if not self.done[car] and RC.touches({x = pos.x, y = pos.y, z = pos.z, r = radius}, {x = p.x, y = p.y, z = p.z}) then
          return car
        end
      end
    end
    -- [helper/dispenser] a cookie dispenser (the pellet is a kind-7 attack: it marks the world hit object)
    local Dc = SpikeGmod.DispenserCore
    if Dc and SpikeGmod.Dispensers then
      for _, d in ipairs(SpikeGmod.Dispensers()) do
        local p = d:GetPos()
        if not self.done[d] and Dc.touches({x = pos.x, y = pos.y, z = pos.z, r = radius}, {x = p.x, y = p.y, z = p.z}) then
          return d
        end
      end
    end
  end

  -- the pellet's world trace: actors are bodies, not walls ([helper/rcblast] the RC car's box too: before, a pellet
  -- ricocheted off it as off a wall)
  local function skipActors(ent)
    return not (ent:IsPlayer() or ent.SpikeMonkey == true or ent.SpikeRCCar == true or ent:GetClass() == "spike_slingback_shot")
  end

  function ENT:Env()
    local G = SpikeGmod.GadgetRules
    local tgt = IsValid(self.Target) and self.Target or nil
    local tp = tgt and (tgt.SpikeMonkey == true and tgt:GetPos() + Vector(0, 0, G.MONKEY_HALF_H) or tgt:WorldSpaceCenter())
    return {
      trace = function(a, b)
        local tr = util.TraceLine({start = Vector(a.x, a.y, a.z), endpos = Vector(b.x, b.y, b.z), mask = MASK_SOLID,
                                   filter = skipActors})
        -- helper/npcdmg: an NPC / NextBot in the way is a body hit (as a monkey), a prop a wall that takes the hit
        local k = tr.Hit and IsValid(tr.Entity) and npcKind(self, tr.Entity) or nil
        if k == "npc" then self.traceHit = tr.Entity return false end
        if tr.Hit and IsValid(tr.Entity) and tr.Entity.SpikeDispenser == true then   -- [helper/dispenser] a body hit
          self.traceHit = tr.Entity return false
        end
        self.wallEnt = k == "prop" and tr.Entity or nil
        return tr.Hit
      end,
      hit = function(p, r) return touching(self, Vector(p.x, p.y, p.z), r) end,
      ground = function(p)
        local tr = util.TraceLine({start = Vector(p.x, p.y, p.z + 16), endpos = Vector(p.x, p.y, p.z - 4096),
                                   mask = MASK_SOLID_BRUSHONLY})
        return tr.Hit and tr.HitPos.z or nil
      end,
      target = tp and {x = tp.x, y = tp.y, z = tp.z} or nil,
      rand = math.random,
    }
  end

  function ENT:PlaySling(id, pos)
    local name = SpikeGmod.GadgetRules.SLING_SOUNDS[id]
    if name and SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.SendSounds then
      SpikeGmod.SoundEvents.SendSounds(self, pos, {name})
    end
  end

  function ENT:Think()
    local G, s = SpikeGmod.GadgetRules, self.shot
    if not s then self:Remove() return end
    local spec = G.SLING_KIND[s.kind] or G.SLING_KIND[1]
    while CurTime() >= self.nextTick and not s.dead do
      self.nextTick = self.nextTick + TICK
      self.flyVel = s.vel and {x = s.vel.x, y = s.vel.y, z = s.vel.z}   -- helper/npcdmg: before a ricochet flips it
      for _, e in ipairs(G.sling_tick(s, self:Env())) do self:OnEvent(e, spec) end
    end
    self:SetPos(Vector(s.pos.x, s.pos.y, s.pos.z))
    if s.vel and (s.vel.x ~= 0 or s.vel.y ~= 0 or s.vel.z ~= 0) then self:SetAngles(velAngle(s.vel)) end
    self:SetBlast(s.state == "blast")
    if s.dead then self:Remove() return end
    self:NextThink(CurTime())
    return true
  end

  -- helper/npcdmg: how a pellet hits a GMod NPC / prop (docs/npc_damage.md): normal and homing DMG_BULLET, explosive
  -- DMG_BLAST, pushed along the pellet's flight.
  function ENT:NpcOpts(spec, pos)
    local v = self.flyVel or (self.shot and self.shot.vel) or {x = 0, y = 0, z = 0}
    return {dtype = spec.blast and "blast" or "bullet", dir = Vector(v.x, v.y, v.z), pos = pos}
  end

  function ENT:OnEvent(e, spec)
    local G, s = SpikeGmod.GadgetRules, self.shot
    local pos = Vector(s.pos.x, s.pos.y, s.pos.z)
    local what = e[1]
    if what == "hit" then
      local ent = e[2]
      self.done[ent] = true
      if SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
        local o = self:NpcOpts(spec, pos)
        o.source = "pellet"                                       -- helper/rcblast: an RC car blows up
        SpikeGmod.Catch.SlingHit(self.Spike, ent, spec.attack, o)   -- helper/npcdmg: opts
      end
      self:PlaySling(spec.hit, pos)                               -- EXE 0x80084C04 a1 = 0: sound +0x26 at the pellet
      local fx = EffectData(); fx:SetOrigin(pos)
      util.Effect("MetalSpark", fx, true, true)              -- effect 0x111 / 0x112 / 4: not decoded (GUESS look)
    elseif what == "wall" then
      local we = self.wallEnt; self.wallEnt = nil                  -- helper/npcdmg: a prop takes the pellet's hit
      if IsValid(we) and not self.done[we] and SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
        self.done[we] = true
        SpikeGmod.Catch.SlingHit(self.Spike, we, spec.attack, self:NpcOpts(spec, pos))
      end
      self:PlaySling(spec.wall, pos)                              -- a1 = 1: sound +0x27
      local fx = EffectData(); fx:SetOrigin(pos)
      util.Effect("MetalSpark", fx, true, true)
    elseif what == "explode" then
      -- kind 2 -> a kind 6 blast at the pellet (EXE 0x80085860: effects 0x102 and 0x113; no sound of its own)
      local fx = EffectData(); fx:SetOrigin(pos); fx:SetScale(0.5); fx:SetMagnitude(1)
      util.Effect("Explosion", fx, true, true)
    elseif what == "blast" then
      -- the blast's growing body (EXE 0x80085C8C, attack 0xE36): every target inside, once each
      for _, ent in ipairs(ents.FindInSphere(pos, e[2] * 1.5 + 96)) do   -- helper/hitshape: the cylinder's corners
        if isTarget(self, ent, true) and not self.done[ent] then   -- helper/npcdmg: props too
          local bb = bodyOf(ent)
          local c = Vector(bb.x, bb.y, bb.z)
          if touches(pos, e[2], bb) then                             -- helper/hitshape: flat (0x80077EE8)
            self.done[ent] = true
            if SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
              -- helper/npcdmg: GMod targets take DMG_BLAST pushed away from the blast centre (monkeys ignore opts)
              SpikeGmod.Catch.SlingHit(self.Spike, ent, G.SLING_BLAST_ATTACK, {dtype = "blast", dir = c - pos, pos = c})
            end
          end
        end
      end
    end
  end
  return
end

-- ------------------------------------------------------------------------------------------------ client
local GLOW = Material("sprites/light_glow02_add")
local function hasModel(self) return string.find(self:GetModel() or "", "spikegmod/", 1, true) ~= nil end
function ENT:Draw()
  if self:GetBlast() then return end
  if hasModel(self) then self:DrawModel() end
end

function ENT:DrawTranslucent()
  if self:GetBlast() or hasModel(self) then return end
  render.SetMaterial(GLOW)
  render.DrawSprite(self:GetPos(), 8, 8, Color(200, 200, 200))
end
