-- Speed rings = vanilla Ape Escape's DASH ZONES ([helper/race], docs/RACE.md "Vanilla"). Shared (server + client);
-- the dash itself is the movement core's anim 6 (core/movement.lua M.dashStart, "dash").
-- Vanilla (Stadium Attack, level 0x13; static study, wt/race-scratch/study):
--   EXE   object type 0 (init 0x80093740, update 0x80093788), box test 0x8009091C on a region record (56 B): Spike
--         inside |dx| <= half-x, |dz| <= half-z, y - h <= Spike y <= y. On entry 0x80066EEC(dir, 30): dir along the
--         region's axis, away from the side Spike came from; effect 0x8006CE9C (look GUESS); Spike update 0x80061078:
--         facing = dir, velocity = dir * 32 PSX/tick, anim 6 (motion 15: toward RUNSP >> 3 = 126.25 PSX/tick at
--         6 PSX/tick per tick; the per-axis integrator clamp 64 PSX/tick caps it: 480 u/s along an axis), PlaySe(39)
--         2-D = hoop_dash. 30 ticks (1.0 s), then run. The zone re-arms 31 ticks after a trigger, works every time,
--         never despawns, and only Spike is boosted (Jake never).
--   GAME DATA two zones in Stadium Attack (288 object records 0/1 -> regions 8 / 9): half 256 x 256, 512 tall
--         (a 512-PSX cube on the floor) = 128 x 128 x 128 GMod units; thin posts frame them (a two-opening gate,
--         GUESS). Gladiator Attack has none. No ring MODEL exists on the disc (the gate is level mesh, GUESS).
-- Ours: a round ring (CHOICE: the user asked for "round areas"), radius 64 u = the vanilla box's half side (GUESS),
-- centre 64 u above the ground (the box's middle); drawn by Spike Race (no vanilla model to build). The re-arm is per
-- ring AND per player (CHOICE: many racers; vanilla has one Spike).
local M = {}

M.U = 0.25                     -- GMod units per PSX unit (exporter scale)
M.RING_R = 256 * M.U           -- 64 u: vanilla box half side 256 PSX (GAME DATA), as a ring radius (GUESS)
M.RING_UP = 256 * M.U          -- 64 u: the ring's centre above the ground = the vanilla 512 box's middle (GAME DATA)
M.BODY_MID = 36                -- CHOICE: the ring test uses the player's middle (origin + 36 u; the hull is 72 tall)
M.DURATION = 30 / 30           -- EXE 0x80066EEC(dir, 30): 30 ticks
M.REARM = 31 / 30              -- EXE object +6 = 30 counted below 0: 31 ticks
M.SOUND = "hoop_dash"          -- EXE PlaySe(39), 2-D (builder/soundexport.py: hoop_dash = id 39)
M.RING_MODEL = nil             -- no vanilla model (GAME DATA: none in entry 288); cl_world.lua draws a ring
M.RING_SPIN = 90               -- CHOICE: degrees per second the drawn ring turns
-- Fallback when the player does not use the Spike movement (spike_move 0): a push to the vanilla dash's capped speed.
M.FALLBACK_SPEED = 64 * 7.5    -- 480 u/s = 64 PSX/tick (the integrator clamp, EXE 0x80063320), CHOICE for GMod movement

-- Per-player state: {last = {[ring] = time of the last trigger}, untilT = end of the current dash}.
function M.new() return {last = {}, untilT = 0} end

-- A player went through ring i at time now: is it armed for him? (then it is used and re-arms after REARM)
function M.hit(st, i, now)
  local t = st.last[i]
  if t and now - t < M.REARM - 1e-6 then return false end
  st.last[i] = now
  st.untilT = now + M.DURATION
  return true
end

function M.active(st, now) return st ~= nil and now < (st.untilT or 0) end

-- The dash direction (yaw, degrees): along the ring's axis dir {x, y}, away from the side the player came from (p0 =
-- where he was before, c = the ring's centre). EXE: sign = -(Spike - centre) along the axis.
function M.dash_yaw(dir, p0, c)
  local side = (p0.x - c.x) * dir.x + (p0.y - c.y) * dir.y
  local sx, sy = dir.x, dir.y
  if side > 0 then sx, sy = -sx, -sy end
  return math.deg(math.atan2(sy, sx))
end

-- Start the dash on a player (server). With the Spike movement: the core's anim 6 (movement.lua reads
-- ply.SpikeDashPending on its next move). Without: a horizontal push to FALLBACK_SPEED. Returns "spike" / "push".
function M.applyTo(ply, yaw)
  local Mv = SpikeGmod and SpikeGmod.Movement
  if Mv and Mv.Active and Mv.Active(ply) then
    ply.SpikeDashPending = {yaw = yaw}
    return "spike"
  end
  local r = math.rad(yaw)
  local v = ply:GetVelocity()
  local want = Vector(math.cos(r) * M.FALLBACK_SPEED, math.sin(r) * M.FALLBACK_SPEED, 0)
  ply:SetVelocity(want - Vector(v.x, v.y, 0))
  return "push"
end

return M
