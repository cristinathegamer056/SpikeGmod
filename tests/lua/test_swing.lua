-- core/swing.lua: club and net use, tick by tick, against the controls study's traces (anim per tick, facing) and
-- its summary numbers (docs/controls_study.md 3-4).
local G = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
local W = dofile("addon/spikegmod/lua/spikegmod/core/swing.lua")
local TR = dofile("tests/lua/data_stick_traces.lua")
local T = {}

-- disc anim index the traces logged (128 + n = club:n / net:n)
local AN = {club_swing_1 = 133, club_swing_2 = 134, club_swing_3 = 135, club_swing_4 = 129, club_swing_5 = 130,
            club_spin_cw = 138, club_spin_ccw = 139, club_spin_end_cw = 140, club_spin_end_ccw = 141,
            net_swing_start = 128, net_swing = 129, net_swing_end = 131}

-- Replay a traced stick schedule through gesture + swing, camera looking along +y (yaw 90, like the traces' +z).
-- Returns the anim timeline {{anim, tick}} (-1 = normal anim) and facing per tick.
local function replay(kind, sch, tail)
  local g, sw = G.new(), W.new(kind, 90)
  local cur, k, out, last, face, pushAim = {0, -1}, 1, {}, nil, {}, nil
  for t = sch[1][1], sch[#sch][1] + (tail or 30) do
    while k <= #sch and sch[k][1] <= t do cur = {sch[k][2], sch[k][3]}; k = k + 1 end
    local push, look = false, nil
    for _ = 1, 2 do
      local _, p = G.sample(g, cur[1], cur[2])
      look = g.m > 0 and G.aimYaw(90, cur[1], cur[2]) or 270
      if p then push, pushAim = true, look end
    end
    W.step(sw, {push = push, pushAim = pushAim, held = G.isHeld(g.state), spin = G.spinDir(g.state), look = look})
    local a = sw.seq and AN[sw.seq] or -1
    if a ~= last then out[#out + 1] = {a, t}; last = a end
    face[t] = sw.facing
  end
  return out, face
end

local function same(got, want)
  local a, b = {}, {}
  for _, v in ipairs(got) do a[#a + 1] = v[1] .. "@" .. v[2] end
  for _, v in ipairs(want) do b[#b + 1] = v[1] .. "@" .. v[2] end
  local sa, sb = table.concat(a, " "), table.concat(b, " ")
  assert(sa == sb, "\n got  " .. sa .. "\n want " .. sb)
end

local function near(a, b, tol) return math.abs(W.norm(a - b)) <= (tol or 1) end

function T.test_replay_club_flick_and_hold()
  -- E_circle_cw: a slow circle (no spin): push, swing, club:7 x3, club held up (club:1) until release, recovery
  local tl, face = replay("club", TR.E_circle_cw)
  same(tl, {{-1, 1219}, {133, 1238}, {134, 1246}, {135, 1247}, {129, 1250}, {130, 1371}, {-1, 1375}})
  -- turns toward the PUSH direction (3 deg) from club:5 tick 2, 30 deg/tick: traced 90, 60, 30, 3
  assert(near(face[1238], 90) and near(face[1239], 60) and near(face[1240], 30) and near(face[1241], 3, 1))
  assert(near(face[1245], 3, 1))                             -- does not follow the stick during the swing
  -- holding: follows the stick 2 ticks late, 30 deg/tick (traced -27, -57 ... 148, 133, 119)
  assert(near(face[1251], -27) and near(face[1252], -57))
  assert(near(face[1259], 148, 2) and near(face[1260], 133, 2) and near(face[1261], 119, 2))
end

function T.test_replay_club_spin_ccw_exact()
  -- S_ccw015: spin replaces club:7, spins at 30 deg/tick, ends facing the camera after the stick is let go
  local tl, face = replay("club", TR.S_ccw015)
  same(tl, {{-1, 1220}, {133, 1234}, {134, 1242}, {139, 1243}, {141, 1376}, {129, 1381}, {130, 1382}, {-1, 1386}})
  assert(near(face[1376], -96, 1))                           -- traced -96
  assert(near(face[1250] - face[1249], 30, 0.01))            -- counter-clockwise = yaw growing
end

function T.test_replay_club_spin_cw_start()
  -- S_cw020: start traced exactly; the two mid-spin breaks of the trace (1290, 1331) are NOT reproduced (the
  -- engine's sum sits on the threshold there; sample timing inside a tick is unknown). Spin end faces the camera.
  local tl, face = replay("club", TR.S_cw020)
  assert(tl[2][1] == 133 and tl[2][2] == 1233 and tl[3][1] == 134 and tl[3][2] == 1241)
  assert(tl[4][1] == 138 and tl[4][2] == 1242)
  assert(near(face[1243] - face[1242], -30, 0.01))           -- clockwise = yaw shrinking (traced -18, -48, ...)
  local endTick
  for _, v in ipairs(tl) do if v[1] == 140 then endTick = v[2] end end
  assert(endTick and near(face[endTick], 270, W.SPIN_END_TOL))
end

function T.test_replay_repeat_rules()
  -- push during the recovery: next swing after a one-tick gap (R_gap033: club:2 1237-1240, normal 1241, club:5
  -- 1242; our replay is one tick later throughout because that run's first push was logged a tick late)
  local tl = replay("club", TR.R_gap033)
  same(tl, {{-1, 1219}, {133, 1228}, {134, 1236}, {135, 1237}, {130, 1238}, {-1, 1242}, {133, 1243}, {134, 1251},
            {135, 1252}, {130, 1253}, {-1, 1257}})
  -- push during the swing proper is ignored (R_gap015)
  tl = replay("club", TR.R_gap015)
  same(tl, {{-1, 1220}, {133, 1228}, {134, 1236}, {135, 1237}, {130, 1238}, {-1, 1242}})
  -- push on the last recovery tick: plain new swing from idle (R_gap038: club:5 again at 1243)
  tl = replay("club", TR.R_gap038)
  assert(tl[7][1] == 133 and tl[7][2] == 1243, tl[7][2])
end

function T.test_replay_net()
  -- N_flickR: net:0 x11, net:1 x1, net:3 x7 (traced 1243, 1254, 1255, idle 1262)
  same(replay("net", TR.N_flickR), {{-1, 1220}, {128, 1243}, {129, 1254}, {131, 1255}, {-1, 1262}})
  -- N_hold: net:1 loops while held, net:3 two ticks after the release (traced 1242, 1253, 1291, idle 1298)
  same(replay("net", TR.N_hold), {{-1, 1219}, {128, 1242}, {129, 1253}, {131, 1291}, {-1, 1298}})
end

-- ---------------------------------------------------------------- synthetic
local function run(kind, inputs, facing)
  local sw = W.new(kind, facing or 0)
  local seqs = {}
  for i, inp in ipairs(inputs) do W.step(sw, inp); seqs[i] = sw.seq or "-" end
  return sw, seqs
end
local function rep(inp, n, into) into = into or {} for _ = 1, n do into[#into + 1] = inp end return into end

function T.test_club_timeline_14_ticks()
  local ins = {{push = true, pushAim = 0, held = true, look = 0}}
  rep({}, 30, ins)
  local _, s = run("club", ins)
  -- push at tick 1, latency 2: club:5 ticks 3-10, club:6 11, club:7 12, club:2 13-16, idle 17
  assert(s[2] == "-" and s[3] == "club_swing_1" and s[10] == "club_swing_1")
  assert(s[11] == "club_swing_2" and s[12] == "club_swing_3")
  assert(s[13] == "club_swing_5" and s[16] == "club_swing_5" and s[17] == "-")
end

function T.test_lock_hit_and_blade()
  local sw = W.new("club", 0)
  local ins = {{push = true, pushAim = 0, held = true, look = 0}}
  rep({}, 20, ins)
  local hits, locks, blades = {}, {}, {}
  for i, inp in ipairs(ins) do
    W.step(sw, inp)
    hits[i], locks[i], blades[i] = sw.hit and sw.hit.vol or false, sw.lock, sw.blade
  end
  assert(not locks[2] and locks[3] and locks[16] and not locks[17])
  -- vanilla hit events (GAME DATA): club:5 frame 4, 5 and 6 = phase ticks 5, 6 and 7 (ticks 7, 8 and 9 here; frame 6
  -- = the type-6 volume club_f6); nothing on club:6 / club:7 / club:2
  for i = 1, #hits do
    local want = (i == 7 and "club_f4") or (i == 8 and "club_f5") or (i == 9 and "club_f6") or false
    assert(hits[i] == want, i .. " " .. tostring(hits[i]))
  end
  -- [helper/clubglow] slow push (no flick bit): v 0x320, a -0x80 from the club:5 frame-0 event (tick 3)
  assert(blades[2] == 0 and blades[3] == 800 and blades[4] == 1472 and blades[15] == 416 and blades[16] == 0)
  assert(math.abs(W.bladeScale(0) - 0.5) < 1e-9 and math.abs(W.bladeScale(1456) - 0.855) < 0.001)
  assert(W.bladeScale(2912) == 1.0 and W.bladeScale(-5) == 0.5, "drawn length clamped at 0x800")
end

-- [helper/clubglow] EXE 0x8007AA1C + 0x8009A800 (research/NOTES.md "Club glow")
local function bladeRun(flick, spinTicks, sum)
  local sw = W.new("club", 0)
  local out = {}
  W.step(sw, {push = true, pushAim = 0, held = true, look = 0, flick = flick}); out[1] = sw.blade
  for i = 2, 40 do
    W.step(sw, {held = spinTicks ~= nil, look = 0, spin = (spinTicks and i <= spinTicks) and 1 or 0, sum = sum})
    out[i] = sw.blade
  end
  return out, sw
end

function T.test_blade_flick_curve_peaks_at_the_measured_1456()
  local b = bladeRun(true)
  local want = {[3] = 400, [4] = 736, [5] = 1008, [6] = 1216, [7] = 1360, [8] = 1440, [9] = 1456, [10] = 1408,
                [15] = 208, [16] = 0, [17] = 0}
  for i, v in pairs(want) do assert(b[i] == v, i .. ": " .. tostring(b[i])) end
  local peak = 0
  for _, v in ipairs(b) do peak = math.max(peak, v) end
  assert(peak == W.BLADE_SWING, "flick peak = the measured 0x800F5148 peak")
end

function T.test_blade_slow_push_reaches_full_length()
  local b = bladeRun(false)
  local peak = 0
  for _, v in ipairs(b) do peak = math.max(peak, v) end
  assert(peak == 2912 and W.bladeScale(peak) == 1.0)
end

function T.test_blade_fed_by_the_spin()
  -- held stick, spin after club:6: anims 138 / 139 feed v += 4 |sum| with a = -0x40 while L < 0x2000
  local b, sw = bladeRun(true, 30, 20)
  local spun = false
  for i = 1, 40 do if b[i] > 1456 then spun = true end end
  assert(spun, "the spin makes the blade longer than a plain swing")
  local none = bladeRun(true, 30, 0)
  local same = true
  for i = 1, 40 do same = same and none[i] <= 1456 end
  assert(same, "sum 0 adds nothing")
  -- s16 wrap and reset
  local st = {blade = 32000, bladeV = 1000, bladeA = 0}
  assert(W.bladeStep(st, false, false, 0) == 0 and st.bladeV == 0, "L wraps negative -> all zero")
end

function T.test_net_and_crawl_have_no_blade()
  local sw = W.new("net", 0)
  W.step(sw, {push = true, pushAim = 0, held = true, look = 0, flick = true})
  for _ = 1, 10 do W.step(sw, {held = true}); assert(sw.blade == 0) end
  local c = W.new("club", 0)
  W.step(c, {push = true, pushAim = 0, held = true, look = 0, crawl = true})
  for _ = 1, 10 do W.step(c, {crawl = true}); assert(c.blade == 0, "main anim 52 has no blade event") end
end

function T.test_turn_30_per_tick_toward_push()
  local ins = {{push = true, pushAim = 180, held = false, look = 270}}
  rep({}, 12, ins)
  local sw = W.new("club", 0)
  local f = {}
  for i, inp in ipairs(ins) do W.step(sw, inp); f[i] = sw.facing end
  -- club:5 starts tick 3 (no turn yet), then 30 deg/tick: 180 deg in 6 ticks (MEASURED)
  assert(f[3] == 0 and math.abs(f[4]) == 30 and math.abs(f[9]) == 180)
end

function T.test_hold_and_spin_from_hold()
  local ins = {{push = true, pushAim = 0, held = true, look = 0}}
  rep({held = true, look = 0}, 20, ins)
  rep({held = true, look = 0, spin = 1}, 10, ins)
  rep({held = false, look = 0}, 40, ins)
  local sw, s = run("club", ins)
  assert(s[12] == "club_swing_3" and s[14] == "club_swing_3" and s[15] == "club_swing_4")   -- club:7 x3
  local spun, ended, rec = false, false, false
  for i = 20, #s do
    if s[i] == "club_spin_cw" then spun = true end
    if s[i] == "club_spin_end_cw" then ended = true end
    if ended and s[i] == "club_swing_5" then rec = true end
  end
  assert(spun and ended and rec and s[#s] == "-")
end

function T.test_net_has_no_spin()
  local ins = {{push = true, pushAim = 0, held = true, look = 0}}
  rep({held = true, look = 0, spin = 1}, 30, ins)
  local _, s = run("net", ins)
  for _, v in ipairs(s) do assert(not v:find("spin")) end
  assert(s[3] == "net_swing_start" and s[14] == "net_swing" and s[30] == "net_swing")
end

function T.test_push_ignored_during_swing_queued_during_recovery()
  local ins = {{push = true, pushAim = 0}}
  rep({}, 4, ins)
  ins[#ins + 1] = {push = true, pushAim = 0}          -- tick 6: during club:5 (seen at 8): ignored
  rep({}, 25, ins)
  local _, s = run("club", ins)
  local starts = 0
  for i = 2, #s do if s[i] == "club_swing_1" and s[i - 1] ~= "club_swing_1" then starts = starts + 1 end end
  assert(starts == 1, starts)
  ins = {{push = true, pushAim = 0}}
  rep({}, 11, ins)
  ins[#ins + 1] = {push = true, pushAim = 90}         -- tick 13 (seen at 15 = club:2): next swing after a gap
  rep({}, 25, ins)
  local sw
  sw, s = run("club", ins)
  assert(s[16] == "club_swing_5" and s[17] == "-" and s[18] == "club_swing_1", table.concat(s, ","))
end

function T.test_turn_helper()
  assert(W.turnToward(170, -170, 30) == -170)
  assert(W.turnToward(0, 100, 30) == 30 and W.turnToward(0, -100, 30) == -30)
end

function T.test_net_hit_tick_and_spin_volume()
  -- net: net:0 frame 9 = phase tick 10 (push tick 1 + latency 2 -> net:0 from tick 3, hit on tick 12)
  local sw = W.new("net", 0)
  local ins = rep({}, 25, {{push = true, pushAim = 0, held = false, look = 0}})
  local at = {}
  for i, inp in ipairs(ins) do W.step(sw, inp); if sw.hit then at[#at + 1] = i .. sw.hit.vol end end
  assert(#at == 1 and at[1] == "12net_f9", table.concat(at, ","))
  -- the spin hits on every spin tick with the all-round volume (GUESS), the spin end on its frame 0
  assert(W.HIT[W.SEQ.club10].all == "spin" and W.HIT[W.SEQ.club11].all == "spin")
  assert(W.HIT[W.SEQ.club12][1] == "spin" and W.HIT[W.SEQ.club12][2] == nil)
  assert(W.HIT[W.SEQ.club6] == nil and W.HIT[W.SEQ.club7] == nil)
end

-- helper/react: crouched / crawling, a push starts the crawl swing (main anim 52, 20 ticks, no turn), hit on tick 8
-- (frame 7) with the crawl volume of the gadget, then idle (the movement core goes back to crawl, row 52 -> 19).
function T.crawl_swing_52()
  local GR = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")
  for _, kind in ipairs({"club", "net"}) do
    local sw = W.new(kind, 90)
    local seqs, hits, n = {}, {}, 0
    for t = 1, 40 do
      W.step(sw, {push = t == 1, pushAim = 0, held = t <= 3, look = 0, crawl = true})
      if sw.seq then n = n + 1; seqs[sw.seq] = true end
      if sw.hit then hits[#hits + 1] = {n, sw.hit.vol} end
      assert(sw.facing == 90, "no turn toward the push")
    end
    assert(seqs.crawl_swing and not seqs.club_swing_1 and not seqs.net_swing_start, kind)
    assert(n == 20, kind .. ": 20 ticks, got " .. n)
    assert(#hits == 1 and hits[1][1] == 8 and hits[1][2] == "crawl_" .. kind, kind .. " hit on tick 8")
    assert(GR.VOL["crawl_" .. kind] and GR.reach(kind, "crawl_" .. kind) == GR.REACH_NET)
  end
  assert(GR.club_effect("crawl_club") == "stun", "attack 0x24")
end

return T
