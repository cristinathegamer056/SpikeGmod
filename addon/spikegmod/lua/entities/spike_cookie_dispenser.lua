-- Cookie dispenser (vanilla Ape Escape, docs/dispenser.md): Spike hits it with a gadget and three cookies fly out.
-- Rules: spikegmod/core/dispenser.lua (EXE 0x800717B4 / 0x800719F8 / 0x80091178 / 0x80083844). Model and the bob /
-- squash table: builder/dispenser.py, from the player's own disc. Hit by: the club (swing, spin, crawl swing),
-- slingback pellets, Magic Punch, Super Hoop, Sky Flyer rotor, through catch.lua / input_sv.lua /
-- spike_slingback_shot.lua (SpikeGmod.DispenserHit / DispenserAttack, lua/autorun/spikegmod_dispenser.lua).
-- Used again after 90 ticks (3 s), as vanilla. Monkey Hunt places some each round (gamemodes/monkeyhunt).
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Cookie Dispenser"
ENT.Category = "Ape Escape"
ENT.Spawnable = true
ENT.SpikeDispenser = true    -- catch.lua / input_sv.lua / the pellet know it by this
ENT.MODEL = "models/spikegmod/dispenser.mdl"
ENT.RenderGroup = RENDERGROUP_OPAQUE

local function D() return SpikeGmod and SpikeGmod.DispenserCore end
local function hasFile(p) return p and file.Exists(p, "GAME") end

function ENT:SetupDataTables()
  self:NetworkVar("Float", 0, "HitTime")   -- server CurTime of the last use (0 = never): the client plays the hit
end

function ENT:SpawnFunction(ply, tr, cls)
  if not tr.Hit then return end
  if not hasFile(self.MODEL) then
    if IsValid(ply) then ply:ChatPrint("Spike for GMod: the cookie dispenser model is missing. Run the builder with your Ape Escape disc.") end
    return
  end
  local e = ents.Create(cls)
  e:SetPos(tr.HitPos)
  if IsValid(ply) then e:SetAngles(Angle(0, ply:EyeAngles().y + 180, 0)) end
  e:Spawn()
  e:Activate()
  return e
end

function ENT:Initialize()
  if hasFile(self.MODEL) then self:SetModel(self.MODEL) end
  self:DrawShadow(false)     -- CHOICE: the model is drawn floating and squashed (render origin + matrix); GMod's
                             -- shadow would be cast from the entity's own place and size. Vanilla shadow not traced.
  local core = D()
  if SERVER then
    local b = core.box({x = 0, y = 0, z = 0})
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    self:SetCollisionBounds(Vector(b[1], b[2], b[3]), Vector(b[4], b[5], b[6]))
    self.disp = core.new()
    self.rng = {a = math.random(0, 65535), b = math.random(0, 65535)}   -- vanilla's two LCGs, seeded here
    self.clock = CurTime()
  else
    self:SetRenderBounds(Vector(-24, -24, 0), Vector(24, 24, 80))
  end
end

if SERVER then
  function ENT:Think()
    local core, now = D(), CurTime()
    local n = 0
    while now - self.clock >= core.TICK and n < 300 do   -- the record tick at 30 Hz (a hitch catches up, 10 s max)
      self.clock = self.clock + core.TICK
      core.tick(self.disp)
      n = n + 1
    end
    if now - self.clock >= core.TICK then self.clock = now end
    local idle = core.think_delay(self.disp)       -- [helper/disp100] idle: sleep (cheap with 100 of them)
    if idle > 0 then self.clock = now end          -- nothing to catch up when it wakes
    self:NextThink(now + idle)
    return true
  end

  -- A gadget's attack touched it (source = a core/dispenser.lua HIT_BY key). Returns true when it dispensed.
  function ENT:GadgetHit(by, source)
    local core = D()
    local dist = IsValid(by) and by:IsPlayer() and by:Alive() and by:GetPos():Distance(self:GetPos()) or nil
    if not core.triggers(source, dist) then return false end
    if not core.use(self.disp) then return false end
    self.clock = CurTime()                         -- [helper/disp100] wake: the hit and the cooldown tick from now
    self:NextThink(CurTime())
    self:SetHitTime(CurTime())
    self:Dispense(by)
    return true
  end

  function ENT:Dispense(by)
    local core = D()
    local p = self:GetPos()
    local start = {x = p.x * core.UNIT, y = -p.z * core.UNIT - core.DROP_UP, z = p.y * core.UNIT}   -- PSX, y down
    for _ = 1, core.DROPS do
      local c = core.drop(start, self.rng)
      local e = ents.Create("spike_cookie")
      if IsValid(e) then
        e:SetPos(Vector(c.x / core.UNIT, c.z / core.UNIT, -c.y / core.UNIT))
        e.MonkeyHunt = self.MonkeyHunt   -- a Monkey Hunt round's cookies go with the round (gamemode cleanup)
        e:Spawn()
        if e.StartDrop then e:StartDrop(c) end
      end
    end
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(self, p, {core.SOUND}, IsValid(by) and by:IsPlayer() and by or nil) end
    hook.Run("SpikeDispenserUsed", self, by)
  end
  return
end

function ENT:Draw()
  local core, data = D(), SpikeGmod and SpikeGmod.DispenserData
  local ht = self:GetHitTime()
  local now = CurTime()
  local f = core.frame_at(ht > 0 and now - ht or nil, now + self:EntIndex() * 0.37)
  local row = data and data.frames and data.frames[f + 1]
  if not row then self:DrawModel() return end
  local y, sx, sy, sz = row[1], row[2] / 1024, row[3] / 1024, row[4] / 1024   -- 1024 = 1 (builder/dispenser.py)
  local m = Matrix()
  m:Scale(Vector(sx, sz, sy))           -- model axes: x = PSX x, y = PSX z, z = PSX up (builder C)
  self:EnableMatrix("RenderMultiply", m)
  self:SetRenderOrigin(self:GetPos() + self:GetUp() * (-y / core.UNIT))
  self:SetupBones()
  self:DrawModel()
  self:SetRenderOrigin()
end
