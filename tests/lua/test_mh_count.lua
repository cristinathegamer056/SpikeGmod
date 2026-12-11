-- [helper/mhsound] Monkey Hunt countdown = vanilla Time Attack start countdown (core/mh_count.lua, EXE 0x800950E0 /
-- 0x800983E8) and its client glue in cl_init.lua (sounds on stubs).
local GM_DIR = "addon/spikegmod/gamemodes/monkeyhunt/gamemode/"
local C = dofile(GM_DIR .. "core/mh_count.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function run(from, to, step, key)
  local st, heard = {}, {}
  local t = from
  while t >= to - 1e-9 do
    for _, n in ipairs(C.step(st, key or "k", t)) do heard[#heard + 1] = {n, C.ticks(t)} end
    t = t - step
  end
  return heard
end

function T.three_beeps_a_second_apart_then_the_start_sound()
  local h = run(3.0, -0.5, 1 / 30)
  eq(#h, 4)
  eq(h[1][1], "countdown_beep"); eq(h[1][2], 90)
  eq(h[2][1], "countdown_beep"); eq(h[2][2], 60)
  eq(h[3][1], "countdown_beep"); eq(h[3][2], 30)
  eq(h[4][1], "countdown_start"); eq(h[4][2], 0)
end

function T.fast_frames_play_each_cue_once()
  local h = run(3.0, -1, 1 / 240)
  eq(#h, 4)
end

function T.a_late_joiner_skips_stale_cues_but_hears_a_fresh_one()
  local h = run(2.9, -0.5, 1 / 30)       -- first seen 3 ticks late: the "3" beep still plays
  eq(#h, 4); eq(h[1][2], 87)
  h = run(1.5, -0.5, 1 / 30)             -- 15 ticks after "2": dropped; "1" and the start play
  eq(#h, 2); eq(h[1][1], "countdown_beep"); eq(h[2][1], "countdown_start")
end

function T.a_new_round_key_resets()
  local st = {}
  eq(#C.step(st, "a", 3.0), 1)
  eq(#C.step(st, "a", 3.0), 0)
  eq(#C.step(st, "b", 3.0), 1)
end

function T.sprites_zoom_in_with_a_trail_then_flatten_and_go()
  local q = C.quads(3, 0)
  eq(#q, 4); eq(q[1].w, 31 + 250); eq(q[2].w, 31 + 125); eq(q[4].w, 31 + 31); eq(q[1].grey, 8); eq(q[1].u, 64)
  q = C.quads(3, 8)
  eq(#q, 1); eq(q[1].w, 31); eq(q[1].h, 31)
  q = C.quads(3, 14)
  eq(q[1].grey, 120)
  q = C.quads(3, 15)
  eq(#q, 1); eq(q[1].w, 256); eq(q[1].h, 5); eq(q[1].grey, 128)
  q = C.quads(3, 22)
  eq(q[1].w, 2 * (255 - 1) + 256); eq(q[1].h, 1); eq(q[1].grey, 72)
  eq(#C.quads(3, 23), 0)
  q = C.quads(0, 0)
  eq(q[1].u, 96); eq(q[1].uw, 159)
end

function T.sprite_at_follows_the_counter()
  local d, a = C.sprite_at(3.0); eq(d, 3); eq(a, 0)
  d, a = C.sprite_at(2.5); eq(d, 3); eq(a, 15)
  d, a = C.sprite_at(2.0); eq(d, 2); eq(a, 0)
  d, a = C.sprite_at(0.5); eq(d, 1); eq(a, 15)
  d, a = C.sprite_at(0); eq(d, 0); eq(a, 0)
  d, a = C.sprite_at(-0.5); eq(d, 0); eq(a, 15)
  eq(C.sprite_at(3.5), nil)
end

-- ---------------------------------------------------------------- client glue (cl_init.lua)
local function loadClient(withSounds)
  local env = setmetatable({}, {__index = _G})
  local hooks, played = {}, {}
  env.include = function() end
  env.baseclass = {Get = function() return {} end}
  env.net = {Receive = function() end}
  env.concommand = {Add = function() end}
  env.hook = {Add = function(name, id, fn) hooks[id] = fn end}
  env.timer = {Simple = function() end}
  env.GM = {}
  env.CurTime = function() return 0 end
  env.MH = {Count = C, Round = {DEFAULTS = {}}}
  env.SpikeGmod = withSounds and {SoundEvents = {Play = function(name, o)
    assert(o.self2d, "2-D"); played[#played + 1] = name end}} or {SoundEvents = {Play = function() end}}
  local chunk = assert(loadfile(GM_DIR .. "cl_init.lua"))
  setfenv(chunk, env)
  chunk()
  return env, hooks, played
end

function T.client_plays_on_the_networked_countdown_and_finishes_into_playing()
  local env, hooks, played = loadClient(true)
  assert(hooks.monkeyhunt_countdown_sounds, "Think hook")
  local cl = {s = "countdown", r = 1, te = 103}
  for i = 0, 89 do env.MH.CountdownSounds(cl, 100 + i / 30) end
  eq(#played, 3)
  env.MH.CountdownSounds({s = "playing", r = 1, te = 400}, 103 - 0.01)   -- server switched a little early
  eq(#played, 4); eq(played[4], "countdown_start")
  env.MH.CountdownSounds({s = "playing", r = 1, te = 400}, 103.2)
  eq(#played, 4, "once")
end

function T.client_without_sound_backend_is_silent()
  local env = loadClient(false)
  env.SpikeGmod = nil
  local names = env.MH.CountdownSounds({s = "countdown", r = 2, te = 3}, 0)
  eq(#names, 1)
end
return T
