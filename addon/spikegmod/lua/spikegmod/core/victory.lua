-- [helper/victory] The stage-clear victory, vanilla (pure Lua: no GMod calls; tests/lua/test_victory.lua).
-- Static disassembly of research/captures/fossil_field_ram1.bin (SCUS-94423 in RAM), the race overlay (DAT 425) and
-- the disc. Evidence: docs/victory.md, research/NOTES.md "Stage clear / race win". Tags: EXE / GAME DATA / MEASURED /
-- GUESS / CHOICE.
--
-- What vanilla does when the last monkey of a level is caught (mode 8 ends with 0x80097A60 = caught >= the level goal)
-- or Spike reaches the race goal box first (race overlay 0x8013D0F4): scene request 0x12 (0x8005D800) ->
--   tick  0: 0x8009543C -> 0x8004BBF0: camera script 4 "last_monkey_get" (cut + orbit in, 20 ticks), the screen
--            afterimage (0x800AF130 = 24: the last frame drawn over the new one at 50 %, 24 frames, 0x8004CEB4),
--            PlaySe 9 + 10 (the warp sounds, 2-D), the level music fades out (0x8008760C: 0x800A2F54(song, 90, 0)).
--   tick 20: the camera script's command 22 2 (0x8004BA40) -> scene request 0x13 (0x8005D820): game event 9
--            (0x8007B7EC): SetAnim(72) = the victory pose (75 frames, row 72 -> 72), velocity 0, game mode 9 (no
--            control); CD-XA clip 0x39 = the stage-clear jingle (/STR/GOV2.STR channel 6, 6.9 s of sound); camera
--            script 1 "stage_clear" (cut in front of Spike, then a pull back); counter 0x800B37E0 = 80.
--   tick 22: "stage_clear" command 22 3 (0x8004BA88): effect list 0x119 at Spike (0x800B4D88 = his pos, y - 128 PSX:
--            gold, blue and pink sparks and puffs) and SetRumble(1, 180, 9).
--   tick 20 + 83 = 103: request 0x14 (0x80095588 via the 0x800954C4 states 0 -> 2 (80 down) -> 4): game event 11 (the
--            controls stay locked), SetAnim(0) idle and Spike+0xE0 |= 0x20 (the exit flag; the request's per-tick
--            handler 0x8005DC30 sets it again every tick).
--   then the exit (helper/victory-warp; EXE 0x80061250 in the play handler, MEASURED in the research copy): with the
--            flag set, anim 0 -> SetAnim(8) jump_start, vy = -60 PSX/tick, y - 1; anim 9 (jump) with |vy| < 38 ->
--            vy - 20, SetAnim(53) double_jump_start (no button: the "double jump" of the warp); anim 54 (double_jump)
--            -> game event 13 = the exit warp (mode 13, core/spawn_fx.lua newExit): frozen in the air, stretched for
--            8 ticks, then hidden; rings, sphere, sparks and sounds 12 / 10.
--   the level ends when the CD-XA jingle has stopped (0x8005DC30: 0x800E3890 == 0 -> 0x800955C8 -> request 8, the
--            next scene; GUESS that 0x800E3890 is the XA state: it is written by the XA player 0x80011F6C..0x80012858).
-- The race uses the same request 0x12 (race overlay -> 0x8005D100(0x12)), so the race win is the same sequence.
-- Jake (the race rival): no win animation found (his 14 own anims are cutscene acting, docs/jake.md; the race overlay
-- only sends his object hit bodies of kind 0xE / 0xF, 0x8013D290). Jake players use this pose (Spike's anims play on
-- Jake's model, same sequence names).
local F = (SpikeGmod and SpikeGmod.CatchFx) or require("spikegmod/core/catch_fx")
local M = {}

M.TICK = 1 / 30
M.ANIM = "victory"           -- GAME DATA anim 72 (builder/apeexport.py NAMES), 1 frame per tick (GUESS: mode 9's rate)
M.ANIM_FRAMES = 75           -- GAME DATA range 1089..1163 (entry 8 ranges +0x2745C)
M.ANIM_AT = 20               -- EXE camera script "last_monkey_get" (0x80102998): 18 3 x 6 + 18 2 = 20 ticks, then 22 2
M.SPARKLE_AT = 22            -- EXE camera script "stage_clear" (0x801028D4): 16, 18 3 -90, then 22 3. MEASURED: tick 22
                             -- (list 0x119 spawned then; reading the script alone gave 23)
M.IDLE_AT = M.ANIM_AT + 83   -- EXE 0x8009546C / 0x800954C4: state 0 (1 tick), 2 (80 -> -1: 81 ticks), 4 (request 0x14)
                             -- GUESS +-1: the order of the controller tick and the camera script inside a frame
-- The exit, in ticks after IDLE_AT (MEASURED: research copy, slot 9, the 0x20 flag written every tick, 3 runs; the
-- first jump tick is the one after the flag: GUESS +-1 against the real request 0x14, which sets anim 0 itself).
-- anim 0 at r 0 (request 0x14), 8 jump_start at 1-2, 9 jump at 3-5, 53 double_jump_start at 6-13 (the first tick with
-- |vy| < 38), 54 double_jump from 14 (mode 13 then stops the anims): M.exitPath below gives these.
M.EXIT_VY = -60              -- EXE 0x80061294: +0x34 = -0x3C (PSX / tick, y down)
M.EXIT_LIFT = 1              -- EXE 0x8006129C: y - 1 on the jump tick
M.EXIT_DJ = 38               -- EXE 0x800612C4: |vy| < 0x26 in anim 9
M.EXIT_DJ_VY = -20           -- EXE 0x800612CC: vy - 0x14
M.GRAVITY = 173 * 128        -- EXE 0x8006163C: + (0x800EC014 << 7) per tick, 1/4096 PSX (core/movement.lua GRAVT)
M.EXIT_RISE = 446            -- MEASURED: y -1536 -> -1982 (3 runs); M.exitPath gives the same
M.WARP_AT = M.IDLE_AT + 15   -- MEASURED: event 13 on the tick after anim 54 starts (the flag code runs before the rows)
M.FX_AT = M.WARP_AT + 1      -- MEASURED: the mode-13 counter t = 0 on the next tick (EXE 0x80068B1C: effect, then +1)
M.HIDE_AT = M.FX_AT + 8      -- EXE 0x80068A14: drawn only while t < 8
M.LENGTH = M.FX_AT + 16      -- EXE 0x80068B48: the exit effect runs 16 ticks; results wait this long (CHOICE)
M.GONE_SEQ = "double_jump"   -- the last anim (nobody sees it: hidden)
M.BLUR_TICKS = 24            -- EXE 0x8004BC30: 0x800AF130 = 0x18, one frame less per drawn frame
M.BLUR_ALPHA = 0.5           -- EXE 0x8004CFD4: tpage semi-transparency mode 0 = B / 2 + F / 2
-- [s12] The afterimage's add alpha for a frame of dt seconds, keeping vanilla's fade (1 - BLUR_ALPHA of the old picture
-- left per tick) at any frame rate (render only, CHOICE: vanilla adds once a 30 Hz tick).
function M.blurAddAlpha(dt)
  if not dt or dt <= 0 then return 0 end
  return math.min(1, 1 - (1 - M.BLUR_ALPHA) ^ (dt / M.TICK))
end
M.CENTRE_UP = 128            -- EXE 0x80069C54: the effect centre 0x800B4D88 = Spike's pos, y - 0x80 (32 GMod units)
M.SPARKLE_LIST = 0x119       -- EXE 0x8004BA88: 0x800698B8(0x119, 0x800B4D88). MEASURED: spawned on tick 22 after the
                             -- particle update (rgb still 0), first run on 23, first drawn on 24: the port does the same
                             -- (CatchFx onAfter)
-- [helper/victorysparkle] the pose's sparkle bursts (EXE 0x800629D4, in Spike's per-tick update, before the particle
-- system; MEASURED in the research copy, docs/victory.md "The pose's sparkle bursts"): while anim 72 plays and its
-- frame (+0x5C) % 5 == 0, effect list 0x103 at Spike's pos + (rsin(a) / 32, -rsin(a) / 32 - 128, rcos(a) / 32),
-- a = 360 x the logic counter (0x800EC350; 4096 = a turn): a point running round a tilted circle (x and up together,
-- 128 PSX each way; z 128 each way), 11.4 ticks a turn. 17 bursts (ticks 20, 25 .. 100); the last ones fade out by
-- tick ~130, while he warps out.
M.BURST_LIST = 0x103
M.ANIM_FIRST = 1089          -- GAME DATA: anim 72's first frame (range table 0x8012A45C)
M.BURST_EVERY = 5            -- EXE 0x800629E4: frame % 5 == 0 (0xCCCCCCCD / 4)
M.BURST_TURN = 360           -- EXE 0x80062A30: counter x 3 x 15 x 8
M.BURST_R = 32               -- EXE 0x80062A78: rsin / rcos >> 5 (rounded toward 0)
M.POOL = 100                 -- EXE 0x80069548: the particle pool (shared with every other effect in vanilla)
M.JINGLE = "sound/spikegmod/victory/stage_clear.ogg"   -- builder/music.py export_jingles (from the player's disc)
M.JINGLE_SOUND = 6.88        -- MEASURED: sound until 6.88 s of the 7.73 s stream (GOV2 channel 6 decode)
M.JINGLE_FILE = 7.73         -- GAME DATA: 145 sectors x 2016 samples / 37800 Hz
M.RUMBLE = "stage_clear"     -- core/rumble.lua: SetRumble(1, 180, 9) at the sparkle (EXE 0x8004BAA0)
-- Sounds by tick (PlaySe, 2-D; builder/soundexport.py names): the warp's 9 and 10 at once (EXE 0x8004BC38 / 0x8004BC40).
M.SOUNDS = {[0] = {"spawn_9", "spawn_10"}}

-- Ticks since the victory started (0-based) from the start time t0 and now (seconds), or nil when none.
function M.tick(t0, now)
  if not t0 or t0 <= 0 or not now or now < t0 then return nil end
  return math.floor((now - t0) / M.TICK + 1e-6)
end

-- The exit jump, vanilla (EXE + MEASURED): rise[r] = PSX units above the start after exit tick r (r = 0 .. 14) and
-- anim[r] = the sequence. The tick order: the flag code (0x80061250) runs before the gravity (0x8006163C) and the
-- move, which takes the velocity's whole units (MEASURED: the reads -54 -49 -43 -38 -32 | -47 -42 -36 -31 -25 -20
-- -15 -9 -4 = the moves, + 1 on the jump tick = 446).
local function trunc(x) if x < 0 then return -math.floor(-x) end return math.floor(x) end
function M.exitPath()
  local rise, anims = {[0] = 0}, {[0] = "idle"}
  local v, y, anim, t = 0, 0, "idle", 0
  for r = 1, M.WARP_AT - M.IDLE_AT - 1 do
    if anim == "idle" then
      anim, t, v = "jump_start", 0, M.EXIT_VY * 4096
      y = y + M.EXIT_LIFT
    elseif anim == "jump" and math.abs(trunc(v / 4096)) < M.EXIT_DJ then
      anim, t, v = "double_jump_start", 0, v + M.EXIT_DJ_VY * 4096
    end
    anims[r] = anim
    v = v + M.GRAVITY
    y = y - trunc(v / 4096)
    rise[r] = y
    -- the rows after the move: 8 -> 9 after 2 ticks, 53 -> 54 after 8 (MEASURED lengths)
    t = t + 1
    if anim == "jump_start" and t >= 2 then anim, t = "jump", 0
    elseif anim == "double_jump_start" and t >= 8 then anim, t = "double_jump", 0 end
  end
  return rise, anims
end
local RISE, ANIMS = M.exitPath()
M.RISE_TABLE, M.ANIM_TABLE = RISE, ANIMS
local TOP = RISE[M.WARP_AT - M.IDLE_AT - 1]

-- PSX units above the start at (fractional) victory tick kf: 0 before the exit, TOP from the warp on. Linear between
-- ticks (CHOICE: GMod draws and moves at more than 30 Hz).
function M.riseAt(kf)
  if kf == nil then return 0 end
  local r = kf - M.IDLE_AT
  if r <= 0 then return 0 end
  local last = M.WARP_AT - M.IDLE_AT - 1
  if r >= last then return TOP end
  local i = math.floor(r)
  local a, b = RISE[i] or 0, RISE[i + 1] or TOP
  return a + (b - a) * (r - i)
end

-- What the victory does at tick k: nil = none. Fields:
--   anim    true while the victory pose plays (ANIM_AT .. IDLE_AT - 1)
--   seq     the sequence to play from IDLE_AT on (idle, the exit jump, double_jump while warping and gone)
--   locked  true from ANIM_AT on (vanilla mode 9 / event 11 / mode 13 never give control back)
--   hold    true from IDLE_AT on: the position is the exit path (riseAt), not the player's move
--   warp    the exit counter t (0 = FX_AT) from WARP_AT on (-1 on WARP_AT itself)
--   draw    nil (normal), {sxz, sy} (stretched) or {hidden = true} (core/spawn_fx.lua exitDraw)
--   hidden  true from HIDE_AT on
--   gone    true from LENGTH on: the warp-out is over, he stays hidden until the gamemode clears him
--   blur    0..1 strength of the screen afterimage (24 ticks from 0), nil after
--   jingle  true on the tick the jingle starts
function M.at(k)
  if k == nil or k < 0 then return nil end
  local p = {}
  p.anim = k >= M.ANIM_AT and k < M.IDLE_AT
  p.locked = k >= M.ANIM_AT
  p.hold = k >= M.IDLE_AT
  if p.hold then p.seq = ANIMS[k - M.IDLE_AT] or M.GONE_SEQ end
  if k >= M.WARP_AT then
    p.warp = k - M.FX_AT
    local S = (SpikeGmod and SpikeGmod.SpawnFxCore) or require("spikegmod/core/spawn_fx")
    p.draw = S.exitDraw(p.warp)
  end
  p.hidden = k >= M.HIDE_AT
  p.gone = k >= M.LENGTH
  if k < M.BLUR_TICKS then p.blur = (M.BLUR_TICKS - k) / M.BLUR_TICKS end
  p.jingle = k == M.ANIM_AT
  return p
end

function M.soundsAt(k) return M.SOUNDS[k] end

-- Sounds of the exit warp by its counter t (core/spawn_fx.lua EXIT_SOUNDS: 12 at t = 1, 10 at t = 7).
function M.exitSoundsAt(t)
  local S = (SpikeGmod and SpikeGmod.SpawnFxCore) or require("spikegmod/core/spawn_fx")
  return S.exitSoundsAt(t)
end

-- Anim 72's frame at victory tick k (k in ANIM_AT .. IDLE_AT - 1), MEASURED: 1090 on tick 20 (SetAnim then the
-- first advance), 1 a tick, 1163 -> 1089 (the 72 -> 72 loop row) on tick 94.
function M.poseFrame(k)
  return M.ANIM_FIRST + (k - M.ANIM_AT + 1) % M.ANIM_FRAMES
end

-- True on the ticks a burst spawns (20, 25 .. 100).
function M.burstAt(k)
  if k == nil or k < M.ANIM_AT or k >= M.IDLE_AT then return false end
  return M.poseFrame(k) % M.BURST_EVERY == 0
end

-- The burst centre at tick k, PSX from the effect centre (Spike's pos, y - 128). The angle uses the victory tick k
-- (CHOICE: vanilla's logic counter runs from the power-on, so its phase is arbitrary; k gives every client the same).
function M.burstOffset(k)
  local a = M.BURST_TURN * k * 2 * math.pi / 4096
  local sn, cs = trunc(4096 * math.sin(a) / M.BURST_R), trunc(4096 * math.cos(a) / M.BURST_R)
  return {sn, -sn, cs}
end

-- The sparkle effect: a CatchFx state whose timeline adds list 0x119 at the end of SPARKLE_AT and the pose's bursts
-- (list 0x103) on M.burstAt ticks (tick 0 = the victory start, so the effect object and the sequence share one
-- clock), in one pool of 100 like vanilla. Step with M.step (one call per 30 Hz tick).
function M.new(seed)
  local st = F.new(seed)
  st.pool, st.slots, st.cursor = M.POOL, {}, 0   -- cursor start 0: CHOICE (vanilla: wherever it was)
  st.ticks = M.IDLE_AT
  st.onTick = function(s, k)
    if M.burstAt(k) then F.addList(s, M.BURST_LIST, M.burstOffset(k)) end   -- Spike's update runs first
  end
  st.onAfter = function(s, k)
    if k == M.SPARKLE_AT then F.addList(s, M.SPARKLE_LIST) end   -- after the particle update, as in vanilla
  end
  return st
end
M.step, M.done, M.blend = F.step, F.done, F.blend
M.SCALE = F.SCALE

-- Seconds the victory still runs after `now` for a start time t0 (0 when over / none): results screens wait this.
function M.remaining(t0, now)
  local k = M.tick(t0, now)
  if k == nil or k >= M.LENGTH then return 0 end
  return t0 + M.LENGTH * M.TICK - now
end

-- The jingle against the player's music (CHOICE: the music player pauses his song for it, then resumes it; vanilla
-- fades its level music out at tick 0 and never resumes it). js = {till} or nil; returns the new js and an action:
--   "start"  play the jingle now (pause the music first)
--   "busy"   one is already playing (several winners at once: one jingle)
function M.jingleStart(js, now)
  if js and js.till and now < js.till then return js, "busy" end
  return {till = now + M.JINGLE_SOUND}, "start"
end
-- "resume" once the jingle's sound is over (the player's music goes on), else nil.
function M.jingleTick(js, now)
  if js and js.till and now >= js.till then return nil, "resume" end
  return js, nil
end

-- "<names> win(s)!" for the players watching (CHOICE: vanilla has no text or sprite; the winner sees none).
function M.label(names)
  if type(names) ~= "table" or #names == 0 then return "" end
  if #names == 1 then return names[1] .. " wins!" end
  if #names <= 3 then return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] .. " win!" end
  return string.format("%s, %s and %d more win!", names[1], names[2], #names - 2)
end

return M
