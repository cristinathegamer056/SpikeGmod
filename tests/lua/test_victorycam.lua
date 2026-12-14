-- [helper/victorycam] The victory cameras (core/capture.lua: one camera-script interpreter) against the research copy's
-- write traces (tests/lua/data_victorycam_traces.lua: two real last catches, private tree only).
local C = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua")
local ok, D = pcall(dofile, "tests/lua/data_victorycam_traces.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function v3(t) return {x = t[1], y = t[2], z = t[3]} end
local function same(a, b, msg) eq(a.x, b[1], msg .. " x"); eq(a.y, b[2], msg .. " y"); eq(a.z, b[3], msg .. " z") end

function T.both_victory_cameras_match_the_traces_bit_for_bit()
  if not ok then print("  (data_victorycam_traces.lua missing: skipped)") return end
  for r, run in ipairs(D) do
    local tk = run.ticks
    local st = C.victoryNew(v3(tk[0].eye))         -- vanilla V 0: made from the view shown (the capture camera's)
    local n, n1 = 0, 0
    for t = 1, #tk do
      local v = C.victoryTick(st, {P = v3(tk[t].sp), face = {x = tk[t].face[1], z = tk[t].face[3]}})
      same(v.eye, tk[t].eye, "run " .. r .. " V " .. t .. " eye")
      local w = tk[t].tgt
      if tk[t].sp[2] ~= tk[t - 1].sp[2] and math.abs(v.tgt.y - w[2]) == 1 then
        w = {w[1], v.tgt.y, w[3]}; n1 = n1 + 1      -- the exit's first tick: Spike's y -1 written after the camera
      end
      same(v.tgt, w, "run " .. r .. " V " .. t .. " tgt")
      n = n + 1
    end
    eq(st.cut, 20, "stage_clear cut on port tick 20 (the pose)")
    assert(n > 240, "long enough: " .. n)
    assert(n1 <= 1, "at most the one exit tick off by 1")
  end
end

function T.stage_clear_timeline_from_the_script()
  -- Spike still at the origin facing +x: the eye after each phase
  local st = C.victoryNew({x = -900, y = -500, z = 0})
  local inp = {P = {x = 0, y = 0, z = 0}, face = {x = 4096, z = 0}}
  local views = {}
  for v = 0, 300 do views[v] = C.victoryTick(st, inp) end
  -- last_monkey_get: toward (100, -128, 0), 651 units in 20 ticks (v 0..19)
  local e = views[19].eye
  assert(math.abs(math.sqrt((e.x - 100) ^ 2 + (e.y + 128) ^ 2 + e.z ^ 2) - (math.sqrt(1000 ^ 2 + 372 ^ 2) - 651)) < 20,
    "651 units closer (less the integer steps)")
  -- v 20: the cut, 200 in front (+x), 20 above the target (y - 128 - 20), then -90
  assert(views[20].eye.x > 280 and views[20].eye.x < 300, "cut in front: " .. views[20].eye.x)
  eq(views[20].tgt.x, 0); eq(views[20].tgt.y, -128)
  -- pulled back 664 by v 33, then still until the drift (v 64 on: eye y - 6 a tick)
  local x33 = views[33].eye.x
  assert(x33 >= 840 and x33 < 870, "pulled back to ~850: " .. x33)
  eq(views[63].eye.y, views[33].eye.y, "still until 22 4")
  eq(views[64].eye.y, views[63].eye.y - 6, "drift from v 64")
  eq(views[64].tgt.y, -125, "target + 3 while drifting")
  eq(views[283].eye.y, views[63].eye.y - 6 * 220, "220 drift ticks")
  eq(views[284].eye.y, views[283].eye.y, "22 5: held")
  eq(views[300].tgt.y, -128, "drift off")
end

function T.normalize_matches_the_gte_routine()
  local x, y, z = C.normSS(0, 20, 200)             -- s 40400: lz 16, t 157, f 2615, >> 7
  eq(x, 0); eq(y, 408); eq(z, 4085)
  x, y, z = C.normSS(4096, 0, 0); eq(x, 4096)
  x, y, z = C.normSS(0, 0, 0); eq(x, 0)
end

function T.unknown_op_is_an_error()
  C.SCRIPTS.__test = {99}
  local rig = C.rigNew("__test", {x = 0, y = 0, z = 0})
  assert(not pcall(C.rigTick, rig, {P = {x = 0, y = 0, z = 0}, face = {x = 4096, z = 0}}, {}, nil))
  C.SCRIPTS.__test = nil
end

return T
