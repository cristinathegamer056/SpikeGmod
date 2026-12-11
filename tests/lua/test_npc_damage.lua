-- helper/npcdmg: Spike's gadgets on GMod NPCs / NextBots / props (docs/npc_damage.md). Pure rules
-- (core/npc_damage.lua), the server glue (spikegmod/npc_damage.lua), the club / net hit test and SlingHit
-- (spikegmod/catch.lua), the pellet entity (entities/spike_slingback_shot.lua) and the hoop ring (input_sv.lua), all
-- on small stubs of the GMod API defined here.
local T = {}
local L = "addon/spikegmod/lua/"

-- ------------------------------------------------------------------ stubs
local VEC = {}
VEC.__index = VEC
local function V(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VEC) end
VEC.__add = function(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end
VEC.__sub = function(a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end
VEC.__mul = function(a, b)
  if type(a) == "number" then a, b = b, a end
  return V(a.x * b, a.y * b, a.z * b)
end
VEC.__div = function(a, b) return V(a.x / b, a.y / b, a.z / b) end
function VEC:Length() return math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2) end
function VEC:LengthSqr() return self.x ^ 2 + self.y ^ 2 + self.z ^ 2 end
function VEC:Distance(o) return (self - o):Length() end
function VEC:Normalize() local l = self:Length() if l > 0 then self.x, self.y, self.z = self.x / l, self.y / l, self.z / l end end
function VEC:Angle() return {RotateAroundAxis = function() end, Up = function() return V(0, 0, 1) end} end
local function A(p, y, r)
  return {p = p, y = y, r = r, Forward = function()
    local a = math.rad(y)
    return V(math.cos(a), math.sin(a), 0)
  end}
end

local E = {}
E.__index = E
function E:IsValid() return not self.removed end
function E:GetClass() return self.class end
function E:GetPos() return self.pos end
function E:SetPos(p) self.pos = p end
function E:SetAngles() end
function E:IsPlayer() return self.isPlayer == true end
function E:IsNPC() return self.isNPC == true end
function E:IsNextBot() return self.isNextBot == true end
function E:IsWeapon() return self.isWeapon == true end
function E:IsWorld() return false end
function E:GetOwner() return self.owner end
function E:GetParent() return self.parent end
function E:GetMoveType() return self.movetype or 0 end
function E:GetPhysicsObject() return self.phys end
function E:Health() return self.hp or 0 end
function E:GetMaxHealth() return self.maxhp or 0 end
function E:GetNPCState() return self.npcstate or 1 end
function E:Alive() return self.alive ~= false end
function E:EyePos() return self.pos + V(0, 0, 44) end
function E:EyeAngles() return A(0, self.yaw or 0, 0) end
function E:GetForward() return A(0, self.yaw or 0, 0).Forward() end
function E:GetActiveWeapon() return self.wep end
function E:WorldSpaceAABB() return self.pos + self.mins, self.pos + self.maxs end
function E:WorldSpaceCenter() return self.pos + (self.mins + self.maxs) / 2 end
function E:OBBMins() return self.mins end
function E:OBBMaxs() return self.maxs end
function E:TakeDamageInfo(d) self.taken = self.taken or {}; self.taken[#self.taken + 1] = d; self.hp = (self.hp or 0) - d.dmg end
function E:SetVelocity(v) self.kick = v end
function E:Stun() self.stuns = (self.stuns or 0) + 1 end
function E:Flinch() self.flinches = (self.flinches or 0) + 1 end
function E:GetCaught() return false end
function E:Remove() self.removed = true end
function E:SetNPCState(v) self.npcstate = v end
function E:ClearSchedule() self.cleared = true end
function E:SetEnemy(v) self.enemySet, self.enemy = true, v end
function E:StopMoving() self.stopped = true end
function E:GetNWInt(k, d) return (self.nw or {})[k] or d end
function E:SetNWInt(k, v) self.nw = self.nw or {}; self.nw[k] = v end

local W
local add
local function setup(opts)
  opts = opts or {}
  W = {ents = {}, now = 10, scale = opts.scale or 1, block = nil, catch = opts.catch ~= false, cvars = {},
       hooks = {}, timers = {}, effects = {}}
  Vector, Angle = V, A
  IsValid = function(e) return type(e) == "table" and e.IsValid ~= nil and e:IsValid() end
  CurTime = function() return W.now end
  SERVER, CLIENT = true, false
  DMG_CLUB, DMG_BULLET, DMG_BLAST = 128, 2, 64
  NPC_STATE_NONE = 0   -- no NULL global here: other test files rely on it being unset
  MOVETYPE_VPHYSICS, NPC_STATE_DEAD, MASK_SHOT, MASK_SOLID, MASK_SOLID_BRUSHONLY = 6, 7, 1, 2, 3
  FCVAR_ARCHIVE, FCVAR_NOTIFY = 128, 256
  CreateConVar = function(name)
    W.cvars[name] = true
    if name == "spike_gadget_damage" then W.cvname = name end
    return {GetFloat = function() return W.scale end, GetBool = function() return W.catch end}
  end
  GetConVar = function() return {GetBool = function() return opts.pvp == true end} end
  hook = {Add = function() end, Run = function(name, ...) W.hooks[#W.hooks + 1] = {name, ...} end}
  timer = {Create = function() end, Remove = function() end,
           Simple = function(t, fn) W.timers[#W.timers + 1] = {t, fn} end}
  DamageInfo = function()
    local d = {}
    function d:SetDamage(v) self.dmg = v end
    function d:SetDamageType(v) self.type = v end
    function d:SetAttacker(v) self.attacker = v end
    function d:SetInflictor(v) self.inflictor = v end
    function d:SetDamageForce(v) self.force = v end
    function d:SetDamagePosition(v) self.pos = v end
    return d
  end
  EffectData = function()
    return {SetOrigin = function(self, p) self.origin = p end, SetScale = function() end, SetMagnitude = function() end}
  end
  util = {Effect = function(name, fx) W.effects[#W.effects + 1] = {name, fx.origin} end,
          TraceLine = function(t) return W.trace and W.trace(t) or {Hit = false} end}
  ents = {FindInSphere = function(c, r)
            local o = {}
            for _, e in ipairs(W.ents) do if not e.removed and e:WorldSpaceCenter():Distance(c) <= r + 64 then o[#o + 1] = e end end
            return o
          end,
          GetAll = function() local o = {} for _, e in ipairs(W.ents) do if not e.removed then o[#o + 1] = e end end return o end,
          FindByClass = function() return {} end}
  SpikeGmod = {}
  SpikeGmod.GadgetRules = dofile(L .. "spikegmod/core/gadget_rules.lua")
  SpikeGmod.NpcDamageCore = dofile(L .. "spikegmod/core/npc_damage.lua")
  dofile(L .. "spikegmod/npc_damage.lua")
  dofile(L .. "spikegmod/catch.lua")
  W.ply = add("player", {isPlayer = true, mins = V(-16, -16, 0), maxs = V(16, 16, 72), yaw = 0})
  W.ply.wep = add("spike_club", {isWeapon = true, owner = W.ply})
  return W
end

function add(class, f)
  local e = setmetatable({class = class, pos = V(0, 0, 0), mins = V(-16, -16, 0), maxs = V(16, 16, 72)}, E)
  for k, v in pairs(f or {}) do e[k] = v end
  W.ents[#W.ents + 1] = e
  return e
end

local function npc(x, y, f)
  local t = {isNPC = true, hp = 40, pos = V(x, y, 0)}
  for k, v in pairs(f or {}) do t[k] = v end
  return add("npc_citizen", t)
end
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- ------------------------------------------------------------------ pure rules
function T.test_damage_table_follows_vanilla_hit_weights()
  local N = dofile(L .. "spikegmod/core/npc_damage.lua")
  -- monkey HP -300 flinch / -400 stun / -500 long stun (EXE 0x80041280), / 20; the net a light 5 (CHOICE)
  assert(N.amount("flinch", 1) == 15 and N.amount("stun", 1) == 20 and N.amount("long_stun", 1) == 25)
  assert(N.amount("net", 1) == 5)
  assert(N.amount("long_stun", 1) > N.amount("stun", 1) and N.amount("stun", 1) > N.amount("flinch", 1))
  assert(N.amount("stun", 2) == 40 and N.amount("stun", 0) == 0 and N.amount("stun", -1) == 0)
  -- attack words: club 0x24 stun, spin 0x14 flinch, pellet 0xD02 flinch, homing 0xF24 stun, explosive 0xE36 long,
  -- hoop 0x12 flinch
  local want = {[0x24] = "stun", [0x14] = "flinch", [0xD02] = "flinch", [0xF24] = "stun", [0xE36] = "long_stun",
                [0x12] = "flinch"}
  for a, e in pairs(want) do assert(N.effect_of(a) == e, a) end
end

function T.test_classify_who_else_counts()
  local N = dofile(L .. "spikegmod/core/npc_damage.lua")
  assert(N.classify({class = "npc_citizen", npc = true, health = 40}) == "npc")
  assert(N.classify({class = "my_nextbot", nextbot = true, health = 100}) == "npc")
  assert(N.classify({class = "npc_turret_floor", npc = true, health = 0, physics = true}) == "npc")
  assert(N.classify({class = "prop_physics", physics = true}) == "prop")
  assert(N.classify({class = "func_breakable", health = 30}) == "prop")
  assert(N.classify({class = "npc_zombie", npc = true, dead = true}) == nil)
  assert(N.classify({class = "player", player = true}) == nil, "players keep their own rules (spike_pvp)")
  assert(N.classify({class = "spike_monkey", monkey = true, nextbot = true}) == nil, "monkeys keep theirs")
  assert(N.classify({class = "player", self = true}) == nil, "never Spike himself")
  assert(N.classify({class = "spike_pickup", physics = true}) == nil, "our own entities are left alone")
  assert(N.classify({class = "weapon_smg1", held = true, physics = true}) == nil)
  assert(N.classify({class = "prop_dynamic"}) == nil)
end

function T.test_force_and_club_direction()
  local N = dofile(L .. "spikegmod/core/npc_damage.lua")
  local f = N.force({x = 3, y = 0, z = 0}, 20)
  assert(near(f.x, 6000) and f.y == 0 and f.z == 0)
  local d = N.club_dir("club_f5", 1, 0, {x = 0, y = 0}, {x = 0, y = 50})
  assert(d.x == 1 and d.y == 0, "swing: along the facing")
  d = N.club_dir("spin", 1, 0, {x = 0, y = 0}, {x = 0, y = 50})
  assert(d.x == 0 and d.y == 50, "spin: away from Spike")
  local book = {}
  assert(N.ready(book, "e", 0)); N.mark(book, "e", 0, 1)
  assert(not N.ready(book, "e", 0.5) and N.ready(book, "e", 1))
end

-- ------------------------------------------------------------------ club / net (catch.lua)
function T.test_club_swing_hurts_npc_once_per_swing_and_credits_spike()
  setup()
  assert(W.cvname == "spike_gadget_damage")
  local n = npc(50, 0)
  local done = {}
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = done})
  assert(n.taken and #n.taken == 1, "hit")
  local d = n.taken[1]
  assert(d.dmg == 20 and d.type == DMG_CLUB, d.dmg)
  assert(d.attacker == W.ply and d.inflictor == W.ply.wep, "attacker = Spike, inflictor = the club")
  assert(near(d.force.x, 6000) and near(d.force.y, 0), "pushed along the swing")
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f6", done = done})
  assert(#n.taken == 1, "one hit per target per swing")
  assert(W.ply.taken == nil and W.ply.wep.taken == nil, "never Spike or his club")
end

function T.test_club_misses_out_of_reach_or_behind_a_wall()
  setup()
  local far = npc(200, 0)
  local behind = npc(-50, 0)
  local walled = npc(0, 50)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(far.taken == nil and behind.taken == nil and walled.taken == nil)
  local n = npc(50, 0)
  local wall = add("worldspawn")
  W.trace = function() return {Hit = true, Entity = wall, HitPos = V(30, 0, 40)} end
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(n.taken == nil, "line of sight blocked")
end

function T.test_spin_flinch_weight_pushes_outward()
  setup()
  local n = npc(0, 50)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "spin", done = {}})
  assert(n.taken and n.taken[1].dmg == 15, "spin = flinch weight")
  assert(near(n.taken[1].force.x, 0) and n.taken[1].force.y > 0, "away from Spike")
end

function T.test_net_gives_a_light_hit_when_catching_is_off_and_monkeys_stay_vanilla()
  setup({catch = false})
  local n = npc(60, 0)
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  assert(n.taken and n.taken[1].dmg == 5 and n.taken[1].type == DMG_CLUB)
  setup()
  local m = add("spike_monkey", {SpikeMonkey = true, isNextBot = true, pos = V(50, 0, 0)})
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(m.stuns == 1 and m.taken == nil, "monkey: vanilla stun, no GMod damage")
end

function T.test_crawl_swing_and_old_path_hit_npcs()
  setup()
  local n = npc(64, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "crawl_club", done = {}})
  assert(n.taken and n.taken[1].dmg == 20)
  setup()
  n = npc(50, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club")       -- attack-button path: one test per swing
  assert(n.taken and #n.taken == 1 and n.taken[1].dmg == 20)
end

function T.test_scale_convar()
  setup({scale = 0})
  local n = npc(50, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(n.taken == nil, "spike_gadget_damage 0: NPCs left alone")
  setup({scale = 0.5})
  n = npc(50, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(n.taken[1].dmg == 10)
end

function T.test_props_pushed_dead_and_held_skipped()
  setup()
  local physOK = {IsValid = function() return true end, IsMoveable = function() return true end,
                  ApplyForceOffset = function(self, f) self.pushed = f end}
  local prop = add("prop_physics", {movetype = MOVETYPE_VPHYSICS, phys = physOK, pos = V(50, 10, 0)})
  local sentPhys = {IsValid = physOK.IsValid, IsMoveable = physOK.IsMoveable, ApplyForceOffset = physOK.ApplyForceOffset}
  local sent = add("sent_ball", {movetype = MOVETYPE_VPHYSICS, phys = sentPhys, pos = V(50, -10, 0)})
  local dead = npc(50, 0, {npcstate = NPC_STATE_DEAD})
  local gun = add("weapon_smg1", {isWeapon = true, owner = dead, pos = V(45, 0, 0)})
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(prop.taken and prop.taken[1].force.x > 0 and physOK.pushed == nil, "prop_physics: engine push from the force")
  assert(sent.taken and sentPhys.pushed and sentPhys.pushed.x > 0, "scripted physics entity: pushed here")
  assert(dead.taken == nil and gun.taken == nil)
end

-- ------------------------------------------------------------------ slingback (SlingHit, pellet entity)
function T.test_sling_hit_weights_and_types()
  setup()
  local n = npc(100, 0)
  assert(SpikeGmod.Catch.SlingHit(W.ply, n, 0xD02, {dtype = "bullet", dir = V(1, 0, 0)}) == "npc_hit")
  assert(SpikeGmod.Catch.SlingHit(W.ply, n, 0xF24, {dtype = "bullet", dir = V(1, 0, 0)}) == "npc_hit")
  assert(SpikeGmod.Catch.SlingHit(W.ply, n, 0xE36, {dtype = "blast", dir = V(1, 0, 0)}) == "npc_hit")
  assert(n.taken[1].dmg == 15 and n.taken[1].type == DMG_BULLET)
  assert(n.taken[2].dmg == 20 and n.taken[2].type == DMG_BULLET)
  assert(n.taken[3].dmg == 25 and n.taken[3].type == DMG_BLAST)
  assert(SpikeGmod.Catch.SlingHit(W.ply, W.ply, 0xE36) == nil and W.ply.taken == nil, "never Spike (pvp off)")
end

local function loadShot()
  ENT = {}
  AddCSLuaFile = function() end
  dofile(L .. "entities/spike_slingback_shot.lua")
  local S = ENT
  ENT = nil
  local function mk(kind, target)
    local G = SpikeGmod.GadgetRules
    local e = setmetatable({}, {__index = function(t, k)
      if S[k] then return S[k] end
      return function() end
    end})
    e.Spike, e.Target, e.done, e.nextTick = W.ply, target, {}, W.now
    e.shot = G.sling_new(kind, {x = 0, y = 0, z = 20}, {x = 1, y = 0, z = 0}, target ~= nil)
    e.IsValid = function() return true end
    return e
  end
  return mk
end

local function fly(e, ticks)
  for _ = 1, ticks do W.now = W.now + 1 / 30 + 1e-6; e:Think() end
end

function T.test_pellet_hits_npc_with_bullet_damage_along_its_flight()
  setup()
  local mk = loadShot()
  local n = npc(120, 0)
  local e = mk(1)
  fly(e, 5)
  assert(n.taken and #n.taken == 1, "pellet body touched the NPC")
  assert(n.taken[1].dmg == 15 and n.taken[1].type == DMG_BULLET and n.taken[1].attacker == W.ply)
  assert(n.taken[1].force.x > 0, "along the flight, not the ricochet")
end

function T.test_pellet_trace_into_npc_counts_as_a_hit_and_prop_as_a_wall_hit()
  setup()
  local mk = loadShot()
  local n = npc(300, 0, {mins = V(-2, -2, 0), maxs = V(2, 2, 10)})   -- tiny body: only the trace finds it
  W.trace = function(t)
    if t.endpos.x >= 60 and t.start.x < 60 then return {Hit = true, Entity = n, HitPos = V(60, 0, 20)} end
    return {Hit = false}
  end
  local e = mk(1)
  fly(e, 3)
  assert(n.taken and n.taken[1].dmg == 15, "the trace's NPC is a body hit")
  setup()
  mk = loadShot()
  local phys = {IsValid = function() return true end, IsMoveable = function() return true end}
  local prop = add("prop_physics", {movetype = MOVETYPE_VPHYSICS, phys = phys, pos = V(400, 0, 0)})
  W.trace = function(t)
    if t.endpos.x >= 60 and t.start.x < 60 then return {Hit = true, Entity = prop, HitPos = V(60, 0, 20)} end
    return {Hit = false}
  end
  e = mk(3)
  fly(e, 3)
  assert(prop.taken and prop.taken[1].dmg == 20 and prop.taken[1].type == DMG_BULLET, "homing on a prop: stun weight")
  assert(e.shot.dead, "homing pellet gone at the wall")
end

function T.test_explosive_hits_then_blast_hits_others_once()
  setup()
  local mk = loadShot()
  local n = npc(120, 0)
  local phys = {IsValid = function() return true end, IsMoveable = function() return true end}
  local prop = add("prop_physics", {movetype = MOVETYPE_VPHYSICS, phys = phys, pos = V(140, 40, 0),
                                    mins = V(-8, -8, 0), maxs = V(8, 8, 16)})
  local n2 = npc(140, -60)
  local e = mk(2)
  fly(e, 20)
  assert(n.taken and #n.taken == 1 and n.taken[1].dmg == 25 and n.taken[1].type == DMG_BLAST, "direct hit once")
  assert(prop.taken and #prop.taken == 1 and prop.taken[1].type == DMG_BLAST, "blast pushes the prop")
  assert(prop.taken[1].force.y > 0, "away from the blast")
  assert(n2.taken and #n2.taken == 1 and n2.taken[1].dmg == 25)
  assert(W.ply.taken == nil, "no self damage (vanilla has none)")
end

function T.test_homing_targets_include_npcs()
  setup()
  local n = npc(200, 0)
  add("prop_physics", {movetype = MOVETYPE_VPHYSICS, phys = {IsValid = function() return true end,
      IsMoveable = function() return true end}})
  local out = SpikeGmod.NpcDamage.SlingTargets(W.ply, {})
  assert(#out == 1 and out[1].ent == n and out[1].pos.z == 36, "NPCs only, body centre")
  W.scale = 0
  assert(#SpikeGmod.NpcDamage.SlingTargets(W.ply, {}) == 0)
  -- a homing pellet locked on the NPC turns toward it
  W.scale = 1
  local mk = loadShot()
  n.pos = V(150, 150, 0)
  local e = mk(3, n)
  fly(e, 30)
  assert(n.taken and n.taken[1].dmg == 20, "homing pellet reached the NPC")
end

-- ------------------------------------------------------------------ hoop ring
function T.test_hoop_hit_immunity_and_knock()
  setup()
  local n = npc(30, 0)
  assert(SpikeGmod.NpcDamage.HoopHit(W.ply, n) == 15)
  assert(n.taken[1].type == DMG_CLUB and n.kick and n.kick.x > 0 and n.kick.z > 0)
  W.now = W.now + 0.5
  assert(SpikeGmod.NpcDamage.HoopHit(W.ply, n) == 0, "30-tick immunity")
  W.now = W.now + 0.6
  assert(SpikeGmod.NpcDamage.HoopHit(W.ply, n) == 15)
  local near = SpikeGmod.NpcDamage.Near(W.ply, 200)
  assert(#near == 1 and near[1].npc == true and near[1].r == 16 and near[1].z == 36)
end

-- input_sv.lua HoopTick on the bridge stubs: an NPC touched by the ring takes HoopHit and counts as contact, a prop
-- is hit but is no contact.
function T.test_hoop_tick_routes_npcs_and_props()
  local Stubs = dofile("tests/lua/tb_stubs.lua")
  local SW = Stubs.install("sv")
  local LS = L .. "spikegmod/"
  SpikeGmod.Gesture = dofile(LS .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(LS .. "core/swing.lua")
  SpikeGmod.CamCtl = dofile(LS .. "core/cam_ctl.lua")
  SpikeGmod.GadgetRules = dofile(LS .. "core/gadget_rules.lua")
  SpikeGmod.Hoop = dofile(LS .. "core/hoop.lua")
  SpikeGmod.Controls = dofile(LS .. "core/controls.lua")
  SpikeGmod.GestureOn = function() return true end
  SpikeGmod.Movement = {State = function() return {anim = "idle"} end, FacingYaw = function() return 0 end}
  local hits, sling = {}, {}
  SpikeGmod.Catch = {HitTest = function() end, SlingHit = function(_, e) sling[#sling + 1] = e end}
  local who = {npc = {}, prop = {}}
  SpikeGmod.NpcDamage = {
    Near = function() return {{ent = who.npc, x = 20, y = 0, z = 30, r = 16, npc = true, gmod = true}} end,
    HoopHit = function(_, e) hits[#hits + 1] = e return 15 end,
  }
  util = {AddNetworkString = function() end}
  local recv, rd = {}, {}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return SW.clock end
  hook.Run = function() end
  local IN = dofile(LS .. "input_sv.lua")
  local p = SW.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool, mt.SetNWEntity = mt.SetNWString, mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.GetNWEntity = mt.GetNWBool
  p.eye = {p = 0, y = 0, r = 0}
  p:Give("spike_hoop")
  local function msg(sum, m, spin)
    rd = {1, 1 + (spin and 2 or 0), 0, 0, sum, m}
    recv["spikegmod_gesture"](0, p)
  end
  local n = 0
  repeat msg(40, 127, true); SW.tick(1 / 30 + 1e-6); n = n + 1 until p.nw.SpikeHoopOn == true or n > 40
  assert(p.nw.SpikeHoopOn == true)
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  assert(#hits >= 1 and hits[1] == who.npc and #sling == 0, "the NPC goes through HoopHit, not SlingHit")
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  assert(p.SpikeHoopKnock, "an NPC is contact: Spike bounces")
  -- a prop: hit, but no contact
  SpikeGmod.NpcDamage.Near = function() return {{ent = who.prop, x = 20, y = 0, z = 30, r = 16, npc = false, gmod = true}} end
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  p.SpikeHoopKnock = nil
  local before = #hits
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  msg(0, 0, false); SW.tick(1 / 30 + 1e-6)
  assert(IN.Debug(p).hoop.st == 1, "still charged")
  assert(#hits > before and hits[#hits] == who.prop, "the prop is hit")
  assert(p.SpikeHoopKnock == nil, "a prop is no contact: no bounce")
end

-- ------------------------------------------------------------------ net catch (helper/npccatch)
local function runTimers()
  local t = W.timers; W.timers = {}
  for _, x in ipairs(t) do x[2]() end
end

local function hooksNamed(name)
  local o = {}
  for _, h in ipairs(W.hooks) do if h[1] == name then o[#o + 1] = h end end
  return o
end

function T.test_net_action_rules()
  local N = dofile(L .. "spikegmod/core/npc_damage.lua")
  assert(N.net_action("npc", "npc_citizen", true) == "catch")
  assert(N.net_action("npc", "npc_zombie", true) == "catch")
  assert(N.net_action("npc", "npc_manhack", true) == "catch", "manhacks are fine")
  assert(N.net_action("npc", "npc_antlionguard", true) == "catch")
  assert(N.net_action("npc", "some_nextbot", true) == "catch")
  for _, c in ipairs({"npc_strider", "npc_combinegunship", "npc_helicopter", "npc_combinedropship",
                      "npc_turret_floor", "npc_bullseye"}) do
    assert(N.net_action("npc", c, true) == "hit", c)
  end
  assert(N.net_action("npc", "npc_citizen", false) == "hit", "spike_net_catch_npcs 0: the old light hit")
  assert(N.net_action("prop", "prop_physics", true) == "hit", "props are never caught")
  assert(N.net_action(nil, "npc_citizen", true) == nil)
  assert(N.classify({class = "npc_citizen", npc = true, health = 40, caught = true}) == nil, "caught: left alone")
end

function T.test_net_catches_npc_like_a_monkey()
  setup()
  assert(W.cvars.spike_net_catch_npcs, "ConVar spike_net_catch_npcs")
  local n = npc(60, 0, {npcstate = 3})
  W.ply.wep = add("spike_net", {isWeapon = true, owner = W.ply})
  local done = {}
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = done})
  assert(n.taken == nil, "no damage: caught, not hurt")
  assert(n.npcstate == NPC_STATE_NONE and n.cleared and n.stopped and n.enemySet, "stops acting at once")
  assert(#W.effects == 1 and W.effects[1][1] == "spikegmod_catch", "the monkey's catch effect")
  assert(W.effects[1][2] == n.pos, "at its feet, as ENT:Catch does for a monkey")
  local c = hooksNamed("SpikeNpcCaught")
  assert(#c == 1 and c[1][2] == n and c[1][3] == W.ply, "sound hook")
  assert(#hooksNamed("SpikeMonkeyCaught") == 0, "not a monkey catch")
  local k = hooksNamed("OnNPCKilled")
  assert(#k == 1 and k[1][2] == n and k[1][3] == W.ply and k[1][4] == W.ply.wep, "kill credited: Spike + the net")
  assert(W.ply:GetNWInt("MonkeyCatches", 0) == 0, "monkey counter untouched")
  assert(W.ply:GetNWInt("SpikeNpcCatches", 0) == 1)
  assert(not n.removed, "still there this tick (monkeys too: removed next tick)")
  assert(#W.timers == 1 and W.timers[1][1] == 0)
  -- a second net volume of the same or a later swing does nothing more
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  assert(#W.effects == 1 and #hooksNamed("OnNPCKilled") == 1, "caught once")
  runTimers()
  assert(n.removed, "removed from the map (Remove: no ragdoll)")
  local rag = 0
  for _, e in ipairs(W.ents) do if e.class == "prop_ragdoll" then rag = rag + 1 end end
  assert(rag == 0)
end

function T.test_net_catches_nextbots_and_zombies_but_not_blacklisted()
  setup()
  local z = add("npc_zombie", {isNPC = true, hp = 50, pos = V(60, 20, 0)})
  local b = add("my_nextbot", {isNextBot = true, hp = 100, maxhp = 100, pos = V(60, -20, 0)})
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  runTimers()
  assert(z.removed and b.removed and z.taken == nil and b.taken == nil)
  setup()
  local t = add("npc_turret_floor", {isNPC = true, hp = 0, pos = V(60, 0, 0)})
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  runTimers()
  assert(not t.removed and t.taken and t.taken[1].dmg == 5, "turret: light hit only")
  assert(#W.effects == 0)
end

function T.test_net_catch_off_switches()
  setup({catch = false})
  local n = npc(60, 0)
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  runTimers()
  assert(not n.removed and n.taken[1].dmg == 5)
  setup({scale = 0})
  n = npc(60, 0)
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  runTimers()
  assert(not n.removed and n.taken == nil, "spike_gadget_damage 0: the net leaves NPCs alone")
  setup()
  local far = npc(200, 0)
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  runTimers()
  assert(not far.removed, "out of the net's reach")
end

function T.test_club_still_hurts_and_never_catches()
  setup()
  local n = npc(50, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "club_f5", done = {}})
  runTimers()
  assert(not n.removed and n.taken[1].dmg == 20 and #W.effects == 0)
end

function T.test_monkey_net_catch_unchanged()
  setup()
  local m = add("spike_monkey", {SpikeMonkey = true, isNextBot = true, pos = V(50, 0, 0)})
  function m:Catch(by) self.caughtBy = by return true end
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "net_f9", done = {}})
  assert(m.caughtBy == W.ply and W.ply:GetNWInt("MonkeyCatches", 0) == 1, "monkey: its own Catch, counter +1")
  assert(#hooksNamed("SpikeNpcCaught") == 0 and #hooksNamed("OnNPCKilled") == 0)
end

return T
