-- [helper/monkeylamp] The Pipo Monkey helmet lamp flare (vanilla), pure: no GMod globals. The client glue is in
-- entities/spike_monkey.lua (draw) and the brain state it reads (MonkeyBrain.lamp_wide, NetworkVar LampWide).
-- research/NOTES.md "Monkey helmet lamp"; docs/monkeys_study.md section 4.
--
-- EXE (SCUS_944.23, RAM dump fossil_field_ram1.bin), per monkey, every 30 Hz tick, inside the monkey draw 0x80039ED4
-- (so the lamp shows whenever the body is drawn, every type and outfit: no type test anywhere on the path):
--   0x80039C38: light = 0x80039B90 (0 blue / 1 yellow / 2 red, the same picker as the helmet's CLUT rows); when it
--     differs from +0x14C, +0x150 = 10. wide = +0x150 > 0 (the 10 ticks after a colour change) or the state is
--     an attack (anim table 0x800AE940 +4 bit 3), a stun (0x80033C80: states 5, 6, 0x25, 0x40, 0x41) or a calm
--     idle / look / scratch-head state (0x80033B10: 1, 0x0D-0x15, 0x3A-0x3C). Position = head bone (matrix index 6
--     = bone 5) * (0, 100, 0) + (0, 220, 0) (0x80039D58), i.e. the top of the lamp; +0x150 -= 1.
--   0x8006ABF0(pos, light, wide): y -= 0xD6 (so the flare sits 6 PSX below the lamp top). n = 4 when wide and
--     |pos.y - camera eye y (0x800F45AA)| < 0x335, else 1. For k = 0 .. n-1, s = -1, +1: a camera-facing quad (POLY_FT4
--     code 0x2E, tpage 0x3B = 4-bit page (704, 256) additive B + F, uv 0..63) at pos + s * k * 48 * (cos a, 0, sin a),
--     a = (logic counter 0x800EC350 & 15) * 256 (one turn per 16 ticks: a line of flares sweeping round, like a
--     beacon). Half sizes on screen: x = 328 * w / (SZ / 4), y = 1038.7 * h / SZ (w, h below; H = 328), skipped when
--     SZ / 4 is outside 1 .. 0xFFF. CLUT 0x7C2D (a soft glow) except k = 2: 0x7C6D (a ring). Colour (B G R, 128 =
--     texel as is), r = LCG 0x800AE8F0 and r2 = LCG 0x800AE8F2, both (x >> 8) & 31, drawn fresh every tick:
--       light 0: (24, 24 + r2, 64 + r)   light 1: (40 + r, 32 + r2, 16)   light 2: (56 + r, 20, 8 + r2 / 2)
--     n = 4: c = c / 4 + c * (5 - k) / 4 (k 0..3: x 1.5, 1.25, 1, 0.75).
--     Sizes: base = 4k + 6 + (rand >> 8 & 7); w = base + ((rand >> 8 & 15) * k) / 4; h = base + ((rand >> 8 & 15) * k) / 4.
-- Not in the EXE path: no light source (the flare is only primitives in the ordering table), no shadow.
local M = {}

M.U = 0.25                -- PSX -> GMod units (exporter scale)
M.FLASH_TICKS = 10        -- EXE 0x80039C6C: +0x150 = 10 on a colour change
M.CAM_DY = 0x335 * M.U    -- EXE 0x8006ACB0: wide only when the lamp is within 0x335 PSX of the camera eye height
M.MAX_DEPTH = 0xFFF * 4 * M.U   -- EXE 0x8006ADF8: 1 <= SZ / 4 < 0x1000
M.DROP = (0xD6 - 0xDC) * M.U    -- = -1.5: 6 PSX below the lamp top (Source z up)
M.LAMP_BONE = 5                  -- GAME DATA: every lamp vertex is on bone 5
M.LAMP_LOCAL = {0, 0, -100 * M.U}   -- bone-local (0, 100, 0) PSX through the exporter's axis swap (x, z, -y)
M.STEP = 48 * M.U                -- EXE 0x8006AC60: 3 * 16 * sin / 4096 per k
-- World half sizes per size unit: H = 328 (MEASURED, NOTES "Projection"), the 384-wide frame shown at 4:3
-- (x pixels 320 / 384 wide) -> x 4 * 320 / 384 = 3.333 PSX, y 1038.7 / 328 = 3.167 PSX.
M.HALF_W = 4 * 320 / 384 * M.U
M.HALF_H = 11685 / 45 * 4 / 328 * M.U

local function lcg(x) return (x * 5 + 1) % 65536 end

-- Brain state -> wide (the many-flare beacon) before the colour-change timer; b = MonkeyBrain state table.
-- CHOICE: the flee "look" phase plays look_back (vanilla states 0x13-0x15 = wide) and so counts as wide.
function M.state_wide(state, phase)
  if state == "idle" or state == "burst" or state == "attack" or state == "stunned" or state == "flinch" then
    return true
  end
  if state == "search" then return phase == "look" end   -- [helper/monkeyai] its looks = wide, walking there = narrow
  return state == "flee" and phase == "look"
end

-- n flare pairs: 4 when wide and near the camera's height, else 1 (EXE 0x8006AC8C).
function M.count(wide, dz)
  if wide and math.abs(dz or 0) < M.CAM_DY then return 4 end
  return 1
end

-- Per-tick random stream (CHOICE: vanilla shares one global LCG between everything; here every monkey gets its own,
-- seeded from its index and the tick, then stepped exactly as 0x8006AE2C does).
function M.seed(index, tick)
  local a = (index * 40503 + tick * 9973 + 12345) % 65536
  local b = (index * 2654 + tick * 31337 + 777) % 65536
  for _ = 1, 3 do a, b = lcg(a), lcg(b) end
  return a, b
end

local function colour(light, r, r2)
  if light == 1 then return 40 + r, 32 + r2, 16 end
  if light == 2 then return 56 + r, 20, 8 + math.floor(r2 / 2) end
  return 24, 24 + r2, 64 + r
end

-- The flares of one monkey for one tick. Returns a list of {off, w, h, r, g, b, ring}: off = offset along the sweep
-- direction (GMod units), w / h = full world width / height (GMod units), rgb = PSX colour (128 = texel as is).
-- dir = cos / sin of the sweep (M.dir(tick)). x1 / x2 = the two LCG states (M.seed).
function M.flares(light, n, x1, x2)
  local out = {}
  for k = 0, n - 1 do
    for s = -1, 1, 2 do
      x1 = lcg(x1); local base = 4 * k + 6 + math.floor(x1 / 256) % 8
      x1 = lcg(x1); local w = base + math.floor(math.floor(x1 / 256) % 16 * k / 4)
      x1 = lcg(x1); local h = base + math.floor(math.floor(x1 / 256) % 16 * k / 4)
      x1 = lcg(x1); local r = math.floor(x1 / 256) % 32
      x2 = lcg(x2); local r2 = math.floor(x2 / 256) % 32
      local cr, cg, cb = colour(light, r, r2)
      if n >= 2 then
        local t9 = n - k + 1
        cr = math.floor(cr / 4) + math.floor(cr * t9 / 4)
        cg = math.floor(cg / 4) + math.floor(cg * t9 / 4)
        cb = math.floor(cb / 4) + math.floor(cb * t9 / 4)
      end
      out[#out + 1] = {off = s * k * M.STEP, w = 2 * w * M.HALF_W, h = 2 * h * M.HALF_H,
                       r = cr, g = cg, b = cb, ring = (k == 2)}
    end
  end
  return out, x1, x2
end

-- Sweep direction for a 30 Hz tick (EXE 0x8006AC40: (counter & 15) << 8, 4096 = a turn): cos, sin.
function M.dir(tick)
  local a = (tick % 16) * 256 / 4096 * 2 * math.pi
  return math.cos(a), math.sin(a)
end

-- Is the monkey in its 10 wide ticks after a colour change? lastLight / changeTick kept by the caller (st table).
function M.flash(st, light, tick)
  if st.light == nil then st.light, st.changeTick = light, -1e9 end
  if light ~= st.light then st.light, st.changeTick = light, tick end
  return tick - st.changeTick < M.FLASH_TICKS
end

return M
