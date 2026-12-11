-- Ape Escape pickup (base): cookie, energy chip, big energy chip, 1-up. The children set PICKUP and the model.
-- Rules: spikegmod/health.lua (vanilla Pickup(kind), EXE 0x80078A18). Models: builder/pickups.py, from the player's
-- own disc (entry 8). Only Spike players take pickups (CHOICE: other players keep GMod health and ignore them).
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Ape Escape pickup"
ENT.Category = "Ape Escape"
ENT.Spawnable = false
ENT.PICKUP = nil
ENT.MODEL = nil
ENT.RADIUS = 16          -- GUESS: touch radius in GMod units (vanilla pickup collision 0x800788B8 not decoded)
ENT.HOVER = 24           -- GUESS: height above the floor when spawned from the menu
ENT.SPIN = 180           -- GUESS: degrees per second (vanilla world-object spin not traced)
ENT.RenderGroup = RENDERGROUP_OPAQUE

local function hasFile(p) return p and file.Exists(p, "GAME") end

-- A pickup that defines ENT:GiveTo(ply) and ENT.SPAWN_GIVES (the slingback ammo) goes straight to a Spike player
-- who picks it from the spawn menu, without walking to it (user, 2026-12-10). Other players still get the entity.
function ENT:SpawnFunction(ply, tr, cls)
  if self.SPAWN_GIVES and self.GiveTo and IsValid(ply) and ply:IsPlayer() and SpikeGmod.IsSpike(ply) and ply:Alive() then
    self:GiveTo(ply)
    return
  end
  if not tr.Hit then return end
  if not hasFile(self.MODEL) then
    if IsValid(ply) then ply:ChatPrint("Spike for GMod: the pickup models are missing. Run the builder with your Ape Escape disc.") end
    return
  end
  local e = ents.Create(cls)
  e:SetPos(tr.HitPos + tr.HitNormal * self.HOVER)
  e:Spawn()
  e:Activate()
  return e
end

function ENT:Initialize()
  if hasFile(self.MODEL) then self:SetModel(self.MODEL) end
  if SERVER then
    local r = self.RADIUS
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    self:SetCollisionBounds(Vector(-r, -r, -r), Vector(r, r, r))
    self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
    self:SetTrigger(true)
    self:UseTriggerBounds(true, 0)
  end
end

if SERVER then
  -- [helper/dispenser] A cookie thrown out of a cookie dispenser (entities/spike_cookie_dispenser.lua): c = the
  -- vanilla item from core/dispenser.lua drop (PSX, y down). It flies, bounces, rests, blinks and goes as vanilla's
  -- (EXE 0x80083CB8; core/dispenser.lua fly). Players inside its box take it on the way too (vanilla's collider is
  -- made while Spike is near, whatever the state).
  function ENT:StartDrop(c)
    self.drop = c
    self.dropClock = CurTime()
    self:NextThink(CurTime())
  end

  local function groundY(self, c, core)
    local p = Vector(c.x / core.UNIT, c.z / core.UNIT, -c.y / core.UNIT)
    local tr = util.TraceLine({start = p + Vector(0, 0, core.REST_UP / core.UNIT), endpos = p - Vector(0, 0, 4096),
                               mask = MASK_SOLID_BRUSHONLY})
    if tr.StartSolid then   -- inside a wall: report ground far above, which is vanilla's wall case (GUESS)
      return c.y - core.REST_UP - core.WALL_DEPTH - 4
    end
    if not tr.Hit then return nil end
    return -tr.HitPos.z * core.UNIT
  end

  function ENT:Think()
    local c = self.drop
    if not c then return end
    local core = SpikeGmod.DispenserCore
    local now, n = CurTime(), 0
    while now - self.dropClock >= core.TICK and n < 10 do
      self.dropClock = self.dropClock + core.TICK
      n = n + 1
      local was = c.state
      local ev = core.fly(c, function(cc) return groundY(self, cc, core) end)
      if ev == "gone" then self:Remove() return end
      if was == 0 and c.state == 1 then self:SetNWFloat("SpikeDropDie", now + c.timer * core.TICK) end
    end
    if now - self.dropClock >= core.TICK then self.dropClock = now end
    self:SetPos(Vector(c.x / core.UNIT, c.z / core.UNIT, -c.y / core.UNIT))
    local r = self.RADIUS
    for _, e in ipairs(ents.FindInBox(self:GetPos() - Vector(r, r, r), self:GetPos() + Vector(r, r, r))) do
      if IsValid(e) and e:IsPlayer() then self:StartTouch(e) end
      if self.Taken then return end
    end
    self:NextThink(now)
    return true
  end

  function ENT:StartTouch(ent)
    if self.Taken or not IsValid(ent) or not ent:IsPlayer() then return end
    local H = SpikeGmod and SpikeGmod.Health
    if H and H.Pickup and H.Pickup(ent, self.PICKUP) then
      self.Taken = true
      self:Remove()
    end
  end
  return
end

function ENT:Draw()
  local die = self:GetNWFloat("SpikeDropDie", 0)   -- [helper/dispenser] a dropped cookie blinks before it goes
  local core = SpikeGmod and SpikeGmod.DispenserCore
  if die > 0 and core and not core.visible(math.ceil((die - CurTime()) / core.TICK)) then return end
  local a = self:GetAngles()
  a.y = (CurTime() * self.SPIN) % 360
  self:SetRenderAngles(a)
  self:DrawModel()
end
