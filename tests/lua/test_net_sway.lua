-- [helper/netsway] core/net_sway.lua (the Time Net's sway, vanilla EXE 0x80098FEC) against write traces of the
-- research copy (tests/lua/data_net_sway_traces.lua; docs/netsway.md).
local N = dofile("addon/spikegmod/lua/spikegmod/core/net_sway.lua")
-- The measured traces are private (user 2026-12-14: tools/make_public_tree.py DENY); without them the exact-trace
-- tests are skipped and the rest still run.
local okTR, TR = pcall(dofile, "tests/lua/data_net_sway_traces.lua")
if not okTR then TR = nil end
local T = {}

local function eqv(a, b) for i = 1, #b do if a[i] ~= b[i] then return false end end return #a == #b end
local function str(v) local o = {} for i = 1, #v do o[i] = tostring(v[i]) end return "{" .. table.concat(o, ",") .. "}" end
local function maxdiff(a, b) local w = 0 for i = 1, #b do w = math.max(w, math.abs(a[i] - b[i])) end return w end

function T.test_inverse_sqrt_table_formula()
  -- EXE 0x800A9C14 read from the RAM capture: first 4096, 4064, 4033 ..., last 2052 (checked in scratch: 192 / 192)
  assert(N.TAB[0] == 4096 and N.TAB[1] == 4064 and N.TAB[2] == 4033 and N.TAB[7] == 3888)
  assert(N.TAB[188] == 2064 and N.TAB[191] == 2052)
end

function T.test_P_is_the_hand_point_exact()
  local n = 0
  for _, seg in ipairs(TR) do
    for i, r in ipairs(seg.rows) do
      local P = N.point(r.hand, true)
      assert(eqv(P, r.P), seg.label .. " " .. i .. ": " .. str(P) .. " vs " .. str(r.P))
      n = n + 1
    end
  end
  assert(n >= 80, n)
end

function T.test_sway_from_consecutive_draws_exact()
  local n, clamped = 0, 0
  for _, seg in ipairs(TR) do
    for i = 2, #seg.rows do
      local s = N.sway(seg.rows[i - 1].P, seg.rows[i].P)
      assert(eqv(s, seg.rows[i].s), seg.label .. " " .. i .. ": " .. str(s) .. " vs " .. str(seg.rows[i].s))
      for k = 1, 3 do if math.abs(s[k]) == 4096 then clamped = clamped + 1 break end end
      n = n + 1
    end
  end
  assert(n >= 75 and clamped >= 10, n .. " " .. clamped)   -- the run / landing segments hit the clamp
end

function T.test_bag_and_tip_frames_exact()
  for _, seg in ipairs(TR) do
    for i, r in ipairs(seg.rows) do
      local M2, M3 = N.frames(r.hand, r.s, true)
      local tag = seg.label .. " " .. i
      assert(eqv(M2.m, r.M2.m), tag .. " M2 " .. str(M2.m) .. " vs " .. str(r.M2.m))
      assert(eqv(M2.t, r.M2.t), tag .. " M2 t")
      assert(eqv(M3.m, r.M3.m), tag .. " M3 " .. str(M3.m) .. " vs " .. str(r.M3.m))
      assert(eqv(M3.t, r.M3.t), tag .. " M3 t")
    end
  end
end

function T.test_draw_runs_the_whole_vanilla_step()
  for _, seg in ipairs(TR) do
    local st = {prev = seg.rows[1].P}
    for i = 2, #seg.rows do
      local r = seg.rows[i]
      local s, M2, M3 = N.draw(st, r.hand, true)
      assert(eqv(s, r.s) and eqv(M2.m, r.M2.m) and eqv(M3.m, r.M3.m) and eqv(st.prev, r.P), seg.label .. " " .. i)
    end
  end
end

function T.test_equip_tick_jerk_is_clamped()
  local r = TR[1].rows[1]
  assert(TR[1].label == "select" and eqv(r.s, {-4096, 4096, 4096}), "measured equip jerk")
end

function T.test_float_path_close_to_exact()
  -- the GMod glue runs the same maths in floats: within 0.01 (40 / 4096) of the GTE on every traced draw
  for _, seg in ipairs(TR) do
    for i, r in ipairs(seg.rows) do
      local M2, M3 = N.frames(r.hand, r.s, false)
      assert(maxdiff(M2.m, r.M2.m) < 40 and maxdiff(M3.m, r.M3.m) < 40, seg.label .. " " .. i)
      assert(maxdiff(M2.t, r.M2.t) < 1.01 and maxdiff(M3.t, r.M3.t) < 2.01, seg.label .. " " .. i)
    end
  end
end

function T.test_rest_pose_without_sway()
  -- s = nil: M2 = hand * [Rz(180) | (24, 184, 0)], M3 = M2 * [I | (96, 0, 0)] (builder net_pose)
  local I = {m = {4096, 0, 0, 0, 4096, 0, 0, 0, 4096}, t = {0, 0, 0}}
  local M2, M3 = N.frames(I, nil, false)
  assert(eqv(M2.m, {-4096, 0, 0, 0, -4096, 0, 0, 0, 4096}) and eqv(M2.t, {24, 184, 0}))
  assert(eqv(M3.m, M2.m) and eqv(M3.t, {-72, 184, 0}))
end

function T.test_idle_droop_is_about_14_degrees()
  -- MEASURED (traces, idle): the bag hangs 14.0..16.5 deg off the no-sway pose; s = (0, 0x400, 0) alone gives it
  local seg = TR[1]
  local r = seg.rows[#seg.rows]
  local rest = N.frames(r.hand, nil, false)
  local M2 = N.frames(r.hand, {0, N.BIAS_Y, 0}, false)
  local d = 0
  for i = 0, 2 do d = d + M2.m[3 * i + 1] * rest.m[3 * i + 1] end
  local a = math.deg(math.acos(math.min(1, d / 4096 / 4096)))
  assert(a > 8 and a < 17, a)
end

-- ---------------------------------------------------------------- port glue maths
local function handFromAngles(pos, f, l, u) return N.fromGmod(pos, f, l, u) end

function T.test_gmod_round_trip()
  -- a hand frame turned arbitrarily: fromGmod then toGmod gives the same frame back
  local c, s = math.cos(0.7), math.sin(0.7)
  local F, L, U = {c, s, 0}, {-s, c, 0}, {0, 0, 1}
  local pos = {10, -20, 30}
  local g = N.toGmod(handFromAngles(pos, F, L, U))
  for a = 1, 3 do
    for b = 1, 3 do
      local want = ({F, L, U})[b][a]
      assert(math.abs(g[a][b] - want) < 1e-9, a .. "," .. b)
    end
    assert(math.abs(g[a][4] - pos[a]) < 1e-9)
  end
end

function T.test_gmod_rest_bones_match_the_export()
  -- hand = identity at the origin: bag = C (24, 184, 0) / 4 = (6, 0, -46), axes diag(-1, 1, -1) (SMD bone
  -- net_bag, builder/gadgetmodels.py NET_BONES); tip = bag + C (-96, 0, 0) / 4 = (-18, 0, -46)
  local h, b, t = N.bones({0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, nil)
  local want = {{-1, 0, 0, 6}, {0, 1, 0, 0}, {0, 0, -1, -46}}
  for a = 1, 3 do for k = 1, 4 do assert(math.abs(b[a][k] - want[a][k]) < 1e-9, "bag " .. a .. k) end end
  assert(math.abs(t[1][4] + 18) < 1e-9 and math.abs(t[3][4] + 46) < 1e-9 and math.abs(t[2][4]) < 1e-9)
  assert(h[1][1] == 1 and h[2][2] == 1 and h[3][3] == 1)
end

function T.test_bias_droops_the_bag_downward_in_gmod()
  -- hand upright (identity), only the y bias: PSX +y is down, so the bag's -x axis (pointing at the tip from the
  -- bag... the tip sits at bag - 24 x) tips toward GMod -z: the tip goes DOWN compared with the rest pose
  local _, _, t0 = N.bones({0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, nil)
  local _, _, t1 = N.bones({0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}, {0, N.BIAS_Y, 0})
  assert(t1[3][4] < t0[3][4] - 1, t1[3][4] .. " vs " .. t0[3][4])
end

function T.test_tick_runs_once_per_tick_and_blends()
  local st = {}
  local function hand(x) return {m = {4096, 0, 0, 0, 4096, 0, 0, 0, 4096}, t = {x, 0, 0}} end
  local s0, s1 = N.tick(st, 100, hand(0))
  assert(eqv(s1, {0, N.BIAS_Y, 0}) and eqv(s0, s1), "first tick: bias only, no jerk")
  s0, s1 = N.tick(st, 100, hand(50))                 -- same tick: nothing new
  assert(eqv(s1, {0, N.BIAS_Y, 0}))
  s0, s1 = N.tick(st, 101, hand(10))                 -- moved +10 PSX: s.x = -640
  assert(eqv(s1, {-640, N.BIAS_Y, 0}) and eqv(s0, {0, N.BIAS_Y, 0}))
  local m = N.blend(s0, s1, 0.5)
  assert(m[1] == -320 and m[2] == N.BIAS_Y)
  assert(eqv(N.blend(s0, s1, 0.5, false), s1), "spike_smooth 0: tick value")
  s0, s1 = N.tick(st, 103, hand(30))                 -- 2 ticks at once (low fps): step / 2
  assert(eqv(s1, {-640, N.BIAS_Y, 0}), str(s1))
end

function T.test_tick_gap_starts_over_but_a_switch_keeps_the_jerk()
  local function hand(x) return {m = {4096, 0, 0, 0, 4096, 0, 0, 0, 4096}, t = {x, 0, 0}} end
  local st = {}
  N.tick(st, 10, hand(0))
  local _, s1 = N.tick(st, 30, hand(500))           -- not drawn for 20 ticks (out of view): no jerk
  assert(eqv(s1, {0, N.BIAS_Y, 0}), str(s1))
  local st2 = {}
  N.tick(st2, 10, hand(0))
  for k = 11, 29 do N.seenHolding(st2, k) end        -- drawn with the club meanwhile: vanilla stale prev
  _, s1 = N.tick(st2, 30, hand(500))
  assert(eqv(s1, {-4096, N.BIAS_Y, 0}), str(s1))
end

function T.test_z_part_of_the_sway_is_lost()
  -- MatrixNormal never reads row 2: s.z (computed and stored by the EXE) changes nothing. MEASURED on the traces.
  for _, seg in ipairs(TR) do
    for i, r in ipairs(seg.rows) do
      local a2, a3 = N.frames(r.hand, r.s, true)
      local b2, b3 = N.frames(r.hand, {r.s[1], r.s[2], 0}, true)
      assert(eqv(a2.m, b2.m) and eqv(a3.m, b3.m), seg.label .. " " .. i)
    end
  end
end

-- Trace tests: skipped when the private trace file is absent (public tree).
local TRACE_TESTS = {
  "test_P_is_the_hand_point_exact",
  "test_sway_from_consecutive_draws_exact",
  "test_bag_and_tip_frames_exact",
  "test_draw_runs_the_whole_vanilla_step",
  "test_equip_tick_jerk_is_clamped",
  "test_float_path_close_to_exact",
  "test_idle_droop_is_about_14_degrees",
  "test_z_part_of_the_sway_is_lost",
}
for _, n in ipairs(TRACE_TESTS) do
  local f = T[n]
  T[n] = function(...) if TR then return f(...) end end
end

return T
