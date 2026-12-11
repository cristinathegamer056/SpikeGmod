-- Vanilla pad vibration (pure Lua, no GMod API). The glue is spikegmod/rumble.lua; the pad side is the optional
-- spikepad module (docs/input.md). Source: the EXE (boot code in the research RAM dump, disassembly
-- wt/controlsstudy-scratch/all.asm), research/NOTES.md "Rumble (vanilla)".
--
-- Vanilla: SetRumble(motor, value, ticks) 0x80014168 (only when the vibration option byte 0x800F4488 is on and the
-- pad is stable) writes the DualShock actuator bytes 0x800E5468 + motor (sent by PadSetAct 0x8002B8EC) and a
-- countdown at 0x800E546A + motor. Motor 0 = the small motor (on/off), motor 1 = the large motor (0-255). The
-- countdowns drop by 1 per call of the pad routine 0x8001325C (0x80014004..0x8001405C) and clear the motor at 0.
-- A new call replaces that motor's value and countdown; the two motors run independently.
local M = {}

-- GUESS: one countdown step = one game logic tick (1/30 s). The pad routine is called from gameplay (0x8005BFCC);
-- its call rate was not measured.
M.TICK = 1 / 30
-- GUESS: the PS1 small motor has no strength (on/off); the pad's weak (right, high-frequency) motor runs at this.
M.SMALL_ON = 255

-- Events of Spike for Garry's Mod that have a vanilla rumble call. motor "large" -> the pad's left (strong) motor,
-- "small" -> the right (weak) motor. Values and ticks are the EXE's immediate arguments.
M.EVENTS = {
  -- Hit by an attack of strength 1-3 (Damage(1) + hit anims via 0x8006C2E8, voice 139).
  hurt = {motor = "large", value = 150, ticks = 12, src = "EXE 0x80062540"},
  -- Landing after a long fall (landing handler 0x80066770, fall counter +0xFC >= 6, Damage(1)).
  fall_damage = {motor = "large", value = 240, ticks = 8, src = "EXE 0x800667C0 / 0x80066818"},
  -- Hazard surface (surface handler 0x80066FC8, Damage(1)). Not separate in GMod yet (no hazard surfaces).
  hazard = {motor = "large", value = 240, ticks = 5, src = "EXE 0x80067310"},
  -- Normal landing (+0x34 > 0x20: the branch that plays landing sound 19; soft landings play 18, no rumble).
  land = {motor = "small", value = 1, ticks = 1, src = "EXE 0x8006685C"},
  -- Club held (gadget 0) and one of the contact pointers 0x800F516C / 0x800F5170 set (object +0x2C non-zero);
  -- both are cleared right after. Purpose GUESS: the club touching something. Wired to a club stun here.
  club_contact = {motor = "small", value = 1, ticks = 1, src = "EXE 0x800631A0 / 0x800631D0", guess = true},
  -- Slingback shot: SetRumble(1, 110, 4) from the projectile spawner on every shot (EXE 0x80085254, docs/slingback.md).
  sling_fire = {motor = "large", value = 110, ticks = 4, src = "EXE 0x80085254"},
  -- Monkey Radar signal: SetRumble(1, 40 + 4 n, 2) every tick sound 38 is already playing (EXE 0x80099D70,
  -- docs/radar.md). The value depends on the signal n: the caller passes it (core/radar.lua rumble_value); 40 = n 0.
  radar_signal = {motor = "large", value = 40, ticks = 2, src = "EXE 0x80099D70", variable = true},
  -- Super Hoop charged (helper/hoop, docs/hoop.md): SetRumble(1, min(trunc(256 c / 320), 120), 2) every tick of state 1
  -- while the counter c (after its -3) is >= 0 (EXE 0x80098B6C..0x80098BA0). The caller passes the value.
  hoop_charge = {motor = "large", value = 120, ticks = 2, src = "EXE 0x80098B9C", variable = true},
  -- Sky Flyer (helper/flyer, docs/flyer.md): action 6 = ground take-off SetRumble(1, 255, 20); action 7 on its lift
  -- tick (counter < FLY_T) SetRumble(1, 140, 5), on every later tick of anims 131 / 132 SetRumble(1, 80, 5). Action 7
  -- runs right after action 6 on the take-off tick, so the 255 is replaced at once (vanilla too).
  flyer_takeoff = {motor = "large", value = 255, ticks = 20, src = "EXE 0x80065EBC"},
  flyer_lift = {motor = "large", value = 140, ticks = 5, src = "EXE 0x80065F14"},
  flyer_glide = {motor = "large", value = 80, ticks = 5, src = "EXE 0x80065FA8"},
  -- Magic Punch (helper/punch, docs/punch.md): the glove body touched a hit object, SetRumble(1, 200, 4)
  punch_hit = {motor = "large", value = 200, ticks = 4, src = "EXE 0x8007A720"},
  -- [helper/sounds2] Water Net shot (R3 while swimming, docs/waternet.md): SetRumble(1, 255, 6)
  waternet_shot = {motor = "large", value = 255, ticks = 6, src = "EXE 0x8007C6AC"},
  -- [helper/victory] stage clear / race win (docs/victory.md): camera script "stage_clear" command 22 3 (0x8004BA88)
  -- SetRumble(1, 180, 9) with the sparkle. Fired on the winner's own client (spikegmod/victory.lua), no net id.
  stage_clear = {motor = "large", value = 180, ticks = 9, src = "EXE 0x8004BAA0"},
}

-- No vanilla rumble (EXE: no call to 0x80014168 is reachable from the club 0x8009A800 or net 0x80098FEC gadget
-- code): club swing, club spin, net swing, catching a monkey. (docs/controls_study.md listed 0x8009A000 /
-- 0x80098B9C / 0x80065FB0 as club / net / spin: they belong to gadget 2, gadget 4 and a stick-rotation state of
-- another gadget; see research/NOTES.md "Rumble (vanilla)".)

function M.new() return {large = {v = 0, t = 0}, small = {v = 0, t = 0}} end

-- Start event `name` at time `now` (seconds). value: only for events marked variable (the radar). Returns false for
-- an unknown event.
function M.fire(st, name, now, value)
  local e = M.EVENTS[name]
  if not e then return false end
  local v = e.value
  if e.variable and value then v = math.max(0, math.min(255, math.floor(value))) end
  st[e.motor] = {v = v, t = now + e.ticks * M.TICK}
  return true
end

-- What the pad should do at `now`: left (0-255), right (0-255), seconds until the next change (nil = nothing
-- running). The glue sends Rumble(left, right, seconds) whenever left/right change.
function M.output(st, now)
  local left, right, nextT = 0, 0, nil
  if st.large.v > 0 and now < st.large.t then
    left = math.min(255, st.large.v)
    nextT = st.large.t
  end
  if st.small.v > 0 and now < st.small.t then
    right = M.SMALL_ON
    if not nextT or st.small.t < nextT then nextT = st.small.t end
  end
  return left, right, nextT and (nextT - now) or nil
end

return M
