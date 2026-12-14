-- [helper/capture] core/capture.lua against the research copy's write traces (tests/lua/data_capture_traces.lua).
local C = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua")
local ok, D = pcall(dofile, "tests/lua/data_capture_traces.lua")   -- private tree only
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function v3(t) return {x = t[1], y = t[2], z = t[3]} end
local function same(a, b, msg) eq(a.x, b[1], msg .. " x"); eq(a.y, b[2], msg .. " y"); eq(a.z, b[3], msg .. " z") end

function T.lock_is_38_ticks()
  assert(C.locked(10, 10)); assert(C.locked(10, 10 + 37 / 30)); assert(not C.locked(10, 10 + 38 / 30 + 1e-4))
  assert(not C.locked(0, 5)); assert(not C.locked(nil, 5)); assert(not C.locked(10, 9.9))
  eq(C.tick(10, 10 + 5 / 30), 5)
end

function T.struggle_frames_measured()
  local want = {1, 2, 3, 4, 5, 6, 7, 8, 0, 1, 2}          -- +0x5C on ticks 0..10 (MEASURED)
  for k = 0, 10 do eq(C.struggleFrame(k), want[k + 1], "k " .. k) end
  eq(C.struggleCycle(8), 0); eq(C.struggleCycle(0), 1 / 9)
end

function T.pins_until_c9()
  assert(C.pinsOn(0)); assert(C.pinsOn(29)); assert(not C.pinsOn(30))   -- C = 38 - k >= 9
  eq(#C.PINS, 6)
  local o = C.toGmodOffset({-32, 96, 32}); eq(o[1], -8); eq(o[2], 8); eq(o[3], -24)
end

function T.camera_target_is_300_ahead_128_up()
  local t = C.camTarget({x = 100, y = -1000, z = 50}, {x = 4096, z = 0})
  eq(t.x, 400); eq(t.y, -1128); eq(t.z, 50)
end

function T.blend_mode1_sequence_measured()
  local bl = C.blendNew({x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0})
  local want = {120, 112, 104, 96, 88, 80, 72, 64, 56, 48, 40, 35, 30, 26, 22, 19, 16, 14, 12, 10, 8, 7, 6, 5, 4, 3,
                2, 1, 0}
  for i, b in ipairs(want) do C.blendStep(bl); eq(bl.b, b, "step " .. i) end
end

function T.camera_matches_the_traces_bit_for_bit()
  if not ok then print("  (data_capture_traces.lua missing: skipped)") return end
  for _, run in ipairs(D) do
    local tk = run.ticks
    local tgt = tk[1].tgt
    local st = {cs = C.camNew(run.dir, v3(tk[0].eye), nil, nil, v3(tgt))}
    for k = 1, 68 do
      local f = {eye = v3(tk[k].follow), tgt = v3(tk[k].ftgt)}
      local v = C.viewTick(st, f)
      same(v.eye, tk[k].eye, run.dir .. " k " .. k .. " eye")
      same(v.tgt, tk[k].tgt, run.dir .. " k " .. k .. " tgt")
    end
    assert(st.done, "blend over by k = 68")
  end
end

function T.direction_signs()
  -- mode 2 ("r") turns the yaw down (PSX atan2(z, x) decreasing = GMod yaw decreasing), mode 3 up (MEASURED)
  local function yaw1(dir)
    local cs = C.camNew(dir, {x = 1000, y = 0, z = 0}, nil, nil, {x = 0, y = 0, z = 0})
    C.camStep(cs); return cs.yaw
  end
  eq(yaw1("r"), (0 - 113) % 4096); eq(yaw1("l"), 113)
  eq(C.dirOf(0), "r"); eq(C.dirOf(1), "l")
end

function T.copy_sits_at_the_measured_midpoint()
  if not ok then return end
  for _, run in ipairs(D) do
    local R, t = run.hand, run.t
    local function toWorld(p)       -- PSX world, integer RotTrans like the EXE
      local o = {}
      for i = 0, 2 do
        local s = R[3 * i + 1] * p[1] + R[3 * i + 2] * p[2] + R[3 * i + 3] * p[3]
        o[i + 1] = math.floor(s / 4096) + t[i + 1]
      end
      return o
    end
    local p0, p2 = toWorld(C.NET_P0), toWorld(C.NET_P2)
    for i = 1, 3 do eq(C.trunc(p0[i] + p2[i], 2), run.copy[i], run.dir .. " axis " .. i) end
    local mid, fwd, left, up = C.netFrame(toWorld)
    local x = C.cross(fwd, left)                       -- a right-handed frame: fwd x left = up
    for i = 1, 3 do assert(math.abs(x[i] - up[i]) < 1e-6, "right-handed") end
  end
end

function T.copy_basis_scales_world_axes()
  local r = C.copyBasis({1, 0, 0}, {0, 1, 0}, {0, 0, 1}, 0.5, 1.5, 0.25)
  -- a quarter turn: model forward -> world +y, scaled 0.5; up stays up, scaled 1.5
  assert(math.abs(r[2][1] - 0.5) < 1e-9 and math.abs(r[1][1]) < 1e-9 and math.abs(r[3][3] - 1.5) < 1e-9)
end

return T
