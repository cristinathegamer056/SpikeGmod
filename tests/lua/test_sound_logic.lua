local L = dofile("addon/spikegmod/lua/spikegmod/core/sound_logic.lua")
local function near(a, b, eps) if math.abs(a - b) > (eps or 1e-6) then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function same(a, b)
  local sa, sb = table.concat(a, ","), table.concat(b, ",")
  if sa ~= sb then error("expected {" .. sb .. "} got {" .. sa .. "}", 2) end
end
local T = {}

-- ------------------------------------------------------------------ fade (EXE 0x80087C8C, PSX x 0.25)
function T.fade_distances_are_vanilla()
  near(L.FULL_DIST, 512); near(L.MAX_DIST, 2048)
end
function T.fade_full_then_linear_then_silent()
  near(L.gain(0), 1); near(L.gain(512), 1)
  near(L.gain(1280), 0.5)                  -- halfway between 512 and 2048
  near(L.gain(2048 - 153.6), 0.1)
  near(L.gain(2048), 0); near(L.gain(5000), 0)
end

-- ------------------------------------------------------------------ pan (far ear x (1 - |sin|))
function T.pan_in_front_is_centre()
  local p, l, r = L.pan(0, 0, 0, 100, 0)       -- camera looks +x, source straight ahead
  near(p, 0); near(l, 1); near(r, 1)
end
function T.pan_full_right_mutes_left_ear()
  local p, l, r = L.pan(0, 0, 0, 0, -100)      -- yaw 0: right is -y
  near(p, 1); near(l, 0); near(r, 1)
end
function T.pan_full_left_mutes_right_ear()
  local p, l, r = L.pan(0, 0, 90, -100, 0)     -- yaw 90 looks +y; left is -x
  near(p, -1); near(l, 1); near(r, 0)
end
function T.pan_45_degrees()
  local p, l, r = L.pan(10, 10, 0, 110, -90)   -- 45 deg to the right
  near(p, math.sqrt(0.5)); near(l, 1 - math.sqrt(0.5)); near(r, 1)
end
function T.pan_behind_is_centre_and_on_top_is_centre()
  near(L.pan(0, 0, 0, -100, 0), 0)
  near(L.pan(5, 5, 33, 5, 5), 0)
end

function T.mix_self_is_2d_full()
  local g, p, l, r = L.mix(true, {x = 0, y = 0, z = 0}, 0, {x = 9000, y = 0, z = 0})
  near(g, 1); near(p, 0); near(l, 1); near(r, 1)
end
function T.mix_others_fade_in_3d()
  local g = L.mix(false, {x = 0, y = 0, z = 0}, 0, {x = 0, y = 0, z = 1280})   -- straight up: 3D distance counts
  near(g, 0.5)
  local g2, p2 = L.mix(false, {x = 0, y = 0, z = 0}, 0, {x = 0, y = -600, z = 0})
  near(g2, (2048 - 600) / 1536); near(p2, 1)
end

-- ------------------------------------------------------------------ animation events
local EV = {
  main = {jump_start = {{0, "spike_jump"}}, run = {{4, "spike_step_a"}, {9, "spike_step_b"}}},
  club = {club_swing_1 = {{0, "club_swing"}, {0, "spike_voice_swing"}}, anim_52 = {{5, "club_swing"}}},
  net = {net_swing_start = {{5, "net_swing"}}, anim_52 = {{5, "net_swing"}}},
}

function T.threshold_maps_vanilla_frames_to_cycle()
  near(L.threshold(0, 1), 0)
  near(L.threshold(5, 10 / 30), 0.5)           -- net_swing_start: 11 frames -> duration 10/30
  near(L.threshold(2, 2 / 30), 1)              -- last frame of a 3-frame anim
  near(L.threshold(3, 0), 0)                   -- zero-length sequence: at once
end

function T.events_merge_main_and_held_gadget_only()
  same((function() local o = {} for _, e in ipairs(L.eventsFor(EV, "anim_52", "net")) do o[#o + 1] = e[2] end return o end)(), {"net_swing"})
  local none = L.eventsFor(EV, "anim_52", nil); assert(#none == 0)
  local j = L.eventsFor(EV, "jump_start", "club"); assert(#j == 1 and j[1][2] == "spike_jump")
  assert(#L.eventsFor(nil, "run", nil) == 0)
end

function T.frame0_fires_when_the_sequence_starts()
  local tr = L.newTrack()
  same(L.step(tr, "idle", 0.3, 1, {}, true), {})
  same(L.step(tr, "jump_start", 0.0, 2 / 30, EV.main.jump_start, false), {"spike_jump"})
  same(L.step(tr, "jump_start", 0.6, 2 / 30, EV.main.jump_start, false), {})
  same(L.step(tr, "jump_start", 1.0, 2 / 30, EV.main.jump_start, false), {})   -- clamped one-shot: no repeat
end

function T.frame0_fires_even_if_first_seen_late()
  local tr = L.newTrack()
  same(L.step(tr, "club_swing_1", 0.2, 7 / 30, EV.club.club_swing_1, false), {"club_swing", "spike_voice_swing"})
end

function T.midframe_fires_once_when_crossed()
  local tr = L.newTrack(); local d = 10 / 30
  same(L.step(tr, "net_swing_start", 0.0, d, EV.net.net_swing_start, false), {})
  same(L.step(tr, "net_swing_start", 0.45, d, EV.net.net_swing_start, false), {})
  same(L.step(tr, "net_swing_start", 0.5, d, EV.net.net_swing_start, false), {"net_swing"})
  same(L.step(tr, "net_swing_start", 0.9, d, EV.net.net_swing_start, false), {})
end

function T.big_step_fires_everything_in_between_in_order()
  local tr = L.newTrack(); local d = 15 / 30     -- a 16-frame run loop
  L.step(tr, "run", 0.05, d, EV.main.run, true)
  same(L.step(tr, "run", 0.95, d, EV.main.run, true), {"spike_step_a", "spike_step_b"})
end

function T.loop_wrap_fires_tail_and_head()
  local tr = L.newTrack(); local d = 15 / 30     -- step_a at 4/15 = 0.267, step_b at 9/15 = 0.6
  L.step(tr, "run", 0.1, d, EV.main.run, true)
  same(L.step(tr, "run", 0.5, d, EV.main.run, true), {"spike_step_a"})
  same(L.step(tr, "run", 0.3, d, EV.main.run, true), {"spike_step_b", "spike_step_a"})   -- wrapped past the end
end

function T.restarted_oneshot_fires_head_only()
  local tr = L.newTrack(); local d = 10 / 30
  L.step(tr, "net_swing_start", 0.0, d, EV.net.net_swing_start, false)
  same(L.step(tr, "net_swing_start", 0.3, d, EV.net.net_swing_start, false), {})
  same(L.step(tr, "net_swing_start", 0.05, d, EV.net.net_swing_start, false), {})   -- restarted before frame 5
  same(L.step(tr, "net_swing_start", 0.6, d, EV.net.net_swing_start, false), {"net_swing"})
end

function T.rerun_of_same_oneshot_refires_frame0()
  local tr = L.newTrack(); local d = 7 / 30
  same(L.step(tr, "club_swing_1", 0, d, EV.club.club_swing_1, false), {"club_swing", "spike_voice_swing"})
  L.step(tr, "club_swing_1", 1, d, EV.club.club_swing_1, false)
  same(L.step(tr, "club_swing_1", 0.02, d, EV.club.club_swing_1, false), {"club_swing", "spike_voice_swing"})
end

-- ------------------------------------------------------------------ monkeys
function T.monkey_alert_and_laugh_on_entry_only()
  local t = L.newMonkey()
  same(L.monkeyStep(t, "idle"), {})
  same(L.monkeyStep(t, "look_left_start"), {})
  same(L.monkeyStep(t, "alert"), {"monkey_alert"})
  same(L.monkeyStep(t, "alert"), {})
  local u = L.newMonkey()
  same(L.monkeyStep(u, "laugh_bend"), {"monkey_laugh"}); same(L.monkeyStep(u, "laugh_bend"), {})  -- no clock
end

function T.monkey_flight_start_is_silent_hop_and_leap_chatter()
  -- helper/monkeys2: 73 only comes with a drop (EXE 0x80034374 / 0x80034494), never on the flight start
  local t = L.newMonkey()
  L.monkeyStep(t, "alert")
  same(L.monkeyStep(t, "flee"), {})
  same(L.monkeyStep(t, "flee_2"), {})                       -- run-cycle swaps are silent (no GUESS chatter)
  same(L.monkeyStep(t, "anim_03"), {"monkey_chatter_1", "monkey_chatter_2"})  -- hop without a clock: at once
  same(L.monkeyStep(t, "flee"), {})
  same(L.monkeyStep(t, "leap_start"), {"monkey_chatter_1", "monkey_chatter_2"})
  same(L.monkeyStep(t, "leap"), {}); same(L.monkeyStep(t, "leap_land"), {})
  L.monkeyStep(t, "idle"); L.monkeyStep(t, "alert")
  same(L.monkeyStep(t, "flee"), {})
end
function T.monkey_delayed_voices_vanilla()
  near(L.LAUGH_DELAY, 1.0); near(L.HOP_VOICES[1][1], 0.1); near(L.HOP_VOICES[2][1], 20 / 30)
  local t = L.newMonkey()
  same(L.monkeyStep(t, "laugh_bend", 10.0), {})              -- 70 is queued 30 ticks (EXE 0x80036444)
  same(L.monkeyStep(t, "laugh_bend", 10.9), {})
  same(L.monkeyStep(t, "laugh_bend", 11.0), {"monkey_laugh"})
  same(L.monkeyStep(t, "laugh_bend", 12.0), {})
  same(L.monkeyStep(t, "flee", 20.0), {})
  same(L.monkeyStep(t, "anim_03", 21.0), {})                 -- hop: 68 at +3 ticks, 69 at +20 (EXE 0x80035A7C)
  same(L.monkeyStep(t, "anim_03", 21.1), {"monkey_chatter_1"})
  same(L.monkeyStep(t, "flee", 21.5), {})
  same(L.monkeyStep(t, "flee", 21.7), {"monkey_chatter_2"})
  near(L.LEAP_VOICES[1][1], 0.1); near(L.LEAP_VOICES[2][1], 12 / 30)  -- leap: 68 at +3, 69 at +12 (EXE 0x80036964)
  same(L.monkeyStep(t, "leap_start", 30.0), {})
  same(L.monkeyStep(t, "leap_start", 30.1), {"monkey_chatter_1"})
  same(L.monkeyStep(t, "leap", 30.4), {"monkey_chatter_2"})
end

function T.capture_schedule_from_the_exe_countdown()
  local c = L.CAPTURE
  assert(#c == 4)
  near(c[1].t, 0); near(c[2].t, 0.4); near(c[3].t, 16 / 30); near(c[4].t, 29 / 30)
  same(c[1].sounds, {"capture_1", "capture_2", "capture_monkey"}); assert(c[1].voice == "spike_voice_132")
  same(c[4].sounds, {"capture_5", "capture_6", "capture_7"})
  same(L.STUN, {"club_hit", "monkey_stunned"})
  assert(L.STUN_DELAY.club_hit == 0 and math.abs(L.STUN_DELAY.monkey_stunned - 0.1) < 1e-9)   -- [helper/monkeys3]
end

-- ------------------------------------------------------------------ monkey voice by type (EXE pickA / pickB)
function T.monkey_voice_by_type()
  assert(L.pickA(0x40) == "monkey_voice_82" and L.pickA(0xC0) == "monkey_voice_82")
  assert(L.pickA(0x00) == "monkey_voice_84" and L.pickA(0x140) == "monkey_voice_84")
  assert(L.pickA(0x80) == "monkey_alert" and L.pickA(0x100) == "monkey_alert")
  assert(L.pickB(0xC0) == "monkey_voice_85" and L.pickB(0x140) == "monkey_voice_87" and L.pickB(0x80) == "monkey_voice_86")
  assert(L.catchVoice(0x80) == "monkey_voice_86")             -- MEASURED 86 at a net hit (Fossil Field type 0x80)
end
function T.monkey_types_follow_the_fossil_field_mix()
  local n = {}
  for i = 1, 400 do local ty = L.monkeyType(i); n[ty] = (n[ty] or 0) + 1 end
  near(n[0x80], 300); near(n[0xC0], 100)
  assert(L.monkeyType(7) == L.monkeyType(7))
  local t = L.newMonkey(0xC0)
  same(L.monkeyStep(t, "alert"), {"monkey_voice_82"})
  same(L.monkeyStep(L.newMonkey(), "alert"), {"monkey_alert"})    -- default type 0x80 -> 83
end

-- ------------------------------------------------------------------ Spike hurt / death / landing
function T.hurt_sounds_by_kind()
  same(L.hurtSounds("fall", 10), {"spike_hurt", "spike_voice_hurt"})        -- MEASURED 67 + 137
  same(L.hurtSounds("hazard", 5), {"spike_hazard", "spike_voice_hurt"})     -- EXE 66 + 137
  same(L.hurtSounds("hit", 5), {"spike_hit_1", "spike_voice_hit"})
  same(L.hurtSounds("hit", 25), {"spike_hit_2", "spike_voice_hit"})
  same(L.hurtSounds("hit", 90), {"spike_hit_3", "spike_voice_hit"})
  same(L.DEATH, {"spike_hurt", "spike_voice_hurt"})                         -- MEASURED: death = 67 + 137 only
end
function T.hurt_waits_out_the_60_invulnerable_frames()
  near(L.HURT_COOLDOWN, 2)
  local h = L.newHurt()
  same(L.hurtStep(h, 10, "fall", 10), {"spike_hurt", "spike_voice_hurt"})
  same(L.hurtStep(h, 11.9, "hit", 10), {})
  same(L.hurtStep(h, 12.0, "hit", 10), {"spike_hit_1", "spike_voice_hit"})
end
function T.soft_landing_below_the_vanilla_fall_speed()
  near(L.SOFT_LAND_SPEED, 240)
  assert(L.landSound(100) == "spike_land_soft" and L.landSound(240) == "spike_land_soft")
  assert(L.landSound(241) == "spike_land" and L.landSound(nil) == "spike_land")
end

-- [helper/jakegrunt] per-character swap: Jake's grunt only on the double jump; fallback when not built
function T.jake_double_jump_voice_swap()
  local built = {spike_voice_double_jump = {}, jake_voice_jump = {}}
  assert(L.characterSound("spike_voice_double_jump", "jake", built) == "jake_voice_jump")
  assert(L.characterSound("spike_voice_double_jump", "spike", built) == "spike_voice_double_jump")
  assert(L.characterSound("spike_voice_double_jump", nil, built) == "spike_voice_double_jump")
  assert(L.characterSound("spike_jump", "jake", built) == "spike_jump")             -- single jump unchanged
  assert(L.characterSound("spike_voice_swing", "jake", built) == "spike_voice_swing") -- other voice lines unchanged
  assert(L.characterSound("spike_voice_double_jump", "jake", {spike_voice_double_jump = {}}) == "spike_voice_double_jump")
  assert(L.characterSound("spike_voice_double_jump", "jake", nil) == "spike_voice_double_jump")
end

return T
