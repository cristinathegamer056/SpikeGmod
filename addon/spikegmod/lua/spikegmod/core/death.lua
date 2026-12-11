-- Spike's death, vanilla (pure; spikegmod/death.lua and entities/spike_corpse.lua use it). docs/death.md.
-- EXE (static disassembly of the Fossil Field RAM dump, main EXE 0x80010000-0x800B5000):
--   0x800623E0: Spike's tick tests HP (+0xE8) <= 0 -> 0x80062BA8: unless the posture class (+0x70 & 0xF0) is already
--   0xE0 (dead), SetAnim(34) (0x80064208), then 0x80066094: in a water volume (+0x138 >> 12 == 1) SetAnim(73)
--   instead; then the death jingle (0x80011F6C, CD track 13 or 15 by tick parity; not ported: music).
--   Transition rows (GAME DATA, disc entry 8 +0x276CC = RAM 0x8012A6CC): 34 cond 30 (anim ended) -> 35, 35 -> 35,
--   73 -> 74, 74 -> 74: the last pose is held. Range table (+0x2745C = 0x8012A45C): 34 = frames 492-541 (50),
--   35 = 542 (1), 73 = 1164-1232 (69), 74 = 1233 (1); all class 0xE (dead). One frame per 30 Hz tick.
--   0x8005D890: when Spike's anim is 35, 74 or 45 the scene goes to mode 10 (0x8005D63C): lives - 1, then mode 9
--   (game over: leaves the level, 0x8005D4DC) at 0 lives, else mode 11 (restart). The anims are the same for the
--   last life: no separate in-level "game over" animation.
local M = {}

M.TICK = 1 / 30
-- Sequence names (builder/apeexport.py NAMES): anim 34 / 35 and the water pair 73 / 74.
M.LAND = {anim = "death", lie = "death_lie", frames = 50}
M.WATER = {anim = "death_water", lie = "death_water_lie", frames = 69}

-- The pair for a death: in water = 73 / 74 (EXE 0x80066094). inWater = Spike's feet in water (GUESS for "inside a
-- water volume": the vanilla test is the surface record under Spike, not a depth).
function M.pick(inWater) return inWater and M.WATER or M.LAND end

-- What plays t seconds after the death: sequence name, and the tick the held pose starts (anim end: frames ticks).
function M.at(set, t)
  local tick = math.floor(t / M.TICK + 1e-6)
  if tick < set.frames then return set.anim, tick end
  return set.lie, tick
end

-- Seconds until the held pose: 50 ticks for 34 (frames, one per tick). MEASURED (docs/health_study.md): lives - 1
-- 50 ticks after HP 0 (the scene switch needs anim 35, 0x8005D890), anim 35 sampled 3 ticks later.
function M.lieAfter(set) return set.frames * M.TICK end

-- The corpse falls to the ground when Spike died in the air (GUESS: vanilla keeps Spike's physics running in the
-- dead class; not traced). One step: z, vz (units, units/s, z up), gravity g (units/s^2), floor height or nil.
-- Returns z, vz, landed. In water the corpse does not fall (GUESS).
function M.fall(z, vz, dt, g, floorZ)
  if floorZ and z <= floorZ then return floorZ, 0, true end
  vz = vz - g * dt
  local nz = z + vz * dt
  if floorZ and nz <= floorZ then return floorZ, 0, true end
  return nz, vz, false
end

return M
