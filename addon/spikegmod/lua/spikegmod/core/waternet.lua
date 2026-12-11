-- [helper/sounds2] The Water Net (vanilla), pure Lua (no GMod API). Study: docs/waternet.md, research/NOTES.md
-- "Water Net (vanilla)". EXE = SCUS_944.23 from the disc, static disassembly (wt/sounds2-scratch/mdis.py, not in git).
--
-- Vanilla (EXE 0x80063B54..0x80063C90, Spike's per-tick gadget step):
--   * 0x80068B7C: Spike's anim is 70 / 71 / 73 / 74 / 76 (swim_idle, swim, death_water, death_water_lie, swim_hurt).
--     Then the held gadget's own step (0x80063C94: draw + tick of the club, net, radar...) is SKIPPED and instead:
--   * item 8 (descriptor 0x800EC0E0, entry 8 block 0) is drawn with Spike's hand matrix 0x800E9E40 (M[15] = bone 14,
--     no transform of its own): the Water Net in Spike's hand. The held gadget is NOT changed (byte 0x800EC2D2 is never
--     written here): out of the water the normal step runs again and the gadget is back.
--   * R3 pressed (pad held & new, 0x800E5478 & 0x800E5480 & 0x400), not in plain look mode (camera +0x32 != 1),
--     HP > 0 (Spike +0xE8) and no net out (0x800F51E0 == 0): shoot (0x8007C618).
--   * a net out (0x800F51E0 > 0): its tick (0x8007C6CC) the same tick.
--   * then the swim loop sound (0x80068BC0).
--   No SetAnim anywhere: Spike keeps swimming while he shoots (no throw animation). No right-stick swing in water (the
--   gadget rows have no swim row, docs/controls_study.md). No gate on owning the Water Net was found (as for the dive:
--   research/NOTES.md "Water Net gate not found"); the mod gates both on spike_dive (CHOICE).
-- Shoot 0x8007C618 (state W = 0x800F51D0):
--   W+8 = Spike +0x80 (the swim body direction, pitch included), W+0x10 (t) = 1, W+6 (scale) = 0x200,
--   W+0 = midpoint of Spike's matrices 15 and 16 (bones 14 and 15: the hands), SetRumble(1, 255, 6) (0x80014168),
--   PlaySe(0x28 = 40) 2-D (0x800877F8).
-- Tick 0x8007C6CC (t = W+0x10 before the tick):
--   scale W+6 += 0x400 (drawn scale = W+6 / 0x1000); item 13 (descriptor 0x800EC130) drawn at W, oriented by the
--   direction with a 90-degree turn about X (the bowl's closed end leads: GUESS on the sign), colour 255 - 51 (t - 10)
--   for t > 10 (0 from t = 15); a second pass (0x80017CD4) only while t < 16 or on odd t.
--   t < 16: W += dir >> 6 (64 PSX per tick at full length); water probe 0x800797F8 at y + 0x20 (32 PSX below): not
--     water -> t = 16 (ends); ground probe 0x80043400 above the net -> t = 16; else (game mode != 0xB, HP > 0) one
--     collision body (0x80072220) in list 8 (0x80071E44(8, ...): the net-catch list, monkey side 0x80041F0C kind 8)
--     at W, radius 16 t PSX, code 0x100. Bubble effects 0x800698B8(0x14 / 0x12 / 0x15) (not decoded, not ported).
--   then t + 1; at t >= 21 the net is gone (W+0x10 = 0): one net at a time, a new shot 21 ticks after the last.
local M = {}

M.U = 0.25                 -- GMod units per PSX unit (exporter scale)
M.SWIM = {swim_idle = true, swim = true, swim_hurt = true, death_water = true, death_water_lie = true}   -- 0x80068B7C
M.SPEED = 64               -- EXE 0x8007C82C..: dir (4096 = 1) >> 6 per tick
M.MOVE_TICKS = 15          -- EXE 0x8007C818: moves (and catches) while t < 16
M.END_T = 16               -- EXE 0x8007C8B0: t set to 16 when the net leaves the water / meets the ground
M.GONE_T = 21              -- EXE 0x8007C960: t >= 21 -> gone (state 0)
M.RADIUS_STEP = 16         -- EXE 0x8007C944: body radius = t << 4 PSX
M.PROBE_DOWN = 0x20        -- EXE 0x8007C85C: the water probe 32 PSX below the net (PSX y down)
M.SCALE0, M.SCALE_STEP = 0x200, 0x400   -- EXE 0x8007C66C / 0x8007C704 (4096 = 1)
M.FADE_FROM, M.FADE_STEP = 10, 51       -- EXE 0x8007C794..: colour 255 - 51 (t - 10) after t = 10
M.RUMBLE = {motor = 1, value = 255, ticks = 6}   -- EXE 0x8007C6AC SetRumble(1, 0xFF, 6)
M.SOUND = "waternet_shoot" -- id 40 (EXE 0x8007C6B4), 2-D
M.CODE = 0x100             -- EXE 0x8007C950: body +0x24

function M.swimming(anim) return M.SWIM[anim or ""] == true end

-- May Spike shoot now? s = {anim, hp, look (plain look mode), out (a net is out), allowed (spike_dive)}
function M.canShoot(s)
  return M.swimming(s.anim) and (s.hp or 0) > 0 and not s.look and not s.out and s.allowed ~= false
end

-- Direction of the swim body (vanilla Spike +0x80) in GMod axes from the core's facing (degrees, GMod yaw) and pitch
-- (4096 = 360 deg, positive = nose down, core/movement.lua swimTick). Unit vector {x, y, z}.
function M.dir(face, pitch)
  local a = (pitch or 0) * 2 * math.pi / 4096
  local y = math.rad(face or 0)
  local c = math.cos(a)
  return {x = math.cos(y) * c, y = math.sin(y) * c, z = -math.sin(a)}
end

-- A new net: pos = the hands' midpoint {x, y, z} (GMod), dir from M.dir.
function M.new(pos, dir)
  return {x = pos.x, y = pos.y, z = pos.z, dx = dir.x, dy = dir.y, dz = dir.z, t = 1, scale = M.SCALE0}
end

-- One 30 Hz tick. env.water(x, y, z) -> the point is in water; env.blocked(x0, y0, z0, x1, y1, z1) -> the move hits
-- the world (the ground probe; CHOICE: any world surface, GMod has walls inside water volumes too).
-- Returns {body = {x, y, z, r} (GMod; nil = no catch body this tick), gone = true when the net is over}.
function M.step(n, env)
  local out = {}
  n.scale = n.scale + M.SCALE_STEP
  local t = n.t
  if t < M.END_T then
    local d = M.SPEED * M.U
    local x, y, z = n.x + n.dx * d, n.y + n.dy * d, n.z + n.dz * d
    local blocked = env and env.blocked and env.blocked(n.x, n.y, n.z, x, y, z)
    n.x, n.y, n.z = x, y, z
    local wet = not env or not env.water or env.water(x, y, z - M.PROBE_DOWN * M.U)
    if not wet or blocked then
      t = M.END_T
    else
      out.body = {x = x, y = y, z = z, r = M.RADIUS_STEP * t * M.U}
    end
  end
  if t >= M.GONE_T then n.t = 0; out.gone = true
  else n.t = t + 1 end
  return out
end

-- Drawn scale (1 = the model as exported) and colour (0..255) of the net for tick value t (after M.step).
function M.scale(n) return n.scale / 4096 end
function M.colour(t)
  if t <= M.FADE_FROM then return 255 end
  return math.max(0, 255 - M.FADE_STEP * (t - M.FADE_FROM))
end
-- The second draw pass (0x80017CD4): every tick while t < 16, then odd ticks only.
function M.secondPass(t) return t < M.END_T or t % 2 == 1 end

-- The catch test of a list-8 body against a target (the net's flat test, core/gadget_rules.lua hits): horizontal
-- distance < r + target radius and vertical gap < r + target half height. tg = {x, y, z (centre), radius, halfH}.
function M.hits(body, tg)
  local dx, dy = tg.x - body.x, tg.y - body.y
  return math.sqrt(dx * dx + dy * dy) < body.r + tg.radius and math.abs(tg.z - body.z) < body.r + tg.halfH
end

-- Swim loop (EXE 0x80068BC0): which loop plays. anim 71 (swim): 63 with R1/R2 held (fast stroke), else 115; other
-- swim anims: 115 while |vx| + |vy| + |vz| >= 9 PSX/tick, else none; game mode 0xB: none. The same id keeps playing; a
-- change stops the old one (0x8008806C) and starts the new one (0x800878E0, 2-D).
M.LOOP_STROKE, M.LOOP_FAST = "stroke", "fast"
M.LOOP_SOUNDS = {stroke = {"swim_stroke_a", "swim_stroke_b"}, fast = {"swim_fast_a", "swim_fast_b"}}
M.MOVE_MIN = 9             -- EXE 0x80068C60: slti 9 on |vx| + |vy| + |vz| (PSX per tick)
function M.swimLoop(anim, fast, speedSum)
  if anim == "swim" then return fast and M.LOOP_FAST or M.LOOP_STROKE end
  if M.swimming(anim) and (speedSum or 0) >= M.MOVE_MIN then return M.LOOP_STROKE end
  return nil
end

-- Orientation of the flying net model: angles (pitch, yaw) whose UP axis is dir (the model's bowl top is its +Z;
-- vanilla turns the bowl 90 deg about X so its closed end leads along the direction: GUESS on the sign).
function M.upAngles(d)
  local h = math.sqrt(d.x * d.x + d.y * d.y)
  return math.deg((math.atan2 or math.atan)(h, d.z)), math.deg((math.atan2 or math.atan)(d.y, d.x))
end

return M
