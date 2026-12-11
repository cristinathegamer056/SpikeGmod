-- Mouse flick (core/mouse_flick.lua) through the real gesture engine, and the input-source picker
-- (core/input_src.lua). Thresholds are GUESS (ConVars); the engine rules are vanilla.
local G = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
local F = dofile("addon/spikegmod/lua/spikegmod/core/mouse_flick.lua")
local S = dofile("addon/spikegmod/lua/spikegmod/core/input_src.lua")
local T = {}

local function drive(moves, hold)
  local f, g = F.new(), G.new()
  local states, pushes = {}, 0
  for i, mv in ipairs(moves) do
    local x, y = F.sample(f, mv[1], mv[2], mv[3] or hold)
    local st, p = G.sample(g, x, y)
    states[i] = st
    if p then pushes = pushes + 1 end
  end
  return states, pushes, g
end

function T.test_flick_pushes_once_in_mouse_direction()
  local f = F.new()
  local x, y = F.sample(f, 0, -20, false)           -- mouse up (screen y down) fast = stick up
  assert(x == 0 and y == 127)
  x, y = F.sample(f, 20, 0, false)
  assert(x == 127 and y == 0)
  local _, pushes = drive({{0, 0}, {30, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}, {0, 0}})
  assert(pushes == 1)
end

function T.test_slow_mouse_does_nothing()
  local moves = {}
  for i = 1, 30 do moves[i] = {5, 3} end
  local _, pushes = drive(moves)
  assert(pushes == 0)
end

function T.test_flick_lingers_then_releases()
  local moves = {{0, 0}, {0, -30}}
  for _ = 1, 20 do moves[#moves + 1] = {0, 0} end
  local states = drive(moves)
  assert(states[2] == G.FLICK and states[3] == G.HELD)
  assert(states[#states] == G.IDLE)
  local lastHeld = 0
  for i, s in ipairs(states) do if s ~= G.IDLE then lastHeld = i end end
  assert(lastHeld - 2 <= F.DEFAULT.linger + 1, lastHeld)
end

function T.test_hold_button_keeps_stick_out_and_turns()
  local f = F.new()
  local x, y = F.sample(f, 0, 0, true)                -- hold with no movement: straight up
  assert(x == 0 and y == 127)
  for _ = 1, 10 do x, y = F.sample(f, 0, 0, true) end
  assert(y == 127)
  x, y = F.sample(f, 4, 0, true)                      -- slow move while held: turns
  assert(x == 127 and y == 0)
  x, y = F.sample(f, 1, 0, true)                      -- below turnMin: keeps direction
  assert(x == 127)
  x, y = F.sample(f, 0, 0, false)
  assert(x == 0 and y == 0)
end

function T.test_fast_mouse_circles_spin_the_engine()
  -- the mouse moving in a circle: its direction turns once per circle. 0.4 s per circle (2.5/s) at 30 px/sample.
  local moves = {}
  for i = 0, 120 do
    local a = 2 * math.pi * i / 24
    moves[#moves + 1] = {30 * math.cos(a), -30 * math.sin(a)}   -- counter-clockwise on screen (y down)
  end
  local states = drive(moves)
  local spin = false
  for _, s in ipairs(states) do if s == G.CCW then spin = true end end
  assert(spin)
end

function T.test_capture_rules()
  -- vanilla camera, mouse orbit off: always
  assert(F.captures(true, true, false, false, false) == true)
  -- the mouse also moves the view: only with the modifier or the hold key
  assert(F.captures(true, true, true, false, false) == false)
  assert(F.captures(true, true, true, true, false) == true and F.captures(true, true, true, false, true) == true)
  assert(F.captures(false, true, false, true, true) == false and F.captures(true, false, false, true, true) == false)
end

function T.test_source_picker()
  local reg = S.new()
  local padS = {rx = 0, ry = 0, buttons = {}}
  local mouseS = {rx = 0, ry = 0, buttons = {}}
  local modOn = false
  S.register(reg, {name = "pad", priority = 2, available = function() return true end, poll = function() return padS end})
  S.register(reg, {name = "mouse", priority = 1, available = function() return true end, poll = function() return mouseS end})
  S.register(reg, {name = "module", priority = 3, available = function() return modOn end, poll = function() return padS end})
  local _, name = S.poll(reg, "auto", 0, 1 / 60)
  assert(name == "pad")                                    -- idle: highest priority available
  mouseS.rx = 127
  _, name = S.poll(reg, "auto", 1, 1 / 60)
  assert(name == "mouse")                                  -- just used
  mouseS.rx = 0
  _, name = S.poll(reg, "auto", 1.5, 1 / 60)
  assert(name == "mouse")                                  -- stays for ACTIVE_FOR seconds
  _, name = S.poll(reg, "auto", 1 + S.ACTIVE_FOR + 0.1, 1 / 60)
  assert(name == "pad")
  modOn = true
  _, name = S.poll(reg, "auto", 10, 1 / 60)
  assert(name == "module")
  _, name = S.poll(reg, "mouse", 10, 1 / 60)
  assert(name == "mouse")
end

function T.test_axis()
  assert(S.axis(32767) == 127 and S.axis(-32768) == -128 and S.axis(0) == 0)
  assert(S.axis(32767, true) == -128 and S.axis(0, true) == -1)
  assert(S.gaitSpeed == nil)   -- gait speeds are the movement core's alone (core/movement.lua)
end

function T.test_slots()
  local s = S.parseSlots(S.DEFAULT_SLOTS)
  assert(s[0] == "spike_club" and s[1] == nil and s[2] == nil and s[3] == "spike_net")
  local p = S.pressed({slot0 = true}, {slot0 = true, slot3 = true})
  assert(p.slot3 and not p.slot0)
end

return T
