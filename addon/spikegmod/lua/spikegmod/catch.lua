-- Server: swings, hit tests, stun/flinch/catch effects, counters. Used by the club and net SWEPs.
local G = SpikeGmod.GadgetRules
local Catch = {}
SpikeGmod.Catch = Catch

-- Lift only a freeze we set ourselves (an admin freeze stays).
local function releaseFreeze(ply)
  ply.SpikeStunned = false
  ply:SetNWFloat("SpikeStunEnd", 0)                 -- stun pose off (player.lua / anim_state.lua)
  if ply.SpikeFrozeIt then
    ply.SpikeFrozeIt = false
    ply:Freeze(false)
  end
end

local function stunPlayer(ply)
  if ply.SpikeStunned then return end -- never restart a running stun (no chain-freeze)
  ply.SpikeStunned = true
  ply:SetNWFloat("SpikeStunStart", CurTime())       -- stun pose on (knock-down chain, anim_state.lua)
  ply:SetNWFloat("SpikeStunEnd", CurTime() + G.STUN_TIME)
  ply.SpikeFrozeIt = not ply:IsFrozen()
  if ply.SpikeFrozeIt then ply:Freeze(true) end
  local fx = EffectData()
  fx:SetOrigin(ply:GetPos() + Vector(0, 0, ply:OBBMaxs().z + 8))
  util.Effect("spikegmod_stun", fx)
  timer.Create("spikegmod_unstun_" .. ply:EntIndex(), G.STUN_TIME, 1, function()
    if not IsValid(ply) then return end
    releaseFreeze(ply)
    ply.SpikeStunImmuneUntil = CurTime() + G.STUN_IMMUNE
  end)
end

local function unstun(ply)
  timer.Remove("spikegmod_unstun_" .. ply:EntIndex())
  if IsValid(ply) then releaseFreeze(ply) end
end

function Catch.ClearSwing(ply)
  if not IsValid(ply) then return end
  if SpikeGmod.InputSV then SpikeGmod.InputSV.Reset(ply) end
  timer.Remove("spikegmod_hit_" .. ply:EntIndex())
  ply:SetNWString("SpikeSwingKind", "")
  ply:SetNWFloat("SpikeSwingStart", 0)
end

local function onDeath(ply)
  unstun(ply)
  Catch.ClearSwing(ply)
end

hook.Add("PlayerDeath", "spikegmod_unstun_death", onDeath)
hook.Add("PlayerSilentDeath", "spikegmod_unstun_silent", onDeath)
hook.Add("PlayerDisconnected", "spikegmod_unstun_leave", onDeath)
hook.Add("PlayerSpawn", "spikegmod_spawn_protect", function(ply)
  ply.SpikeProtectedUntil = CurTime() + G.SPAWN_PROTECT
end)

local function describe(ent)
  local isPly = ent:IsPlayer()
  return {
    isPlayer = isPly,
    isMonkey = ent.SpikeMonkey == true,
    caught = ent.SpikeMonkey == true and ent.GetCaught and ent:GetCaught() or false,
    spawnProtectedUntil = ent.SpikeProtectedUntil,
    stunned = ent.SpikeStunned == true,
    stunImmuneUntil = ent.SpikeStunImmuneUntil,
    -- [helper/victory-warp] a winner hidden after the warp-out cannot be hit
    alive = (not isPly) or (ent:Alive() and not (SpikeGmod.Victory and SpikeGmod.Victory.Hidden(ent))),
  }
end

-- CHOICE (G.FLINCH_IMMUNE): the spin on a player. No vanilla data (Spike's club never hits Spike): mirror the
-- monkey's flinch: a view kick and the hit sparks, no freeze, no pose; then club immunity for 30 ticks.
local function flinchPlayer(ply)
  ply:ViewPunch(Angle(-6, 0, 0))                    -- GUESS strength
  ply.SpikeStunImmuneUntil = math.max(ply.SpikeStunImmuneUntil or 0, CurTime() + G.FLINCH_IMMUNE)
  local fx = EffectData()
  fx:SetOrigin(ply:GetPos() + Vector(0, 0, ply:OBBMaxs().z + 8))
  util.Effect("spikegmod_stun", fx)
end

-- what = G.on_club's answer: "flinch" (spin, attack type 0x14), "stun" (swing, 0x24) or "long_stun" (the ground
-- pound's 0x0734, helper/poundnet: the monkey brain's long stun, as the explosive pellet's).
local function applyClub(ply, ent, t, what)
  if t.isMonkey then
    if what == "flinch" then ent:Flinch()
    elseif what == "long_stun" and ent.StunLong then ent:StunLong()
    else ent:Stun() end
  elseif what == "flinch" then flinchPlayer(ent)
  else stunPlayer(ent) end
end

local function applyNet(ply, ent, t)
  if t.isMonkey then
    if ent:Catch(ply) then ply:SetNWInt("MonkeyCatches", ply:GetNWInt("MonkeyCatches", 0) + 1) end
  else
    local fx = EffectData()
    fx:SetOrigin(ent:GetPos())             -- [helper/catchfx] the feet, as for a monkey (the effect adds 16 u)
    fx:SetMagnitude(math.random(0, 65535))  -- [helper/catchfx] the effect's LCG seed (no capture copy: flags 0)
    util.Effect("spikegmod_catch", fx)
    unstun(ent)
    ent:KillSilent()
    timer.Simple(0, function() if IsValid(ent) then ent:Spawn() end end)
    ply:SetNWInt("PlayerCatches", ply:GetNWInt("PlayerCatches", 0) + 1)
  end
end

-- [helper/hitshape] The body an attack is tested against (core/gadget_rules.lua flat_hit): monkeys and Spike players
-- the vanilla bodies (monkey_body / spike_body with his movement class), everything else (NPCs, props, other models'
-- players) the cylinder of its world AABB (CHOICE). Returns {x, y, z (centre), r, halfH}.
local function posture(ply)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st and st.class or nil
end
function SpikeGmod.HitBody(ent)
  local p = ent:GetPos()
  if ent.SpikeMonkey == true then return G.monkey_body({x = p.x, y = p.y, z = p.z}) end
  if ent:IsPlayer() and SpikeGmod.IsSpike and SpikeGmod.IsSpike(ent) then
    return G.spike_body({x = p.x, y = p.y, z = p.z}, posture(ent))
  end
  local mn, mx = ent:WorldSpaceAABB()
  return G.aabb_body(mn, mx)
end
-- The same as a monkey-attack target (core/monkey_attack.lua target_body): feet + posture, or a GMod-only body.
function SpikeGmod.HitTarget(ply)
  local p = ply:GetPos()
  local t = {x = p.x, y = p.y, z = p.z}
  if SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply) then t.posture = posture(ply) else t.body = SpikeGmod.HitBody(ply) end
  return t
end
local function bodyTg(b)   -- a HitBody as GadgetRules.in_reach's tg
  return {mins = {x = b.x, y = b.y, z = b.z}, maxs = {x = b.x, y = b.y, z = b.z}, radius = b.r, halfH = b.halfH,
          centerZ = b.z}
end

-- [helper/rcblast] Line-of-sight traces of the hit tests: the RC car's box (SOLID_BBOX) must not hide a monkey behind
-- it (vanilla bodies have no line of sight at all).
local function losFilter(ply)
  return function(e) return e ~= ply and e.SpikeRCCar ~= true and e.SpikeDispenser ~= true end   -- [helper/dispenser] too
end

-- [helper/rcblast] Which core/rccar.lua BLOWN_BY source a club / net hit volume is.
local function carSource(kind, volKey)
  if kind ~= "club" then return "net" end
  if volKey == "spin" or volKey == "crawl_club" then return volKey end
  return "club"   -- also the ground pound's body (pound_club: kind 6 like the swing, EXE 0x80078088 has no owner test)
end

-- [helper/rcblast] A club / net hit volume on an RC car (any player's, the swinger's own too: EXE 0x80078088 has no
-- owner test). The vanilla flat body test per volume (core/rccar.lua volume_touches); no line of sight (vanilla has
-- none). The net never (kind 8 reaches monkeys only). Returns true when the car blows up.
function Catch.CarHit(ply, car, kind, opts, sw)
  local RC = SpikeGmod.RCCar
  if not RC or not car.GadgetHit or car.gone then return false end
  local src = carSource(kind, opts and opts.vol)
  if not RC.BLOWN_BY[src] then return false end
  local vols = opts and opts.vol and G.VOL[opts.vol] or (kind == "club" and G.CLUB_SPHERES) or nil
  if not vols then return false end
  local p = car:GetPos()
  local feet = {x = p.x, y = p.y, z = p.z}
  for _, s in ipairs(vols) do
    if RC.volume_touches(sw, s, feet) then
      if opts and opts.done then opts.done[car] = true end
      return car:GadgetHit(ply, src)
    end
  end
  return false
end

-- [helper/dispenser] A club hit volume on a cookie dispenser (EXE 0x80078088 -> 0x80078C9C: the club is a kind-6
-- attack, it marks the world hit object; the dispenser then checks Spike's distance, core/dispenser.lua). The box test
-- per volume (core/dispenser.lua volume_touches); no line of sight (vanilla has none). The net never (kind 8).
function Catch.DispenserHit(ply, ent, kind, opts, sw)
  local Dc = SpikeGmod.DispenserCore
  if kind ~= "club" or not Dc or not SpikeGmod.DispenserHit then return false end
  local vols = opts and opts.vol and G.VOL[opts.vol] or G.CLUB_SPHERES
  local p = ent:GetPos()
  local base = {x = p.x, y = p.y, z = p.z}
  for _, s in ipairs(vols) do
    if Dc.volume_touches(sw, s, base) then
      if opts and opts.done then opts.done[ent] = true end
      return SpikeGmod.DispenserHit(ply, ent, carSource(kind, opts and opts.vol))
    end
  end
  return false
end

-- Server hit test. Old path: once per swing, aimed by the eye yaw, every sphere of the gadget. Vanilla path
-- (input_sv.lua): on each vanilla hit tick (core/swing.lua M.HIT) with opts = {yaw = Spike's facing, vol = hit volume
-- key (core/gadget_rules.lua M.VOL), done = set of entities already hit by this swing (each is hit once)}.
function Catch.HitTest(ply, kind, opts)
  if not IsValid(ply) or not ply:Alive() then return end
  local vol = opts and opts.vol and G.VOL[opts.vol] or nil
  local reach = G.reach(kind, opts and opts.vol)
  local rule = kind == "club" and G.on_club or G.on_net
  local apply = kind == "club" and applyClub or applyNet
  local pvp = GetConVar("spike_pvp"):GetBool()
  local eye = ply:EyePos()
  local origin = ply:GetPos()
  local fwd = Angle(0, opts and opts.yaw or ply:EyeAngles().y, 0):Forward() -- yaw only: looking down at a monkey must not shorten reach
  local sw = {x = origin.x, y = origin.y, eyeZ = eye.z, feetZ = origin.z, fx = fwd.x, fy = fwd.y}
  -- Broad phase only (generous radius); G.in_reach decides. FindInCone tested the target ORIGIN (its feet) from
  -- the eye, so short monkeys in front fell outside the radius.
  local found = ents.FindInSphere(origin, reach + 32)
  local now = CurTime()
  for _, ent in ipairs(found) do
    if IsValid(ent) and ent ~= ply and (ent:IsPlayer() or ent.SpikeMonkey == true)
        and not (opts and opts.done and opts.done[ent]) then
      local t = describe(ent)
      local tg = bodyTg(SpikeGmod.HitBody(ent))   -- helper/hitshape: vanilla monkey / Spike bodies, AABB for others
      local what = G.in_reach(sw, tg, kind, vol) and G.can_affect(t, now, pvp, kind) and rule(t, opts and opts.vol)
      if what then
        local tr = util.TraceLine({start = eye, endpos = ent:WorldSpaceCenter(), filter = losFilter(ply), mask = MASK_SHOT})
        if tr.Entity == ent or not tr.Hit then
          if opts and opts.done then opts.done[ent] = true end
          apply(ply, ent, t, what)
        end
      end
    elseif IsValid(ent) and ent.SpikeRCCar == true and not (opts and opts.done and opts.done[ent]) then
      Catch.CarHit(ply, ent, kind, opts, sw)        -- helper/rcblast: the club blows up an RC car
    elseif IsValid(ent) and ent.SpikeDispenser == true then
      if not (opts and opts.done and opts.done[ent]) then
        Catch.DispenserHit(ply, ent, kind, opts, sw)  -- [helper/dispenser] the club gets cookies out
      end
    elseif IsValid(ent) and ent ~= ply and not ent:IsPlayer() and ent.SpikeMonkey ~= true
        and not (opts and opts.done and opts.done[ent]) then
      Catch.NpcHit(ply, ent, kind, opts, sw, eye)   -- helper/npcdmg: NPCs, NextBots, props
    end
  end
end

-- helper/npcdmg (docs/npc_damage.md): a club / net hit volume on a GMod NPC, NextBot or prop. Same volume, same tick
-- and the same one-hit-per-swing set as the monkeys; target body = its AABB (gadget_rules body() default). Club:
-- DMG_CLUB of the volume's weight (swing stun 20, spin flinch 15) pushed along the swing; net: a catch (helper/npccatch,
-- NpcDamage.NetCatch) or, for props / NO_CATCH classes / spike_net_catch_npcs 0, a light hit (CHOICE).
function Catch.NpcHit(ply, ent, kind, opts, sw, eye)
  local D = SpikeGmod.NpcDamage
  if not D or not D.Kind(ent, ply) then return false end
  local vol = opts and opts.vol and G.VOL[opts.vol] or nil
  local tg = bodyTg(SpikeGmod.HitBody(ent))       -- helper/hitshape: the AABB cylinder (CHOICE)
  if not G.in_reach(sw, tg, kind, vol) then return false end
  local c = ent:WorldSpaceCenter()
  local tr = util.TraceLine({start = eye, endpos = c, filter = losFilter(ply), mask = MASK_SHOT})
  if tr.Hit and tr.Entity ~= ent then return false end
  if opts and opts.done then opts.done[ent] = true end
  -- helper/npccatch: the net catches an NPC / NextBot like a monkey (spike_net_catch_npcs, blacklist CHOICE)
  if kind == "net" and D.NetAction and D.NetAction(ent, ply) == "catch" then return D.NetCatch(ply, ent) end
  local N = SpikeGmod.NpcDamageCore
  local d = N.club_dir(opts and opts.vol, sw.fx, sw.fy, {x = sw.x, y = sw.y}, {x = c.x, y = c.y})
  local effect = kind == "net" and "net" or G.club_effect(opts and opts.vol)
  return D.Hit(ply, ent, effect, "club", Vector(d.x, d.y, d.z), tr.Hit and tr.HitPos or c) > 0
end

-- [helper/sounds2] The Water Net's catch body (spikegmod/waternet.lua, vanilla list-8 body of 0x8007C6CC: the net's
-- catch, kind 8) at pos with radius r (GMod units) this tick. Same test as the land net's (flat: horizontal distance
-- < r + target radius, vertical gap < r + half height; core/waternet.lua hits) and the same effects: monkeys caught
-- in any state, players with spike_pvp, GMod NPCs / NextBots via the net's NPC catch (helper/npccatch). No line of
-- sight test (vanilla bodies have none). done = entities already caught by this net (each once). Returns the count.
local function aabbTarget(ent)
  local mn, mx = ent:WorldSpaceAABB()
  return {x = (mn.x + mx.x) / 2, y = (mn.y + mx.y) / 2, z = (mn.z + mx.z) / 2,
          radius = math.min(mx.x - mn.x, mx.y - mn.y) / 2, halfH = (mx.z - mn.z) / 2}
end
function Catch.WaterNetHit(ply, pos, r, done)
  if not IsValid(ply) or not ply:Alive() then return 0 end
  local W = SpikeGmod.WaterNetCore
  local body = {x = pos.x, y = pos.y, z = pos.z, r = r}
  local pvp = GetConVar("spike_pvp"):GetBool()
  local now, n = CurTime(), 0
  for _, ent in ipairs(ents.FindInSphere(pos, r + 80)) do
    if IsValid(ent) and ent ~= ply and not (done and done[ent]) then
      if ent:IsPlayer() or ent.SpikeMonkey == true then
        local t = describe(ent)
        local hb = SpikeGmod.HitBody(ent)            -- helper/hitshape: Spike players get Spike's body
        local tg = {x = hb.x, y = hb.y, z = hb.z, radius = hb.r, halfH = hb.halfH}
        if W.hits(body, tg) and G.can_affect(t, now, pvp, "net") and G.on_net(t) then
          if done then done[ent] = true end
          applyNet(ply, ent, t)
          n = n + 1
        end
      else
        local D = SpikeGmod.NpcDamage
        if D and D.Kind and D.Kind(ent, ply) and D.NetAction and D.NetAction(ent, ply) == "catch"
           and W.hits(body, aabbTarget(ent)) then
          if done then done[ent] = true end
          D.NetCatch(ply, ent)
          n = n + 1
        end
      end
    end
  end
  return n
end

-- A slingback pellet or blast touched ent (entities/spike_slingback_shot.lua). attack = the vanilla attack word
-- (core/gadget_rules.lua SLING_KIND / SLING_BLAST_ATTACK); the monkey's reaction by attack & 0xF0 (EXE 0x800420C4):
-- normal pellet 0xD02 -> flinch (as the club spin), homing 0xF24 -> stun, explosive / blast 0xE36 -> long stun.
-- [helper/monkeys3] the long stun is the brain's own now (85 ticks, 90-tick immunity: MonkeyBrain.STUN_LONG_PARTS,
-- EXE 0x800420C4 / 0x800418F0 / 0x80035C30; before it was the 50-tick club stun, CHOICE). Players (spike_pvp): the
-- same mapping onto the club's player effects (flinch = view kick + 30-tick immunity, stun = the club freeze);
-- vanilla has no data (no other players). Returns the effect applied or nil.
-- helper/npcdmg: opts = {dtype = "bullet" | "blast" | "club", dir = Vector, pos = Vector} for GMod NPCs / NextBots /
-- props (docs/npc_damage.md): damage by the attack word's weight (core/npc_damage.lua), returns "npc_hit".
function Catch.SlingHit(by, ent, attack, opts)
  if not IsValid(ent) then return nil end
  if ent.SpikeDispenser == true then                                -- [helper/dispenser] cookies (never a blast: kind 17)
    if opts and opts.dtype == "blast" then return nil end
    return SpikeGmod.DispenserHit and SpikeGmod.DispenserHit(by, ent, opts and opts.source or "pellet") and "dispenser" or nil
  end
  if ent.SpikeRCCar == true then                                    -- helper/rcblast: blows up (core/rccar.lua BLOWN_BY)
    return ent.GadgetHit and ent:GadgetHit(by, opts and opts.source or "pellet") and "car" or nil
  end
  if not ent:IsPlayer() and ent.SpikeMonkey ~= true then            -- helper/npcdmg
    local D = SpikeGmod.NpcDamage
    if not D then return nil end
    local N = SpikeGmod.NpcDamageCore
    local dir = opts and opts.dir or (IsValid(by) and (ent:WorldSpaceCenter() - by:GetPos()) or Vector(1, 0, 0))
    local dealt = D.Hit(by, ent, N.effect_of(attack), opts and opts.dtype or "bullet", dir, opts and opts.pos)
    return dealt > 0 and "npc_hit" or nil
  end
  local t = describe(ent)
  if not G.can_affect(t, CurTime(), GetConVar("spike_pvp"):GetBool(), "club") then return nil end
  local what = G.attack_effect(attack)
  if t.isMonkey then
    if what == "flinch" then ent:Flinch()
    elseif what == "long_stun" and ent.StunLong then ent:StunLong()   -- [helper/monkeys3]
    else ent:Stun() end
  elseif t.isPlayer then
    if what == "flinch" then flinchPlayer(ent) else stunPlayer(ent) end
  else
    return nil
  end
  return what
end

function Catch.StartSwing(ply, kind, wep)
  local start = CurTime()
  ply:SetNWString("SpikeSwingKind", kind)
  ply:SetNWFloat("SpikeSwingStart", start)
  local id = ply:EntIndex()
  timer.Create("spikegmod_hit_" .. id, G.hit_time(kind), 1, function()
    local ok = IsValid(ply) and IsValid(wep) and G.swing_valid({
      valid = true,
      alive = ply:Alive(),
      sameWeapon = ply:GetActiveWeapon() == wep,
      sameStart = ply:GetNWFloat("SpikeSwingStart", 0) == start,
      frozen = ply:IsFrozen(),
    })
    if ok then Catch.HitTest(ply, kind) end
  end)
  timer.Create("spikegmod_swingend_" .. id, G.chain_length(kind), 1, function()
    if IsValid(ply) and ply:GetNWFloat("SpikeSwingStart", 0) == start then
      ply:SetNWString("SpikeSwingKind", "")
    end
  end)
  return G.chain_length(kind)
end
