local S = dofile("addon/spikegmod/lua/spikegmod/core/scenarios.lua")
local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
local G = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")

local function near(a, b, e) if math.abs(a - b) > (e or 1e-6) then error("expected " .. b .. " got " .. a, 2) end end
local O = {x = 100, y = -50, z = 0}

-- every monkey of a layout in world space, for a player at O facing yaw
local function world(name, yaw)
  local out = {}
  for i, e in ipairs(S.layout(name)) do
    local x, y, my = S.place(O, yaw, e)
    out[i] = {e = e, x = x, y = y, yaw = my, d = math.sqrt((x - O.x) ^ 2 + (y - O.y) ^ 2),
              bearing = B.bearing(x, y, my, O.x, O.y)}
  end
  return out
end

local T = {}
function T.names_and_entries()
  for _, n in ipairs(S.NAMES) do
    local l = S.layout(n)
    assert(l and #l > 0, n)
    for _, e in ipairs(l) do
      assert(e.tag and e.expect and B.PROFILES[e.profile], n .. " " .. tostring(e.tag))
      assert(type(e.fwd) == "number" and type(e.left) == "number" and type(e.face) == "number")
    end
  end
  assert(S.layout("bogus") == nil)
end
function T.test_layouts_hold_their_place_calm_roams()
  for _, n in ipairs(S.NAMES) do
    for _, e in ipairs(S.layout(n)) do
      if n == "calm" then assert(not e.stay, e.tag) else assert(e.stay == true, e.tag) end
    end
  end
  for _, m in ipairs(world("calm", 0)) do
    -- nobody notices a standing / walking player at spawn
    assert(m.d > B.notice_range(3, m.e.profile), m.e.tag)
  end
  local types = {}
  for _, e in ipairs(S.layout("calm")) do types[B.PROFILES[e.profile].type] = true end
  assert(types[0x80] and types[0xC0] and types[0x40])
end
function T.place_rotates_with_the_player()
  local e = {fwd = 100, left = 50, face = 180}
  local x, y, yaw = S.place(O, 0, e); near(x, 200); near(y, 0); near(yaw, 180)
  x, y, yaw = S.place(O, 90, e); near(x, 50); near(y, 50); near(yaw, 270)
  x, y, yaw = S.place(O, -90, {fwd = 0, left = 10, face = 0}); near(x, 110); near(y, -50); near(yaw, 270)
end
function T.layouts_same_for_any_yaw()
  for _, n in ipairs(S.NAMES) do
    local a, b = world(n, 0), world(n, 137)
    for i = 1, #a do near(a[i].d, b[i].d, 1e-6); near(a[i].bearing, b[i].bearing, 1e-6) end
  end
end

function T.flee_layout_tests_each_threshold()
  local w = world("flee", 30)
  local by = {}
  for _, m in ipairs(w) do by[m.e.tag] = m end
  for _, m in ipairs(w) do assert(B.in_cone("front", m.bearing), m.e.tag) end -- every flee monkey sees the player
  local walk, jog = B.notice_range(3, "fossil_1"), B.notice_range(2, "fossil_1")
  assert(by.F1.d < walk)                                          -- seen at once
  assert(by.F2.d > walk and by.F2.d < jog)                        -- heard only jogging / running
  assert(by.F3.d > jog and by.F3.d < B.notice_range(1, "fossil_0") and by.F3.e.profile == "fossil_0")
  assert(by.F3.d > B.notice_range(1, "fossil_1"))                 -- a normal monkey would miss the runner there
  assert(by.B1.d > walk and by.B1.d < jog)
  -- monkeys far enough apart that they are judged one at a time
  for i = 1, #w do for j = i + 1, #w do
    assert(math.sqrt((w[i].x - w[j].x) ^ 2 + (w[i].y - w[j].y) ^ 2) > 150)
  end end
end

function T.sneak_layout_backs_and_sides()
  local w = world("sneak", -45)
  near(w[1].bearing, 180, 1e-6)
  assert(not B.in_cone("front", w[1].bearing) and B.in_cone("back", w[1].bearing))
  assert(not B.in_cone("front", w[2].bearing))
  -- close enough that a directed look can turn toward the player; S1 is even inside the walk range
  for _, m in ipairs(w) do assert(m.d < B.LOOK_RANGE) end
  assert(w[1].d < B.notice_range(3))
end

-- Face each reach monkey and swing: the hit matches the layout's expectation, and no OTHER monkey is touched.
function T.reach_layout_matches_vanilla_volumes()
  local w = world("reach", 10)
  for i, m in ipairs(w) do
    assert(m.e.passive)
    local fx, fy = m.x - O.x, m.y - O.y
    local sw = {x = O.x, y = O.y, eyeZ = 44, feetZ = 0, fx = fx, fy = fy}
    for j, o in ipairs(w) do
      local tg = {mins = {x = o.x - 10, y = o.y - 10, z = 0}, maxs = {x = o.x + 10, y = o.y + 10, z = 40},
                  radius = G.MONKEY_RADIUS, halfH = G.MONKEY_HALF_H, centerZ = G.MONKEY_HALF_H}
      for _, kind in ipairs({"club", "net"}) do
        local hit = G.in_reach(sw, tg, kind)
        if i == j then assert(hit == o.e[kind], o.e.tag .. " " .. kind)
        else assert(not hit, "facing " .. m.e.tag .. " the " .. kind .. " also hits " .. o.e.tag) end
      end
    end
  end
end
return T
