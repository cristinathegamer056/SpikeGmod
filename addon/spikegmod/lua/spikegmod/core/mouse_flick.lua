-- Keyboard + mouse: the mouse as a virtual right stick (NOT VANILLA: Ape Escape has no mouse; user's choice
-- 2026-12-09, docs/controls_study.md option B1). Pure Lua; spikegmod/input.lua feeds it the mouse movement of each
-- 1/60 s sample and sends its stick through the real gesture engine (core/gesture.lua), so pushes, holds and spins
-- follow the vanilla rules.
--   * A quick mouse flick (faster than `speed` pixels per sample) puts the stick at the rim in the direction the
--     mouse moved (right = stick right, mouse up/away = stick up = away from the camera) for `linger` samples:
--     the stick jumps from the centre to the rim in one sample, so the engine sees a push (a swing).
--   * While the hold button is down the stick stays at the rim (club raised / net held out) and turns to wherever
--     the mouse moves (moves under `turnMin` pixels per sample are ignored). Pressing the button with no mouse
--     movement yet pushes straight up = away from the camera (GUESS: some direction is needed).
--   * Circling the mouse fast keeps the stick at the rim and turns it with the mouse: the engine's own spin rule
--     (quadrant sum >= 15 over 0.5 s, about 2+ turns per second, MEASURED) starts the club spin.
-- All thresholds are GUESS (ConVars in spikegmod/input.lua).
local M = {}

local sqrt = math.sqrt

M.DEFAULT = {
  speed = 12,     -- GUESS: pixels per 1/60 s sample (720 px/s) that count as a flick
  linger = 6,     -- GUESS: samples (0.1 s) the stick stays out after a flick without the hold button
  turnMin = 2,    -- GUESS: pixels per sample below which a held stick does not change direction
}

function M.new() return {dx = 0, dy = 1, linger = 0, active = false} end

-- One sample. mdx, mdy = mouse movement in pixels during this 1/60 s (screen: x right, y DOWN). hold = the hold
-- button is down. cfg = {speed, linger, turnMin} (missing fields: DEFAULT). Returns the stick x, y (-128..127,
-- y up).
function M.sample(f, mdx, mdy, hold, cfg)
  cfg = cfg or M.DEFAULT
  local speed = cfg.speed or M.DEFAULT.speed
  local linger = cfg.linger or M.DEFAULT.linger
  local turnMin = cfg.turnMin or M.DEFAULT.turnMin
  local len = sqrt(mdx * mdx + mdy * mdy)
  local flick = len >= speed
  if flick or (f.active and len >= turnMin and (hold or f.linger > 0)) then
    f.dx, f.dy = mdx / len, -mdy / len
  end
  if flick then f.linger = linger end
  local out = hold or f.linger > 0
  if not out then
    f.active = false
    return 0, 0
  end
  -- hold pressed with no movement: straight up (club, net), or cfg.restY = -1: straight down = pulled toward you
  -- (Slingback Shooter: Spike aims away from the stick, so this aims away from the camera; CHOICE)
  if not f.active and not flick then f.dx, f.dy = 0, cfg.restY or 1 end
  f.active = true
  if f.linger > 0 then f.linger = f.linger - 1 end
  local x = math.floor(f.dx * 127 + 0.5)
  local y = math.floor(f.dy * 127 + 0.5)
  if x < -128 then x = -128 elseif x > 127 then x = 127 end
  if y < -128 then y = -128 elseif y > 127 then y = 127 end
  return x, y
end

-- Should the mouse feed the flick stick (and not the view / camera orbit) this frame?
-- enabled: spike_flick; gadget: holding the club, net or slingback as Spike; conflict: the mouse also moves the view
-- (spike_cam_mouse 1, or Spike's camera off so GMod's mouse look is on); modifier: the flick modifier key is down;
-- hold: the hold button is down. With a conflict the flick works only while the modifier or the hold button is down.
function M.captures(enabled, gadget, conflict, modifier, hold)
  if not enabled or not gadget then return false end
  if not conflict then return true end
  return modifier or hold
end

return M
