-- Spike vs monkey bodies (vanilla, helper/monkeyhead). Pure logic, no GMod calls.
--
-- Vanilla (static EXE, research/NOTES.md "Spike vs monkey bodies"): the collision pass 0x800725C0 runs every monkey's
-- body record (kind 3, jump table 0x800A5D40 -> 0x800727D8) through 0x800777AC against the other bodies of kinds 1-5:
--  * a monkey pairs only with Spike (1), the RC car (2) and other monkeys (3); monkey vs monkey writes the hit words
--    but is never pushed apart (0x80077A68..0x80077A80);
--  * overlap = flat cylinders: horizontal distance (0x80046618(dx, 0, dz)) < r_a + r_b and vertical gap between the
--    centres (feet + h / 2, 0x80077C28) < h_a / 2 + h_b / 2 (0x80077968..0x800779F0);
--  * push: the delta (partner centre - monkey centre, 3-D) is normalised to 4096 (0x8003019C, GTE), x and z >> 10 are
--    the step; when both are within -3..3 each becomes +-4 (0x80077AB0..0x80077AF4: straight above = a diagonal
--    step). The monkey's body code +0x4A always has bit 0x8000 (written 0x8000 / 0xC000 at init 0x8003A8E0 and
--    0x8003B7B8 / 0x8003CFF0), so it is SPIKE (or the car) that moves by the step (0x80077B4C), never the monkey;
--    then the test runs again (back to 0x800778D8) until they no longer overlap: pushed fully out in one tick;
--  * only x / z change: no vertical push, no damage, no bounce, no landing. The monkey is not floor (bodies are not
--    collision geometry), so Spike falling onto one is pushed off sideways while his feet are less than
--    h / 2 + h / 2 = 256 PSX above the monkey's feet.
-- Sizes: Spike r 64, h 256 (body kind 1, research/NOTES.md "Hit shapes"); monkey r 64 (+0x44, 0x80032C64),
-- h 256 (+0x46, 0x8003A8E8). EXE.
local M = {}

M.U = 0.25                  -- GMod units per PSX unit (as GadgetRules)
M.SPIKE_R, M.SPIKE_H = 64, 256       -- PSX, EXE
M.MONKEY_R, M.MONKEY_H = 64, 256     -- PSX, EXE
M.MAX_STEPS = 128           -- safety only: 2 * 64 PSX of overlap needs at most 32 steps of 4

local floor, sqrt, abs = math.floor, math.sqrt, math.abs

local function trunc(v) if v >= 0 then return floor(v) else return -floor(-v) end end

-- Do the two bodies overlap (PSX units, z up, feet positions)?
function M.overlap(px, py, pz, mx, my, mz, rs, hs, rm, hm)
  rs, hs, rm, hm = rs or M.SPIKE_R, hs or M.SPIKE_H, rm or M.MONKEY_R, hm or M.MONKEY_H
  local dz = (pz + hs / 2) - (mz + hm / 2)
  if abs(dz) >= hs / 2 + hm / 2 then return false end
  local dx, dy = px - mx, py - my
  return sqrt(dx * dx + dy * dy) < rs + rm
end

-- Push Spike (feet px, py, pz) out of one monkey body (feet mx, my, mz). PSX units, z up. Returns the new px, py and
-- whether he moved. As 0x800777AC: steps of the normalised delta >> 10 until the horizontal distance >= r_a + r_b.
function M.push_pair(px, py, pz, mx, my, mz, rs, hs, rm, hm)
  rs, hs, rm, hm = rs or M.SPIKE_R, hs or M.SPIKE_H, rm or M.MONKEY_R, hm or M.MONKEY_H
  local dz = (pz + hs / 2) - (mz + hm / 2)
  if abs(dz) >= hs / 2 + hm / 2 then return px, py, false end
  local moved = false
  for _ = 1, M.MAX_STEPS do
    local dx, dy = px - mx, py - my
    if sqrt(dx * dx + dy * dy) >= rs + rm then break end
    local len = sqrt(dx * dx + dy * dy + dz * dz)
    local nx, ny = 0, 0
    if len > 0 then
      nx = floor(trunc(dx * 4096 / len) / 1024)   -- sra 0x1A of the short = arithmetic >> 10
      ny = floor(trunc(dy * 4096 / len) / 1024)
    end
    if nx >= -3 and nx <= 3 and ny >= -3 and ny <= 3 then
      nx = (nx >= 0) and 4 or -4
      ny = (ny >= 0) and 4 or -4
    end
    px, py, moved = px + nx, py + ny, true
  end
  return px, py, moved
end

-- GMod units: player feet pos {x, y, z}, monkeys = list of feet {x, y, z}. Every monkey in turn (vanilla walks the
-- body list once per tick). Returns new x, y (GMod units) and whether the player moved.
function M.push_all(pos, monkeys)
  local U = M.U
  local px, py, pz = pos.x / U, pos.y / U, pos.z / U
  local any = false
  for _, m in ipairs(monkeys) do
    local moved
    px, py, moved = M.push_pair(px, py, pz, m.x / U, m.y / U, m.z / U)
    any = any or moved
  end
  if not any then return pos.x, pos.y, false end
  return px * U, py * U, true
end

-- Source's collision-group rule for the pairs that matter here (CGameRules::ShouldCollide, sdk/game/shared/
-- gamerules.cpp; groups sorted first). Model of the engine for the tests, not used in game: monkeys are DEBRIS_TRIGGER
-- (2, = DEBRIS (1) but it touches triggers), which collides only with COLLISION_GROUP_NONE (0). Player movement traces use
-- COLLISION_GROUP_PLAYER_MOVEMENT (8): they pass through. Lua traces (util.TraceLine / TraceHull without a
-- collisiongroup), bullets and NextBot world traces use NONE: they still hit the monkey.
M.GROUP = {NONE = 0, DEBRIS = 1, DEBRIS_TRIGGER = 2, PLAYER = 5, PLAYER_MOVEMENT = 8, NPC = 9, WEAPON = 11}
function M.groups_collide(a, b)
  if a > b then a, b = b, a end
  if a == M.GROUP.DEBRIS or a == M.GROUP.DEBRIS_TRIGGER then return false end
  return true
end

return M
