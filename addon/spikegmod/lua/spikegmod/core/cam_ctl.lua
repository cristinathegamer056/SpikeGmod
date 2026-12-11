-- Camera control helpers, pure Lua (no GMod API): fixed-tick scheduler, key defaults, Spike's facing rule, unit
-- conversions. Used by spikegmod/camera.lua; tested in tests/lua/test_camera.lua.
local M = {}

local floor, sqrt = math.floor, math.sqrt
local atan2 = math.atan2 or math.atan

-- Default keys: a PROPOSAL for the user to approve (GUESS: vanilla has a pad, not keys). Each is a client ConVar
-- spike_key_<action> holding a GMod key name (as in `bind`), so players change them in the console, e.g.
-- `spike_key_look "MOUSE3"`; "" switches the key off. The same actions also exist as console commands for `bind`.
-- GMod's default config binds the arrows to +left/+right/+lookup/+lookdown, which only turn the view: the Spike
-- camera overrides the view, so they do not clash. MOUSE3 and G are unbound by default.
M.ACTIONS = {
  {name = "cam_left", key = "LEFTARROW", vanilla = "D-pad left", help = "rotate the camera around Spike (hold)"},
  {name = "cam_right", key = "RIGHTARROW", vanilla = "D-pad right", help = "rotate the camera around Spike (hold)"},
  {name = "cam_up", key = "UPARROW", vanilla = "D-pad up", help = "raise the camera (hold; springs back)"},
  {name = "cam_down", key = "DOWNARROW", vanilla = "D-pad down", help = "lower the camera (hold; springs back)"},
  {name = "recenter", key = "MOUSE3", vanilla = "L1", help = "put the camera behind Spike"},
  {name = "look", key = "G", vanilla = "L2", help = "look mode on/off (first person, Spike stands still)"},
}

-- Fixed 30 Hz ticks from a frame time. Returns ticks to run now, the leftover time and the interpolation fraction
-- between the last two ticks. More than maxTicks behind (a hitch, a pause): run maxTicks and drop the rest.
function M.ticks(acc, dt, tick, maxTicks)
  acc = acc + math.max(dt, 0)
  local n = floor(acc / tick)
  acc = acc - n * tick
  if n > maxTicks then n = maxTicks end
  return n, acc, acc / tick
end

-- Spike's facing in GMod (render yaw, degrees). Vanilla Spike faces where he runs (MEASURED: camera-relative stick
-- turns him), so: moving -> velocity direction. Swinging -> the aim (eye yaw), where the club/net hit
-- (catch.lua uses the eye yaw; vanilla swings toward the right stick: the keyboard mapping is a later task, GUESS).
-- Bots have no camera, their eye yaw is their facing. Otherwise keep the last facing.
M.MIN_MOVE = 5 -- GUESS, same as player_state.MIN_MOVE
function M.facing(prev, vx, vy, swinging, eyeYaw, isBot)
  if swinging then return eyeYaw end
  if sqrt(vx * vx + vy * vy) >= M.MIN_MOVE then return math.deg(atan2(vy, vx)) end
  if isBot or prev == nil then return eyeYaw end
  return prev
end

-- GMod velocity (units/s) -> PSX units per tick (x4 scale, 30 ticks/s, y down).
function M.velToPsx(vx, vy, vz)
  local k = 4 / 30
  local function r(v) return floor(v * k + 0.5) end
  return {x = r(vx), y = r(-vz), z = r(vy)}
end

-- NOT vanilla (spike_cam_mouse 1): mouse x pixels -> camera yaw (PSX units). Same degrees per pixel as GMod's mouse
-- look (m_yaw x sensitivity); moving the mouse right turns the view right, which moves the rig yaw down.
function M.mouseOrbit(mouseX, sensitivity, mYaw, speed)
  local deg = mouseX * sensitivity * mYaw * (speed or 1)
  return -deg * 4096 / 360
end

-- View angles (GMod pitch, yaw in degrees) looking from eye to target, both PSX {x,y,z}.
function M.viewAngles(eye, tgt)
  local dx, dy, dz = (tgt.x - eye.x) / 4, (tgt.z - eye.z) / 4, -(tgt.y - eye.y) / 4
  local h = sqrt(dx * dx + dy * dy)
  return -math.deg(atan2(dz, h)), math.deg(atan2(dy, dx))
end

-- Keyboard as a stick: forward/side move -> magnitude 0..128 and x -128..127 (right +). Keys are full tilt.
function M.stick(forward, side)
  local x = 0
  if side > 0 then x = 127 elseif side < 0 then x = -128 end
  local mag = (forward ~= 0 or side ~= 0) and 128 or 0
  return mag, x
end

-- Look-mode stick from the move keys: stickx 1 = right, sticky 1 = up (W). Vanilla: up looks DOWN (MEASURED).
function M.lookStick(forward, side)
  local sx, sy = 0, 0
  if side > 0 then sx = 1 elseif side < 0 then sx = -1 end
  if forward > 0 then sy = 1 elseif forward < 0 then sy = -1 end
  return sx, sy
end

return M
