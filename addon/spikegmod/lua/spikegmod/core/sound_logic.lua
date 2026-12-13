-- Pure sound logic (no GMod globals): vanilla 3D fade and pan, animation-frame sound events, monkey sound triggers,
-- capture timing. The GMod glue is lua/spikegmod/sound_events.lua. Evidence: docs/sounds_study.md,
-- research/NOTES.md "Sounds (vanilla)". Origin tags as in docs/ROADMAP.md.
local M = {}

M.FPS = 30                 -- vanilla animation frames per second (GAME DATA; the exporter writes fps 30)
M.PSX_TO_GMOD = 0.25       -- the exporter's scale (apeexport --scale 0.25)
-- EXE 0x80087C8C: gain 1 up to 2048 PSX units from the listener (Spike), linear to 0 at 0x2000, not played beyond.
M.FULL_DIST = 2048 * M.PSX_TO_GMOD   -- 512 GMod units
M.MAX_DIST = 8192 * M.PSX_TO_GMOD    -- 2048 GMod units

-- --------------------------------------------------------------------------------------------- 3D fade and pan
-- Distance (3D, GMod units) -> gain 0..1. 0 = not played (vanilla skips sounds at or beyond the max distance).
function M.gain(d)
  if d <= M.FULL_DIST then return 1 end
  if d >= M.MAX_DIST then return 0 end
  return (M.MAX_DIST - d) / (M.MAX_DIST - M.FULL_DIST)
end

-- Pan from the camera's view direction (EXE 0x80087C8C): s = sine of the angle between the camera's forward and the
-- direction listener -> source (horizontal); the far ear is scaled by (1 - |s|). camYaw in degrees (GMod: 0 = +x,
-- 90 = +y; right of yaw is (sin, -cos)). Returns pan (-1 left .. 1 right), left gain, right gain.
-- The direction uses the horizontal plane: GUESS (vanilla's cross product axes not checked).
function M.pan(lx, ly, camYaw, sx, sy)
  local dx, dy = sx - lx, sy - ly
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 1e-6 then return 0, 1, 1 end
  local r = math.rad(camYaw)
  local s = (dx * math.sin(r) - dy * math.cos(r)) / len      -- dot with the camera's right vector
  if s > 1 then s = 1 elseif s < -1 then s = -1 end
  if s >= 0 then return s, 1 - s, 1 end
  return s, 1, 1 + s
end

-- Everything one sound needs: self2d = the local player's own Spike (vanilla: Spike's sounds are 2D, centre, full).
-- Other sources: vanilla 3D fade from the listener (the local player's Spike) and pan from the camera yaw.
-- Returns gain, pan, left, right (gain 0 = do not play).
function M.mix(self2d, listener, camYaw, src)
  if self2d then return 1, 0, 1, 1 end
  local dx, dy, dz = src.x - listener.x, src.y - listener.y, src.z - listener.z
  local g = M.gain(math.sqrt(dx * dx + dy * dy + dz * dz))
  local p, l, r = M.pan(listener.x, listener.y, camYaw, src.x, src.y)
  return g, p, l, r
end

-- --------------------------------------------------------------------------------------------- animation events
-- Vanilla (EXE 0x80064454): an event (anim, frame, sound) plays when that anim reaches that frame. Spike's main list
-- is walked always and the held gadget's list as well (EXE 0x80063508 / 0x80063528).
-- Cycle threshold of a vanilla frame in a Source sequence: frame k is at k / FPS seconds; Source's duration is
-- (frames - 1) / fps, so cycle = (k / FPS) / duration. A zero-length sequence plays all its events at once.
function M.threshold(frame, dur)
  if not dur or dur <= 0 then return 0 end
  local th = (frame / M.FPS) / dur
  if th > 1 and th <= 1 + 1e-6 then th = 1 end
  return th
end

-- events = data.anim_events (generated), seq = sequence name, gadget = "club" | "net" | nil. -> merged list.
function M.eventsFor(events, seq, gadget)
  local out = {}
  if not events or not seq then return out end
  local lists = {events.main}
  if gadget and events[gadget] then lists[2] = events[gadget] end
  for _, l in ipairs(lists) do
    local e = l[seq]
    if e then for _, x in ipairs(e) do out[#out + 1] = x end end
  end
  return out
end

function M.newTrack() return {seq = nil, cycle = 0} end

-- One observation of the playing sequence. evs = {{frame, sound}, ...}; loops = the sequence loops.
-- Returns the sound names whose frame was reached since the last observation (in list order).
--   new sequence        -> events with threshold <= cycle (frame-0 events at once)
--   same, cycle forward -> threshold in (previous, cycle]
--   same, cycle back    -> a looping sequence wrapped: (previous, 1] then [0, cycle];
--                          a one-shot restarted: [0, cycle] only (its unplayed tail is dropped)
function M.step(track, seq, cycle, dur, evs, loops)
  local fired = {}
  local prev = track.cycle or 0
  local function add(lo, loIncl, hi)
    for _, e in ipairs(evs or {}) do
      local th = M.threshold(e[1], dur)
      if th <= hi and (th > lo or (loIncl and th >= lo)) then fired[#fired + 1] = e[2] end
    end
  end
  if seq ~= track.seq then
    add(0, true, cycle)
  elseif cycle + 1e-6 < prev then
    if loops then add(prev, false, 1) end
    add(0, true, cycle)
  elseif cycle > prev then
    add(prev, false, cycle)
  end
  track.seq, track.cycle = seq, cycle
  return fired
end

-- --------------------------------------------------------------------------------------------- monkeys
-- Monkey sounds on the AI moments, seen as the monkey's sequence changes (docs/monkeys_study.md section 5):
--   alert (monkey anim 6)            -> pickA by type (83 for 0x80, MEASURED x4; EXE 0x800356C0)
--   laugh_bend (range 21)            -> monkey_laugh (70) 30 ticks after the laugh starts (EXE 0x80036444 queues it
--                                       with delay 30; MEASURED with the laugh). Before helper/monkeys the brain never
--                                       played the laugh (a look always went back to idle), so it was never heard.
--   [helper/monkeys2] flee / flee_2 start: NO sound. 73 (monkey_flee_cry) is queued at exactly two EXE sites, both
--                                       drops: 0x80034374 (0x8003429C, peel / bomb dropped during flee_2, picker B) and
--                                       0x80034494 (0x8003440C, state 0x1B crate); every 0x80033744 caller was checked.
--                                       The "73 around flee anims 2 / 7" MEASURED in Fossil Field was the peel drop
--                                       (its monkeys have g2 10 %). spike_monkey.lua plays 73 with the drop event.
--   leap_start (range 33)            -> chatter 68 at +3 ticks, 69 at +12 (EXE 0x80036964: QueueSe3D(68, 3),
--                                       QueueSe3D(69, last - first of range 33)) [helper/monkeys2]
--   flee hop (anim_03, range 3)      -> chatter 68 at +3 ticks, 69 at +20 ticks (the hop's length) (EXE 0x80035A7C:
--                                       QueueSe3D(68, 3), QueueSe3D(69, anim length)). The hop is the only flee
--                                       chatter (replaces the GUESS "chatter per run-cycle swap").
M.FLEE = {flee = true, flee_2 = true}
M.FLIGHT = {flee = true, flee_2 = true, anim_03 = true, leap_start = true, leap = true, leap_land = true, look_back_start = true, look_back = true, look_back_end = true}
M.CHATTER = {"monkey_chatter_1", "monkey_chatter_2"}
M.LAUGH_DELAY = 30 / 30
M.HOP_VOICES = {{3 / 30, "monkey_chatter_1"}, {20 / 30, "monkey_chatter_2"}}
M.LEAP_VOICES = {{3 / 30, "monkey_chatter_1"}, {12 / 30, "monkey_chatter_2"}}   -- helper/monkeys2

-- Monkey voice by monkey type (EXE): the u16 param at +0 of the monkey's level record (*(0x800B4CF0) + 0x88 * n).
--   pickA 0x800356C0 (alert-type moments): 0x40 / 0xC0 -> 82, 0x00 / 0x140 -> 84, else 83
--   pickB 0x80035750:                      0x40 / 0xC0 -> 85, 0x00 / 0x140 -> 87, else 86
function M.pickA(ty)
  if ty == 0x40 or ty == 0xC0 then return "monkey_voice_82" end
  if ty == 0x00 or ty == 0x140 then return "monkey_voice_84" end
  return "monkey_alert"                                       -- 83
end
function M.pickB(ty)
  if ty == 0x40 or ty == 0xC0 then return "monkey_voice_85" end
  if ty == 0x00 or ty == 0x140 then return "monkey_voice_87" end
  return "monkey_voice_86"
end
-- Types of our monkeys. GAME DATA: Fossil Field's records (disc entry 91 at 0xD1E0: u16 last index, 4 x 0x88 bytes,
-- name at +0x6E): Noonan, Jorjy, Nati = 0x80, Shaq = 0xC0 (RAM 0x801611E2 agrees). Our monkeys have no level record:
-- CHOICE = the same 3 : 1 mix, fixed per entity index so every client picks the same voice. The snow / suit outfits'
-- levels' records were not located: same mix (GUESS).
M.FOSSIL_FIELD_TYPES = {0x80, 0x80, 0x80, 0xC0}
function M.monkeyType(entIndex)
  return M.FOSSIL_FIELD_TYPES[(entIndex or 0) % #M.FOSSIL_FIELD_TYPES + 1]
end

function M.newMonkey(ty) return {seq = nil, fleeing = false, type = ty or 0x80, queue = {}} end

-- now (s, optional): with a clock, delayed voices are queued and come out of a later call at their time (call every
-- frame); without one they play at once (old callers).
function M.monkeyStep(t, seq, now)
  local out = {}
  t.queue = t.queue or {}
  local function later(delay, name)
    if now then t.queue[#t.queue + 1] = {now + delay, name} else out[#out + 1] = name end
  end
  if now then
    local keep = {}
    for _, q in ipairs(t.queue) do if q[1] <= now + 1e-9 then out[#out + 1] = q[2] else keep[#keep + 1] = q end end
    t.queue = keep
  end
  if seq == t.seq then return out end
  if seq == "alert" then out[#out + 1] = M.pickA(t.type)
  elseif seq == "laugh_bend" then later(M.LAUGH_DELAY, "monkey_laugh")
  elseif seq == "anim_03" then for _, v in ipairs(M.HOP_VOICES) do later(v[1], v[2]) end
  elseif seq == "leap_start" then for _, v in ipairs(M.LEAP_VOICES) do later(v[1], v[2]) end  -- helper/monkeys2
  end
  if M.FLIGHT[seq] then t.fleeing = true else t.fleeing = false end
  t.seq = seq
  return out
end

-- Net catch: the caught monkey's pickB voice, 3D at the monkey. MEASURED: 86 (= pickB of a 0x80 monkey) right after
-- the net hit a Fossil Field monkey; that it is pickB at every catch is a GUESS.
function M.catchVoice(ty) return M.pickB(ty) end

-- Club hits a monkey: 78 (EXE 0x80035CB0, 3D) and the monkey's cry 71 (MEASURED together, x2).
M.STUN = {"club_hit", "monkey_stunned"}
-- [helper/monkeys3] timing (EXE 0x80035BD0): 78 plays at once (Play3D 0x80087A20), the cry 71 is QUEUED with delay 3
-- (0x80033744(0x47, 3)): 3 ticks later. Seconds per sound.
M.STUN_DELAY = {club_hit = 0, monkey_stunned = 3 / 30}

-- Capture (EXE 0x8006C6D4, 2D PlaySe): a countdown byte (RAM 0x800BAD80) starts at 30 and drops by one per call:
-- 30 -> 54 + 55, 18 -> 56, 14 -> 57, 1 -> 58 + 59 + 60. 82 (EXE 0x8004BCA4) and Spike's voice 132 were MEASURED at
-- the catch. Seconds assume one call per 30 Hz game tick: GUESS (the caller's rate was not checked).
M.CAPTURE = {
  {t = 0, sounds = {"capture_1", "capture_2", "capture_monkey"}, voice = "spike_voice_132"},
  {t = (30 - 18) / 30, sounds = {"capture_3"}},
  {t = (30 - 14) / 30, sounds = {"capture_4"}},
  {t = (30 - 1) / 30, sounds = {"capture_5", "capture_6", "capture_7"}},
}

-- --------------------------------------------------------------------------------------------- Spike hurt / death
-- Vanilla (research/NOTES.md "Sounds (vanilla), part 2"): fall damage = 67 + voice 137 (MEASURED); hazard floor
-- (surface 0x0A) = 66 + 137 (EXE 0x80066FC8); hit by an attack of strength 1 / 2 / 3 = 52 / 51 / 53 + voice 139
-- (EXE 0x80062508, 0x8006C2E8); death = 67 + 137 only (MEASURED). Damage(n) sets 60 invulnerable frames (EXE
-- 0x8005E6F0, +0xEA): no second hurt sound before they run out (frames at M.FPS: GUESS on the unit).
-- GMod damage has no vanilla equivalent beyond falls: CHOICE mapping
--   fall damage                                   -> fall (67 + 137)
--   burn / acid / shock / poison / radiation / drown -> hazard (66 + 137)   (vanilla's damaging floors)
--   anything else, by amount (GMod HP 100 = 5 vanilla HP): < 20 -> strength 1, < 40 -> strength 2, else 3 (+ 139)
M.HURT_COOLDOWN = 60 / M.FPS
M.HIT_STRENGTH_DMG = {20, 40}     -- CHOICE
function M.hurtSounds(kind, amount)
  if kind == "fall" then return {"spike_hurt", "spike_voice_hurt"} end
  if kind == "hazard" then return {"spike_hazard", "spike_voice_hurt"} end
  local a = amount or 0
  local hit = a < M.HIT_STRENGTH_DMG[1] and "spike_hit_1" or a < M.HIT_STRENGTH_DMG[2] and "spike_hit_2" or "spike_hit_3"
  return {hit, "spike_voice_hit"}
end
M.DEATH = {"spike_hurt", "spike_voice_hurt"}

-- One player's hurt state: returns the sounds for a damage event at time `now` (empty while invulnerable).
function M.newHurt() return {untilT = -math.huge} end
function M.hurtStep(h, now, kind, amount)
  if now < h.untilT then return {} end
  h.untilT = now + M.HURT_COOLDOWN
  return M.hurtSounds(kind, amount)
end

-- --------------------------------------------------------------------------------------------- landing
-- EXE 0x80066770: soft landing 18 when the fall speed (Spike +0x34) <= 0x20, else 19. Units: PSX units per game frame
-- at M.FPS -> GMod units/s (GUESS: per-frame unit at 30 Hz not checked): 0x20 * 0.25 * 30 = 240 u/s.
M.SOFT_LAND_SPEED = 0x20 * M.PSX_TO_GMOD * M.FPS
function M.landSound(fallSpeed)
  if fallSpeed and fallSpeed <= M.SOFT_LAND_SPEED then return "spike_land_soft" end
  return "spike_land"
end

-- --------------------------------------------------------------------------------------------- per-character swaps
-- [helper/jakegrunt] A playable character's own sound in place of one of Spike's (docs/jake.md section 4/5). Jake:
-- his jump grunt (SE 177, built as jake_voice_jump from the race bank DAT 27 g0 i5) in place of Spike's double-jump
-- voice (133). Vanilla's CPU Jake grunts on EVERY jump (MEASURED); the player's Jake only on the double jump (user
-- 2026-12-13, NOT VANILLA timing). Single jumps and every other sound stay Spike's.
M.CHARACTER_SOUNDS = {
  jake = {spike_voice_double_jump = "jake_voice_jump"},
}
-- name, character ("spike" / "jake" / nil), the sound table -> the name to play. Falls back to `name` when the
-- character has no swap or its sound was not built.
function M.characterSound(name, character, sounds)
  local t = character and M.CHARACTER_SOUNDS[character]
  local alt = t and t[name]
  if alt and sounds and sounds[alt] then return alt end
  return name
end

return M
