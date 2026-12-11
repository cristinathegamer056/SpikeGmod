-- spikegmod/input_sv.lua on the GMod stub (tests/lua/tb_stubs.lua): injected stick samples and client messages
-- drive the networked swing state, facing and hit tests tick by tick.
local Stubs = dofile("tests/lua/tb_stubs.lua")
local T = {}

local function setup()
  local W = Stubs.install("sv")
  local L = "addon/spikegmod/lua/spikegmod/"
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GestureOn = function() return true end
  local hits = {}
  SpikeGmod.Catch = {HitTest = function(ply, kind, opts) hits[#hits + 1] = {kind = kind, opts = opts} end}
  local recv = {}
  util = {AddNetworkString = function() end}
  local rd = {}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  local IN = dofile(L .. "input_sv.lua")
  local p = W.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool = mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  p.eye = Angle(0, 90, 0)
  p:Give("spike_club")
  return W, IN, p, hits, function(...) rd = {...}; recv["spikegmod_gesture"](0, p) end
end

local function ticks(W, n, p, log, faces, every)
  for _ = 1, n do
    if every then every() end
    W.tick(1 / 30 + 1e-6)
    if log then log[#log + 1] = p.nw.SpikeSwingSeq or "" end
    if faces then faces[#faces + 1] = p.nw.SpikeFacing end
  end
end

function T.test_injected_flick_plays_the_club_swing()
  local W, IN, p, hits = setup()
  local log, faces = {}, {}
  ticks(W, 2, p)
  IN.InjectFlick(p, 0, 2)                  -- stick right = 90 deg right of the bot's view (yaw 90 -> aim 0)
  ticks(W, 24, p, log, faces)
  local s = table.concat(log, ",")
  local i = s:find("club_swing_1")
  assert(i, s)
  local runs, cur = {}, nil
  for _, v in ipairs(log) do
    if cur and cur[1] == v then cur[2] = cur[2] + 1 else cur = {v, 1}; runs[#runs + 1] = cur end
  end
  local seq = {}
  for _, r in ipairs(runs) do seq[#seq + 1] = r[1] .. "x" .. r[2] end
  local str = table.concat(seq, " ")
  assert(str:find("club_swing_1x8 club_swing_2x1 club_swing_3x1 club_swing_5x4 x", 1, true), str)
  -- turned to the aim at 30 deg/tick during the swing (a bot faces its eye yaw again once idle)
  local f3
  for j, v in ipairs(log) do if v == "club_swing_3" then f3 = faces[j] end end
  assert(f3 and math.abs(f3) < 1e-6, tostring(f3))
  -- vanilla hit events: club:5 frame 4, frame 5, then the frame-6 type-6 volume (GAME DATA), facing passed as the yaw
  assert(#hits == 3 and hits[1].kind == "club" and hits[1].opts.done, #hits)
  assert(hits[1].opts.vol == "club_f4" and hits[2].opts.vol == "club_f5" and hits[3].opts.vol == "club_f6")
  assert(hits[1].opts.yaw ~= nil and hits[3].opts.done == hits[1].opts.done)   -- one target set per swing
  local d = IN.Debug(p)
  assert(d.phase == "idle" and #d.log >= 20)
end

function T.test_client_message_push_and_hold()
  local W, IN, p, _, msg = setup()
  local log = {}
  ticks(W, 1, p)
  local held = function() msg(1, 1, 45, 45) end  -- push #1, held, aim 45: the client sends every tick while held
  ticks(W, 21, p, log, nil, held)
  assert(log[#log] == "club_swing_4", table.concat(log, ","))   -- club held up
  assert(p.nw.SpikeSwingLock == true)
  msg(1, 0, 45, 135)                         -- released
  ticks(W, 8, p, log)
  assert(log[#log] == "", table.concat(log, ","))
  assert(p.nw.SpikeSwingLock == false)
end

function T.test_stale_hold_releases()
  local W, IN, p, _, msg = setup()
  local log = {}
  msg(1, 1, 0, 0)
  ticks(W, 40, p, log)                       -- no more messages: after IN.STALE the stick counts as released
  assert(log[#log] == "", table.concat(log, ","))
end

function T.test_no_gadget_no_swing_and_reset()
  local W, IN, p = setup()
  p.wep = nil
  IN.InjectFlick(p, 90, 2)
  local log = {}
  ticks(W, 15, p, log)
  for _, v in ipairs(log) do assert(v == "") end
  p:Give("spike_net")
  IN.InjectFlick(p, 90, 2)
  ticks(W, 6, p, log)
  assert(log[#log] == "net_swing_start", log[#log])
  IN.Reset(p)
  assert(p.nw.SpikeSwingSeq == "" and p.nw.SpikeSwingLock == false)
end

function T.test_circle_injection_spins_the_club()
  local W, IN, p, hits = setup()
  IN.InjectCircle(p, 20, 120, 1)
  local log = {}
  ticks(W, 70, p, log)
  local s = table.concat(log, ",")
  assert(s:find("club_spin_cw", 1, true) and s:find("club_spin_end_cw", 1, true), s)
  local all = false
  for _, h in ipairs(hits) do if h.opts.vol == "spin" then all = true end end
  assert(all)
end

-- tb_run6 "push during the recovery": two flicks in ONE injection with a long centred gap between them (the test
-- plan's flickSamples(90,4,1,17) .. flickSamples(90,4,1,2)). The queue used `#queue` with the played samples set to
-- nil, so once the stick was idle the length read 0 and the rest of the queue (the second push) was dropped.
function T.test_injection_keeps_samples_after_an_idle_gap()
  local W, IN, p = setup()
  local G = SpikeGmod.Gesture
  local smp = G.flickSamples(90, 4, 1, 17)
  for _, s in ipairs(G.flickSamples(90, 4, 1, 2)) do smp[#smp + 1] = s end
  ticks(W, 2, p)
  IN.Inject(p, smp)
  local log = {}
  ticks(W, 45, p, log)
  local runs, cur = {}, nil
  for _, v in ipairs(log) do
    if cur and cur[1] == v then cur[2] = cur[2] + 1 else cur = {v, 1}; runs[#runs + 1] = cur end
  end
  local seq = {}
  for _, r in ipairs(runs) do seq[#seq + 1] = r[1] .. "x" .. r[2] end
  local str = table.concat(seq, " ")
  -- vanilla (MEASURED R_gap033): push during club:2 -> one normal tick, then the next club:5
  assert(str:find("club_swing_5x4 x1 club_swing_1x8", 1, true), str)
end

-- helper/controls: no gadget start while walking / swimming (club set rows, core/controls.lua gadgetStart); a push made
-- there starts the swing once Spike stands, if the stick is still out (club cond -8 = right stick not idle)
function T.test_walking_blocks_the_swing_until_spike_stops()
  local W, IN, p, _, msg = setup()
  local anim = "walk"
  SpikeGmod.Movement = {State = function() return {anim = anim} end, FacingYaw = function() return 90 end}
  local log = {}
  ticks(W, 1, p)
  local held = function() msg(1, 1, 45, 45) end
  ticks(W, 6, p, log, nil, held)
  for _, v in ipairs(log) do assert(v == "", "no swing while walking: " .. table.concat(log, ",")) end
  assert(IN.Debug(p).gated and IN.Debug(p).pending)
  anim = "idle"
  log = {}
  ticks(W, 6, p, log, nil, held)
  assert(table.concat(log, ","):find("club_swing_1", 1, true), table.concat(log, ","))
  SpikeGmod.Movement = nil
end

function T.test_swimming_drops_a_push_released_in_the_water()
  local W, IN, p, _, msg = setup()
  SpikeGmod.Movement = {State = function() return {anim = "swim"} end, FacingYaw = function() return 90 end}
  local log = {}
  ticks(W, 1, p)
  msg(1, 1, 45, 45)
  ticks(W, 3, p, log)
  msg(1, 0, 45, 45)                                       -- stick let go
  ticks(W, 3, p, log)
  SpikeGmod.Movement.State = function() return {anim = "idle"} end
  ticks(W, 6, p, log)
  for _, v in ipairs(log) do assert(v == "", "no swing: " .. table.concat(log, ",")) end
  assert(not IN.Debug(p).pending)
  SpikeGmod.Movement = nil
end

-- crawl swing 52 has turn type 1 (EXE 0x80061854): the movement core turns Spike with the left stick; the swing's
-- facing (SpikeFacing, the hit yaw) follows the core's facing during the swing
function T.test_crawl_swing_follows_the_core_facing()
  local W, IN, p, hits, msg = setup()
  local anim, face = "crawl", 0
  SpikeGmod.Movement = {State = function() return {anim = anim} end, FacingYaw = function() return face end}
  local log, faces = {}, {}
  ticks(W, 1, p)
  msg(1, 1, 0, 0)                                         -- right stick pushed
  local turning = function()
    if p.nw.SpikeSwingSeq == "crawl_swing" then anim = "crawl_swing"; face = face + 9.93 end
  end
  ticks(W, 14, p, log, faces, turning)
  local s = table.concat(log, ",")
  local first
  for j, v in ipairs(log) do if v == "crawl_swing" then first = first or j end end
  assert(first, s)
  local last = faces[#faces]
  assert(log[#log] == "crawl_swing" and last > 9.9 * 3, "SpikeFacing follows the turning core: " .. tostring(last))
  assert(math.abs(last - (face - 9.93)) < 1e-6 or math.abs(last - face) < 1e-6, last .. " vs " .. face)
  local h = hits[#hits]
  assert(h and h.opts.vol == "crawl_club" and h.opts.yaw > 9.9, "frame-7 hit along the turned facing")
  SpikeGmod.Movement = nil
end

return T
