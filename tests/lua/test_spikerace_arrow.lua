-- [helper/race3d] Spike Race 3D arrow to the next gate (gamemodes/spikerace/gamemode/core/sr_arrow.lua, pure) and its
-- client glue in cl_world.lua (SR.ArrowUpdate / SR.Arrow3D) on stubs: direction with pitch, hidden states, height hint,
-- smooth turning.
local GM_DIR = "addon/spikegmod/gamemodes/spikerace/gamemode/"
local A = dofile(GM_DIR .. "core/sr_arrow.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

-- course: start, gate 1 (100 u below, 1000 east), gate 2 = finish (300 u above, 1000 north of gate 1)
local function course() return {g = {{0, 0, 0}, {1000, 0, -100}, {1000, 1000, 200}}} end
local function racing() return {s = "racing", ncp = 2, course = course()} end

function T.aim_points_at_the_gate_in_3d()
  local yaw, pitch = A.aim({0, 0, 0}, {1000, 0, 0})
  near(yaw, 0); near(pitch, 0, 1e-9, "level gate: level arrow")
  yaw, pitch = A.aim({0, 0, 0}, {0, 500, 0})
  near(yaw, 90)
  yaw, pitch = A.aim({0, 0, 0}, {-100, 0, 0})
  near(math.abs(yaw), 180)
  yaw, pitch = A.aim({0, 0, 0}, {1000, 0, -1000})
  near(pitch, -45, 1e-9, "gate below: pitch < 0 (elevation)")
  yaw, pitch = A.aim({0, 0, 0}, {300, 400, 500})
  near(pitch, 45, 1e-9, "gate above: pitch > 0, full 3D (flat distance 500)")
  near(yaw, math.deg(math.atan2(400, 300)))
  yaw, pitch = A.aim({0, 0, 0}, {0, 0, 50})
  near(pitch, 90, 1e-9, "straight up")
  yaw, pitch = A.aim({5, 5, 5}, {5, 5, 5})
  eq(yaw, 0); eq(pitch, 0)
end

function T.the_mesh_tip_points_along_the_aim()
  for _, case in ipairs({{0, 0}, {90, 0}, {30, -40}, {-120, 60}, {200, -89}}) do
    local yaw, pitch = case[1], case[2]
    local f = A.basis(yaw, pitch)
    local pos = {10, 20, 30}
    local tris = A.mesh(pos, yaw, pitch, {0, 0, 1000})
    local best, bestv = -math.huge
    for _, t in ipairs(tris) do
      for i = 1, 3 do
        local v = t[i]
        local d = (v[1] - pos[1]) * f[1] + (v[2] - pos[2]) * f[2] + (v[3] - pos[3]) * f[3]
        if d > best then best, bestv = d, v end
      end
    end
    near(best, A.LENGTH * A.TIP[1], 1e-6, "tip is the furthest point forward")
    local tip = A.place(pos, yaw, pitch, {A.LENGTH / 2, 0, 0})
    for i = 1, 3 do near(bestv[i], tip[i], 1e-6, "tip at pos + forward * L/2") end
    if pitch < 0 then assert(tip[3] < pos[3], "gate below: tip lower than the middle") end
    if pitch > 0 then assert(tip[3] > pos[3], "gate above: tip higher") end
  end
end

function T.basis_is_orthonormal_and_right_handed()
  local f, l, u = A.basis(37, -22)
  local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
  near(dot(f, f), 1); near(dot(l, l), 1); near(dot(u, u), 1)
  near(dot(f, l), 0); near(dot(f, u), 0); near(dot(l, u), 0)
  local c = {f[2] * l[3] - f[3] * l[2], f[3] * l[1] - f[1] * l[3], f[1] * l[2] - f[2] * l[1]}
  for i = 1, 3 do near(c[i], u[i], 1e-9, "forward x left = up") end
  assert(u[3] > 0, "up stays up")
end

function T.mesh_back_to_front_and_lit_from_above()
  local eye = {-200, 0, 50}
  local tris = A.mesh({0, 0, 0}, 0, 0, eye)
  eq(#tris, 16, "shaft (back + 4 sides) + head (base + 4 sides)")
  for i = 2, #tris do assert(tris[i - 1].dist >= tris[i].dist, "sorted far to near") end
  local top, bottom
  for _, t in ipairs(tris) do
    local n = t.n
    if n[3] > 0 and math.abs(n[1]) < 1e-9 and math.abs(n[2]) < 1e-9 then top = t[4] end
    if n[3] < 0 and math.abs(n[1]) < 1e-9 and math.abs(n[2]) < 1e-9 then bottom = t[4] end
    assert(t[4] >= 0.55 - 1e-9 and t[4] <= 1 + 1e-9, "shade in range")
  end
  assert(top and bottom and top > bottom, "the shaft's top face is brighter than its bottom (outward winding)")
end

function T.target_is_the_next_gate_while_racing()
  local g, fin = A.target(racing(), {"u1", 0, 900, -1, 0})
  eq(g[1], 1000); eq(g[3], -100); eq(fin, false)
  g, fin = A.target(racing(), {"u1", 1, 900, -1, 0})
  eq(g[2], 1000); eq(fin, true, "gate 2 of 2 is the finish")
end

function T.hidden_when_not_racing_finished_out_or_spectating()
  local row = {"u1", 0, 900, -1, 0}
  for _, s in ipairs({"lobby", "building", "countdown", "results"}) do
    local cl = racing(); cl.s = s
    eq(A.target(cl, row), nil, s)
  end
  eq(A.target(nil, row), nil, "no state")
  eq(A.target(racing(), nil), nil, "spectating: no live row")
  eq(A.target(racing(), {"u1", 2, 0, 41.5, 0}), nil, "finished")
  eq(A.target(racing(), {"u1", 1, 900, -1, 1}), nil, "out")
  eq(A.target(racing(), {"u1", 5, 900, -1, 0}), nil, "no such gate")
  eq(A.target({s = "racing"}, row), nil, "no course")
end

function T.height_hint_past_64_u()
  eq(A.hint(0), nil)
  eq(A.hint(64), nil, "64 u is not past")
  eq(A.hint(-64), nil)
  eq(A.hint(120), "\226\134\145 120 u")
  eq(A.hint(-300.4), "\226\134\147 300 u")
  eq(A.hint(64.6), "\226\134\145 65 u")
end

function T.smooth_turning_takes_the_short_way_and_never_overshoots()
  local cur = A.smooth(nil, {170, 10}, 1 / 60)
  eq(cur[1], 170); eq(cur[2], 10, "first frame snaps")
  local want = {-170, -30}           -- 20 degrees away through 180, not 340 the long way
  local prevErr = 20
  for _ = 1, 120 do
    cur = A.smooth(cur, want, 1 / 60)
    local err = math.abs(A.wrap(want[1] - cur[1]))
    assert(err <= prevErr + 1e-9, "yaw error never grows (no jitter)")
    assert(cur[1] >= 170 - 1e-9 or cur[1] <= -170 + 1e-9, "never swings through 0: " .. cur[1])
    assert(cur[2] >= -30 - 1e-9 and cur[2] <= 10 + 1e-9, "pitch stays between start and target")
    prevErr = err
  end
  assert(prevErr < 0.01, "converged in 2 s")
  near(cur[2], -30, 0.01)
  local same = A.smooth({50, 5}, {50, 5}, 1 / 60)
  eq(same[1], 50); eq(same[2], 5, "on target: stays put")
  local zero = A.smooth({50, 5}, {80, 20}, 0)
  eq(zero[1], 50, "dt 0: no step")
end

function T.anchor_above_the_head_or_ahead_of_the_eye()
  local p = A.anchor(true, {10, 20, 30}, 50, {0, 0, 0}, {1, 0, 0})
  eq(p[1], 10); eq(p[2], 20); eq(p[3], 30 + 50 + A.HEAD_UP)
  p = A.anchor(false, {10, 20, 30}, 50, {100, 0, 64}, {0, 1, 0})
  eq(p[1], 100); eq(p[2], A.AHEAD); eq(p[3], 64 - A.CHEST)
  near(A.bob(0), 0)
  assert(math.abs(A.bob(0.3)) <= A.BOB_AMP + 1e-9 and math.abs(A.bob(0.3)) > 0, "slight bob")
end

-- cl_world.lua glue on stubs
local function loadWorld()
  local env = setmetatable({}, {__index = _G})
  local hooks = {}
  env.SR = {Race = {}, Boost = {}, Arrow = A, PlayerId = function(p) return p.id end, CL = {}, Live = {o = {}}}
  env.Material = function() return {} end
  env.Color = function(r, g, b, a) return {r = r, g = g, b = b, a = a or 255} end
  env.surface = {CreateFont = function() end}
  env.hook = {Add = function(_, id, fn) hooks[id] = fn end}
  env.IsValid = function(e) return e ~= nil end
  env.OBS_MODE_NONE = 0
  env.RealFrameTime = function() return env.DT or 1 / 60 end
  env.CurTime = function() return 0 end
  local me = {id = "u1", pos = {x = 0, y = 0, z = 0}, alive = true, obs = 0}
  function me:GetPos() return self.pos end
  function me:Alive() return self.alive end
  function me:GetObserverMode() return self.obs end
  env.LocalPlayer = function() return me end
  local chunk = assert(loadfile(GM_DIR .. "cl_world.lua"))
  setfenv(chunk, env)
  chunk()
  return env, me, hooks
end

function T.client_arrow_state_follows_the_race()
  local env, me, hooks = loadWorld()
  assert(hooks.spikerace_arrow, "drawn in PostDrawTranslucentRenderables")
  local SR = env.SR
  SR.CL = racing()
  SR.Live.o = {{"u1", 0, 900, -1, 0}}
  local st = SR.ArrowUpdate()
  eq(st.on, true)
  assert(st.pitch < 0 and st.want[2] < 0, "gate 1 is 100 u below: pitch < 0")
  near(st.yaw, 0, 1e-9)
  eq(st.hint, "\226\134\147 100 u")
  eq(st.finish, false)
  -- passes gate 1: now the finish, 300 u above
  me.pos = {x = 1000, y = 0, z = -100}
  SR.Live.o = {{"u1", 1, 1000, -1, 0}}
  for _ = 1, 3 do st = SR.ArrowUpdate() end
  assert(st.want[2] > 0, "finish is above")
  assert(st.pitch < st.want[2] and st.yaw < 90, "turns smoothly, not in one frame")
  for _ = 1, 200 do st = SR.ArrowUpdate() end
  near(st.yaw, 90, 0.01); near(st.pitch, st.want[2], 0.01)
  eq(st.finish, true); eq(st.hint, "\226\134\145 300 u")
  -- finished, spectating, dead, observer, results: hidden
  SR.Live.o = {{"u1", 2, 0, 41.5, 0}}
  eq(SR.ArrowUpdate().on, false, "finished")
  eq(SR.Arrow3D.hint, nil)
  SR.Live.o = {{"u2", 1, 1000, -1, 0}}
  eq(SR.ArrowUpdate().on, false, "spectating (no row of mine)")
  SR.Live.o = {{"u1", 1, 1000, -1, 0}}
  eq(SR.ArrowUpdate().on, true)
  me.alive = false
  eq(SR.ArrowUpdate().on, false, "dead")
  me.alive = true; me.obs = 5
  eq(SR.ArrowUpdate().on, false, "observer")
  me.obs = 0
  SR.CL.s = "results"
  eq(SR.ArrowUpdate().on, false, "results")
  SR.CL.s = "racing"
  st = SR.ArrowUpdate()
  eq(st.on, true)
  near(st.yaw, st.want[1], 1e-9, "shown again: snaps (no swing from an old heading)")
end

function T.hud_has_no_next_gate_text()
  local src = assert(io.open(GM_DIR .. "cl_hud.lua")):read("*a")
  assert(not src:find('"Checkpoint "', 1, true), "no gate name (user s10)")
  assert(not src:find("SR.Arrow.hint(", 1, true), "no height numbers (user s10)")
  assert(not src:find('%d u"', 1, true), "no distance numbers (user s10)")
  assert(not src:find("drawArrow", 1, true), "the flat arrow is gone (the 3D one replaces it)")
  local w = assert(io.open(GM_DIR .. "cl_world.lua")):read("*a")
  assert(w:find("cam.IgnoreZ(true)", 1, true) and w:find("cam.IgnoreZ(false)", 1, true), "no depth test, restored")
  local sh = assert(io.open(GM_DIR .. "shared.lua")):read("*a")
  assert(sh:find('SR.Arrow = include("core/sr_arrow.lua")', 1, true))
  local init = assert(io.open(GM_DIR .. "init.lua")):read("*a")
  assert(init:find('AddCSLuaFile("core/sr_arrow.lua")', 1, true), "sent to clients")
end

return T
