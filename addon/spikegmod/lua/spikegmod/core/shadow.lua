-- Vanilla blob shadow (pure logic, no GMod calls). Glue: spikegmod/shadow.lua. Study: docs/shadow.md.
--
-- EXE (SCUS-94423, static disassembly of research/captures/fossil_field_ram1.bin):
--   Shadow drawer 0x8001F604(pos a0 = {x, y, z} words, ground y a1, half size a2, slope a3). PSX y points down.
--   - ground above the object (a1 < pos.y): nothing drawn.
--   - half = a2 - (ground y - pos.y) / 20 (0x66666667 >> 3, truncated); half <= 0: nothing drawn.
--   - square -half..+half in x / z at the GROUND height under the object, tilted to the ground slope (normal
--     (-slope.lo, 0x200, -slope.hi), 0x80014A84) and NOT turned with the object (fixed forward vector (0, 0, 4096)).
--   - two FT4 packets, GP0 0x2F = textured, semi-transparent, RAW texture (no colour modulation); tpage 0x4F = VRAM
--     (960, 0), 4-bit, semi-transparency mode 2 = back - texel (subtractive); CLUT 0x3D3F = VRAM (1008, 244); the
--     square maps to texels u 0xE0..0xFF, v 0x40..0x5F (a 32 x 32 soft disc, builder/shadowtex.py).
--   Callers: Spike 0x80063E9C (half 0x54 = 84; ground = Spike +0x12C from the terrain probe 0x800433B0; skipped when
--   Spike +0x136 = 0 (probe surface type 1 = water, 0x80060D30) or in the first-person look / sling-aim views (bytes
--   0x800E6902 / 0x800E6916 = control block +0x32 / +0x46)); Pipo Monkey 0x80042DC0 (half = monkey +0x168, set to
--   0x50 = 80 at init 0x8003A50C; ground from the terrain probe 0x80043400). Also used by other objects (0x80051C50,
--   0x80059C40 half 32, 0x80071C4C half 64): not ported here.
--   Spike's shadow sits at Spike +0x1C/+0x20 (his root); during anims 14 / 15 (ledge_hang / ledge_climb) it moves
--   back by his facing vector (+0x60 / +0x64, 4096 = 1) >> 8, i.e. 16 PSX units behind him (0x80063E14).
--   No anim / HP gate: a dead Spike keeps his shadow (except over water, like everyone).
local M = {}

M.U = 0.25                 -- GMod units per PSX unit (exporter scale)
M.SPIKE_HALF = 84          -- EXE 0x80063EA0 (addiu a2, 0x54)
M.MONKEY_HALF = 80         -- EXE 0x8003A508 (monkey +0x168 = 0x50)
M.HEIGHT_DIV = 20          -- EXE 0x8001F64C..0x8001F664
M.LEDGE_BACK = 16          -- EXE 0x80063E2C..: facing (4096 = 1) >> 8 = 16 PSX units
M.LEDGE_SEQS = {ledge_hang = true, ledge_climb = true}   -- anims 14 / 15 (EXE 0x80063E14: anim - 14 < 2)
M.LIFT = 0.5               -- CHOICE: GMod units above the ground (no z-fighting; the PSX sorted by OT instead)
M.TOLERANCE = 2            -- CHOICE: a ground this far ABOVE the feet still counts as "under" (hull / trace slack)

-- Half size in GMod units for an object `height` GMod units above the ground (vanilla integer maths in PSX units),
-- or nil when vanilla draws nothing (ground above the feet, or too high up).
function M.half(halfPsx, height)
  if height == nil then return nil end
  if height < -M.TOLERANCE then return nil end
  if height < 0 then height = 0 end
  local hp = math.floor(height / M.U + 1e-6)
  local s = halfPsx - math.floor(hp / M.HEIGHT_DIV)
  if s <= 0 then return nil end
  return s * M.U
end

-- How far below the feet the ground can be and still get a shadow (GMod units), plus the trace start slack.
function M.reach(halfPsx)
  return halfPsx * M.HEIGHT_DIV * M.U + M.TOLERANCE
end

-- Ledge offset (GMod x, y) for Spike: 16 PSX units opposite his facing yaw (degrees) during ledge_hang / ledge_climb.
function M.offset(seqName, yawDeg)
  if not (seqName and M.LEDGE_SEQS[seqName]) then return 0, 0 end
  local r = math.rad(yawDeg or 0)
  local d = M.LEDGE_BACK * M.U
  return -math.cos(r) * d, -math.sin(r) * d
end

-- One shadow from a ground probe: feetZ (object origin z), hit = {z =, water =} or nil (no ground in reach).
-- Returns the half size in GMod units, or nil (not drawn).
function M.solve(halfPsx, feetZ, hit)
  if not hit or hit.water then return nil end     -- vanilla: no ground / water surface -> no shadow
  return M.half(halfPsx, feetZ - hit.z)
end

-- Players: GMod's own shadow is turned off for Spikes only while the vanilla shadow is on, or (client, players only)
-- while a shadow copy casts it instead (proxyOff, spikegmod/shadow_proxy.lua).
function M.gmodShadow(isSpike, vanillaOn, proxyOff)
  if proxyOff then return false end
  return not (isSpike and vanillaOn)
end

return M
