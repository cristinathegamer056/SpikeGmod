-- Pure state -> animation picker for Spike's non-gadget states (no GMod globals). Loaded with include() in GMod.
-- Wraps AnimPick.pick: stun, noclip, ladder, swimming and crouch are decided here; swings, walk/run/jump/idle and the
-- idle fidgets stay in anim_pick.lua (passed in as `base`).
--
-- Evidence (helper/anims, research/NOTES.md "Spike's animation graph"): Spike's transition table in disc entry 8
-- (+0x276CC, interpreted by 0x800649D8; rows {current anim, condition, next anim, action}) and the SetAnim calls
-- (0x80064208). Sequence names come from builder/apeexport.py NAMES.
--   swim:  entering water (0x80062B40: 0x800657F0 = surface type 1 at +0x138) -> SetAnim(70) 'swim_idle';
--          70 -> 71 'swim' while the stick or a swim button is held (cond 64), 71 -> 70 when idle. EXE.
--   crouch: idle + crouch button (cond 11) -> 16 'crouch_start' -> 17 'crouch'; stick -> 19 'crawl', stop -> 17;
--          release -> 18 'crouch_end' -> idle. Range class 8 = the camera's "state 0x80" (low crawl camera). EXE.
--   stun:  Spike has no stun/dizzy anim. The closest vanilla thing is being hit: the knock-down chain
--          29 -> 30 (in the air until ground) -> 31 -> 32 -> 33 -> idle. Using it for a club freeze is a CHOICE.
--   ladder: vanilla climb mode 0x80067CAC (helper/moves, EXE): poles/vines are level objects that put Spike in it.
--          56 climb_grab (5 f) -> 57 climb_idle (loop); stick up -> 58 climb (20 f loop, 1 frame/tick); stick down ->
--          59 climb_down_start (7 f) -> 60 climb_down (1 f, held while sliding down); stopping in 58 waits for frame
--          offset 5 or 15 (hands level) before 57. GMod ladders use it: a CHOICE (vanilla has no flat ladders).
--   noclip: nothing in vanilla. 'swim_idle' / 'swim' (body level, arms forward) read as flying: a CHOICE.
local M = {}

local FPS = 30

-- Frame counts at 30 fps from the range table (entry 8 +0x2745C, first/last frame). EXE / GAME DATA.
M.FRAMES = {
  crouch_start = 10, crouch_end = 14,
  knockdown_start = 5, knockdown_air = 1, knockdown_land = 13, knockdown_lie = 14, knockdown_getup = 15,
}
M.KNOCKDOWN = {"knockdown_start", "knockdown_air", "knockdown_land", "knockdown_lie"}

M.FRAMES.climb_grab, M.FRAMES.climb, M.FRAMES.climb_down_start = 5, 20, 7   -- range table, GAME DATA
M.NOCLIP_IDLE, M.NOCLIP_MOVE = "swim_idle", "swim"   -- CHOICE: no vanilla noclip

M.MIN_MOVE = 3.75            -- CHOICE: same as anim_pick MIN_MOVE

-- Reactions (helper/react): the movement core's reaction states (core/movement.lua M.REACT) -> sequences
-- (builder/apeexport.py NAMES). They hold the controls in vanilla (no rows but their own), so they win over swings.
M.REACT_SEQ = {hurt = "hurt", hurt_2 = "hurt_2", knock = "knockdown_start", knock_air = "knockdown_air",
               knock_land = "knockdown_land", knock_lie = "knockdown_lie", knock_getup = "knockdown_getup",
               launch = "launched", trip = "trip", trip_end = "trip_getup", hard_land = "hard_landing",
               swim_hurt = "swim_hurt", lava = "anim_77",   -- [helper/stadium-map] anim 77 has no name (apeexport)
               -- core states with their own sequence (helper/react: ground pound, crouch stand-up, crawl hide)
               pound_start = "pound_start", pound = "pound_flip", pound_fall = "pound_fall", pound_land = "pound_land",
               pound_hurt = "pound_land_hurt", crouch_up = "crouch_standup", hide_start = "hide_start",
               hide = "hide", hide_end = "hide_end"}
M.REACT_LOOP = {launched = true, trip = true, knockdown_air = true,   -- rows 43 / 47 / 30: X -> X
                pound_fall = true, hide = true}                         -- rows 23 -> 23, 50 -> 50
-- helper/flyer: the Sky Flyer's core states (core/movement.lua flyer block, anims 128-133 of set e8_7) -> sequences
-- (builder/apeexport.py NAMES). Rows X:30 -> X loop 128 / 129 / 130 / 132. 129 plays at m / 128 (motion 3, the walk
-- rule, EXE 0x80061DE0); the others 1 frame per tick (motion 0 / 4 / 5: 0x80061EE0 adds 1 in motion 5).
M.FLY_SEQ = {fly_spin = "fly_spin", fly_spin_walk = "fly_spin_walk", fly_spin_run = "fly_spin_run",
             fly_takeoff = "fly_takeoff", fly = "fly", fly_land = "fly_land"}
M.FLY_LOOP = {fly_spin = true, fly_spin_walk = true, fly_spin_run = true, fly = true}
-- helper/moves2: push 38-42, wall stop 66 / 67, ledge 14 / 15, bars 61-65 (core states -> builder/apeexport.py NAMES).
-- Loops = rows X:30 -> X (41, 42, 14, 62, 63; GAME DATA). 38 / 39 / 40 are motion 3: m / 128 frames per tick (EXE
-- 0x80061DEC); the others 1 frame per tick (motion 0 / 1 / 6 / 11, bar mode 0x8006838C).
M.MOVES2_SEQ = {push_start = "push_start", push_contact = "push_contact", push_begin = "push_begin",
                push_wall = "push_wall", push = "push", wall_stop = "wall_stop", wall_stop_end = "wall_stop_end",
                ledge_hang = "ledge_hang", ledge_climb = "ledge_climb", bar_grab = "bar_grab", bar_hang = "bar_hang",
                bar_hang_2 = "bar_hang_2", bar_move = "bar_move", bar_move_2 = "bar_move_2"}
M.MOVES2_LOOP = {push_wall = true, push = true, ledge_hang = true, bar_hang = true, bar_hang_2 = true}
M.MOVES2_M3 = {push_start = true, push_contact = true, push_begin = true}
-- swim anims 70/71 advance 1 frame per tick (EXE 0x80062240); climb anims too (0x80067DC0): rate 1, not speed.

local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end
local function copy(s, over)
  local t = {}
  for k, v in pairs(s) do t[k] = v end
  for k, v in pairs(over) do t[k] = v end
  return t
end

-- Knock-down chain for a stun of known remaining time. stunTime = seconds since the stun began, stunLeft = seconds
-- until it ends (nil = unknown: never get up early).
function M.stun(stunTime, stunLeft)
  if stunLeft and stunLeft <= M.FRAMES.knockdown_getup / FPS then return "knockdown_getup", 1, false end
  local acc = 0
  for _, name in ipairs(M.KNOCKDOWN) do
    acc = acc + M.FRAMES[name] / FPS
    if (stunTime or 0) < acc then return name, 1, false end
  end
  return "knockdown_lie", 1, false   -- one-shot: Source holds its last frame (lying) until the get-up
end

-- Swimming = vanilla "on the water" (surface type 1). GMod: fully under water, or waist deep and off the ground
-- (wading on the ground stays walking, like vanilla cond 46: shallow water + on ground -> idle).
function M.swimming(s)
  local wl = s.waterLevel or 0
  return wl >= 3 or (wl >= 2 and not s.onGround)
end

-- s: the AnimPick state plus speed3d, vz, moveType ("walk"/"noclip"/"ladder"), stunned, stunTime, stunLeft,
-- crouchTime (s since crouch began), uncrouchTime (s since it ended, nil = long ago). base = AnimPick.pick.
-- Returns sequence name, playback rate, loops.
-- [helper/victory] the stage-clear pose (core/victory.lua): anim 72 'victory', 1 frame per tick, row 72 -> 72 (loop).
-- It holds the controls (vanilla game mode 9), so it wins over everything else.
M.VICTORY_SEQ = "victory"
function M.pick(s, base)
  if s.victory then return M.VICTORY_SEQ, 1, true end
  -- [helper/victory-warp] the exit after the pose (core/victory.lua M.EXIT): idle, jump_start, jump,
  -- double_jump_start, double_jump; 1 frame per tick, played once (mode 13 then holds the last one)
  if s.victorySeq then return s.victorySeq, 1, false end
  local rs = s.gait and M.REACT_SEQ[s.gait]
  if rs then return rs, 1, M.REACT_LOOP[rs] == true end
  local ms = s.gait and M.MOVES2_SEQ[s.gait]                                       -- helper/moves2
  if ms then return ms, M.MOVES2_M3[s.gait] and (s.gaitM or 0) / 128 or 1, M.MOVES2_LOOP[ms] == true end
  local fs = s.gait and M.FLY_SEQ[s.gait]                                          -- helper/flyer
  if fs then return fs, s.gait == "fly_spin_walk" and (s.gaitM or 0) / 128 or 1, M.FLY_LOOP[fs] == true end
  if s.stunned then return M.stun(s.stunTime, s.stunLeft) end
  -- gadget swings are anim_pick's (helper/input: swing by time, or swingSeq = the sequence named by the server)
  if (s.swing and s.swing ~= "") or (s.swingSeq and s.swingSeq ~= "") then return base(s) end
  local sp3 = s.speed3d or s.speed or 0
  if s.moveType == "noclip" then
    if sp3 > M.MIN_MOVE then return M.NOCLIP_MOVE, 1, true end
    return M.NOCLIP_IDLE, 1, true
  end
  if s.moveType == "ladder" then return M.ladder(s) end
  if s.gait == "swim" or s.gait == "swim_idle" then return s.gait, 1, true end   -- the core's swim state
  if M.swimming(s) then
    if sp3 > M.MIN_MOVE then return "swim", 1, true end
    return "swim_idle", 1, true
  end
  local grounded = copy(s, {waterLevel = 0, crouching = false})  -- anim_pick's old water/crouch fallbacks unused
  if s.onGround and s.crouching then
    if (s.crouchTime or 99) < M.FRAMES.crouch_start / FPS then return "crouch_start", 1, false end
    -- vanilla movement on: the core is in its crawl state (s.gait "crawl", s.gaitM = stick m): anim 19 plays while
    -- the stick is out, 1 frame per tick (motion type 2 has no frame-rate scaling, EXE 0x80061DEC only scales type 3)
    if s.gait == "crawl" then
      if (s.gaitM or 0) > 0 then return "crawl", 1, true end
      return "crouch", 1, true
    end
    -- spike_move 0 fallback: crawl (motion type 2) plays 1 frame per tick at any speed (EXE, 0x80061CCC: +1 frame)
    if (s.speed or 0) > M.MIN_MOVE then return "crawl", 1, true end
    return "crouch", 1, true
  end
  if s.onGround and s.uncrouchTime and s.uncrouchTime < M.FRAMES.crouch_end / FPS and (s.speed or 0) <= M.MIN_MOVE then
    return "crouch_end", 1, false
  end
  return base(grounded)
end

-- Climb (vanilla 0x80067CAC anim switch 0x800A5B70). s.ladderTime = s on the ladder, s.vz = vertical speed (u/s),
-- s.climbDownTime = s since sliding down began (nil = not going down).
function M.ladder(s)
  if (s.ladderTime or 99) < M.FRAMES.climb_grab / FPS then return "climb_grab", 1, false end
  local vz = s.vz or 0
  if vz > M.MIN_MOVE then return "climb", 1, true end
  if vz < -M.MIN_MOVE then
    if (s.climbDownTime or 99) < M.FRAMES.climb_down_start / FPS then return "climb_down_start", 1, false end
    return "climb_down", 1, true
  end
  return "climb_idle", 1, true
end

-- Ladder bookkeeping (pure): call every animation update.
function M.trackLadder(st, onLadder, vz, dt)
  if onLadder then
    st.ladderTime = st.ladderTime and st.ladderTime + dt or 0
    if (vz or 0) < -M.MIN_MOVE then st.climbDownTime = st.climbDownTime and st.climbDownTime + dt or 0
    else st.climbDownTime = nil end
  else
    st.ladderTime, st.climbDownTime = nil, nil
  end
  return st
end

-- Crouch bookkeeping (pure): call every animation update with the live crouch flag and dt.
function M.track(st, crouching, dt)
  if crouching then
    st.crouchTime = (st.wasCrouching and (st.crouchTime or 0) + dt) or 0
    st.uncrouchTime = nil
  else
    if st.wasCrouching then st.uncrouchTime = 0
    elseif st.uncrouchTime then st.uncrouchTime = st.uncrouchTime + dt end
    st.crouchTime = nil
  end
  st.wasCrouching = crouching and true or false
  return st
end

-- helper/punch (begin): the main "hold" family while the Magic Punch is held (s.hold; docs/punch.md). EXE 0x80067A1C
-- (gadget change, 0x80065694 = gadget 2, 5 or 7) and the hold family's rows: anims 1 / 4 / 7 / 11 / 12 / 13 / 20 stand
-- for 0 / 3 / 5 / 8 / 9 / 10 / 19 (builder/apeexport.py NAMES hold_*). Idle fidgets: the hold idle has its own row
-- 50 -> 16 (GAME DATA); CHOICE: no fidget while holding (the hold idle loops).
-- helper/gadgetfix: the radar and the RC car's remote use the same family. EXE 0x80065694 (static disassembly of
-- research/captures/fossil_field_ram1.bin) returns 1 when the gadget byte 0x800EC2D2 is 2, 5 or 7 (radar, punch, RC
-- car), else 0; its only caller is 0x80067A1C (the gadget-change swap 0 <-> 1, 3 <-> 4, 5 <-> 7, 19 <-> 20, called
-- from 0x80061BCC and 0x8007AF64). The radar and the RC car have no anim sets of their own: their rows are the hold
-- family's (MEASURED for the RC car: anim 1 family in L_7_rc.json, docs/rccar.md).
M.HOLD_GADGETS = {spike_radar = true, spike_punch = true, spike_rccar = true}
function M.holdsGadget(class) return M.HOLD_GADGETS[class or ""] == true end
M.HOLD_SEQ = {idle = "hold_idle", jog = "hold_jog", run = "hold_run", jump_start = "hold_jump_start",
              jump = "hold_jump", crawl = "hold_crawl"}
M.HOLD_LOOP = {hold_idle = true, hold_jog = true, hold_run = true, hold_fall = true, hold_crawl = true}
local pickMain = M.pick
function M.pick(s, base)
  local name, rate, loop = pickMain(s, base)
  if not s.hold or (s.swingSeq and s.swingSeq ~= "") or name == M.VICTORY_SEQ then return name, rate, loop end
  if s.gait == "fall" and name == "jump" then return "hold_fall", rate, true end
  if s.gait == "idle" and s.onGround and not s.crouching and name ~= "idle" and not M.HOLD_SEQ[name] then
    return "hold_idle", 1, true                                -- a fidget would start: the hold idle loops (CHOICE)
  end
  local h = M.HOLD_SEQ[name]
  if h then return h, rate, M.HOLD_LOOP[h] == true or loop end
  return name, rate, loop
end
-- helper/punch (end)

return M
