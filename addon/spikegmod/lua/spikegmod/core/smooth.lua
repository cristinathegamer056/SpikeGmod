-- helper/smooth: render-only smoothing of values the 30 Hz logic sets once per tick ("unlocked frames").
-- Vanilla (and this port) runs its logic at 30 ticks a second; GMod draws at the monitor's rate, so anything placed
-- from a per-tick value (the punch extension, the hoop ring, the radar head, the RC car, Spike's body yaw...) holds
-- for 2-4 frames and then jumps. This module keeps the tick values exact and only fills the frames between them:
--   * observed values (NW vars, DT vars, networked positions): a per-entity track keeps the value drawn so far and
--     the latest tick value; a new tick value starts a straight blend from what is on screen to it over one tick.
--     Values arrive once a tick, so the drawn value reaches each tick value one tick after the logic set it and holds
--     it there (one tick of delay at most).
--   * values that are a pure function of the 30 Hz counter floor(CurTime() * 30) (ring spin, radar screens, beam
--     scroll): drawn at the fractional counter, f(k) at tick k exactly and a blend of f(k), f(k + 1) between.
-- Nothing here changes a logic value: the callers use the result only to draw.
-- Snaps (no blend): a jump bigger than the caller's `snap` (an anim change, a teleport, a vanilla instant turn), a
-- value not looked at for GAP_TICKS (put away / out of view / respawned), time going backwards, and spike_smooth 0.
-- Pure Lua (no GMod calls except the ConVar read in M.on), tested in tests/lua/test_smooth.lua.
local M = {}

M.TICK = 1 / 30
M.CVAR = "spike_smooth"
M.GAP_TICKS = 3            -- CHOICE: a value not pushed for 3 ticks starts over (no blend from a stale value)

-- ------------------------------------------------------------------------------------------------ on / off
if CLIENT and CreateClientConVar then
  CreateClientConVar(M.CVAR, "1", true, false,
    "1 = gadgets, Spike's turn, the RC car and monkeys are drawn smoothly between the game's 30 Hz ticks (the tick "
    .. "values are unchanged). 0 = drawn as set on each tick (steps at 30 fps).")
end

-- M.force: tests set true / false; nil = the client ConVar spike_smooth (default 1, CHOICE).
M.force = nil
function M.on()
  if M.force ~= nil then return M.force end
  local cv = GetConVar and GetConVar(M.CVAR)
  if not cv then return true end
  return cv:GetBool()
end

-- ------------------------------------------------------------------------------------------------ maths
local function clamp01(x) if x < 0 then return 0 elseif x > 1 then return 1 end return x end
M.clamp01 = clamp01

-- Shortest signed step from a to b on a circle of `period` (360 for degrees, 1 for an animation cycle).
local function wrapDiff(a, b, period)
  local d = (b - a) % period
  if d > period / 2 then d = d - period end
  return d
end
M.wrapDiff = wrapDiff

local function diff(a, b, opt)
  if opt and opt.period then return wrapDiff(a, b, opt.period) end
  return b - a
end

-- Blend a -> b by f: plain numbers, or along the short way round a circle when opt.period is set.
function M.lerp(a, b, f, opt)
  if opt and opt.period then
    local v = a + wrapDiff(a, b, opt.period) * f
    return v % opt.period
  end
  return a + (b - a) * f
end

-- ------------------------------------------------------------------------------------------------ tracks
-- tr = {a = drawn value at the last change, b = latest tick value, t = time of the last change, seen = last push}.
function M.newTrack() return {} end

function M.reset(tr, v, now)
  tr.a, tr.b, tr.t, tr.seen, tr.out = v, v, now, now, v
  tr.snaps = (tr.snaps or 0) + 1
  return v
end

-- The value to draw at `now` (no new input).
function M.render(tr, now, opt)
  if tr.b == nil then return nil end
  local period = (opt and opt.duration) or M.TICK
  local f = clamp01((now - (tr.t or now)) / period)
  local v = M.lerp(tr.a, tr.b, f, opt)
  tr.out = v
  return v
end

-- Push this frame's logic value v (the same value may be pushed every frame and by several callers: only a change
-- starts a blend). opt = {period = 360 | 1 | nil, snap = largest step that is blended (nil = any), gap = ticks}.
-- Returns the value to draw.
function M.push(tr, v, now, opt)
  if v == nil then tr.b = nil return nil end
  if not M.on() then return M.reset(tr, v, now) end
  local gap = ((opt and opt.gap) or M.GAP_TICKS) * M.TICK
  if tr.b == nil or tr.seen == nil or now < tr.seen - 1e-9 or now - tr.seen > gap then
    return M.reset(tr, v, now)
  end
  if v ~= tr.b then
    local snap = opt and opt.snap
    if snap and math.abs(diff(tr.b, v, opt)) > snap then
      M.reset(tr, v, now)
    else
      tr.a = M.render(tr, now, opt)    -- from what is on screen now (a value that came early does not jump)
      tr.b, tr.t = v, now
    end
  end
  tr.seen = now
  return M.render(tr, now, opt)
end

-- ------------------------------------------------------------------------------------------------ per entity
-- Tracks per entity (weak keys: a removed entity's tracks go with it) and per key ("punchE", "bodyYaw", ...).
M.store = setmetatable({}, {__mode = "k"})
function M.track(ent, key)
  local s = M.store[ent]
  if not s then s = {}; M.store[ent] = s end
  local tr = s[key]
  if not tr then tr = M.newTrack(); s[key] = tr end
  return tr
end

function M.Value(ent, key, v, now, opt) return M.push(M.track(ent, key), v, now, opt) end

-- Last drawn value of a key (no push), or nil.
function M.Peek(ent, key)
  local s = M.store[ent]
  local tr = s and s[key]
  return tr and tr.out or nil
end

function M.Forget(ent, key)
  if key == nil then M.store[ent] = nil return end
  local s = M.store[ent]
  if s then s[key] = nil end
end

-- ------------------------------------------------------------------------------------------------ the 30 Hz counter
-- Logic tick k = floor(now * 30) and how far into it now is (0 with spike_smooth 0).
function M.tickPos(now)
  local x = now / M.TICK
  local k = math.floor(x + 1e-9)
  if not M.on() then return k, 0 end
  return k, clamp01(x - k)
end

-- f(tick) drawn at the fractional counter: f(k) exactly on tick k, a blend of f(k) and f(k + 1) between.
-- opt.period: f's values are on a circle (degrees 360, PSX angle 4096, a texture strip 32...).
function M.tickLerp(f, now, opt)
  local k, fr = M.tickPos(now)
  local a = f(k)
  if fr <= 0 then return a end
  return M.lerp(a, f(k + 1), fr, opt)
end

-- The time to use for the blends: the game time the frame is drawn at (both CurTime and UnPredictedCurTime run
-- smoothly in the draw hooks; UnPredictedCurTime is the same outside prediction).
function M.now()
  if UnPredictedCurTime then return UnPredictedCurTime() end
  if CurTime then return CurTime() end
  return os.clock()
end

-- Snapshot for tests (test bridge, realm cl).
function M.Debug(ent)
  local s = M.store[ent]
  if not s then return {} end
  local o = {}
  for k, tr in pairs(s) do o[k] = {a = tr.a, b = tr.b, out = tr.out, t = tr.t, snaps = tr.snaps} end
  return o
end

return M
