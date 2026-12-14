-- helper/monkeyhead: Spike vs monkey bodies (core/monkey_push.lua, spikegmod/monkey_push.lua)
local P = dofile("addon/spikegmod/lua/spikegmod/core/monkey_push.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function hdist(x, y, m) return math.sqrt((x - m.x) ^ 2 + (y - m.y) ^ 2) end
local R = (P.SPIKE_R + P.MONKEY_R) * P.U          -- 32 u: the two radii (EXE)
local GATE = (P.SPIKE_H + P.MONKEY_H) / 2 * P.U   -- 64 u: feet gap under which they overlap (EXE)

function T.sizes_are_vanilla()
  eq(P.SPIKE_R, 64); eq(P.SPIKE_H, 256); eq(P.MONKEY_R, 64); eq(P.MONKEY_H, 256)
  eq(R, 32); eq(GATE, 64)
end

function T.pushed_out_sideways_monkey_and_height_unchanged()
  local m = {x = 0, y = 0, z = 0}
  local x, y, moved = P.push_all({x = 10, y = 0, z = 0}, {m})
  assert(moved)
  assert(hdist(x, y, m) >= R - 1e-9, "outside the two radii")
  assert(x > 10 and math.abs(y) < 1e-9, "straight away from the monkey: " .. x .. "," .. y)
  assert(hdist(x, y, m) < R + 1.01, "one 4 PSX step at most past the edge")
  eq(m.x, 0); eq(m.y, 0)
end

function T.no_push_when_apart()
  local x, y, moved = P.push_all({x = 40, y = 0, z = 0}, {{x = 0, y = 0, z = 0}})
  eq(moved, false); eq(x, 40); eq(y, 0)
  local _, _, m2 = P.push_all({x = 0, y = 0, z = GATE}, {{x = 0, y = 0, z = 0}})
  eq(m2, false, "feet 64 u above the monkey's feet: no overlap")
  local _, _, m3 = P.push_all({x = 0, y = 0, z = GATE - 1}, {{x = 0, y = 0, z = 0}})
  eq(m3, true, "63 u above: overlapping")
end

function T.straight_above_steps_diagonally()
  -- delta (0, up, 0): x, z >> 10 are 0 -> +4 / +4 each step (EXE 0x80077AB0..0x80077AF4)
  local x, y, moved = P.push_all({x = 0, y = 0, z = 40}, {{x = 0, y = 0, z = 0}})
  assert(moved); assert(x > 0 and y > 0 and math.abs(x - y) < 1e-9, x .. "," .. y)
  assert(math.sqrt(x * x + y * y) >= R)
end

-- a player dropped onto a monkey from 100 u: by the time his feet reach the monkey's head (40 u, the NextBot's box)
-- he is already beside it; he lands on the ground next to it, never on top
function T.landing_on_a_monkey_ends_beside_it()
  local m = {x = 0, y = 0, z = 0}
  local p = {x = 2, y = 1, z = 100}
  local vz = 0
  for _ = 1, 200 do
    vz = vz - 600 / 66
    p.z = math.max(0, p.z + vz / 66)
    local x, y = P.push_all(p, {m})
    p.x, p.y = x, y
    if p.z <= 40 then assert(hdist(p.x, p.y, m) >= R, "beside it before reaching its head, z " .. p.z) end
    if p.z == 0 then break end
  end
  eq(p.z, 0, "on the ground")
  assert(hdist(p.x, p.y, m) >= R)
end

function T.several_monkeys_in_turn()
  local x, y = P.push_all({x = 0, y = 0, z = 0}, {{x = 100, y = 0, z = 0}, {x = -10, y = 0, z = 0}})
  assert(hdist(x, y, {x = -10, y = 0}) >= R, "the second body in the list pushes too")
end

-- gadget traces still hit: the engine rule (Source CGameRules::ShouldCollide) for the monkey's DEBRIS_TRIGGER group
function T.collision_groups_players_pass_traces_hit()
  local G = P.GROUP
  eq(P.groups_collide(G.PLAYER_MOVEMENT, G.DEBRIS_TRIGGER), false, "player movement passes through")
  eq(P.groups_collide(G.NONE, G.DEBRIS_TRIGGER), true, "plain traces / bullets / world hit it")
  eq(P.groups_collide(G.DEBRIS_TRIGGER, G.DEBRIS_TRIGGER), false, "monkeys pass through each other (vanilla: no push)")
end
function T.no_addon_trace_sets_a_collision_group_except_the_push()
  -- every gadget / attack / catch trace keeps COLLISION_GROUP_NONE, so it still hits the monkey
  local found = {}
  local p = io.popen('dir /s /b "addon\\spikegmod\\lua\\*.lua" 2>nul') or io.popen('find addon/spikegmod/lua -name "*.lua"')
  local n = 0
  for f in p:lines() do
    n = n + 1
    local h = io.open(f, "r")
    if h then
      local s = h:read("*a"); h:close()
      if s:find("collisiongroup%s*=") and not f:find("monkey_push") then found[#found + 1] = f end
    end
  end
  p:close()
  assert(n > 50, "scanned the addon's lua files (" .. n .. ")")
  eq(#found, 0, "traces with a collision group: " .. table.concat(found, ", "))
end

-- the GMod glue on stubs: FinishMove moves the player's origin, skips caught monkeys, noclip, and stops at walls
local function vec(x, y, z) return {x = x, y = y, z = z} end
local function glue(world)
  local hooks = {}
  _G.SpikeGmod = {MonkeyPush = P}
  _G.CreateConVar = function() return {GetBool = function() return world.cv ~= false end} end
  _G.engine = {TickCount = function() world.tick = (world.tick or 0) + 1; return world.tick end}
  _G.ents = {FindByClass = function() return world.monkeys end}
  _G.IsValid = function(e) return e ~= nil end
  _G.Vector = vec
  _G.MOVETYPE_WALK, _G.MOVETYPE_NOCLIP = 2, 8
  _G.MASK_PLAYERSOLID, _G.COLLISION_GROUP_PLAYER_MOVEMENT = 1, 8
  _G.util = {TraceHull = function(t)
    world.lastTrace = t
    local ex = t.endpos.x
    if world.wallX and ex > world.wallX then ex = world.wallX end
    return {HitPos = vec(ex, t.endpos.y, t.endpos.z), StartSolid = false}
  end}
  _G.hook = {Add = function(ev, name, fn) hooks[ev .. "/" .. name] = fn end}
  local MP = dofile("addon/spikegmod/lua/spikegmod/monkey_push.lua")
  return MP, hooks["FinishMove/spikegmod_monkey_push"]
end
local function monkey(x, y, z, caught)
  return {SpikeMonkey = true, GetPos = function() return vec(x, y, z) end, GetCaught = function() return caught or false end}
end
local function player(mt)
  return {Alive = function() return true end, GetMoveType = function() return mt or 2 end,
          OBBMins = function() return vec(-16, -16, 0) end, OBBMaxs = function() return vec(16, 16, 72) end}
end
local function mv(x, y, z)
  local o = vec(x, y, z)
  return {GetOrigin = function() return o end, SetOrigin = function(_, v) o = v end, o = function() return o end}
end
function T.glue_pushes_the_player_off_the_monkey()
  local world = {monkeys = {monkey(0, 0, 0)}}
  local _, fm = glue(world)
  assert(fm, "FinishMove hook added")
  local m = mv(5, 0, 30); fm(player(), m)
  assert(hdist(m.o().x, m.o().y, {x = 0, y = 0}) >= R and m.o().z == 30, "pushed out sideways, same height")
  eq(world.lastTrace.collisiongroup, 8, "the wall test ignores the monkeys (player movement group)")
end
function T.glue_skips_caught_noclip_and_off()
  local world = {monkeys = {monkey(0, 0, 0, true)}}
  local _, fm = glue(world)
  local m = mv(5, 0, 0); fm(player(), m); eq(m.o().x, 5, "caught monkey: no body")
  world.monkeys = {monkey(0, 0, 0)}
  m = mv(5, 0, 0); fm(player(8), m); eq(m.o().x, 5, "noclip")
  world.cv = false
  m = mv(5, 0, 0); fm(player(), m); eq(m.o().x, 5, "spike_monkey_push 0")
end
function T.glue_stops_at_a_wall()
  local world = {monkeys = {monkey(0, 0, 0)}, wallX = 20}
  local _, fm = glue(world)
  local m = mv(5, 0, 0); fm(player(), m)
  eq(m.o().x, 20, "not pushed into the wall")
end
return T
