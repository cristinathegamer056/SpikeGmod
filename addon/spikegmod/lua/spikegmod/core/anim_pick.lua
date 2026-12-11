-- Pure animation picker (no GMod globals). Loaded with include() in GMod.
local M = {}

local FPS = 30

-- Frame counts at 30 fps: measured from disc, research/NOTES.md
-- (re-verified from the exported SMDs: e8_1_05,06,07,01,02 / e8_2_00,01,03 / anim_08).
M.FRAMES = {
  club_swing_1 = 8, club_swing_2 = 1, club_swing_3 = 3, club_swing_4 = 19, club_swing_5 = 4,
  net_swing_start = 11, net_swing = 30, net_swing_end = 7,
  jump_start = 3,
}

M.CHAINS = {
  club = {"club_swing_1", "club_swing_2", "club_swing_3", "club_swing_4", "club_swing_5"},
  net  = {"net_swing_start", "net_swing", "net_swing_end"},
}

-- Playback rates (helper/moves, EXE). Spike's anim frame advance per tick (switch 0x80061C14 by motion type):
--   walk/jog (motion 3, 0x80061DE0): +0x8A += left-stick m << 5, a frame each time it passes 0x1000 -> m/128 frame/tick;
--   run (motion 4, 0x80061E1C) and everything else: exactly 1 frame per tick, never speed-scaled.
-- Sequences are compiled at 30 fps (1 tick = 1 frame), so rate 1 = vanilla. The vanilla-movement path (s.gait, set
-- when spike_move is on) uses these directly. The fallback below (spike_move 0: GMod's own speeds) maps ground speed
-- back to the stick: vanilla walk/jog speed = trunc(m/8) PSX/tick = m/8 * 7.5 u/s, so m/128 = speed / 120 u/s.
M.UPS_PER_PSX_TICK = 7.5   -- GMod = PSX x 0.25 at 30 ticks/s
M.WALK_MAX_SPEED = 60      -- EXE: walk ends at m 70 -> 8 PSX/tick = 60 u/s (above: jog)
M.RUN_SPEED = 112.5        -- EXE: fastest jog m 124 -> 15 PSX/tick = 112.5 u/s; the run starts at 30/tick = 225 u/s
M.WALK_RATE_SPEED = 120    -- EXE: walk/jog rate m/128 at m/8 PSX/tick -> rate 1 at 16 PSX/tick = 120 u/s
M.RUN_RATE = 1             -- EXE: run anim 1 frame per tick whatever the speed (was GUESS speed/150: 1.5x at 225 u/s)
M.MIN_MOVE = 3.75          -- CHOICE: half the slowest vanilla step (1 PSX/tick = 7.5 u/s); below = standing still
-- Idle fidget (helper/moves, helper/react): EXE 0x80060820 counts still ticks (+0x148); at 901 (0x385) with anim < 2 the
-- game loads an entry-19 bank: bank = frame counter & 7, (bank + 1) & 7 if that is the last bank (G+0x2D0), stored as
-- the new last bank; then anim 128 plays. MEASURED: anim 128 at idle count 906 (30.2 s).
-- Banks (GAME DATA, entry 19: frames at +0x1C, ranges at T[k] - k * 0xA000, rows right after; scratch b19.py):
-- frames per anim 128.. and the rows. A pair {a, b} = cond 63 (0x80064EAC: LCG coin (v >> 8) & 1 at the anim end)
-- -> a, else b. Bank 3 = b19_3 = idle_fidget_1..3.
M.FIDGET_AFTER = 901 / 30
M.FIDGET_FRAMES = {38, 38, 73}
M.FIDGET_BANKS = {
  [0] = {frames = {118, 120}, nxt = {[0] = 1, 1}},
  [1] = {frames = {136, 109, 66}, nxt = {[0] = 1, {2, 1}, 1}},
  [2] = {frames = {42, 119}, nxt = {[0] = 1, 1}},
  [3] = {frames = {38, 38, 73}, nxt = {[0] = 1, {2, 1}, 1}},
  [4] = {frames = {37, 126, 34, 13, 17}, nxt = {[0] = 1, 2, 3, 4, 1}},
  [5] = {frames = {37, 77, 75}, nxt = {[0] = 1, 2, 1}},
  [6] = {frames = {60, 38, 118}, nxt = {[0] = 1, 2, 2}},
  [7] = {frames = {73, 119}, nxt = {[0] = 1, 1}},
}

function M.fidgetName(bank, i)
  if bank == 3 then return "idle_fidget_" .. (i + 1) end
  return string.format("b19_%d_%02d", bank, i)
end

-- Sequences with a row to themselves loop (builder/apeexport.py LOOPS), so a repeat plays on without a restart.
M.FIDGET_LOOP = {}
for k, b in pairs(M.FIDGET_BANKS) do
  for i, n in pairs(b.nxt) do
    if n == i or (type(n) == "table" and (n[1] == i or n[2] == i)) then M.FIDGET_LOOP[M.fidgetName(k, i)] = true end
  end
end

-- 0x80060820: the bank for a fidget that starts on frame counter `tick` after bank `last` (nil = none yet).
function M.pickBank(tick, last)
  local b = tick % 8
  if b == last then b = (b + 1) % 8 end
  return b
end

-- Fidget state: bank, current anim offset i (0 = anim 128), its start (frames since the fidget began), LCG seed.
-- Vanilla draws the coin from the shared LCG 0x800AE8F0 (v = v * 5 + 1); here a per-fidget copy seeded with the
-- start tick (CHOICE: both realms then agree when they agree on the tick).
function M.fidgetNew(bank, seed) return {bank = bank, i = 0, at = 0, rng = (seed or 0) % 65536} end

-- Advances fs to `f` frames after the fidget began; returns the sequence and whether it loops.
function M.fidgetSeq(fs, f)
  local b = M.FIDGET_BANKS[fs.bank] or M.FIDGET_BANKS[3]
  for _ = 1, 100000 do
    local len = b.frames[fs.i + 1]
    if f < fs.at + len then break end
    fs.at = fs.at + len
    local n = b.nxt[fs.i]
    if type(n) == "table" then
      fs.rng = (fs.rng * 5 + 1) % 65536
      n = (math.floor(fs.rng / 256) % 2 == 1) and n[1] or n[2]
    end
    fs.i = n
  end
  local name = M.fidgetName(fs.bank, fs.i)
  return name, M.FIDGET_LOOP[name] == true
end

-- Vanilla gaits (helper/movement; s.gait = core/movement.lua state when spike_move is on). The stick class picks the
-- anim (EXE transition rows: class 2 -> anim 2 walk, 4 -> anim 3 jog, 8 -> anim 5 run); walk/jog play at m/128
-- (motion type 3 adds m*32/4096 frame per tick, EXE 0x80061DEC), run and the air anims at 1 frame per tick.
M.GAIT_SEQ = {walk = "walk", jog = "jog", run = "run"}
M.GAIT_SEQ.hoop_run = "hoop_run"   -- helper/hoop: core state hoop_run = anim 141 (4-frame loop, 1 frame/tick)
M.GAIT_SEQ.dash = "run"            -- [helper/race] anim 6 (dash zone) plays the run frames (study: frames 104-113; GUESS = run)
M.GAIT_AIR = {jump_start = "jump_start", jump = "jump", fall = "jump",
              djump_start = "double_jump_start", djump = "double_jump"}

local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end

local function chain(name, t)
  local seqs = M.CHAINS[name]
  local acc = 0
  for i = 1, #seqs do
    acc = acc + M.FRAMES[seqs[i]] / FPS
    if t < acc then return seqs[i], 1, false end
  end
  return seqs[#seqs], 1, false
end

-- Sequences that loop while the gadget is held up (MEASURED: club:1 19-frame loop, net:1 30-frame loop).
M.HOLD_LOOPS = {club_swing_4 = true, net_swing = true}

function M.pick(s)
  -- vanilla gadget use (core/swing.lua via input_sv.lua) names the sequence for this tick
  if s.swingSeq and s.swingSeq ~= "" then return s.swingSeq, 1, M.HOLD_LOOPS[s.swingSeq] == true end
  if s.swing and M.CHAINS[s.swing] then
    return chain(s.swing, s.swingTime or 0)
  end
  if s.waterLevel >= 2 then return "idle", 1, true end  -- GUESS fallback while swimming
  if s.gait and M.GAIT_AIR[s.gait] then
    return M.GAIT_AIR[s.gait], 1, s.gait == "jump" or s.gait == "fall" or s.gait == "djump"
  end
  if not s.onGround and not s.gait then
    if (s.jumpTime or 0) < M.FRAMES.jump_start / FPS then return "jump_start", 1, false end
    return "jump", 1, true
  end
  if s.crouching then return "idle", 1, true end  -- GUESS fallback
  if s.gait then
    if M.GAIT_SEQ[s.gait] then return M.GAIT_SEQ[s.gait], s.gaitRate or 1, true end
    if s.gait == "djump_land" then return "double_jump_land", 1, false end
    -- idle, fall_land (anim 37, not exported by name: idle), crawl (anim_state): idle / fidgets below
  elseif s.speed > M.RUN_SPEED then
    return "run", M.RUN_RATE, true
  elseif s.speed > M.WALK_MAX_SPEED then
    return "jog", clamp(s.speed / M.WALK_RATE_SPEED, 0, 1), true
  elseif s.speed > M.MIN_MOVE then
    return "walk", clamp(s.speed / M.WALK_RATE_SPEED, 0, 1), true
  end
  if s.stillTime >= M.FIDGET_AFTER then
    -- s.fidget = the player's fidget state (player.lua: bank from pickBank); none (tests, old callers): bank 3 replayed
    local fs = s.fidget or M.fidgetNew(3, 0)
    local name, loop = M.fidgetSeq(fs, math.floor((s.stillTime - M.FIDGET_AFTER) * 30 + 1e-6))
    return name, 1, loop
  end
  return "idle", 1, true
end

return M
