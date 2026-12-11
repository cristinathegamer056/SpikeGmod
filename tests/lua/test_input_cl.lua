-- spikegmod/input.lua on a small client stub: a mouse flick becomes a push message to the server, the pad's face
-- buttons pick gadget slots, the left stick goes to the vanilla movement core as an analog usercmd.
local T = {}
local L = "addon/spikegmod/lua/spikegmod/"

local function setup(o)
  o = o or {}
  local W = {t = 100, sent = {}, keys = {}, axes = {}, selected = nil, hooks = {}, cvars = {}}
  local function cvar(name, def)
    return {GetString = function() return W.cvars[name] or def end,
            GetBool = function() return (tonumber(W.cvars[name] or def) or 0) ~= 0 end,
            GetFloat = function() return tonumber(W.cvars[name] or def) end,
            GetInt = function() return math.floor(tonumber(W.cvars[name] or def)) end}
  end
  CreateClientConVar = function(name, def) return cvar(name, def) end
  hook = {Add = function(ev, name, fn) W.hooks[ev] = fn end}
  RealTime = function() return W.t end
  GetConVarNumber = function(n) if n == "joystick" then return o.joystick or 0 end return 0 end
  gui = {IsGameUIVisible = function() return false end, IsConsoleVisible = function() return false end}
  vgui = {GetKeyboardFocus = function() return nil end}
  util = {IsBinaryModuleInstalled = function(n) return o.pad ~= nil and n == "spikepad" end}
  if o.pad then
    package.preload.spikepad = function()
      spikepad = {Poll = function() return o.pad.rx, o.pad.ry, o.pad.lx, o.pad.ly, o.pad.bits end,
                  Rumble = function() W.rumbled = (W.rumbled or 0) + 1 end}
    end
    package.loaded.spikepad = nil
  end
  system = {HasFocus = function() return W.focus ~= false end}
  local codes = {MOUSE1 = 107, MOUSE2 = 108}
  KEY_XBUTTON_A, KEY_XBUTTON_B, KEY_XBUTTON_X, KEY_XBUTTON_Y = 114, 115, 116, 117
  KEY_XBUTTON_RIGHT_SHOULDER = 119
  ANALOG_JOY_X, ANALOG_JOY_Y, ANALOG_JOY_U, ANALOG_JOY_R = 0, 1, 4, 3
  input = {GetKeyCode = function(n) return codes[n] end, IsButtonDown = function(c) return W.keys[c] == true end,
           GetAnalogValue = function(a) return W.axes[a] or 0 end,
           SelectWeapon = function(w) W.selected = w.class end}
  local cur
  net = {Start = function() cur = {} end, WriteUInt = function(v) cur[#cur + 1] = v end,
         WriteFloat = function(v) cur[#cur + 1] = v end, SendToServer = function() W.sent[#W.sent + 1] = cur end}
  bit = bit or require("bit")
  local wep = {class = "spike_club", IsValid = function() return true end, GetClass = function(s) return s.class end}
  local net_ = {class = "spike_net", IsValid = function() return true end, GetClass = function(s) return s.class end}
  local ply = {IsValid = function() return true end, IsTyping = function() return false end,
               GetActiveWeapon = function() return W.active or wep end,
               GetWeapon = function(_, c) if c == "spike_net" then return net_ end if c == "spike_club" then return wep end end,
               EyeAngles = function() return {y = 0} end}
  IsValid = function(e) return e ~= nil and e.IsValid ~= nil and e:IsValid() end
  LocalPlayer = function() return ply end
  SpikeGmod = {IsSpike = function() return true end, GestureOn = function() return true end}
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.InputSrc = dofile(L .. "core/input_src.lua")
  SpikeGmod.MouseFlick = dofile(L .. "core/mouse_flick.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.MoveCore = dofile(L .. "core/movement.lua")
  IN_JUMP, IN_SPEED, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT = 2, 131072, 8, 16, 512, 1024
  SpikeGmod.CameraView = {Active = function() return true end, S = {active = true}, Yaw = function() return 90 end}
  local M = dofile(L .. "input.lua")
  W.frame = function(mx, my)
    W.t = W.t + 1 / 60 + 1e-6
    if mx then W.captured = W.hooks.InputMouseApply(nil, mx, my, nil) end
    W.hooks.Think()
  end
  W.hooks.Think()                               -- first frame: the clock starts
  return W, M, ply
end

function T.test_mouse_flick_sends_a_push_with_camera_relative_aim()
  local W, M = setup()
  for _ = 1, 4 do W.frame(0, 0) end
  W.frame(40, 0)                                  -- quick flick to the right
  for _ = 1, 6 do W.frame(0, 0) end
  assert(W.captured == true)
  local push
  for _, m in ipairs(W.sent) do if m[1] == 1 then push = m break end end
  assert(push, #W.sent)
  assert(math.abs(push[3] - 0) < 1e-6, push[3])    -- camera yaw 90 + stick right (-90) = 0
  assert(M.Debug().source == "mouse")
end

function T.test_hold_key_keeps_it_up()
  local W = setup()
  W.keys[107] = true                              -- MOUSE1 held
  for _ = 1, 10 do W.frame(0, 0) end
  local last = W.sent[#W.sent]
  assert(last and last[1] == 1 and last[2] == 1)  -- one push, held flag
end

function T.test_mouse_conflict_needs_modifier()
  local W = setup()
  W.cvars.spike_cam_mouse = "1"
  GetConVarNumber = function(n) if n == "spike_cam_mouse" then return 1 end return 0 end
  W.frame(40, 0)
  assert(W.captured == nil)                       -- the mouse orbits the camera
  W.keys[108] = true                              -- MOUSE2 modifier
  W.frame(40, 0)
  assert(W.captured == true)
end

function T.test_pad_face_buttons_pick_slots_and_stick_swings()
  local W, M = setup({joystick = 1})
  W.keys[114] = true                              -- cross = slot 3 = net (vanilla save layout)
  W.frame()
  assert(W.selected == "spike_net", tostring(W.selected))
  W.keys[114] = nil
  W.axes[ANALOG_JOY_R] = -32768                   -- right stick fully up (Y grows down: inverted by default)
  W.frame(); W.frame()
  assert(M.Debug().source == "pad" and M.Debug().pushSeq == 1, M.Debug().pushSeq)
end

function T.test_pad_left_stick_feeds_the_movement_core()
  -- ONE movement authority: the input path only hands the raw stick to the core (MoveCore.padCmd): analog
  -- forward/side, movement key bits cleared, no +speed and no speeds of its own.
  local W = setup({joystick = 1})
  local Core = SpikeGmod.MoveCore
  W.axes[ANALOG_JOY_Y] = -32768                   -- left stick fully forward
  W.frame()
  local cmd = {keys = bit.bor(IN_FORWARD, IN_MOVELEFT)}
  function cmd:AddKey(k) self.keys = bit.bor(self.keys, k) end
  function cmd:RemoveKey(k) self.keys = bit.band(self.keys, bit.bnot(k)) end
  function cmd:GetButtons() return self.keys end
  function cmd:SetButtons(k) self.keys = k end
  function cmd:SetForwardMove(v) self.fwd = v end
  function cmd:SetSideMove(v) self.side = v end
  W.hooks.CreateMove(cmd)
  assert(cmd.keys == 0, cmd.keys)                             -- keys cleared: the core reads the analog value
  local x, y = Core.rawFromCmd(cmd.fwd, cmd.side)
  assert(y == 127 and x == 0, x .. "," .. y)
  local st = Core.stickInput(cmd.fwd, cmd.side, 0, nil)
  assert(st.class == 8, st.m)                                 -- full tilt: run (the core's gait, m >= 125)
  W.axes[ANALOG_JOY_Y] = -16000                   -- half tilt: the core picks walk/jog from m
  W.frame()
  W.hooks.CreateMove(cmd)
  st = Core.stickInput(cmd.fwd, cmd.side, 0, nil)
  assert(st.m > 0 and st.m < Core.RUN_M and bit.band(cmd.keys, IN_SPEED) == 0, st.m)
  -- inside the vanilla dead zone the usercmd (and the keyboard keys) are left alone
  W.axes[ANALOG_JOY_Y] = -3000
  W.frame()
  local kc = {keys = IN_FORWARD, fwd = 10000}
  for k, v in pairs(cmd) do if type(v) == "function" then kc[k] = v end end
  W.hooks.CreateMove(kc)
  assert(kc.keys == IN_FORWARD and kc.fwd == 10000)
end

-- helper/controls
local function mkcmd(keys, fwd)
  local cmd = {keys = keys or 0, fwd = fwd or 0, side = 0}
  function cmd:AddKey(k) self.keys = bit.bor(self.keys, k) end
  function cmd:GetButtons() return self.keys end
  function cmd:SetButtons(k) self.keys = k end
  function cmd:SetForwardMove(v) self.fwd = v end
  function cmd:SetSideMove(v) self.side = v end
  return cmd
end

function T.test_pad_dead_zone_stops_gmods_own_joystick_move()
  local W = setup({joystick = 1})
  W.axes[ANALOG_JOY_Y] = -3000                    -- a small tilt: m 0 in the game
  W.frame()
  local cmd = mkcmd(0, 4000)                      -- what GMod's own joy_* move put in the usercmd
  W.hooks.CreateMove(cmd)
  assert(cmd.fwd == 0 and cmd.side == 0, cmd.fwd)
end

function T.test_crawl_keeps_duck_down_while_the_stick_is_out()
  local W = setup({joystick = 1})
  IN_DUCK = 4
  SpikeGmod.Movement = {State = function() return {anim = "crawl"} end}
  W.axes[ANALOG_JOY_Y] = -32768
  W.frame()
  local cmd = mkcmd()
  W.hooks.CreateMove(cmd)
  assert(bit.band(cmd.keys, IN_DUCK) ~= 0, "IN_DUCK held while crawling (L3 not needed, rows 17 / 19)")
  W.axes[ANALOG_JOY_Y] = 0
  W.frame()
  cmd = mkcmd()
  W.hooks.CreateMove(cmd)
  assert(bit.band(cmd.keys, IN_DUCK) == 0, "stick centred: L3 decides")
  SpikeGmod.Movement = nil
end

function T.test_gmod_pad_binds_are_swallowed_for_spike()
  local _, M, ply = setup({joystick = 1})
  JOYSTICK_FIRST, JOYSTICK_LAST = 114, 161
  assert(M.BindPress(ply, "+jump", true, 114) == true, "360controller.cfg A = +jump swallowed")
  assert(M.BindPress(ply, "noclip", true, 147) == true)
  assert(M.BindPress(ply, "+jump", true, 65) == nil, "keyboard binds pass")
  assert(M.BindPress(ply, "slot4", true, 5) == true and true)
end

-- Two GMod windows on one PC (-multirun): only the focused one reads the pad module and rumbles it.
function T.test_pad_module_is_read_only_by_the_focused_window()
  local W, M = setup({pad = {rx = 100, ry = 0, lx = 0, ly = 90, bits = 0x40}})
  local Src = SpikeGmod.InputSrc
  local smp = Src.poll(M.Sources, "module", W.t, 1 / 60)
  assert(smp and smp.ly == 90 and smp.buttons.slot3, "focused window reads the pad")
  for _, s in ipairs(M.Sources.sources) do if s.name == "module" then s.rumble(1, 1, 0.1) end end
  assert(W.rumbled == 1, "focused window rumbles")
  W.focus = false
  smp = Src.poll(M.Sources, "module", W.t, 1 / 60)
  assert(smp and smp.rx == 0 and smp.ly == 0 and next(smp.buttons) == nil, "unfocused window sees a released pad")
  for _, s in ipairs(M.Sources.sources) do if s.name == "module" then s.rumble(1, 1, 0.1) end end
  assert(W.rumbled == 1, "unfocused window does not rumble")
  spikepad, package.preload.spikepad, package.loaded.spikepad, system = nil, nil, nil, nil
end

return T
