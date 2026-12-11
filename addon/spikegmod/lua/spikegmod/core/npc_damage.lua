-- Pure rules (no GMod globals): Spike's gadgets on GMod NPCs, NextBots and physics props (helper/npcdmg,
-- docs/npc_damage.md). A SANDBOX ADDITION: vanilla Ape Escape has no NPCs, no props and no HP for anything but Spike
-- (monkeys have a hidden hit counter only). Monkeys and players keep their vanilla / spike_pvp rules (catch.lua); this
-- module only decides who else counts and how hard a hit is. Glue: spikegmod/npc_damage.lua.
local M = {}

-- CHOICE: damage per hit, from the vanilla monkey's own hit weights (research/NOTES.md "Attack type", EXE
-- 0x80041280): a flinch (attack & 0xF0 = 0x10 or anything else) takes HP -300, a stun (0x20) -400, a long stun (0x30)
-- -500 off the monkey's counter. Scaled by 1/20 to GMod health (GUESS scale: a citizen (40 HP) falls to two club
-- swings + a pellet, a zombie (50 HP) to an explosive + a swing + a pellet). The net never hurts a monkey (it catches);
-- on an NPC it is a light tap (CHOICE, 5).
M.SCALE = 1 / 20
M.DAMAGE = {
  flinch = 300 * M.SCALE,      -- 15: club spin (0x14), normal pellet (0xD02), hoop ring (0x12)
  stun = 400 * M.SCALE,        -- 20: club swing / crawl swing (0x24), homing pellet (0xF24)
  long_stun = 500 * M.SCALE,   -- 25: explosive pellet and its blast (0xE36)
  net = 5,                     -- CHOICE: the net's light hit (vanilla only catches monkeys)
}

-- Push (CHOICE, HL2's melee rule CalculateMeleeDamageForce: damage x ImpulseScale(75, 4) = damage x 300, then
-- phys_pushscale in the engine). Same rule for every gadget.
M.FORCE_PER_DAMAGE = 300
-- Hoop ring: an NPC it touches is knocked away from Spike (GUESS speeds, u/s) and is not hurt again for 30 ticks
-- (CHOICE: the monkey's club immunity, EXE 0x80035C48 +0xE2 = 30, mirrored; vanilla tests the ring every tick).
M.HOOP_KNOCK = 250
M.HOOP_KNOCK_UP = 120
M.HOOP_IMMUNE = 30 / 30

-- Attack word -> effect class (as GadgetRules.attack_effect: & 0xF0 = 0x20 stun, 0x30 long stun, else flinch).
function M.effect_of(attack)
  local c = math.floor((attack or 0) / 16) % 16
  if c == 2 then return "stun" elseif c == 3 then return "long_stun" end
  return "flinch"
end

-- Damage of one hit. effect = "flinch" | "stun" | "long_stun" | "net"; scale = spike_gadget_damage (<= 0: off).
function M.amount(effect, scale)
  scale = tonumber(scale) or 1
  if scale <= 0 then return 0 end
  return (M.DAMAGE[effect] or M.DAMAGE.flinch) * scale
end

-- Who else a gadget hits. e = plain facts about the entity:
--   {self (the Spike player), world, player, monkey (SpikeMonkey), class, npc (IsNPC), nextbot (IsNextBot),
--    held (a weapon with an owner / parented to someone), physics (a movable VPHYSICS object), health (Health()),
--    dead (NPC with Health() <= 0), caught (netted by Spike, removed next tick: helper/npccatch)}
-- Returns "npc" (hurt and push: NPCs, NextBots), "prop" (pushed / damaged like a GMod hit: physics props, anything
-- else with health) or nil (not ours: monkeys / players keep their own rules, our own spike_* entities, the world,
-- held weapons, dead things).
function M.classify(e)
  if not e or e.self or e.world or e.player or e.monkey or e.held then return nil end
  if e.caught then return nil end                    -- helper/npccatch: netted, leaving the map this tick
  local cls = e.class or ""
  if cls:sub(1, 6) == "spike_" then return nil end   -- pellets, pickups, monkey shots, ammo, cookies: ours
  if e.npc or e.nextbot then
    if e.dead then return nil end
    return "npc"
  end
  if e.physics or (e.health or 0) > 0 then return "prop" end
  return nil
end

-- ---------------------------------------------------------------- helper/npccatch: the net catches NPCs
-- User request 2026-12-10: the net catches NPCs and enemies like monkeys (docs/npc_damage.md "Net catch").
-- CHOICE: every living NPC / NextBot the net touches is caught at once (no stun needed: vanilla monkeys are caught
-- by any net touch too), except the classes below, which keep the old light hit (M.DAMAGE.net):
--   * vehicles / bosses that are not creatures Spike could carry: strider, gunship, attack helicopter, dropship;
--   * fixed machines: floor / ceiling / ground turrets, the Combine camera (CHOICE: the floor turret stays
--     damage-only; manhacks, scanners, rollermines and the antlion guard are caught);
--   * invisible map helpers a map's logic needs (bullseye, launcher, enemy finders, vehicle / crane drivers,
--     furniture, missile defense): catching them would break map scripts.
M.NO_CATCH = {
  npc_strider = true, npc_combinegunship = true, npc_helicopter = true, npc_combinedropship = true,
  npc_turret_floor = true, npc_turret_ceiling = true, npc_turret_ground = true, npc_combine_camera = true,
  npc_bullseye = true, npc_launcher = true, npc_enemyfinder = true, npc_enemyfinder_combinecannon = true,
  npc_apcdriver = true, npc_vehicledriver = true, npc_cranedriver = true, npc_furniture = true,
  npc_missiledefense = true,
}

-- What a net touch does to an entity of `kind` (M.classify's answer) and `class`. catchOn = spike_net_catch_npcs.
-- Returns "catch" (removed with the monkey's catch effect), "hit" (the light hit, M.DAMAGE.net) or nil (nothing).
function M.net_action(kind, class, catchOn)
  if not kind then return nil end
  if kind == "npc" and catchOn and not M.NO_CATCH[class or ""] then return "catch" end
  return "hit"
end

local function unit(x, y, z)
  local l = math.sqrt(x * x + y * y + z * z)
  if l < 1e-9 then return 0, 0, 0 end
  return x / l, y / l, z / l
end
M.unit = unit

-- Force vector {x, y, z} for a hit of `dmg` along dir (any length).
function M.force(dir, dmg)
  local x, y, z = unit(dir.x or 0, dir.y or 0, dir.z or 0)
  local f = (dmg or 0) * M.FORCE_PER_DAMAGE
  return {x = x * f, y = y * f, z = z * f}
end

-- Direction of a club hit. Swing and crawl swing: along Spike's facing (fx, fy). Spin (a ring round Spike): outward
-- from Spike to the target (CHOICE: the club sweeps round him, so the target is thrown away from him).
function M.club_dir(volKey, fx, fy, from, to)
  if volKey == "spin" and from and to then
    local dx, dy = to.x - from.x, to.y - from.y
    if dx * dx + dy * dy > 1e-6 then return {x = dx, y = dy, z = 0} end
  end
  return {x = fx, y = fy, z = 0}
end

-- Per-attacker immunity (hoop ring): may `ent` be hit at `now`? book = {[ent] = until}.
function M.ready(book, ent, now)
  local u = book[ent]
  return u == nil or now >= u
end

function M.mark(book, ent, now, secs)
  book[ent] = now + secs
end

return M
