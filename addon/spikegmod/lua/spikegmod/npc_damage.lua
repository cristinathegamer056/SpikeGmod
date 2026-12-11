-- Server: Spike's gadgets on GMod NPCs, NextBots and physics props (helper/npcdmg, docs/npc_damage.md). Rules and
-- numbers: core/npc_damage.lua (all CHOICE / GUESS: vanilla has no NPCs). Called from catch.lua (club / net hit test,
-- SlingHit), entities/spike_slingback_shot.lua (pellet, blast) and input_sv.lua (hoop ring, homing targets).
-- Monkeys and players never come through here: their rules stay as they were.
local N = SpikeGmod.NpcDamageCore
local D = {}
SpikeGmod.NpcDamage = D

local cv = CreateConVar("spike_gadget_damage", "1", {FCVAR_ARCHIVE, FCVAR_NOTIFY},
  "Scale of Spike's gadget damage on NPCs, NextBots and props (1 = default, 0 = gadgets leave them alone). "
  .. "Monkeys and players are not affected by this.")

-- helper/npccatch (docs/npc_damage.md "Net catch"): 1 = the net catches NPCs / NextBots like monkeys (removed with
-- the monkey's catch effect and sounds), 0 = the old light hit. CHOICE default 1 (user request 2026-12-10).
local cvCatch = CreateConVar("spike_net_catch_npcs", "1", {FCVAR_ARCHIVE, FCVAR_NOTIFY},
  "1 = Spike's Monkey Net catches NPCs and NextBots like monkeys (they vanish with the catch effect). "
  .. "0 = the net only gives them a light hit. Needs spike_gadget_damage above 0.")

function D.Scale() return cv:GetFloat() end
function D.CatchOn() return cvCatch:GetBool() end
function D.On() return D.Scale() > 0 end

local function facts(ent, ply)
  local owner = ent.GetOwner and ent:GetOwner()
  local par = ent.GetParent and ent:GetParent()
  local phys = ent.GetPhysicsObject and ent:GetPhysicsObject()
  return {
    self = ent == ply,
    world = ent.IsWorld and ent:IsWorld() or false,
    player = ent:IsPlayer(),
    monkey = ent.SpikeMonkey == true,
    class = ent:GetClass(),
    npc = ent:IsNPC(),
    nextbot = ent.IsNextBot and ent:IsNextBot() or false,
    held = (ent:IsWeapon() and IsValid(owner)) or (IsValid(par) and (par:IsPlayer() or par:IsNPC())),
    physics = ent:GetMoveType() == MOVETYPE_VPHYSICS and IsValid(phys) and phys:IsMoveable(),
    health = ent:Health(),
    -- dead: an NPC in its dead state, a NextBot with health that ran out (turrets / bullseyes with 0 HP still count)
    caught = ent.SpikeNetCaught == true,             -- helper/npccatch
    dead = (ent:IsNPC() and ent.GetNPCState and ent:GetNPCState() == NPC_STATE_DEAD)
      or ((ent.IsNextBot and ent:IsNextBot()) and ent:GetMaxHealth() > 0 and ent:Health() <= 0) or false,
  }
end

-- "npc", "prop" or nil (see core/npc_damage.lua classify). nil whenever spike_gadget_damage is 0.
function D.Kind(ent, ply)
  if not IsValid(ent) or not D.On() then return nil end
  return N.classify(facts(ent, ply))
end

local TYPES = {club = DMG_CLUB, bullet = DMG_BULLET, blast = DMG_BLAST}

-- One gadget hit. effect = "flinch" | "stun" | "long_stun" | "net" (core/npc_damage.lua DAMAGE), dtype = "club" |
-- "bullet" | "blast", dir = Vector (push direction), pos = Vector (hit point, optional). Returns the damage dealt
-- (0 when off or not a target).
function D.Hit(ply, ent, effect, dtype, dir, pos)
  local kind = D.Kind(ent, ply)
  if not kind then return 0 end
  local amt = N.amount(effect, D.Scale())
  if amt <= 0 then return 0 end
  local f = N.force({x = dir.x, y = dir.y, z = dir.z}, amt)
  local force = Vector(f.x, f.y, f.z)
  local dmg = DamageInfo()
  dmg:SetDamage(amt)
  dmg:SetDamageType(TYPES[dtype] or DMG_CLUB)
  if IsValid(ply) then
    dmg:SetAttacker(ply)
    local w = ply:GetActiveWeapon()
    dmg:SetInflictor(IsValid(w) and w or ply)
  end
  dmg:SetDamageForce(force)
  dmg:SetDamagePosition(pos or ent:WorldSpaceCenter())
  ent:TakeDamageInfo(dmg)
  -- prop_physics / prop_ragdoll push themselves from the damage force (engine VPhysicsTakeDamage); other movable
  -- physics objects (scripted entities) get the push here (GUESS: same impulse).
  if kind == "prop" and IsValid(ent) then
    local cls = ent:GetClass()
    if cls:sub(1, 12) ~= "prop_physics" and cls ~= "prop_ragdoll" then
      local phys = ent:GetPhysicsObject()
      if IsValid(phys) then phys:ApplyForceOffset(force, pos or ent:WorldSpaceCenter()) end
    end
  end
  return amt
end

-- helper/npccatch: what a net touch does to ent: "catch", "hit" (the light hit) or nil (core/npc_damage.lua
-- net_action; nil whenever spike_gadget_damage is 0).
function D.NetAction(ent, ply)
  local kind = D.Kind(ent, ply)
  return N.net_action(kind, kind and ent:GetClass(), D.CatchOn())
end

-- helper/npccatch: the net caught an NPC / NextBot. The same moment as a monkey's ENT:Catch
-- (entities/spike_monkey.lua), in the same order: the catch hook (sounds: spikegmod/sound_events.lua, the capture
-- jingle + Spike's voice 132; no monkey voice), the catch effect at its feet (effects/spikegmod_catch.lua, as for
-- monkeys), removed on the next tick. Vanilla has no rumble on a catch (core/rumble.lua) and neither do we. The
-- monkey counter (MonkeyCatches) is not touched. Remove() leaves no ragdoll and takes the NPC's weapon with it.
-- CHOICE: it stops acting at once (NPC_STATE_NONE, schedule and enemy cleared, StopMoving) and the kill is
-- credited through the gamemode's OnNPCKilled (kill feed: Spike + the net's icon; other addons see a kill).
-- Returns true when caught (false if it was already caught).
function D.NetCatch(ply, ent)
  if not IsValid(ent) or ent.SpikeNetCaught then return false end
  ent.SpikeNetCaught = true
  if ent:IsNPC() then
    if ent.SetNPCState and NPC_STATE_NONE then ent:SetNPCState(NPC_STATE_NONE) end
    if ent.ClearSchedule then ent:ClearSchedule() end
    if ent.SetEnemy then ent:SetEnemy(NULL) end
    if ent.StopMoving then ent:StopMoving() end
  end
  hook.Run("SpikeNpcCaught", ent, ply)            -- sounds (spikegmod/sound_events.lua)
  local fx = EffectData()
  fx:SetOrigin(ent:GetPos())
  fx:SetMagnitude(math.random(0, 65535))   -- [helper/catchfx] the effect's LCG seed
  util.Effect("spikegmod_catch", fx)
  if IsValid(ply) then
    local w = ply:GetActiveWeapon()
    hook.Run("OnNPCKilled", ent, ply, IsValid(w) and w or ply)
    ply:SetNWInt("SpikeNpcCatches", ply:GetNWInt("SpikeNpcCatches", 0) + 1)
  end
  timer.Simple(0, function() if IsValid(ent) then ent:Remove() end end)
  return true
end

-- Hoop ring contact: a hit (flinch weight, DMG_CLUB) once per HOOP_IMMUNE, knocked away from Spike (NPCs: a velocity
-- kick, GUESS; props: the damage force). Returns the damage dealt (0 while immune).
function D.HoopHit(ply, ent)
  local kind = D.Kind(ent, ply)
  if not kind then return 0 end
  ply.SpikeHoopHitBook = ply.SpikeHoopHitBook or setmetatable({}, {__mode = "k"})
  local now = CurTime()
  if not N.ready(ply.SpikeHoopHitBook, ent, now) then return 0 end
  N.mark(ply.SpikeHoopHitBook, ent, now, N.HOOP_IMMUNE)
  local d = ent:WorldSpaceCenter() - ply:GetPos()
  d.z = 0
  if d:LengthSqr() < 1e-6 then d = ply:GetForward() end
  d:Normalize()
  local amt = D.Hit(ply, ent, "flinch", "club", d, ent:WorldSpaceCenter())
  if kind == "npc" and IsValid(ent) and ent.SetVelocity then
    ent:SetVelocity(d * N.HOOP_KNOCK + Vector(0, 0, N.HOOP_KNOCK_UP))
  end
  return amt
end

-- NPCs / NextBots the slingback may aim at and home onto (CHOICE: vanilla only aims at monkeys). Aim point = body
-- centre. Empty while spike_gadget_damage is 0.
function D.SlingTargets(ply, out)
  out = out or {}
  if not D.On() then return out end
  for _, e in ipairs(ents.GetAll()) do
    if IsValid(e) and (e:IsNPC() or (e.IsNextBot and e:IsNextBot())) and D.Kind(e, ply) == "npc" then
      local c = e:WorldSpaceCenter()
      out[#out + 1] = {ent = e, pos = {x = c.x, y = c.y, z = c.z}}
    end
  end
  return out
end

-- NPCs and props near Spike for the hoop ring: {ent, x, y, z, r, npc} (body = the AABB's centre, half its narrower
-- width; GUESS like the pellets' players).
function D.Near(ply, radius)
  local out = {}
  if not D.On() then return out end
  for _, e in ipairs(ents.FindInSphere(ply:GetPos(), radius)) do
    local k = D.Kind(e, ply)
    if k then
      local mn, mx = e:WorldSpaceAABB()
      local c = (mn + mx) / 2
      out[#out + 1] = {ent = e, x = c.x, y = c.y, z = c.z, r = math.min(mx.x - mn.x, mx.y - mn.y) / 2,
                       halfH = (mx.z - mn.z) / 2,                 -- helper/hitshape: the flat test's half height
                       npc = k == "npc", gmod = true}
    end
  end
  return out
end

return D
