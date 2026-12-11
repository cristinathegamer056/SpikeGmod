-- Pad vibration: core/rumble.lua (vanilla table, motor timing), spikegmod/rumble.lua (server events, client drive)
-- on stubs, and the spikepad module source of spikegmod/input.lua fed by a fake module (the DLL's Lua contract).
local T = {}
local L = "addon/spikegmod/lua/"
local R = dofile(L .. "spikegmod/core/rumble.lua")
bit = bit or require("bit")

local function near(a, b) return math.abs(a - b) < 1e-6 end

-- ------------------------------------------------------------------ core
function T.test_vanilla_table()
  local e = R.EVENTS
  assert(e.hurt.motor == "large" and e.hurt.value == 150 and e.hurt.ticks == 12)
  assert(e.fall_damage.motor == "large" and e.fall_damage.value == 240 and e.fall_damage.ticks == 8)
  assert(e.land.motor == "small" and e.land.ticks == 1)
  assert(e.club_contact.guess == true)
  for name, ev in pairs(e) do assert(ev.src and ev.src:match("^EXE 0x8"), name) end
end

function T.test_large_motor_runs_for_its_ticks()
  local st = R.new()
  assert(R.fire(st, "hurt", 10))
  local l, r, s = R.output(st, 10)
  assert(l == 150 and r == 0 and near(s, 12 / 30), tostring(s))
  l, r, s = R.output(st, 10 + 12 / 30 - 0.001)
  assert(l == 150)
  l, r, s = R.output(st, 10 + 12 / 30)
  assert(l == 0 and r == 0 and s == nil)
end

function T.test_motors_are_independent_and_replace()
  local st = R.new()
  R.fire(st, "hurt", 0)
  R.fire(st, "land", 0.1)
  local l, r, s = R.output(st, 0.1)
  assert(l == 150 and r == R.SMALL_ON and near(s, 1 / 30))   -- next change: the small motor stops first
  l, r = R.output(st, 0.1 + 1 / 30)
  assert(l == 150 and r == 0)
  R.fire(st, "fall_damage", 0.2)                              -- replaces the large motor's value and countdown
  l, r, s = R.output(st, 0.2)
  assert(l == 240 and near(s, 8 / 30))
  assert(R.fire(st, "nope", 0) == false)
end

-- ------------------------------------------------------------------ glue stubs
local function baseStubs(realm)
  local W = {hooks = {}, sent = {}, recv = nil, t = 50, cvars = {}}
  SERVER, CLIENT = realm == "server", realm == "client"
  include = function(p) return dofile(L .. p) end
  hook = {Add = function(ev, name, fn) W.hooks[ev] = fn end}
  IsValid = function(e) return e ~= nil and e.IsValid ~= nil and e:IsValid() end
  RealTime = function() return W.t end
  MOVETYPE_NOCLIP = 8
  local cur
  net = {Start = function(n) cur = {name = n, vals = {}} end,
         WriteUInt = function(v, b) cur.vals[#cur.vals + 1] = v; if cur.v == nil then cur.v, cur.bits = v, b end end,
         Send = function(ply) cur.to = ply; W.sent[#W.sent + 1] = cur end,
         Receive = function(n, fn) W.recv = fn end,
         ReadUInt = function(bits) if bits == 8 then return W.readVal8 or 0 end return W.readVal end}
  util = {AddNetworkString = function() end}
  CreateClientConVar = function(name, def)
    return {GetBool = function() return (tonumber(W.cvars[name] or def) or 0) ~= 0 end}
  end
  SpikeGmod = {IsSpike = function(p) return p.spike ~= false end}
  return W
end

local function vec(x) return {x = x, DistToSqr = function(a, b) return (a.x - b.x) ^ 2 end} end
local function fakePly(o)
  o = o or {}
  local p = {spike = o.spike, pos = vec(o.x or 0), swing = o.swing or "", alive = true, ground = true}
  function p:IsValid() return true end
  function p:IsPlayer() return true end
  function p:Alive() return self.alive end
  function p:GetPos() return self.pos end
  function p:GetNWString(k, d) if k == "SpikeSwingKind" then return self.swing end return d end
  function p:OnGround() return self.ground end
  function p:GetMoveType() return 2 end
  function p:WaterLevel() return 0 end
  return p
end

-- ------------------------------------------------------------------ server
function T.test_server_sends_hurt_and_fall_damage()
  local W = baseStubs("server")
  local M = dofile(L .. "spikegmod/rumble.lua")
  local ply = fakePly()
  local function dmg(fall) return {IsFallDamage = function() return fall end} end
  W.hooks.PostEntityTakeDamage(ply, dmg(false), true)
  W.hooks.PostEntityTakeDamage(ply, dmg(true), true)
  W.hooks.PostEntityTakeDamage(ply, dmg(false), false)                 -- blocked damage: nothing
  W.hooks.PostEntityTakeDamage(fakePly({spike = false}), dmg(false), true)   -- not Spike: nothing
  assert(#W.sent == 2, #W.sent)
  assert(M.IDS[W.sent[1].v] == "hurt" and W.sent[1].to == ply and W.sent[1].name == "spikegmod_rumble")
  assert(M.IDS[W.sent[2].v] == "fall_damage")
end

function T.test_server_club_contact_goes_to_the_nearest_club_swinger()
  local W = baseStubs("server")
  local M = dofile(L .. "spikegmod/rumble.lua")
  local far = fakePly({x = 150, swing = "club"})
  local nearP = fakePly({x = 40, swing = "club"})
  local netter = fakePly({x = 5, swing = "net"})
  local tooFar = fakePly({x = 900, swing = "club"})
  player = {GetAll = function() return {far, nearP, netter, tooFar} end}
  local mon = {IsValid = function() return true end, GetPos = function() return vec(0) end}
  W.hooks.SpikeMonkeyStunned(mon)
  assert(#W.sent == 1 and W.sent[1].to == nearP and M.IDS[W.sent[1].v] == "club_contact")
  player = {GetAll = function() return {netter, tooFar} end}
  W.hooks.SpikeMonkeyStunned(mon)
  assert(#W.sent == 1)                                                 -- nobody swinging the club in range
end

function T.test_server_radar_signal_carries_its_value()
  local W = baseStubs("server")
  local M = dofile(L .. "spikegmod/rumble.lua")
  local ply = fakePly()
  W.hooks.SpikeRadarSignal(ply, 168)
  W.hooks.SpikeRadarSignal(fakePly({spike = false}), 50)              -- not Spike: nothing
  assert(#W.sent == 1 and M.IDS[W.sent[1].v] == "radar_signal" and W.sent[1].vals[2] == 168)
  assert(#M.IDS <= 15)                                                -- the id is a 4-bit UInt
end

function T.test_server_flyer_rumbles()   -- helper/flyer: movement.lua runs SpikeFlyerRumble(ply, name)
  local W = baseStubs("server")
  local M = dofile(L .. "spikegmod/rumble.lua")
  local ply = fakePly()
  W.hooks.SpikeFlyerRumble(ply, "flyer_lift")
  W.hooks.SpikeFlyerRumble(ply, "flyer_glide")
  W.hooks.SpikeFlyerRumble(ply, "not_an_event")                        -- unknown: nothing
  W.hooks.SpikeFlyerRumble(fakePly({spike = false}), "flyer_lift")     -- not Spike: nothing
  assert(#W.sent == 2 and M.IDS[W.sent[1].v] == "flyer_lift" and M.IDS[W.sent[2].v] == "flyer_glide")
  local E = R.EVENTS
  assert(E.flyer_takeoff.motor == "large" and E.flyer_takeoff.value == 255 and E.flyer_takeoff.ticks == 20)
  assert(E.flyer_lift.value == 140 and E.flyer_lift.ticks == 5 and E.flyer_glide.value == 80 and E.flyer_glide.ticks == 5)
  assert(#M.IDS <= 15)
end

function T.test_server_punch_rumble()     -- helper/punch: input_sv.lua runs SpikePunchHit(ply) on a glove contact
  local W = baseStubs("server")
  local M = dofile(L .. "spikegmod/rumble.lua")
  W.hooks.SpikePunchHit(fakePly())
  W.hooks.SpikePunchHit(fakePly({spike = false}))                      -- not Spike: nothing
  assert(#W.sent == 1 and M.IDS[W.sent[1].v] == "punch_hit")
  local e = R.EVENTS.punch_hit
  assert(e.motor == "large" and e.value == 200 and e.ticks == 4)       -- EXE SetRumble(1, 200, 4)
  assert(#M.IDS <= 15)
end

function T.test_core_radar_value_override()
  local st = R.new()
  assert(R.EVENTS.radar_signal.variable and R.EVENTS.radar_signal.ticks == 2 and R.EVENTS.radar_signal.motor == "large")
  R.fire(st, "radar_signal", 0, 168)
  local l, r, s = R.output(st, 0)
  assert(l == 168 and r == 0 and near(s, 2 / 30))
  R.fire(st, "hurt", 0, 3)                                            -- fixed events ignore a value
  assert((R.output(st, 0)) == 150)
end

-- ------------------------------------------------------------------ client
local function clientSetup(current)
  local W = baseStubs("client")
  local ply = fakePly()
  LocalPlayer = function() return ply end
  W.calls = {}
  local src = {name = "module", rumble = function(l, r, s) W.calls[#W.calls + 1] = {l, r, s} end}
  SpikeGmod.InputSrc = {get = function(reg, n) for _, s in ipairs(reg.sources) do if s.name == n then return s end end end}
  SpikeGmod.Input = {Sources = {sources = {src}, current = current or "module"}}
  local M = dofile(L .. "spikegmod/rumble.lua")
  return W, M, ply
end

function T.test_client_net_event_drives_the_module_and_stops()
  local W, M = clientSetup()
  W.hooks.Think()
  assert(#W.calls == 0)                                       -- nothing running, nothing sent
  W.readVal = 1                                               -- "hurt"
  W.recv()
  W.hooks.Think()
  assert(#W.calls == 1 and W.calls[1][1] == 150 and W.calls[1][2] == 0 and near(W.calls[1][3], 0.4))
  W.t = W.t + 0.2
  W.hooks.Think()
  assert(#W.calls == 1)                                       -- unchanged: no resend
  W.t = W.t + 0.25
  W.hooks.Think()
  assert(#W.calls == 2 and W.calls[2][1] == 0 and W.calls[2][2] == 0 and W.calls[2][3] == 0)
end

function T.test_client_radar_signal_uses_the_sent_value()
  local W, M = clientSetup()
  for i, n in ipairs(M.IDS) do if n == "radar_signal" then W.readVal = i end end
  W.readVal8 = 100
  W.recv()
  W.hooks.Think()
  assert(#W.calls == 1 and W.calls[1][1] == 100 and near(W.calls[1][3], 2 / 30))
end

function T.test_client_landing_pulses_the_weak_motor()
  local W, _, ply = clientSetup()
  W.hooks.Think()
  ply.ground = false
  W.t = W.t + 0.05; W.hooks.Think()
  ply.ground = true
  W.t = W.t + 0.01; W.hooks.Think()
  assert(#W.calls == 0)                                       -- 0.06 s in the air: a bump, no landing
  ply.ground = false
  W.t = W.t + 0.01; W.hooks.Think()
  W.t = W.t + 0.5
  ply.ground = true
  W.hooks.Think()
  assert(#W.calls == 1 and W.calls[1][1] == 0 and W.calls[1][2] == R.SMALL_ON and near(W.calls[1][3], 1 / 30))
end

function T.test_client_off_or_other_source_sends_nothing()
  local W = clientSetup("pad")                                -- the XInput pad is the source in use
  W.readVal = 2
  W.recv(); W.hooks.Think()
  assert(#W.calls == 0)
  local W2 = clientSetup()
  W2.cvars.spike_rumble = "0"
  W2.readVal = 2
  W2.recv(); W2.hooks.Think()
  assert(#W2.calls == 0)
end

function T.test_client_source_switch_stops_the_pad()
  local W = clientSetup()
  W.readVal = 2                                               -- fall_damage, 8 ticks
  W.recv(); W.hooks.Think()
  assert(#W.calls == 1 and W.calls[1][1] == 240)
  SpikeGmod.Input.Sources.current = "mouse"
  W.hooks.Think()
  assert(#W.calls == 2 and W.calls[2][1] == 0 and W.calls[2][2] == 0)
end

-- ------------------------------------------------------------------ the module source in input.lua (fake DLL)
local function inputWithFakeModule(pollFn, rumbleFn)
  local W = {t = 100, keys = {}, hooks = {}, selected = nil}
  SERVER, CLIENT = false, true
  CreateClientConVar = function(name, def)
    return {GetString = function() return def end, GetBool = function() return (tonumber(def) or 0) ~= 0 end,
            GetFloat = function() return tonumber(def) end, GetInt = function() return math.floor(tonumber(def) or 0) end}
  end
  hook = {Add = function(ev, name, fn) W.hooks[ev] = fn end}
  RealTime = function() return W.t end
  GetConVarNumber = function() return 0 end
  gui = {IsGameUIVisible = function() return false end, IsConsoleVisible = function() return false end}
  vgui = {GetKeyboardFocus = function() return nil end}
  local loaded = 0
  util = {IsBinaryModuleInstalled = function(n) return n == "spikepad" end}
  local realRequire = rawget(_G, "spikeRealRequire") or require
  spikeRealRequire = realRequire
  require = function(n)   -- stays in place (input.lua requires lazily); other names pass through
    if n == "spikepad" then loaded = loaded + 1; spikepad = {Poll = pollFn, Rumble = rumbleFn} return end
    return realRequire(n)
  end
  input = {GetKeyCode = function() return nil end, IsButtonDown = function() return false end,
           GetAnalogValue = function() return 0 end, SelectWeapon = function(w) W.selected = w.class end}
  net = {Start = function() end, WriteUInt = function() end, WriteFloat = function() end, SendToServer = function() end}
  local club = {class = "spike_club", IsValid = function() return true end, GetClass = function(s) return s.class end}
  local netw = {class = "spike_net", IsValid = function() return true end, GetClass = function(s) return s.class end}
  local ply = {IsValid = function() return true end, IsTyping = function() return false end,
               GetActiveWeapon = function() return club end,
               GetWeapon = function(_, c) if c == "spike_net" then return netw end if c == "spike_club" then return club end end,
               EyeAngles = function() return {y = 0} end}
  IsValid = function(e) return e ~= nil and e.IsValid ~= nil and e:IsValid() end
  LocalPlayer = function() return ply end
  SpikeGmod = {IsSpike = function() return true end, GestureOn = function() return true end}
  SpikeGmod.Gesture = dofile(L .. "spikegmod/core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "spikegmod/core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "spikegmod/core/controls.lua")
  SpikeGmod.InputSrc = dofile(L .. "spikegmod/core/input_src.lua")
  SpikeGmod.MouseFlick = dofile(L .. "spikegmod/core/mouse_flick.lua")
  SpikeGmod.CamCtl = dofile(L .. "spikegmod/core/cam_ctl.lua")
  SpikeGmod.CameraView = {Active = function() return true end, S = {active = true}, Yaw = function() return 0 end}
  local M = dofile(L .. "spikegmod/input.lua")
  W.frame = function() W.t = W.t + 1 / 60 + 1e-6; W.hooks.Think() end
  W.hooks.Think()
  return W, M, function() return loaded end
end

function T.test_module_source_reads_the_dll_contract()
  -- what gmcl_spikepad returns: rx, ry, lx, ly, buttons (game bits), l2, r2, connected
  local state = {0, 127, 0, -128, 0x40 + 0x8 + 0x1000, 0, 0, true}   -- right stick up, left down, cross, R1, up
  local W, M, loads = inputWithFakeModule(function() return unpack(state) end)
  local Src = SpikeGmod.InputSrc
  local smp, name = Src.poll(M.Sources, "module", W.t, 1 / 60)
  assert(name == "module" and loads() == 1)
  assert(smp.rx == 0 and smp.ry == 127 and smp.lx == 0 and smp.ly == -128 and smp.analogLeft == true)
  assert(smp.buttons.slot3 and smp.buttons.jump and not smp.buttons.slot0)
  state = {0, 0, 0, 0, 0x10 + 0x2, 255, 0, true}                     -- triangle, R2 (from the analog trigger)
  smp = Src.poll(M.Sources, "module", W.t, 1 / 60)
  assert(smp.buttons.slot0 and smp.buttons.jump and not smp.buttons.slot3)
  state = {0, 0, 0, 0, 0x80 + 0x20, 0, 0, true}
  smp = Src.poll(M.Sources, "module", W.t, 1 / 60)
  assert(smp.buttons.slot1 and smp.buttons.slot2)
end

function T.test_module_source_cross_selects_the_net_in_auto_mode()
  local state = {0, 0, 0, 0, 0, 0, 0, true}
  local W = inputWithFakeModule(function() return unpack(state) end)
  W.frame()
  state = {0, 0, 0, 0, 0x40, 0, 0, true}                             -- cross (slot 3 = net)
  W.frame()
  assert(W.selected == "spike_net", tostring(W.selected))
end

function T.test_module_dpad_l1_l2_drive_the_camera_actions()
  -- vanilla: D-pad orbits / raises the camera, L1 recenters, L2 look mode (spikegmod/camera.lua asks M.PadDown)
  local state = {0, 0, 0, 0, 0x8000 + 0x1000, 0, 0, true}            -- D-pad left + up
  local W, M = inputWithFakeModule(function() return unpack(state) end)
  W.frame()
  assert(M.PadDown("cam_left") and M.PadDown("cam_up"), "left + up")
  assert(not M.PadDown("cam_right") and not M.PadDown("cam_down") and not M.PadDown("recenter"))
  state = {0, 0, 0, 0, 0x2000 + 0x4000 + 0x4 + 0x1, 0, 0, true}     -- right + down + L1 + L2
  W.frame()
  assert(M.PadDown("cam_right") and M.PadDown("cam_down") and M.PadDown("recenter") and M.PadDown("look"))
  assert(not M.PadDown("cam_left"))
  state = {0, 0, 0, 0, 0, 0, 0, true}
  W.frame()
  assert(not M.PadDown("cam_right") and not M.PadDown("look"), "released")
end

function T.test_pad_left_stick_reaches_look_mode()
  -- look mode (L2): the camera turns with the left stick; the move hook skips look mode, so the camera asks
  -- M.PadLeftMove for the stick (user: L2 first person could not be turned with the DualSense)
  local state = {0, 0, 0, 127, 0, 0, 0, true}                        -- left stick full up
  local W, M = inputWithFakeModule(function() return unpack(state) end)
  SpikeGmod.MoveCore = dofile(L .. "spikegmod/core/movement.lua")
  W.frame()
  local f, s = M.PadLeftMove()
  assert(f and f > 0 and math.abs(s) < 1e-6, "stick up = forward: " .. tostring(f) .. " " .. tostring(s))
  state = {0, 0, -127, 0, 0, 0, 0, true}                              -- full left
  W.frame()
  f, s = M.PadLeftMove()
  assert(s and s < 0, "stick left = side < 0: " .. tostring(s))
  state = {0, 0, 0, 0, 0, 0, 0, true}
  W.frame()
  assert(M.PadLeftMove() == nil, "centred stick: nothing")
end

function T.test_module_source_survives_a_failing_or_empty_poll()
  local W, M = inputWithFakeModule(function() error("device gone") end)
  local smp = SpikeGmod.InputSrc.poll(M.Sources, "module", W.t, 1 / 60)
  assert(smp == nil)
  local W2, M2 = inputWithFakeModule(function() return nil end)      -- no values: all centred, nothing pressed
  smp = SpikeGmod.InputSrc.poll(M2.Sources, "module", W2.t, 1 / 60)
  assert(smp.rx == 0 and smp.ly == 0 and next(smp.buttons) == nil)
end

function T.test_module_source_rumble_passthrough()
  local got
  local W, M = inputWithFakeModule(function() return 0, 0, 0, 0, 0 end, function(l, r, s) got = {l, r, s} end)
  local src = SpikeGmod.InputSrc.get(M.Sources, "module")
  assert(src.available())
  src.rumble(150, 0, 0.4)
  assert(got and got[1] == 150 and got[2] == 0 and got[3] == 0.4)
end

-- helper/controls: module buttons with the vanilla rules (core/controls.lua)
function T.test_module_r3_cycles_slingback_ammo()
  local state = {0, 0, 0, 0, 0, 0, 0, true}
  local W = inputWithFakeModule(function() return unpack(state) end)
  local started = {}
  net.Start = function(n) started[#started + 1] = n end
  local sling = {class = "spike_slingback", IsValid = function() return true end, GetClass = function(s) return s.class end}
  LocalPlayer().GetActiveWeapon = function() return sling end
  W.frame()
  state = {0, 0, 0, 0, 0x400, 0, 0, true}                            -- R3 (EXE 0x8009ADA8)
  W.frame(); W.frame()                                                -- held: one press only
  local n = 0
  for _, s in ipairs(started) do if s == "spikegmod_sling_ammo" then n = n + 1 end end
  assert(n == 1, "one ammo change per R3 press: " .. n)
end

function T.test_module_last_face_button_wins_and_swim_blocks()
  local state = {0, 0, 0, 0, 0, 0, 0, true}
  local W = inputWithFakeModule(function() return unpack(state) end)
  W.frame()
  state = {0, 0, 0, 0, 0x10 + 0x40, 0, 0, true}                     -- triangle and cross in the same sample
  W.frame()
  assert(W.selected == "spike_net", "cross wins (tested last, EXE 0x80067974): " .. tostring(W.selected))
  W.selected = nil
  SpikeGmod.Movement = {State = function() return {anim = "swim"} end}
  state = {0, 0, 0, 0, 0, 0, 0, true}; W.frame()
  state = {0, 0, 0, 0, 0x40, 0, 0, true}; W.frame()
  assert(W.selected == nil, "no gadget change while swimming (EXE 0x80068B7C)")
  SpikeGmod.Movement = nil
end

function T.test_module_left_stick_look_is_proportional()
  local state = {0, 0, 64, 0, 0, 0, 0, true}                         -- half right
  local W, M = inputWithFakeModule(function() return unpack(state) end)
  W.frame()
  local x, y = M.PadLeftLook()
  -- the look reads the processed stick (EXE 0x800140A8: +0xA0 = the newest ring entry = unit * m): raw 64 is m 13
  assert(x and math.abs(x - 13 / 127) < 1e-9 and y == 0, tostring(x))
  state = {0, 0, 127, 0, 0, 0, 0, true}; W.frame()
  x = M.PadLeftLook()
  assert(x >= 125 / 127, tostring(x))                                  -- raw 127 = m 125
  state = {0, 0, 20, 0, 0, 0, 0, true}; W.frame()
  assert(M.PadLeftLook() == nil, "dead zone")
end

return T
