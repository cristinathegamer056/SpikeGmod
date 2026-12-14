-- lua/spikegmod/sound_events.lua (client glue) against GMod stubs: registration from the generated table, frame
-- triggering from the playing sequence/cycle, gadget lists, landing, gadget switch, monkeys, stun/catch messages.
local T = {}

local function vec(x, y, z)
  local v = {x = x or 0, y = y or 0, z = z or 0}
  return setmetatable(v, {__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end})
end

local DATA = {
  sounds = {
    spike_jump = {file = "spikegmod/spike/jump.wav", volume = 0.31, channel = "CHAN_BODY", id = 17, kind = "raw"},
    spike_land = {file = "spikegmod/spike/land.wav", volume = 0.4, channel = "CHAN_BODY", id = 19, kind = "raw"},
    spike_step_a = {file = "spikegmod/spike/step_a.wav", volume = 0.3, channel = "CHAN_BODY", id = 49, kind = "raw"},
    spike_step_b = {file = "spikegmod/spike/step_b.wav", volume = 0.3, channel = "CHAN_BODY", id = 50, kind = "raw"},
    spike_voice_swing = {file = "spikegmod/spike/voice_swing.wav", volume = 0.5, channel = "CHAN_VOICE", id = 134, kind = "raw"},
    spike_voice_132 = {file = "spikegmod/spike/voice_132.wav", volume = 0.4, channel = "CHAN_VOICE", id = 132, kind = "raw"},
    spike_gadget_switch = {file = "spikegmod/spike/gadget_switch.wav", volume = 0.4, channel = "CHAN_ITEM", id = 36, kind = "raw"},
    club_swing = {file = "spikegmod/club/swing.wav", volume = 0.31, channel = "CHAN_WEAPON", id = 20, kind = "raw"},
    club_hit = {file = "spikegmod/club/hit.wav", volume = 0.5, channel = "CHAN_BODY", id = 78, kind = "render"},
    net_swing = {file = "spikegmod/net/swing.wav", volume = 0.39, channel = "CHAN_WEAPON", id = 26, kind = "raw"},
    monkey_alert = {file = "spikegmod/monkey/alert.wav", volume = 0.5, channel = "CHAN_VOICE", id = 83, kind = "render"},
    monkey_stunned = {file = "spikegmod/monkey/stunned.wav", volume = 0.45, channel = "CHAN_VOICE", id = 71, kind = "raw"},
    capture_1 = {file = "spikegmod/capture/capture_1.wav", volume = 0.5, channel = "CHAN_STATIC", id = 54, kind = "render"},
    spike_land_soft = {file = "spikegmod/spike/land_soft.wav", volume = 0.4, channel = "CHAN_BODY", id = 18, kind = "raw"},
    spike_hurt = {file = "spikegmod/spike/hurt.wav", volume = 0.6, channel = "CHAN_BODY", id = 67, kind = "raw"},
    spike_voice_hurt = {file = "spikegmod/spike/voice_hurt.wav", volume = 0.6, channel = "CHAN_VOICE", id = 137, kind = "raw"},
    monkey_voice_82 = {file = "spikegmod/monkey/voice_82.wav", volume = 0.5, channel = "CHAN_VOICE", id = 82, kind = "render"},
    monkey_voice_86 = {file = "spikegmod/monkey/voice_86.wav", volume = 0.5, channel = "CHAN_VOICE", id = 86, kind = "render"},
    radar_idle = {file = "spikegmod/radar/idle.wav", volume = 0.6, channel = "CHAN_ITEM", id = 37, kind = "raw",
                  loop_file = "spikegmod/radar/idle_loop.wav"},   -- [helper/sounds2]
  },
  anim_events = {
    main = {jump_start = {{0, "spike_jump"}}, run = {{4, "spike_step_a"}, {9, "spike_step_b"}}},
    club = {club_swing_1 = {{0, "club_swing"}, {0, "spike_voice_swing"}}},
    net = {net_swing_start = {{5, "net_swing"}}},
  },
}

local function fakeEnt(o)
  o.valid = true
  o.pos = o.pos or vec()
  o.seq = o.seq or "idle"; o.cycle = o.cycle or 0
  o.dur = o.dur or {idle = 1, jump_start = 2 / 30, run = 15 / 30, club_swing_1 = 7 / 30, net_swing_start = 10 / 30, alert = 0.4}
  o.loops = o.loops or {idle = true, run = true}
  local e = {}
  function e:IsValid() return o.valid end
  function e:GetPos() return o.pos end
  function e:EntIndex() return o.index or 5 end
  function e:GetSequence() return o.seq end
  function e:GetSequenceName(s) return s end
  function e:GetCycle() return o.cycle end
  function e:SequenceDuration(s) return o.dur[s] or 1 end
  function e:GetSequenceInfo(s) return {flags = o.loops[s] and 1 or 0} end
  function e:GetModel() return o.model or "models/spikegmod/spike.mdl" end
  function e:GetActiveWeapon() return o.wep end
  function e:OnGround() return o.ground ~= false end
  function e:GetVelocity() return vec(0, 0, o.vz or -400) end
  function e:GetMoveType() return 2 end
  function e:WaterLevel() return 0 end
  function e:Alive() return true end
  function e:EyeAngles() return {y = o.yaw or 0} end
  function e:EmitSound(...) o.emitted = {...} end
  function e:GetCaught() return false end
  function e:GetNWString(k, d) return (o.nw and o.nw[k]) or d end   -- [helper/clubspin]
  e.o = o
  return e
end

local function weapon(cls) return {IsValid = function() return true end, GetClass = function() return cls end} end

-- Load sound_events.lua as the client with the given data table (nil = built without sounds).
local function load(data)
  local env = {hooks = {}, played = {}, timers = {}, nets = {}, added = {}, now = 0, players = {}, monkeys = {}}
  SERVER, CLIENT = false, true
  SpikeGmod = {Log = function() end, IsSpike = function(p) return p.o.spike ~= false end}
  SpikeGmod.SoundLogic = dofile("addon/spikegmod/lua/spikegmod/core/sound_logic.lua")
  CHAN_AUTO, CHAN_WEAPON, CHAN_VOICE, CHAN_ITEM, CHAN_BODY, CHAN_STATIC = 0, 1, 2, 3, 4, 6
  MOVETYPE_NOCLIP = 8
  NULL = {IsValid = function() return false end}
  vector_origin = vec()
  IsValid = function(x) return x ~= nil and x.IsValid ~= nil and x:IsValid() end
  CurTime = function() return env.now end
  bit = {band = function(a, b)
           local r, p = 0, 1
           while a > 0 and b > 0 do
             if a % 2 == 1 and b % 2 == 1 then r = r + p end
             a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
           end
           return r
         end,
         bor = function(...)
           local r = 0
           for _, x in ipairs({...}) do r = r + x - bit.band(r, x) end
           return r
         end}
  env.cvars = {spike_sound = "1", spike_sound_backend = "bass"}
  CreateClientConVar = function(n, d)
    return {GetBool = function() return env.cvars[n] == "1" end, GetString = function() return env.cvars[n] end}
  end
  file = {Exists = function(f) return f == "spikegmod/sound_data.lua" and data ~= nil end}
  include = function(f) assert(f == "spikegmod/sound_data.lua"); return data end
  sound = {
    Add = function(t) env.added[t.name] = t end,
    PlayFile = function(path, flags, cb)
      local ch = {IsValid = function() return true end, Stop = function(c) c.stopped = true end,
                  SetVolume = function(c, v) c.vol = v end, SetPan = function(c, p) c.pan = p end,
                  SetPlaybackRate = function(c, r) c.rate = r end, EnableLooping = function(c, b) c.looping = b end,
                  Play = function(c) env.played[#env.played + 1] = {path = path, vol = c.vol, pan = c.pan, flags = flags, ch = c} end}
      if env.deferPlayFile then env.pending = function() cb(ch) end else cb(ch) end
    end,
    Play = function(...) env.soundPlay = {...} end,
  }
  hook = {Add = function(ev, id, fn) env.hooks[ev] = fn end, Run = function() end}
  net = {Receive = function(n, fn) env.nets[n] = fn end}
  timer = {Simple = function(t, fn) env.timers[#env.timers + 1] = {t = t, fn = fn} end}
  player = {GetAll = function() return env.players end}
  ents = {FindByClass = function(c) assert(c == "spike_monkey*"); return env.monkeys end}
  LocalPlayer = function() return env.me end
  local M = dofile("addon/spikegmod/lua/spikegmod/sound_events.lua")
  env.M = M
  env.think = function(dt) env.now = env.now + (dt or 0.016); env.hooks.Think() end
  return env
end

local function names(M, idx)
  return table.concat(M.LogNames(idx), ",")
end
local function eq(a, b) if a ~= b then error("expected [" .. tostring(b) .. "] got [" .. tostring(a) .. "]", 2) end end

-- [helper/clubspin] the club spin's grunt + hum (core/club_spin.lua): from SpikeSwingSeq, for every player.
local function loadSpin()
  local d = {sounds = {}, anim_events = DATA.anim_events}
  for k, v in pairs(DATA.sounds) do d.sounds[k] = v end
  d.sounds.club_spin = {file = "spikegmod/club/spin.wav", volume = 0.2221, channel = "CHAN_WEAPON", id = 61, kind = "raw",
                        loop_file = "spikegmod/club/spin_loop.wav"}
  local env = load(d)
  SpikeGmod.ClubSpin = dofile("addon/spikegmod/lua/spikegmod/core/club_spin.lua")
  return env
end
local function spinSeq(ent, seq) ent.o.nw = ent.o.nw or {}; ent.o.nw.SpikeSwingSeq = seq end
local function liveLoops(env)
  local n = 0
  for _, p in ipairs(env.played) do if p.flags == "noplay noblock" and not p.ch.stopped then n = n + 1 end end
  return n
end

function T.club_spin_grunt_once_and_hum_through_the_spin_ends()
  local env = loadSpin()
  env.me = fakeEnt({index = 1, wep = weapon("spike_club")}); env.players = {env.me}
  env.think()
  spinSeq(env.me, "club_swing_2"); env.think()
  eq(names(env.M, 1), "")
  spinSeq(env.me, "club_spin_cw"); env.think()            -- 134 -> 138: action 18 (grunt) + hum starts
  eq(names(env.M, 1), "spike_voice_132,club_spin")
  local hum = env.played[#env.played]
  eq(hum.path, "sound/spikegmod/club/spin_loop.wav"); assert(hum.ch.looping, "looped"); eq(hum.vol, 0.2221)
  for _ = 1, 5 do env.think() end                          -- 138 -> 138: nothing new
  spinSeq(env.me, "club_spin_ccw"); env.think()           -- port-only turn round: no second grunt
  spinSeq(env.me, "club_spin_end_ccw"); env.think()       -- 139 -> 141: action 0, hum keeps going
  eq(names(env.M, 1), "spike_voice_132,club_spin")
  eq(liveLoops(env), 1)
  spinSeq(env.me, "club_swing_4"); env.think()            -- 129: hum stops (EXE 0x8009A9FC)
  assert(hum.ch.stopped, "hum stopped"); eq(liveLoops(env), 0)
  spinSeq(env.me, "club_spin_cw"); env.think()            -- 129 -> 138: action 18 again
  eq(names(env.M, 1), "spike_voice_132,club_spin,spike_voice_132,club_spin")
  eq(liveLoops(env), 1)
end

function T.club_spin_heard_from_other_players_3d_and_stops_when_they_go()
  local env = loadSpin()
  env.me = fakeEnt({index = 1, wep = weapon("spike_club")})
  local a = fakeEnt({index = 2, wep = weapon("spike_club"), pos = vec(600, 0, 0)})
  local b = fakeEnt({index = 3, wep = weapon("spike_club"), pos = vec(100, 0, 0)})
  env.players = {env.me, a, b}
  env.think()
  spinSeq(a, "club_spin_cw"); spinSeq(b, "club_spin_ccw"); env.think()
  eq(names(env.M, 2), "spike_voice_132,club_spin"); eq(names(env.M, 3), "spike_voice_132,club_spin")
  eq(names(env.M, 1), "")
  eq(liveLoops(env), 2)
  local vols = {}
  for _, p in ipairs(env.played) do if p.flags == "noplay noblock" then vols[#vols + 1] = p.vol end end
  assert(vols[1] < 0.2221 and vols[2] == 0.2221, "3-D fade by distance (600 u faded, 100 u full)")
  a.o.valid = false; env.players = {env.me, b}; env.think()   -- a left mid-spin
  eq(liveLoops(env), 1)
  b.o.spike = false; env.think()                              -- b no longer Spike
  eq(liveLoops(env), 0)
end

function T.registers_every_sound_from_the_table()
  local env = load(DATA)
  local n = 0
  for name, s in pairs(DATA.sounds) do
    local a = env.added["spikegmod." .. name]
    assert(a and a.sound == s.file and a.volume == s.volume and a.pitch == 100, name)
    n = n + 1
  end
  eq(#env.M.Registered(), n)
  eq(env.added["spikegmod.club_swing"].channel, CHAN_WEAPON)
end

function T.no_data_means_no_sounds_and_no_errors()
  local env = load(nil)
  eq(#env.M.Registered(), 0)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think()
  eq(#env.played, 0)
end

function T.own_jump_is_2d_full_volume_at_frame0()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think()
  env.me.o.seq, env.me.o.cycle = "jump_start", 0
  env.think()
  eq(names(env.M, 1), "spike_jump")
  local p = env.played[#env.played]
  eq(p.path, "sound/spikegmod/spike/jump.wav"); eq(p.vol, 0.31); eq(p.pan, 0)
end

function T.club_swing_only_with_the_club_and_net_on_frame5()
  local env = load(DATA)
  env.me = fakeEnt({index = 1, wep = weapon("spike_club")}); env.players = {env.me}
  env.think()
  env.me.o.seq, env.me.o.cycle = "club_swing_1", 0.0
  env.think()
  eq(names(env.M, 1), "club_swing,spike_voice_swing")
  env.M.ClearLog()
  env.me.o.wep = weapon("spike_net")
  env.me.o.seq, env.me.o.cycle = "net_swing_start", 0.0; env.think()
  eq(names(env.M, 1), "spike_gadget_switch")              -- gadget to gadget
  env.me.o.cycle = 0.4; env.think(); eq(names(env.M, 1), "spike_gadget_switch")
  env.me.o.cycle = 0.55; env.think(); eq(names(env.M, 1), "spike_gadget_switch,net_swing")
  env.M.ClearLog()
  env.me.o.wep = nil                                       -- no gadget: club list not walked
  env.me.o.seq, env.me.o.cycle = "club_swing_1", 0; env.think()
  eq(names(env.M, 1), "")
end

-- helper/gadgetfix: club -> each newer gadget plays the switch sound too (it was silent: GADGET had 4 entries)
function T.switch_sound_for_the_newer_gadgets()
  for _, cls in ipairs({"spike_hoop", "spike_flyer", "spike_punch", "spike_rccar"}) do
    local env = load(DATA)
    env.me = fakeEnt({index = 1, wep = weapon("spike_club")}); env.players = {env.me}
    env.me.o.seq, env.me.o.cycle = "idle", 0
    env.think(); env.M.ClearLog()
    env.me.o.wep = weapon(cls); env.think()
    eq(names(env.M, 1), "spike_gadget_switch", cls)
  end
end

function T.first_take_out_is_silent()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think()
  env.me.o.wep = weapon("spike_club"); env.think()
  eq(names(env.M, 1), "")
end

function T.run_steps_follow_the_cycle()
  local env = load(DATA)
  env.me = fakeEnt({index = 1, seq = "run", cycle = 0}); env.players = {env.me}
  env.think()
  for _, c in ipairs({0.2, 0.3, 0.5, 0.65, 0.9, 0.1, 0.3}) do env.me.o.cycle = c; env.think() end
  eq(names(env.M, 1), "spike_step_a,spike_step_b,spike_step_a")
end

function T.landing_after_air_time()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think()
  env.me.o.ground = false; env.think(0.05); env.think(0.2)
  env.me.o.ground = true; env.think()
  eq(names(env.M, 1), "spike_land")
  env.M.ClearLog()
  env.me.o.ground = false; env.think(0.02); env.me.o.ground = true; env.think(0.02)   -- a bump: no sound (GUESS)
  eq(names(env.M, 1), "")
end

function T.other_players_fade_with_distance_and_pan()
  local env = load(DATA)
  env.me = fakeEnt({index = 1, pos = vec(0, 0, 0), yaw = 0})
  local far = fakeEnt({index = 2, pos = vec(0, -1280, 0)})       -- 1280 u to the right of a camera looking +x
  local gone = fakeEnt({index = 3, pos = vec(3000, 0, 0)})
  env.players = {env.me, far, gone}
  env.think()
  far.o.seq, gone.o.seq = "jump_start", "jump_start"
  env.think()
  eq(names(env.M, 2), "spike_jump"); eq(names(env.M, 3), "spike_jump")   -- both logged
  eq(#env.played, 1)                                                    -- only the near one plays
  local p = env.played[1]
  assert(math.abs(p.vol - 0.31 * 0.5) < 1e-9, p.vol); assert(math.abs(p.pan - 1) < 1e-9, p.pan)
  eq(env.M.log[#env.M.log].played, false)
end

function T.sound_off_cvar_logs_but_plays_nothing()
  local env = load(DATA)
  env.cvars.spike_sound = "0"
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think(); env.me.o.seq = "jump_start"; env.think()
  eq(names(env.M, 1), "spike_jump"); eq(#env.played, 0)
end

function T.source_backend_emits_at_level_0()
  local env = load(DATA)
  env.cvars.spike_sound_backend = "source"
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think(); env.me.o.seq = "jump_start"; env.think()
  local e = env.me.o.emitted
  eq(e[1], "spikegmod.spike_jump"); eq(e[2], 0); eq(e[3], 100); eq(e[4], 0.31); eq(e[5], CHAN_BODY)
end

function T.monkey_alert_from_its_sequence()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local m = fakeEnt({index = 40, pos = vec(100, 0, 0), model = "models/spikegmod/monkey.mdl"})
  env.monkeys = {m}
  env.think(); m.o.seq = "alert"; env.think(); env.think()
  eq(names(env.M, 40), "monkey_alert")
end

function T.stun_and_catch_messages()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local m = fakeEnt({index = 40, pos = vec(50, 0, 0)})
  local vals
  net.ReadUInt = function() return table.remove(vals, 1) end
  net.ReadVector = net.ReadUInt; net.ReadEntity = net.ReadUInt
  vals = {env.M.EV_STUN, vec(50, 0, 0), m, NULL}
  env.nets[env.M.NET]()
  -- [helper/monkeys3] 78 at once, the cry 71 queued 3 ticks (EXE 0x80035BD0)
  eq(names(env.M, 40), "club_hit"); eq(#env.timers, 1); assert(math.abs(env.timers[1].t - 0.1) < 1e-9)
  env.timers[1].fn(); env.timers = {}
  eq(names(env.M, 40), "club_hit,monkey_stunned")
  env.M.ClearLog()
  vals = {env.M.EV_CATCH, vec(50, 0, 0), m, env.me}
  env.nets[env.M.NET]()
  eq(#env.timers, 4)
  env.timers[1].fn()
  eq(names(env.M), "monkey_voice_86,capture_1,spike_voice_132")   -- capture_2 / capture_monkey not in this table
  eq(env.M.log[2].gain, 1); eq(env.M.log[2].pan, 0)        -- the catcher hears the capture 2D
end

-- helper/npccatch: an NPC netted plays the monkey capture (same timers, jingle + Spike's voice 132), no monkey voice.
function T.npc_catch_plays_the_capture_without_a_monkey_voice()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local n = fakeEnt({index = 40, pos = vec(50, 0, 0)})
  local vals = {env.M.EV_CATCH_NPC, vec(50, 0, 0), n, env.me}
  net.ReadUInt = function() return table.remove(vals, 1) end
  net.ReadVector = net.ReadUInt; net.ReadEntity = net.ReadUInt
  env.nets[env.M.NET]()
  eq(names(env.M, 40), "")
  eq(#env.timers, 4)
  env.timers[1].fn()
  eq(names(env.M), "capture_1,spike_voice_132")
  eq(env.M.log[1].gain, 1); eq(env.M.log[1].pan, 0)        -- the catcher hears it 2D, as a monkey catch
end

function T.catch_plays_the_monkeys_pickB_voice_3d()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local m = fakeEnt({index = 40, pos = vec(50, 0, 0)})        -- index 40: type 0x80 -> pickB 86
  local vals = {env.M.EV_CATCH, vec(50, 0, 0), m, env.me}
  net.ReadUInt = function() return table.remove(vals, 1) end
  net.ReadVector = net.ReadUInt; net.ReadEntity = net.ReadUInt
  env.nets[env.M.NET]()
  eq(names(env.M, 40), "monkey_voice_86")
end

function T.monkey_alert_voice_follows_the_type()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local m = fakeEnt({index = 43})                              -- 43 % 4 = 3 -> 0xC0 -> pickA 82
  local m2 = fakeEnt({index = 44}); m2.SpikeMonkeyType = 0x80  -- an entity field wins
  env.monkeys = {m, m2}
  env.think(); m.o.seq = "alert"; m2.o.seq = "alert"; env.think()
  eq(names(env.M, 43), "monkey_voice_82"); eq(names(env.M, 44), "monkey_alert")
end

function T.alert_message_plays_the_pickA_voice_3d()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local m = fakeEnt({index = 43, pos = vec(50, 0, 0)})        -- 43 % 4 = 3 -> 0xC0 -> pickA 82
  local vals = {env.M.EV_ALERT, vec(50, 0, 0), m, NULL}
  net.ReadUInt = function() return table.remove(vals, 1) end
  net.ReadVector = net.ReadUInt; net.ReadEntity = net.ReadUInt
  env.nets[env.M.NET]()
  eq(names(env.M, 43), "monkey_voice_82")
end

function T.soft_and_normal_landing()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.think()
  env.me.o.ground = false; env.me.o.vz = -150; env.think(0.05); env.think(0.2)
  env.me.o.ground = true; env.think()
  eq(names(env.M, 1), "spike_land_soft")
  env.M.ClearLog()
  env.me.o.ground = false; env.me.o.vz = -500; env.think(0.05); env.think(0.2)
  env.me.o.ground = true; env.think()
  eq(names(env.M, 1), "spike_land")
end

function T.hurt_and_death_messages_play_2d_for_the_victim()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local vals = {env.M.EV_SOUNDS, vec(0, 0, 0), env.me, env.me, 2, "spike_hurt", "spike_voice_hurt"}
  net.ReadUInt = function() return table.remove(vals, 1) end
  net.ReadVector = net.ReadUInt; net.ReadEntity = net.ReadUInt; net.ReadString = net.ReadUInt
  env.nets[env.M.NET]()
  eq(names(env.M, 1), "spike_hurt,spike_voice_hurt")
  eq(env.played[1].pan, 0); eq(env.played[1].vol, 0.6)
end

function T.hurt_kind_from_gmod_damage_bits()
  local env = load(DATA)
  eq(env.M.HurtKind(32), "fall")              -- DMG_FALL
  eq(env.M.HurtKind(8), "hazard")             -- DMG_BURN
  eq(env.M.HurtKind(256 + 2), "hazard")       -- DMG_SHOCK | DMG_BULLET
  eq(env.M.HurtKind(2), "hit")                -- DMG_BULLET
  eq(env.M.HurtKind(0), "hit")
end

function T.server_hurt_uses_raw_strength_and_no_cooldown_under_vanilla_health()
  local hooks, sent = {}, {}
  SERVER, CLIENT = true, false
  util = {AddNetworkString = function() end}
  hook = {Add = function(ev, id, fn) hooks[ev] = fn end}
  IsValid = function(x) return x ~= nil and x.IsValid ~= nil and x:IsValid() end
  NULL = {IsValid = function() return false end}
  CurTime = function() return 10 end
  bit = bit or require("bit")
  net = {Start = function(n) sent[#sent + 1] = {name = n, strs = {}} end,
         WriteUInt = function(v) if not sent[#sent].kind then sent[#sent].kind = v end end, WriteVector = function() end,
         WriteEntity = function() end, WriteString = function(s) table.insert(sent[#sent].strs, s) end,
         Broadcast = function() end}
  SpikeGmod = {SoundLogic = dofile("addon/spikegmod/lua/spikegmod/core/sound_logic.lua"),
               IsSpike = function() return true end, Health = {Managed = function() return true end}}
  local M = dofile("addon/spikegmod/lua/spikegmod/sound_events.lua")
  local ply = {IsValid = function() return true end, IsPlayer = function() return true end, Alive = function() return true end,
               Health = function() return 60 end, GetPos = function() return vec(0, 0, 0) end}
  local dmg = {GetDamageType = function() return 128 end, GetDamage = function() return 20 end}   -- DMG_CLUB, rewritten
  ply.SpikeRawDamage = 45
  hooks.PostEntityTakeDamage(ply, dmg, true)
  eq(sent[1].strs[1], "spike_hit_3")                    -- strength from the raw 45, not the rewritten 20
  hooks.PostEntityTakeDamage(ply, dmg, true)            -- a fall during invulnerability still sounds (no cooldown)
  eq(#sent, 2)
  SERVER, CLIENT = false, true
end

function T.gmod_footsteps_are_muted_for_spike_only()
  local env = load(DATA)
  local spike, other = {spike = true}, {spike = false}
  local old = SpikeGmod.IsSpike
  SpikeGmod.IsSpike = function(p) return p.spike end
  eq(env.M.MuteFootstep(spike), true)                    -- true = GMod plays no footstep
  eq(env.M.MuteFootstep(other), nil)                     -- nil = GMod's own footstep
  SpikeGmod.IsSpike = old
end

function T.gmod_fall_crunch_is_muted_for_spike_only()
  local env = load(DATA)
  local function pl(spike) return {spike = spike, IsPlayer = function() return true end} end
  local old = SpikeGmod.IsSpike
  SpikeGmod.IsSpike = function(p) return p.spike end
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "player/pl_fallpain3.wav"}), false)   -- false = blocked
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "Player/PL_FallPain1.wav"}), false)
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "x.wav", OriginalSoundName = "Player.FallDamage"}), false)
  eq(env.M.MuteFallCrunch({Entity = pl(false), SoundName = "player/pl_fallpain3.wav"}), nil)    -- other models keep it
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "player/footsteps/grass1.wav"}), nil) -- only the crunch
  -- a fatal fall: the gib crunch and GMod's death sounds go too (user, 2026-12-10)
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "x.wav", OriginalSoundName = "Player.FallGib"}), false)
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "player/death3.wav"}), false)
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "hl1/fvox/flatline.wav"}), false)
  eq(env.M.MuteFallCrunch({Entity = pl(false), SoundName = "player/death3.wav"}), nil)
  eq(env.M.MuteFallCrunch({Entity = pl(true), SoundName = "spikegmod/spike/die.wav"}), nil)       -- vanilla stays
  eq(env.M.MuteFallCrunch({Entity = {IsPlayer = function() return false end}, SoundName = "player/pl_fallpain3.wav"}), nil)
  SpikeGmod.IsSpike = old
end

function T.server_flinch_sends_the_stun_pair()
  -- vanilla 0x80035BD0 plays monkey cry 71 + club hit 78 for every club attack type, the spin's flinch included
  local hooks, sent = {}, {}
  SERVER, CLIENT = true, false
  util = {AddNetworkString = function() end}
  hook = {Add = function(ev, id, fn) hooks[ev] = fn end}
  IsValid = function(x) return x ~= nil and x.IsValid ~= nil and x:IsValid() end
  NULL = {IsValid = function() return false end}
  net = {Start = function(n) sent[#sent + 1] = {name = n} end,
         WriteUInt = function(v) sent[#sent].kind = v end, WriteVector = function() end,
         WriteEntity = function() end, Broadcast = function() end}
  SpikeGmod = {SoundLogic = dofile("addon/spikegmod/lua/spikegmod/core/sound_logic.lua")}
  local M = dofile("addon/spikegmod/lua/spikegmod/sound_events.lua")
  local m = {IsValid = function() return true end, GetPos = function() return vec(1, 2, 3) end}
  assert(hooks.SpikeMonkeyFlinched, "no flinch hook")
  hooks.SpikeMonkeyFlinched(m)
  eq(#sent, 1); eq(sent[1].name, M.NET); eq(sent[1].kind, M.EV_STUN)
  hooks.SpikeMonkeyStunned(m)
  eq(sent[2].kind, M.EV_STUN)
  assert(hooks.SpikeMonkeyAlerted, "no alert hook")      -- idle spot: alert voice without the alert pose
  hooks.SpikeMonkeyAlerted(m)
  eq(sent[3].kind, M.EV_ALERT)
  SERVER, CLIENT = false, true
end

-- [helper/sounds2] loops: the PlayFile backend (the one heard in game), looping on, the loop body file, noblock
function T.loop_plays_the_loop_body_through_playfile()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  local h = env.M.LoopStart("radar_idle", {ent = env.me, self2d = true})
  assert(h)
  local p = env.played[#env.played]
  eq(p.path, "sound/spikegmod/radar/idle_loop.wav")
  assert(p.flags:find("noblock") and p.flags:find("noplay"), p.flags)
  eq(p.ch.looping, true)
  eq(p.vol, 0.6)                                          -- own: 2-D, full gain, vanilla volume
  eq(p.ch.rate, 1)
  h:Update(0.5, 1.25)                                     -- k (vanilla volume factor) and playback rate
  eq(p.ch.vol, 0.3); eq(p.ch.rate, 1.25)
  eq(env.M.LoopNames().radar_idle, 1)
  eq(names(env.M, 1), "radar_idle")                       -- logged for the test plan
  h:Stop()
  eq(p.ch.stopped, true); eq(env.M.LoopNames().radar_idle, nil)
end

function T.loop_stopped_before_the_file_opens_never_plays()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.deferPlayFile = true
  local h = env.M.LoopStart("radar_idle", {ent = env.me, self2d = true})
  h:Stop()
  local n = #env.played
  env.pending()
  eq(#env.played, n)                                      -- the late channel is stopped, not played
end

function T.other_players_loops_fade_with_distance()
  local env = load(DATA)
  env.me = fakeEnt({index = 1, pos = vec(0, 0, 0)}); env.players = {env.me}
  local far = fakeEnt({index = 2, pos = vec(1280, 0, 0)})   -- halfway between 512 and 2048
  env.M.LoopStart("radar_idle", {ent = far, self2d = false})
  local p = env.played[#env.played]
  assert(math.abs(p.vol - 0.6 * 0.5) < 1e-9, p.vol)
  eq(env.M.LoopStart("no_such_sound", {ent = far}), nil)
end

function T.loop_muted_by_spike_sound_0()
  local env = load(DATA)
  env.me = fakeEnt({index = 1}); env.players = {env.me}
  env.cvars.spike_sound = "0"
  env.M.LoopStart("radar_idle", {ent = env.me, self2d = true})
  eq(env.played[#env.played].vol, 0)
end

-- [helper/jakegrunt] A Jake player's double jump plays his grunt (jake_voice_jump) in place of Spike's line, for
-- himself (2-D) and for other players (3-D at Jake); Spike and single jumps unchanged; missing file -> Spike's line.
local JAKE_MDL = "models/spikegmod/jake.mdl"
local function jakeData(withGrunt)
  local d = {sounds = {}, anim_events = {main = {}}}
  for k, v in pairs(DATA.sounds) do d.sounds[k] = v end
  for k, v in pairs(DATA.anim_events.main) do d.anim_events.main[k] = v end
  d.sounds.spike_voice_double_jump = {file = "spikegmod/spike/voice_double_jump.wav", volume = 0.6, channel = "CHAN_VOICE", id = 133, kind = "raw"}
  if withGrunt then
    d.sounds.jake_voice_jump = {file = "spikegmod/jake/voice_jump.wav", volume = 0.55, channel = "CHAN_VOICE", id = 177, kind = "raw"}
  end
  d.anim_events.main.double_jump_start = {{0, "spike_voice_double_jump"}}
  return d
end
local function loadJake(withGrunt)
  local env = load(jakeData(withGrunt))
  SpikeGmod.CharacterOf = function(p)
    if not IsValid(p) then return nil end
    local m = p:GetModel()
    return m == JAKE_MDL and "jake" or m == "models/spikegmod/spike.mdl" and "spike" or nil
  end
  return env
end
local function doubleJump(env, ents)
  env.think()
  for _, e in ipairs(ents) do e.o.seq, e.o.cycle = "double_jump_start", 0; e.o.dur.double_jump_start = 10 / 30 end
  env.think()
end

function T.jake_double_jump_plays_his_grunt_for_everyone()
  local env = loadJake(true)
  env.me = fakeEnt({index = 1, model = JAKE_MDL, pos = vec(0, 0, 0), yaw = 0})
  local other = fakeEnt({index = 2, model = JAKE_MDL, pos = vec(0, -1280, 0)})   -- another Jake, 3-D
  local spike = fakeEnt({index = 3, pos = vec(100, 0, 0)})                       -- a Spike player near
  env.players = {env.me, other, spike}
  doubleJump(env, {env.me, other, spike})
  eq(names(env.M, 1), "jake_voice_jump"); eq(names(env.M, 2), "jake_voice_jump")
  eq(names(env.M, 3), "spike_voice_double_jump")
  local byPath = {}
  for _, p in ipairs(env.played) do byPath[#byPath + 1] = p end
  eq(#byPath, 3)
  eq(byPath[1].path, "sound/spikegmod/jake/voice_jump.wav"); eq(byPath[1].vol, 0.55); eq(byPath[1].pan, 0)   -- own: 2-D
  eq(byPath[2].path, "sound/spikegmod/jake/voice_jump.wav")
  assert(math.abs(byPath[2].vol - 0.55 * 0.5) < 1e-9, byPath[2].vol); assert(math.abs(byPath[2].pan - 1) < 1e-9)  -- 3-D
  eq(byPath[3].path, "sound/spikegmod/spike/voice_double_jump.wav")
end

function T.jake_single_jump_unchanged()
  local env = loadJake(true)
  env.me = fakeEnt({index = 1, model = JAKE_MDL}); env.players = {env.me}
  env.think(); env.me.o.seq = "jump_start"; env.think()
  eq(names(env.M, 1), "spike_jump")
end

function T.jake_without_the_grunt_file_falls_back_to_spikes_line()
  local env = loadJake(false)
  env.me = fakeEnt({index = 1, model = JAKE_MDL}); env.players = {env.me}
  doubleJump(env, {env.me})
  eq(names(env.M, 1), "spike_voice_double_jump")
  eq(env.played[#env.played].path, "sound/spikegmod/spike/voice_double_jump.wav")
end

function T.jake_grunt_source_backend_emits_the_jake_soundscript()
  local env = loadJake(true)
  env.cvars.spike_sound_backend = "source"
  env.me = fakeEnt({index = 1, model = JAKE_MDL}); env.players = {env.me}
  doubleJump(env, {env.me})
  eq(env.me.o.emitted[1], "spikegmod.jake_voice_jump"); eq(env.me.o.emitted[5], CHAN_VOICE)
  eq(env.added["spikegmod.jake_voice_jump"].sound, "spikegmod/jake/voice_jump.wav")
end

-- Stage-clear exit (user, vanilla observation 2026-12-14): no jump sound or voice while Victory.Holding.
function T.victory_exit_jump_is_silent()
  local env = loadJake(true)
  env.me = fakeEnt({index = 1, model = JAKE_MDL}); env.players = {env.me}
  local holding = true
  SpikeGmod.Victory = {Holding = function() return holding end}
  env.think(); env.me.o.seq = "jump_start"; env.think()
  doubleJump(env, {env.me})
  eq(#env.played, 0)
  holding = false                                   -- back from the victory: jumps sound again
  env.me.o.seq = "idle"; env.think(); env.me.o.seq = "jump_start"; env.think()
  eq(names(env.M, 1), "spike_jump")
end

return T
