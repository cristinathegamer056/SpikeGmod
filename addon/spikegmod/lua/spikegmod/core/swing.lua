-- Vanilla Stun Club / Monkey Net use, pure Lua (no GMod API): a 30 Hz state machine fed by the gesture engine
-- (core/gesture.lua). Run on the server (spikegmod/input_sv.lua), one step per game tick (1/30 s).
-- Tests: tests/lua/test_swing.lua (including replays of the study's own traces). Sources: docs/controls_study.md
-- sections 3-4, research/NOTES.md "Controls (vanilla)", and the study's per-tick traces of Spike's object
-- (wt/controlsstudy-scratch/{E_circle,S_cw,S_ccw,R_gap}*.json, not in git: anim 128+n = club:n, facing fx/fz),
-- re-read for this port (helper/input, 2026-12-09).
local M = {}

M.TICK = 1 / 30
M.LATENCY = 2          -- MEASURED: the swing code sees the stick 2 ticks late: push -> club:5 2 ticks later
                       -- (E_circle push 1236 -> club:5 1238), release -> club:2 2 ticks later (1369 -> 1371), and
                       -- the held club follows the stick 2 ticks behind (facing == stick angle of tick t-2)
M.REPEAT_GAP = 1       -- MEASURED (R_gap traces): a push during club:2 -> one tick of the normal anim, then club:5
M.TURN = 30            -- EXE 0x155 at 0x80061AB8 = 30 deg per tick (MEASURED 90 -> 3 deg in 3 ticks)
M.SPIN_RATE = 30       -- MEASURED: body yaw 30 deg/tick while spinning (900 deg/s), whatever the stick speed
M.SPIN_END_TOL = 15    -- MEASURED: every spin end seen (4) had the facing within 0-13 deg of the stick direction
                       -- (or of "toward the camera" once the stick was let go). Rule: after the engine stops the
                       -- spin, Spike keeps spinning until he faces that direction (GUESS as a rule; it explains the
                       -- 5-15 tick tails measured).
M.SPIN_TAIL_MAX = 15   -- MEASURED longest tail; a safety cap (one 30 deg/tick turn takes 12 ticks)
M.BLADE_SWING = 1456   -- MEASURED 0x800F5148 peak during club:5/6/7 (blade scale (v + 2048) / 4096 = 0.86); the
                       -- flick curve below peaks exactly there (tick 7)
-- [helper/clubglow] Blade length L = 0x800F5148 (s16), speed v = +0x2A, accel a = +0x2C (EXE, research/NOTES.md
-- "Club glow"). Start: club anim event (133 = club:5, frame 0, type 4, arg 6) -> 0x8007AA1C: L = 0, and with the
-- gesture's flick bit (0x800E549E & 8) v 0x190 a -0x40, else (slow push) v 0x320 a -0x80. Every club draw (one a
-- tick while the club is held, 0x8009A800): in anims 138 / 139 (club:10 / 11, the spin) with L < 0x2000: a = -0x40,
-- v += 4 |quadrant sum 0x800E54D4|; then L += v, v += a (both s16); L < 0 -> L = v = a = 0. Drawn scale
-- (min(L, 0x800) + 0x800) / 4096 (0x8009A920..). The crawl swing (main anim 52) has no such event.
M.BLADE_FLICK = {0x190, -0x40}
M.BLADE_SLOW = {0x320, -0x80}
M.BLADE_SPIN_A = -0x40
M.BLADE_SPIN_MAX = 0x2000
M.BLADE_MAX = 0x800

-- Sequence names (model sequences, builder/apeexport.py NAMES): club:n = disc set e8_1 anim n, net:n = e8_2 anim n.
M.SEQ = {
  club5 = "club_swing_1", club6 = "club_swing_2", club7 = "club_swing_3", club1 = "club_swing_4",
  club2 = "club_swing_5", club10 = "club_spin_cw", club11 = "club_spin_ccw", club12 = "club_spin_end_cw",
  club13 = "club_spin_end_ccw",
  net0 = "net_swing_start", net1 = "net_swing", net3 = "net_swing_end",
  crawl = "crawl_swing",   -- main anim 52 (helper/react): club / net rows 17 / 19 cond -8 -> 52 (20 f) -> 19
}
local S = M.SEQ

-- Phase lengths in ticks (MEASURED, traces): club:5 x8, club:6 x1, club:7 x1 (x3 when the stick stays out),
-- club:2 x4, spin end x5, club:1 x1 after a spin; net:0 x11, net:1 x1, net:3 x7.
M.LEN = {
  [S.club5] = 8, [S.club6] = 1, [S.club7] = 1, [S.club2] = 4, [S.club12] = 5, [S.club13] = 5,
  [S.net0] = 11, [S.net1] = 1, [S.net3] = 7, [S.crawl] = 20,
}
M.CLUB7_HELD = 3       -- MEASURED (E_circle: club:7 x3 then club:1 while the stick stays out)
M.SPIN_END_HOLD = 1    -- MEASURED (S_cw traces: club:12 x5, club:1 x1, then club:2 or spin again)

-- Turning (MEASURED, E_circle trace): during club:5/6/7 Spike turns toward the direction of the PUSH (latched; he
-- does not follow the stick while the swing plays); while the club is held up (club:1) he follows the stick (2 ticks
-- late). Turning uses the phase at the start of the tick, so the first club:5 tick does not turn yet (MEASURED:
-- facing 90, 60, 30, 3 over club:5 ticks 1-4). Net: net:0 MEASURED turning (direction rule assumed the same as the
-- club: GUESS), net:1 hold follows the stick (GUESS).
local TURN_PUSH = {[S.club5] = true, [S.club6] = true, [S.club7] = true, [S.net0] = true}
local TURN_STICK = {[S.club1] = true, [S.net1] = true}
local BLADE_SPIN = {[S.club10] = true, [S.club11] = true}   -- anims 138 / 139

-- Hit ticks = the vanilla hit events (GAME DATA, Spike anim events, EXE 0x80064454; club list disc entry 8 +0x291BC,
-- net +0x2A14C; research/NOTES.md "Monkey AI and gadget reach"). An event on animation frame f (0-based, one frame per
-- tick) fires on tick f + 1 of the phase. Values = hit volume keys of core/gadget_rules.lua M.VOL.
--   club:5 frame 4 sphere, frame 5 sphere (type 2), frame 6 type-6 event = two bodies on the club (decoded by
--   helper/flinch, EXE 0x8007C468; gadget_rules CLUB_F6, attack 0x24 = stun). club:6 and club:7 have NO hit event
--   (the old GUESS window hit there). net:0 frame 9 sphere (type 3).
--   Spin club:10/11 (and the ends club:12/13): one type-6 event on frame 0, attack type 0x14 (flinch), its two bodies
--   decoded the same way. GUESS: live every spin tick and swept all round (gadget_rules SPIN_RINGS; the game tests the
--   current facing only); the spin end's frame-0 event is kept (tick 1).
M.HIT = {
  [S.club5] = {[5] = "club_f4", [6] = "club_f5", [7] = "club_f6"},
  [S.net0] = {[10] = "net_f9"},
  [S.club10] = {all = "spin"}, [S.club11] = {all = "spin"},
  [S.club12] = {[1] = "spin"}, [S.club13] = {[1] = "spin"},
  -- crawl swing 52: frame 7 (tick 8), club type 2 (attack 0x24) / net type 3; key by the gadget: crawl_club / crawl_net
  [S.crawl] = {[8] = "crawl"},
}

local function norm(a)
  a = a % 360
  if a > 180 then a = a - 360 end
  return a
end
M.norm = norm

-- Turn `from` toward `to` by at most `step` degrees (shortest way).
function M.turnToward(from, to, step)
  local d = norm(to - from)
  if math.abs(d) <= step then return norm(to) end
  return norm(from + (d > 0 and step or -step))
end

local IDLE_IN = {push = false, held = false, spin = 0}

function M.new(kind, facing)
  local st = {kind = kind, phase = "idle", t = 0, seq = nil, serial = 0, facing = norm(facing or 0), aim = nil,
              look = nil, queued = false, spin = 0, tail = 0, swingId = 0, lock = false, hit = nil, blade = 0,
              bladeV = 0, bladeA = 0,
              fifo = {}}
  for i = 1, (kind == "sling" and M.SLING_LATENCY or M.LATENCY) do st.fifo[i] = IDLE_IN end
  return st
end

local function enter(st, seq)
  st.phase, st.seq, st.t = seq, seq, 1
  st.serial = st.serial + 1
  if seq == S.club5 or seq == S.net0 or seq == S.club10 or seq == S.club11 then st.swingId = st.swingId + 1 end
end

local function startSwing(st, inp)
  st.aim = inp.pushAim or inp.look or st.aim
  if inp.crawl then enter(st, S.crawl) return end      -- crouched / crawling: main anim 52, no turn toward the push
  enter(st, st.kind == "club" and S.club5 or S.net0)
  st.pushFlick = inp.flick == true                     -- the push that started it (0x800E549E bit 3 at the event)
end

local function startSpin(st, dir)
  st.spin, st.tail = dir, 0
  enter(st, dir > 0 and S.club10 or S.club11)
end

local function toIdle(st)
  st.phase, st.seq = "idle", nil
  st.serial = st.serial + 1
end

-- One game tick. inp = {
--   push    a new push from the gesture engine this tick (bool)
--   pushAim world yaw (deg) of the stick at the push sample
--   held    stick out: pushed, held or spinning (bool)
--   spin    1 clockwise / -1 counter-clockwise / 0 (the engine's 0x10 / 0x20)
--   look    world yaw (deg) the stick points to now; when the stick is centred: toward the camera (vanilla's
--           centred pad reads as a tiny "down", MEASURED: released spins end facing the camera)
-- }. The machine uses the input from M.LATENCY ticks ago. Returns st with: seq (model sequence for this tick, nil =
-- normal animation), serial (changes whenever a sequence starts or ends), facing (Spike's yaw), lock (no walking),
-- hit (nil or {vol = gadget_rules M.VOL key}), blade (0x800F5148 value), swingId (changes per swing/spin; a target is hit once per id).
function M.step(st, now)
  if st.kind == "sling" then return M.stepSling(st, now) end
  table.insert(st.fifo, {push = now.push == true, pushAim = now.pushAim, held = now.held == true,
                         spin = now.spin or 0, look = now.look, crawl = now.crawl == true,
                         flick = now.push == true and now.flick == true})
  local inp = table.remove(st.fifo, 1)
  if inp.look then st.look = norm(inp.look) end
  local held, push = inp.held, inp.push
  local spin = st.kind == "club" and inp.spin or 0  -- MEASURED: the net has no spin (fast rotation = normal sweep)

  -- turning, by the phase the tick starts in
  local ph = st.phase
  if ph == S.club10 or ph == S.club11 then
    st.facing = norm(st.facing - st.spin * M.SPIN_RATE)  -- clockwise seen from above = yaw decreasing (S_cw traces)
  elseif TURN_PUSH[ph] and st.aim then
    st.facing = M.turnToward(st.facing, st.aim, M.TURN)
  elseif TURN_STICK[ph] and held and st.look then
    st.facing = M.turnToward(st.facing, st.look, M.TURN)
  end

  -- phase changes
  if ph == "idle" then
    if push then startSwing(st, inp) end
  elseif ph == "gap" then
    startSwing(st, st.queuedIn or inp)
    st.queuedIn = nil
  else
    st.t = st.t + 1
    local len = M.LEN[ph]
    if ph == S.club5 then
      if st.t > len then enter(st, S.club6) end
    elseif ph == S.club6 then
      if st.t > len then
        if spin ~= 0 then startSpin(st, spin) else enter(st, S.club7) end  -- MEASURED: spin replaces club:7
      end
    elseif ph == S.club7 then
      if spin ~= 0 then startSpin(st, spin)
      elseif held and st.t > M.CLUB7_HELD then enter(st, S.club1)
      elseif not held and st.t > len then enter(st, S.club2)
      end
    elseif ph == S.club1 then
      -- hold loop (club:1, 19 frames). After a spin end it plays once, then the recovery; if the stick is still out
      -- then, it keeps looping (GUESS: not measured).
      if spin ~= 0 then startSpin(st, spin)
      elseif not held then enter(st, S.club2)
      end
    elseif ph == S.club2 or ph == S.net3 then
      if push then st.queued, st.queuedIn = true, inp end  -- MEASURED (club, R_gap traces); net: GUESS, same rule
      if st.t > len then
        if st.queued then
          st.queued = false
          st.phase, st.seq = "gap", nil
          st.serial = st.serial + 1
        else
          toIdle(st)
        end
      end
    elseif ph == S.club10 or ph == S.club11 then
      if spin ~= 0 and spin ~= st.spin then startSpin(st, spin)
      elseif spin == 0 then
        st.tail = st.tail + 1
        local near = st.look and math.abs(norm(st.look - st.facing)) <= M.SPIN_END_TOL
        if near or st.tail > M.SPIN_TAIL_MAX then enter(st, st.spin > 0 and S.club12 or S.club13) end
      else
        st.tail = 0
      end
    elseif ph == S.club12 or ph == S.club13 then
      if st.t > len then enter(st, S.club1) end  -- club:1 x1 (M.SPIN_END_HOLD), then the club1 rules above
    elseif ph == S.net0 then
      if st.t > len then enter(st, S.net1) end
    elseif ph == S.crawl then
      if st.t > len then toIdle(st) end                -- row 52 -> 19 (the movement core goes back to crawl)
    elseif ph == S.net1 then
      if st.t > len and not held then enter(st, S.net3) end  -- MEASURED: net:1 loops while the stick is out
    end
  end

  -- outputs
  local cur = st.phase
  st.lock = cur ~= "idle"
  local w = M.HIT[cur]
  local vol = w and (w.all or w[st.t])
  if vol == "crawl" then vol = "crawl_" .. st.kind end
  st.hit = vol and {vol = vol} or nil
  if st.kind == "club" then M.bladeStep(st, cur == S.club5 and st.t == 1, BLADE_SPIN[cur], now.sum) end
  return st
end

local function s16(x)
  x = x % 65536
  if x >= 32768 then x = x - 65536 end
  return x
end
-- One club draw's blade update (EXE above). start: the club:5 frame-0 event fired this tick; spin: anim 138 / 139;
-- sum: the gesture's quadrant sum now (0x800E54D4 is read live by the draw, not through the swing latency).
function M.bladeStep(st, start, spin, sum)
  if start then
    local c = st.pushFlick and M.BLADE_FLICK or M.BLADE_SLOW
    st.blade, st.bladeV, st.bladeA = 0, c[1], c[2]
  end
  local L, v, a = st.blade or 0, st.bladeV or 0, st.bladeA or 0
  if spin and L < M.BLADE_SPIN_MAX then
    a = M.BLADE_SPIN_A
    v = s16(v + 4 * math.abs(math.floor(sum or 0)))
  end
  L, v = s16(L + v), s16(v + a)
  if L < 0 then L, v, a = 0, 0, 0 end
  st.blade, st.bladeV, st.bladeA = L, v, a
  return L
end

-- Blade length scale from the 0x800F5148 value (EXE 0x8009A920: s = (min(v, 0x800) + 0x800) / 4096; 0.5 at rest).
function M.bladeScale(v)
  v = math.max(0, math.min(v or 0, M.BLADE_MAX))
  return (v + 2048) / 4096
end

-- ============================================================================ Slingback Shooter (vanilla)
-- Disc set e8_4 (gadget 3, set table 0x800F4DE0 + 16 * 4; GAME DATA, entry 8 ranges +0x2BBB4, transitions +0x2BBD4,
-- events +0x2BC48; read 2026-12-10, docs/slingback.md). Anims, model sequence names (builder/apeexport.py NAMES):
--   128 sling_pull_start (4 f)   129 sling_pull (1)   130 sling_stretch (6)   131 sling_aim (30, loops)
--   132 sling_fire (10)          133 sling_crouch_pull (10)   134 sling_crouch_aim (20, loops)   135 sling_crouch_fire (12)
-- Transition rows {current, condition, next, action} (0x800649D8, first true row wins):
--   idle 0 / jog 3 / run 5 + cond -8 (right stick NOT idle) -> 128; air 8/9/10/54 + cond 43 -> 128 (cond 43 =
--   0x1F800062 & 0xC, not decoded: GUESS any stick); crouch 17 / crawl 19 + cond 33 (a push BACK, i.e. against
--   Spike's facing, among the last 10 stick samples, EXE 0x80064BBC / 0x80013E3C) -> 133.
--   128 + 30 (anim ended) -> 129; 129 + 8 (stick idle) -> idle (NO shot); 129 + 30 -> 130; 130 + 30 -> 131;
--   131 + 8 -> 132 with action 8 = FIRE (0x800660C8 -> 0x8007AA98); 131 + 30 -> 131; 132 + 30 -> idle;
--   133 + 30 -> 134; 134 + 8 -> 135 with action 8 = FIRE; 134 + 30 -> 134; 135 + 30 -> crouch 17.
-- So: any stick direction starts the pull, the shot leaves when the stick comes back to the centre (|x| + |y| < 70,
-- core/gesture.lua) after the stretch, and letting go during 129 cancels. No time limit on holding (131 loops).
-- Turning (range flags & 0xF = 5 for 128-131 / 133 / 134, switch 0x800617C8 -> 0x80061A20): while the stick is out
-- Spike turns toward the NEGATED stick vector (pull toward you = aim away) by 0x38 = 4.92 deg per tick (Turn
-- 0x80066C90). 132 / 135 (flags 3): no turning. Movement: the range speed nibble is 8 (128-130) / 0 (131, 132) as
-- the club swing's stop-and-stand modes: Spike stands while slinging (SpikeSwingLock; exact slide-to-stop: GUESS).
M.SLING_LATENCY = 1   -- MEASURED 2026-12-10 (one run, research copy): stick centred at tick 2535, pellet out at 2536
M.SLING_TURN = 0x38 / 4096 * 360   -- EXE 0x80061A50: 4.921875 deg/tick
local SL = {
  pull0 = "sling_pull_start", pull1 = "sling_pull", pull2 = "sling_stretch", aim = "sling_aim", fire = "sling_fire",
  cpull = "sling_crouch_pull", caim = "sling_crouch_aim", cfire = "sling_crouch_fire",
}
M.SLING_SEQ = SL
M.SLING_LEN = {[SL.pull0] = 4, [SL.pull1] = 1, [SL.pull2] = 6, [SL.aim] = 30, [SL.fire] = 10,
               [SL.cpull] = 10, [SL.caim] = 20, [SL.cfire] = 12}   -- GAME DATA (ranges, frames at 1 per tick)
local SL_TURN = {[SL.pull0] = true, [SL.pull1] = true, [SL.pull2] = true, [SL.aim] = true, [SL.cpull] = true,
                 [SL.caim] = true}

-- L2 targeting (inp.target): no stick turning (the view turns Spike) and no crouch row (EXE 0x80060B44: Spike's
-- input keeps only the right stick's state and strength there; the push events and the stick-vs-facing values are
-- zeroed, so cond 33 never holds).
-- inp (as M.step) plus: crouch (Spike crouches / crawls), backPush (a push against his facing among the last 10
-- stick samples: cond 33), air (off the ground). Outputs: seq, serial, facing, lock, fire (true on the tick the
-- shot leaves; crouch = from the crouch row), aiming (in 131: the lock-on runs), swingId (one per pull).
function M.stepSling(st, now)
  table.insert(st.fifo, {held = now.held == true, look = now.look, crouch = now.crouch == true,
                         backPush = now.backPush == true, air = now.air == true, target = now.target == true})
  local inp = table.remove(st.fifo, 1)
  if inp.look then st.look = norm(inp.look) end
  local held = inp.held
  local ph = st.phase
  st.fire, st.fireCrouch = false, false
  -- turning by the phase the tick starts in
  if SL_TURN[ph] and held and st.look and not inp.target then
    st.facing = M.turnToward(st.facing, norm(st.look + 180), M.SLING_TURN)
  end
  if ph == "idle" then
    if inp.crouch then
      if inp.backPush and not inp.target then enter(st, SL.cpull); st.swingId = st.swingId + 1 end
    elseif held then
      enter(st, SL.pull0); st.swingId = st.swingId + 1
    end
  else
    st.t = st.t + 1
    local done = st.t > M.SLING_LEN[ph]
    if ph == SL.pull0 then if done then enter(st, SL.pull1) end
    elseif ph == SL.pull1 then
      if not held then toIdle(st) elseif done then enter(st, SL.pull2) end
    elseif ph == SL.pull2 then if done then enter(st, SL.aim) end
    elseif ph == SL.aim then
      if not held then enter(st, SL.fire); st.fire = true
      elseif done then st.t = 1 end
    elseif ph == SL.fire then if done then toIdle(st) end
    elseif ph == SL.cpull then if done then enter(st, SL.caim) end
    elseif ph == SL.caim then
      if not held then enter(st, SL.cfire); st.fire = true; st.fireCrouch = true
      elseif done then st.t = 1 end
    elseif ph == SL.cfire then if done then toIdle(st) end
    end
  end
  st.lock = st.phase ~= "idle"
  st.aiming = st.phase == SL.aim
  st.hit, st.blade = nil, 0
  return st
end

return M
