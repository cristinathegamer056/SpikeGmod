-- helper/smooth: core/smooth.lua (render-only blends between 30 Hz tick values).
local S = dofile("addon/spikegmod/lua/spikegmod/core/smooth.lua")
local T = {}
local TICK = 1 / 30

local function nearw(a, b, period, eps, what)
  if math.abs(S.wrapDiff(a, b, period)) > (eps or 1e-6) then error(string.format("%s: %s ~= %s", what or "value", tostring(a), tostring(b)), 2) end
end

local function near(a, b, eps, what)
  if math.abs(a - b) > (eps or 1e-6) then error(string.format("%s: %s ~= %s", what or "value", tostring(a), tostring(b)), 2) end
end

-- Feed a 30 Hz stream (value changes on each tick) and draw at `fps`; returns the drawn values and the tick values.
local function run(values, fps, opt, t0, off)
  S.force = not off
  local tr = S.newTrack()
  local out, frames = {}, {}
  t0 = t0 or 10
  local dur = #values * TICK
  local n = math.floor(dur * fps)
  for i = 0, n - 1 do
    local now = t0 + i / fps
    local k = math.min(math.floor((now - t0) / TICK + 1e-9) + 1, #values)
    out[#out + 1] = S.push(tr, values[k], now, opt)
    frames[#frames + 1] = now
  end
  return out, frames, tr
end

function T.first_value_is_drawn_at_once()
  S.force = true
  local tr = S.newTrack()
  near(S.push(tr, 5, 1.0), 5)
end

function T.blends_over_one_tick_and_reaches_the_tick_value()
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 1.0)
  near(S.push(tr, 30, 1.0 + TICK), 0, 1e-9, "the change frame shows what was on screen")
  near(S.push(tr, 30, 1.0 + TICK * 1.5), 15, 1e-6, "half a tick later: half way")
  near(S.push(tr, 30, 1.0 + TICK * 2), 30, 1e-6, "one tick later: the tick value exactly")
  near(S.push(tr, 30, 1.0 + TICK * 2.4), 30, 1e-6, "and it holds it")
end

function T.moves_on_every_frame_at_144_hz()
  local v = {}
  for i = 1, 30 do v[i] = i * 10 end            -- a value that changes every tick (the punch running out, a turn)
  local out = run(v, 144)
  local still = 0
  for i = 2, #out do if out[i] == out[i - 1] then still = still + 1 end end
  -- only the very first frames (before the second tick value) may hold
  if still > 5 then error("drawn value held on " .. still .. " frames") end
  -- unsmoothed it would hold on ~4 of every 5 frames
  local raw = run(v, 144, nil, nil, true)
  local rstill = 0
  for i = 2, #raw do if raw[i] == raw[i - 1] then rstill = rstill + 1 end end
  if rstill < #raw / 2 then error("the raw stream should step: " .. rstill) end
  S.force = true
end

function T.never_overshoots_and_lags_at_most_one_tick()
  local v = {}
  for i = 1, 30 do v[i] = i * 10 end
  local out, frames = run(v, 144)
  for i, x in ipairs(out) do
    local k = math.floor((frames[i] - 10) / TICK + 1e-9) + 1
    local cur, prev = v[k], v[math.max(k - 1, 1)]
    -- a value is seen on the first frame after its tick (up to one frame late), so a blend can end a frame short
    if x < prev - 10 * (1 / 144) / TICK - 1e-6 or x > cur + 1e-6 then error(string.format("frame %d: %f not in [%f, %f]", i, x, prev, cur)) end
  end
end

function T.snap_on_a_big_jump()
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 1.0, {snap = 50})
  near(S.push(tr, 40, 1.0 + TICK, {snap = 50}), 0, 1e-9, "a small step blends")
  near(S.push(tr, 500, 1.0 + TICK * 1.5, {snap = 50}), 500, 1e-9, "a jump past snap is drawn at once")
end

function T.snap_after_a_gap()
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 1.0)
  near(S.push(tr, 10, 1.0 + TICK * 10), 10, 1e-9, "not looked at for 10 ticks: no blend from the stale value")
end

function T.snap_when_time_goes_back()
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 5.0)
  near(S.push(tr, 10, 1.0), 10, 1e-9)
end

function T.off_draws_the_tick_value()
  S.force = false
  local tr = S.newTrack()
  S.push(tr, 0, 1.0)
  near(S.push(tr, 30, 1.0 + TICK), 30, 1e-9)
  S.force = true
end

function T.angles_take_the_short_way()
  S.force = true
  local tr = S.newTrack()
  local opt = {period = 360}
  S.push(tr, 350, 1.0, opt)
  S.push(tr, 10, 1.0 + TICK, opt)
  nearw(S.push(tr, 10, 1.0 + TICK * 1.5, opt), 0, 360, 1e-6, "350 -> 10 passes 0, not 180")
  local tr2 = S.newTrack()
  S.push(tr2, -170, 1.0, opt)
  S.push(tr2, 170, 1.0 + TICK, opt)
  nearw(S.push(tr2, 170, 1.0 + TICK * 1.5, opt), 180, 360, 1e-6, "-170 -> 170 passes 180")
end

function T.angle_snap_uses_the_short_way()
  S.force = true
  local tr = S.newTrack()
  local opt = {period = 360, snap = 60}
  S.push(tr, 350, 1.0, opt)
  near(S.push(tr, 20, 1.0 + TICK, opt), 350, 1e-6, "30 deg the short way: blended (vanilla turn step)")
  local tr2 = S.newTrack()
  S.push(tr2, 0, 1.0, opt)
  near(S.push(tr2, 180, 1.0 + TICK, opt), 180, 1e-6, "an about-turn in one tick snaps")
end

function T.cycle_wraps_forward()
  S.force = true
  local tr = S.newTrack()
  local opt = {period = 1}
  S.push(tr, 0.9, 1.0, opt)
  S.push(tr, 0.1, 1.0 + TICK, opt)
  nearw(S.push(tr, 0.1, 1.0 + TICK * 1.5, opt), 0.0, 1, 1e-6, "0.9 -> 0.1 passes 0 (loop), not back through 0.5")
end

function T.same_frame_pushes_are_idempotent()
  -- the shadow copy (PreRender) and the draw (PostPlayerDraw) push the same value in one frame
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 1.0)
  local a = S.push(tr, 30, 1.0 + TICK * 1.2)
  local b = S.push(tr, 30, 1.0 + TICK * 1.2)
  near(a, b, 1e-12)
end

function T.early_value_blends_from_the_screen()
  S.force = true
  local tr = S.newTrack()
  S.push(tr, 0, 1.0)
  S.push(tr, 30, 1.0 + TICK)                 -- blend 0 -> 30 starts
  local mid = S.push(tr, 30, 1.0 + TICK * 1.5)
  local nxt = S.push(tr, 60, 1.0 + TICK * 1.5)  -- the next tick value came early
  near(nxt, mid, 1e-9, "no jump when a value arrives before the blend ends")
  near(S.push(tr, 60, 1.0 + TICK * 2.5), 60, 1e-6)
end

function T.per_entity_store()
  S.force = true
  local e1, e2 = {}, {}
  S.Value(e1, "k", 1, 1.0)
  S.Value(e2, "k", 2, 1.0)
  near(S.Peek(e1, "k"), 1); near(S.Peek(e2, "k"), 2)
  S.Forget(e1)
  if S.Peek(e1, "k") ~= nil then error("forgotten") end
end

function T.tick_lerp_exact_on_ticks()
  S.force = true
  local f = function(k) return k * 250 end
  near(S.tickLerp(f, 100 * TICK), 100 * 250, 1e-6)
  near(S.tickLerp(f, 100.25 * TICK), 100.25 * 250, 1e-6)
  S.force = false
  near(S.tickLerp(f, 100.75 * TICK), 100 * 250, 1e-6, "off: the tick's value")
  S.force = true
end

function T.tick_lerp_on_a_circle()
  S.force = true
  local f = function(k) return (k * 128) % 4096 end           -- radar screens: one turn per 32 ticks
  near(S.tickLerp(f, 31.5 * TICK, {period = 4096}), 4096 - 64, 1e-6)
  local g = function(k) return k % 32 end                     -- beam scroll strip
  near(S.tickLerp(g, 31.5 * TICK, {period = 32}), 31.5, 1e-6)
end

return T
