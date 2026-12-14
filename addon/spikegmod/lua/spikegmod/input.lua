-- Client: Spike's gadget controls (docs/input.md). Every 1/60 s one pad sample is taken from the chosen input source
-- (core/input_src.lua: GMod's own gamepad reading, the mouse flick, later an optional binary module), its right
-- stick goes through the vanilla gesture engine (core/gesture.lua), and 30 times a second the result (pushes,
-- stick held, spin, aim yaw) goes to the server (spikegmod/input_sv.lua), which runs the swing itself.
-- Also: face buttons / number keys pick gadget slots, R1/R2 jump, the pad's left stick goes to the movement core.
local Gesture = SpikeGmod.Gesture
local Src = SpikeGmod.InputSrc
local Flick = SpikeGmod.MouseFlick
local Ctl = SpikeGmod.CamCtl
local Controls = SpikeGmod.Controls
local M = {}

local cv = {
  input = CreateClientConVar("spike_input", "auto", true, false,
    "Gadget controls: auto (whatever you touched last), pad (GMod's gamepad), mouse (mouse flick), module (spikepad module)."),
  flick = CreateClientConVar("spike_flick", "1", true, false,
    "NOT VANILLA (keyboard+mouse): a quick mouse flick swings the gadget that way, holding the hold key keeps it up, circling the mouse fast spins the club."),
  flickSpeed = CreateClientConVar("spike_flick_speed", tostring(Flick.DEFAULT.speed), true, false,
    "GUESS: mouse movement (pixels per 1/60 s) that counts as a flick."),
  flickLinger = CreateClientConVar("spike_flick_linger", tostring(Flick.DEFAULT.linger), true, false,
    "GUESS: how long (1/60 s samples) a flick keeps the virtual stick out."),
  flickTurn = CreateClientConVar("spike_flick_turn", tostring(Flick.DEFAULT.turnMin), true, false,
    "GUESS: mouse movement (pixels per 1/60 s) below which a held gadget does not turn."),
  holdKey = CreateClientConVar("spike_key_gadget_hold", "MOUSE1", true, false,
    "Key that keeps the gadget up (vanilla: right stick held out). A GMod key name, \"\" = none."),
  modKey = CreateClientConVar("spike_key_flick_mod", "MOUSE2", true, false,
    "Key to hold for mouse flicks while the mouse also moves the view (spike_cam_mouse 1 or spike_cam 0)."),
  pad = CreateClientConVar("spike_pad", "1", true, false,
    "Read a gamepad through Garry's Mod (needs 'joystick 1'; DualSense through Steam Input)."),
  padRX = CreateClientConVar("spike_pad_rx", "ANALOG_JOY_U", true, false, "GUESS: analog axis of the right stick X."),
  padRY = CreateClientConVar("spike_pad_ry", "ANALOG_JOY_R", true, false, "GUESS: analog axis of the right stick Y."),
  padLX = CreateClientConVar("spike_pad_lx", "ANALOG_JOY_X", true, false, "GUESS: analog axis of the left stick X."),
  padLY = CreateClientConVar("spike_pad_ly", "ANALOG_JOY_Y", true, false, "GUESS: analog axis of the left stick Y."),
  padInvY = CreateClientConVar("spike_pad_invert_y", "1", true, false, "GUESS: 1 = the pad's Y axes grow downward (flip them)."),
  gaits = CreateClientConVar("spike_pad_gaits", "1", true, false,
    "The pad's left stick moves Spike (the vanilla movement core picks walk / jog / run from how far it is pushed)."),
  slots = CreateClientConVar("spike_slots", "1", true, false,
    "Face buttons and number keys 1-4 pick gadget slots (vanilla triangle, square, circle, cross)."),
  slotList = CreateClientConVar("spike_gadget_slots", Src.DEFAULT_SLOTS, true, false,
    "Gadget in each slot: triangle(1),square(2),circle(3),cross(4). Vanilla save: club on triangle, net on cross."),
}

-- ------------------------------------------------------------------ state
local reg = Src.new()
local g = Gesture.new()
local fl = Flick.new()
local S = {acc = 0, sendAcc = 0, pushSeq = 0, sentSeq = -1, sentFlags = -1, pushAim = nil, look = nil,
           mouseX = 0, mouseY = 0,
           buttons = {}, jump = false, left = nil, last = nil, captured = false}
M.S = S

local function uiBusy()
  return gui.IsGameUIVisible() or gui.IsConsoleVisible() or vgui.GetKeyboardFocus() ~= nil
    or (IsValid(LocalPlayer()) and LocalPlayer():IsTyping())
end

local function keyDown(cvar)
  local name = cvar:GetString()
  if name == "" or uiBusy() then return false end
  local code = input.GetKeyCode(name)
  if not code or code <= 0 then return false end
  return input.IsButtonDown(code)
end

local GADGET = {spike_club = true, spike_net = true, spike_slingback = true,
                spike_radar = true,   -- helper/radar: the Monkey Radar's beam follows the right stick (input_sv.lua)
                spike_hoop = true,    -- helper/hoop: the Super Hoop charges from the right stick's spin (input_sv.lua)
                spike_flyer = true,   -- helper/flyer: the Sky Flyer flies on the right stick's spin (input_sv.lua)
                spike_punch = true,   -- the Magic Punch punches on a right-stick flick (input_sv.lua PunchTick)
                spike_rccar = true}   -- helper/rccar: the RC Car drives on the right stick (input_sv.lua)
local function holdingGadget(ply)
  if not IsValid(ply) or not SpikeGmod.IsSpike(ply) or not SpikeGmod.GestureOn() then return false end
  local w = ply:GetActiveWeapon()
  return IsValid(w) and GADGET[w:GetClass()] == true
end

local function camView() return SpikeGmod.CameraView end
local function camYaw(ply)
  local cvw = camView()
  local y = cvw and cvw.Yaw and cvw.Yaw()
  return y or ply:EyeAngles().y
end
local function lookMode() local cvw = camView() return cvw and cvw.S and cvw.S.look ~= nil end
-- helper/sling: vanilla L2 targeting with the slingback (camera.lua M.Targeting): the gadget input stays on there.
local function slingTargeting() local cvw = camView() return cvw ~= nil and cvw.Targeting ~= nil and cvw.Targeting() end
local function gadgetBlocked() return lookMode() and not slingTargeting() end
-- Does the mouse also move the view? (spike_cam_mouse orbit, or Spike's camera off -> GMod mouse look)
local function mouseConflict(ply)
  local cvw = camView()
  local camOn = cvw and cvw.Active and cvw.Active(ply) and cvw.S and cvw.S.active
  return not camOn or GetConVarNumber("spike_cam_mouse") ~= 0
end

-- ------------------------------------------------------------------ sources
local function axisEnum(cvar) return _G[cvar:GetString()] end
local function analog(cvar, inv)
  local e = axisEnum(cvar)
  if not e or not input.GetAnalogValue then return 0 end
  return Src.axis(input.GetAnalogValue(e), inv)
end
local function btn(name) local e = _G[name] return e ~= nil and input.IsButtonDown(e) end

-- GMod's own gamepad (XInput; a DualSense through Steam Input shows as an Xbox pad). Axis names are GUESS until
-- checked in game (docs/controls_study.md 5): change spike_pad_* if a stick reads wrong.
Src.register(reg, {
  name = "pad", priority = 2,
  available = function() return cv.pad:GetBool() and input.GetAnalogValue ~= nil and GetConVarNumber("joystick") ~= 0 end,
  poll = function()
    local inv = cv.padInvY:GetBool()
    local b = {}
    if btn("KEY_XBUTTON_Y") then b.slot0 = true end            -- triangle
    if btn("KEY_XBUTTON_X") then b.slot1 = true end            -- square
    if btn("KEY_XBUTTON_B") then b.slot2 = true end            -- circle
    if btn("KEY_XBUTTON_A") then b.slot3 = true end            -- cross
    if btn("KEY_XBUTTON_RIGHT_SHOULDER") or btn("KEY_XBUTTON_RTRIGGER") then b.jump = true end  -- R1 / R2
    if btn("KEY_XBUTTON_STICK1") then b.dive = true end        -- L3: crouch / dive (helper/react, EXE pad bit 0x200)
    if btn("KEY_XBUTTON_STICK2") then b.r3 = true end          -- R3: slingback ammo (EXE 0x8009ADA8, pad bit 0x400)
    if btn("KEY_XBUTTON_BACK") then b.select = true end        -- Select (0x100): gadget menu (EXE 0x8005C31C)
    if btn("KEY_XBUTTON_START") then b.start = true end        -- Start (0x800): pause (EXE 0x8005C314)
    -- camera (vanilla: D-pad orbit / height, L1 recenter, L2 look mode; spikegmod/camera.lua reads M.PadDown)
    if btn("KEY_XBUTTON_LEFT") then b.cam_left = true end
    if btn("KEY_XBUTTON_RIGHT") then b.cam_right = true end
    if btn("KEY_XBUTTON_UP") then b.cam_up = true end
    if btn("KEY_XBUTTON_DOWN") then b.cam_down = true end
    if btn("KEY_XBUTTON_LEFT_SHOULDER") then b.recenter = true end
    if btn("KEY_XBUTTON_LTRIGGER") then b.look = true end
    return {rx = analog(cv.padRX), ry = analog(cv.padRY, inv), lx = analog(cv.padLX), ly = analog(cv.padLY, inv),
            buttons = b, analogLeft = true}
  end,
})

-- Mouse flick (keyboard + mouse; NOT VANILLA). Mouse movement is collected in InputMouseApply below.
local flickSample = {x = 0, y = 0}
Src.register(reg, {
  name = "mouse", priority = 1,
  available = function() return cv.flick:GetBool() end,
  poll = function()
    return {rx = flickSample.x, ry = flickSample.y, lx = 0, ly = 0, buttons = {}, analogLeft = false}
  end,
})

-- Optional binary module (not shipped; docs/input.md). Contract: require("spikepad") defines the global table
-- spikepad with Poll() -> rx, ry, lx, ly (-128..127, y up), buttons (u32, the game's pad bits: R2 0x2, R1 0x8,
-- triangle 0x10, circle 0x20, cross 0x40, square 0x80) and optional Rumble(low, high, seconds).
local mod = nil
local function loadModule()
  if mod ~= nil then return mod end
  mod = false
  if util.IsBinaryModuleInstalled and util.IsBinaryModuleInstalled("spikepad") then
    local ok = pcall(require, "spikepad")
    if ok and type(spikepad) == "table" and type(spikepad.Poll) == "function" then mod = spikepad end
  end
  return mod
end
Src.register(reg, {
  name = "module", priority = 3,
  available = function() return loadModule() ~= false end,
  poll = function()
    -- The module reads the pad for the whole OS, so with two GMod windows (-multirun, host + joining client) both
    -- would act on one controller. Only the focused window reads it; an unfocused one sees a released pad, so
    -- nothing stays held (CHOICE, not a vanilla question: GMod's own pad input already follows focus).
    if system and system.HasFocus and not system.HasFocus() then
      return {rx = 0, ry = 0, lx = 0, ly = 0, buttons = {}, analogLeft = true}
    end
    local ok, rx, ry, lx, ly, bits = pcall(mod.Poll)
    if not ok then return nil end
    bits = bits or 0
    local function has(m) return bit.band(bits, m) ~= 0 end
    local b = {}
    if has(0x10) then b.slot0 = true end
    if has(0x80) then b.slot1 = true end
    if has(0x20) then b.slot2 = true end
    if has(0x40) then b.slot3 = true end
    if has(0x8) or has(0x2) then b.jump = true end
    if has(0x200) then b.dive = true end                       -- L3: crouch / dive (helper/react, EXE 0x80061940)
    if has(0x400) then b.r3 = true end                         -- R3: slingback ammo (EXE 0x8009ADA8)
    if has(0x100) then b.select = true end                     -- Select (DualSense Create): gadget menu
    if has(0x800) then b.start = true end                      -- Start (DualSense Options): pause
    -- camera (vanilla pad: D-pad left 0x8000 / right 0x2000 / up 0x1000 / down 0x4000, L1 0x4, L2 0x1)
    if has(0x8000) then b.cam_left = true end
    if has(0x2000) then b.cam_right = true end
    if has(0x1000) then b.cam_up = true end
    if has(0x4000) then b.cam_down = true end
    if has(0x4) then b.recenter = true end
    if has(0x1) then b.look = true end
    return {rx = rx or 0, ry = ry or 0, lx = lx or 0, ly = ly or 0, buttons = b, analogLeft = true}
  end,
  rumble = function(lo, hi, s)
    if system and system.HasFocus and not system.HasFocus() then return end   -- the focused window owns the pad
    if mod and mod.Rumble then pcall(mod.Rumble, lo, hi, s) end
  end,
})
M.Sources = reg

-- ------------------------------------------------------------------ gadget slots
-- Spike's movement state (core/movement.lua names) or nil when the vanilla movement is off.
local function spikeAnim(ply)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st and st.anim or nil
end
M.SpikeAnim = spikeAnim

local function selectSlot(ply, i)
  if not cv.slots:GetBool() then return false end
  if not Controls.slotAllowed(spikeAnim(ply)) then return true end   -- EXE 0x80068B7C: not while swimming (eaten)
  local cls = Src.parseSlots(cv.slotList:GetString())[i]
  if not cls then return false end
  local w = ply:GetWeapon(cls)
  if not IsValid(w) then return false end
  if ply:GetActiveWeapon() ~= w then input.SelectWeapon(w)       -- vanilla: pressing it again does not swing
  elseif cls == "spike_rccar" then M.RCCarPut() end               -- helper/rccar: again = put the car down
  return true
end
M.SelectSlot = selectSlot

-- Number keys 1-4 = slots 0-3 for a Spike player; an empty or unowned slot falls through to GMod's weapon menu.
-- Pad buttons: GMod's own pad binds (360controller.cfg) are swallowed for Spike while spike_pad is on (CHOICE,
-- core/controls.lua swallowPadBind); the pad's vanilla map is read directly by the "pad" source above.
local function bindPress(ply, bind, pressed, code)
  if not SpikeGmod.IsSpike(ply) then return end
  if cv.pad:GetBool() and Controls.swallowPadBind(code, _G.JOYSTICK_FIRST, _G.JOYSTICK_LAST) then return true end
  if not pressed or not SpikeGmod.GestureOn() then return end
  local n = tonumber(string.match(bind, "^slot(%d)$") or "")
  local menu = SpikeGmod.GadgetMenu
  local V = SpikeGmod.Victory
  if n and n >= 1 and n <= 4 and V and V.WaitingBack and V.WaitingBack(ply) then   -- [s12] keys 1-4: come back
    RunConsoleCommand("spike_victory_back") return true
  end
  if n and n >= 1 and n <= 4 and menu and menu.IsOpen() then menu.Press(ply, {["slot" .. (n - 1)] = true}) return true end
  if n and n >= 1 and n <= 4 and selectSlot(ply, n - 1) then return true end
  if bind == "+reload" and M.HoldingSling(ply) then M.SlingAmmo() return true end   -- keyboard R3 (slingback ammo)
  if bind == "+reload" and M.HoldingRCCar(ply) then M.RCCarPut() return true end    -- helper/rccar: R3 = put down
end
M.BindPress = bindPress
hook.Add("PlayerBindPress", "spikegmod_input_slots", bindPress)

-- ------------------------------------------------------------------ mouse
hook.Add("InputMouseApply", "spikegmod_input_mouse", function(cmd, x, y, ang)
  local ply = LocalPlayer()
  local hold = keyDown(cv.holdKey)
  local capture = not gadgetBlocked() and Flick.captures(cv.flick:GetBool(), holdingGadget(ply), mouseConflict(ply),
    keyDown(cv.modKey), hold)
  S.captured = capture
  if not capture then return end
  S.mouseX, S.mouseY = S.mouseX + x, S.mouseY + y
  return true  -- the mouse drives the virtual stick, not the view
end)

function M.MouseCaptured() return S.captured == true end

-- A pad button of the source in use (camera actions: cam_left/right/up/down, recenter, look), for spikegmod/camera.lua.
function M.PadDown(name) return S.buttons ~= nil and S.buttons[name] == true end

-- ------------------------------------------------------------------ the 60 Hz sample loop and the 30 Hz send
local SAMPLE = 1 / 60

local function send()
  local flags = 0
  if Gesture.isHeld(g.state) then flags = flags + 1 end
  if S.backAt and S.nSample - S.backAt < Gesture.BACK_WINDOW then flags = flags + 8 end   -- slingback crouch row
  if slingTargeting() then flags = flags + 16 end   -- slingback L2 targeting: the server aims along the view
  local sd = Gesture.spinDir(g.state)
  if sd > 0 then flags = flags + 2 elseif sd < 0 then flags = flags + 4 end
  if S.pushSeq ~= S.sentSeq and S.pushFlick then flags = flags + 32 end   -- helper/punch: the new push is a flick (8)
  local act = math.min(Gesture.activity(g), 65535)       -- helper/flyer: activity (pad +0x1BC) decays after a release
  if (g.m or 0) > 0 and M.HoldingRCCar(LocalPlayer()) then flags = flags + 64 end   -- helper/rccar: stream the stick (bit 64)
  if S.pushSeq == S.sentSeq and flags == S.sentFlags and (flags == 0 or flags == 16) and act == S.sentAct then return end
  net.Start("spikegmod_gesture")
  net.WriteUInt(S.pushSeq % 256, 8)
  net.WriteUInt(flags, 8)
  net.WriteFloat(S.pushAim or 0 / 0)
  net.WriteFloat(S.look or 0 / 0)
  net.WriteUInt(math.min(math.abs(g.sum or 0), 255), 8)   -- helper/hoop: |spin sum| (pad +0x1B4) for the hoop charge
  net.WriteUInt(g.m or 0, 8)                              -- helper/hoop: stick strength m (+0x182)
  net.WriteUInt(act, 16)                                  -- helper/flyer: right-stick activity (+0x1BC)
  net.SendToServer()
  S.sentSeq, S.sentFlags, S.sentAct = S.pushSeq, flags, act
end

local function oneSample(ply, n)
  -- the mouse movement of this frame is spread over the samples due in it
  local mdx, mdy = S.mouseX / n, S.mouseY / n
  local cfg = {speed = cv.flickSpeed:GetFloat(), linger = cv.flickLinger:GetInt(), turnMin = cv.flickTurn:GetFloat(),
               restY = M.HoldingSling(ply) and -1 or nil}
  local hold = S.captured and keyDown(cv.holdKey)
  if S.captured then flickSample.x, flickSample.y = Flick.sample(fl, mdx, mdy, hold, cfg)
  else fl.linger, fl.active = 0, false; flickSample.x, flickSample.y = 0, 0 end
  local smp = Src.poll(reg, cv.input:GetString(), RealTime(), SAMPLE)
  local active = holdingGadget(ply) and not gadgetBlocked() and not uiBusy()
  local rx, ry = 0, 0
  if smp and active then rx, ry = smp.rx or 0, smp.ry or 0 end
  local _, push = Gesture.sample(g, rx, ry)
  local cam = camYaw(ply)
  S.look = g.m > 0 and Gesture.aimYaw(cam, rx, ry) or SpikeGmod.Swing.norm(cam + 180)
  if push then S.pushSeq, S.pushAim = S.pushSeq + 1, S.look end
  if push then S.pushFlick = push == "flick" end      -- helper/punch: cond 10 (flick) vs 43 (any push)
  S.nSample = (S.nSample or 0) + 1
  if push and M.HoldingSling(ply) and Gesture.isBackPush(S.look, ply:GetNWFloat("SpikeFacing", ply:EyeAngles().y)) then
    S.backAt = S.nSample
  end
  -- buttons: slots on the press (the last of triangle, square, circle, cross wins: EXE 0x80067974), R3 / Start /
  -- Select on the press, jump while down
  local b = (smp and smp.buttons) or {}
  if SpikeGmod.IsSpike(ply) and not uiBusy() then
    local pr = Src.pressed(S.buttons, b)
    local menu = SpikeGmod.GadgetMenu
    local i = Controls.pickSlot(pr)
    local V = SpikeGmod.Victory
    if i and V and V.WaitingBack and V.WaitingBack(ply) then   -- [s12] spike_victory: a face button brings you back
      RunConsoleCommand("spike_victory_back")
    elseif menu and menu.IsOpen() then menu.Press(ply, pr)   -- Select menu: D-pad moves, a face button assigns
    elseif i then selectSlot(ply, i) end
    if pr.r3 and M.HoldingSling(ply) then M.SlingAmmo() end
    if pr.r3 and M.HoldingRCCar(ply) then M.RCCarPut() end      -- helper/rccar (EXE 0x8006328C)
    if pr.start then M.Start() end
    if pr.select then M.Select() end
  end
  S.buttons = b
  S.jump = b.jump == true
  S.dive = b.dive == true
  S.r3 = b.r3 == true
  S.left = (smp and smp.analogLeft and cv.gaits:GetBool()) and {smp.lx or 0, smp.ly or 0} or nil
end

hook.Add("Think", "spikegmod_input_think", function()
  local ply = LocalPlayer()
  if not IsValid(ply) then return end
  local now = RealTime()
  local dt = S.last and now - S.last or 0
  S.last = now
  local n
  n, S.acc = Ctl.ticks(S.acc, dt, SAMPLE, 8)
  for _ = 1, n do oneSample(ply, n) end
  if n > 0 then S.mouseX, S.mouseY = 0, 0 end
  local k
  k, S.sendAcc = Ctl.ticks(S.sendAcc, dt, 1 / 30, 2)
  if k > 0 and SpikeGmod.IsSpike(ply) then send() end
end)

-- R1/R2 jump and the pad's left stick. ONE movement authority: the vanilla movement core (core/movement.lua via
-- spikegmod/movement.lua) turns the stick into walk / jog / run, speed and turning; this hook only hands it the raw
-- stick (MoveCore.padCmd -> cmdFromStick: analog forward/side, movement key bits cleared so the core reads the
-- analog value). Forward/side are camera-relative because the camera's CreateMove sets the view yaw to the camera
-- yaw (hook order does not matter: the server applies the final view angles). A stick inside the vanilla dead zone
-- leaves the usercmd alone (keys keep working).
local MOVE_KEYS = bit.bor(IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT)

-- The pad's left stick as usercmd forward / side (nil inside the vanilla dead zone or without an analog pad). The
-- camera's look mode reads it: the move hook below skips look mode, so the usercmd never carries the stick there.
function M.PadLeftMove()
  local l = S.left
  if not l then return nil end
  return SpikeGmod.MoveCore.padCmd(l[1], l[2])
end
-- The pad's left stick for the look mode, proportional: the gesture engine's processed stick (dead zone mapped,
-- -127..127) as -1..1. EXE: the look code reads the pad block's +0xA2 / +0xA3, and 0x800140A8 copies the newest
-- ring entry (unit direction * m, the processed sample) to +0xA0 every sample, so +0xA2 / +0xA3 = processed LX / LY.
-- nil without an analog pad or inside the dead zone (then the keys count, full tilt).
function M.PadLeftLook()
  local l = S.left
  if not l then return nil end
  local m = Gesture.mag(l[1], l[2])
  if m <= 0 then return nil end
  local px, py = Gesture.processed(l[1], l[2], m)
  return px / 127, py / 127
end

hook.Add("CreateMove", "spikegmod_input_move", function(cmd)
  local ply = LocalPlayer()
  if not IsValid(ply) or not SpikeGmod.IsSpike(ply) or lookMode() then return end
  -- helper/radar (begin): the Monkey Radar's L2 close-up (camera.lua M.RadarCloseup): vanilla Spike gets no stick and
  -- no R1/R2 there (EXE 0x80060A30 keeps buttons & 0x2F0: face buttons + L3), so only the dive key passes.
  local cvw = camView()
  if cvw and cvw.RadarCloseup and cvw.RadarCloseup() then
    if S.dive then cmd:AddKey(IN_DUCK) end
    return
  end
  -- helper/radar (end)
  if S.jump then cmd:AddKey(IN_JUMP) end
  if S.dive then cmd:AddKey(IN_DUCK) end                     -- vanilla L3 = the core's crouch / dive (IN_DUCK)
  if S.r3 then cmd:AddKey(IN_RELOAD) end                     -- vanilla R3 held = the core's crawl hide (helper/react)
  local l = S.left
  local fwd, side
  if l then fwd, side = SpikeGmod.MoveCore.padCmd(l[1], l[2]) end
  local keys = bit.band(cmd:GetButtons(), MOVE_KEYS) ~= 0
  -- crawling: vanilla needs L3 only with the stick centred (rows 17 / 19, core/controls.lua holdDuck); GMod's
  -- crouch hull follows IN_DUCK, so it stays down while Spike crawls
  if Controls.holdDuck(spikeAnim(ply), fwd ~= nil or keys) then cmd:AddKey(IN_DUCK) end
  if not fwd then
    -- an analog pad inside the vanilla dead zone (m 0): no movement. GMod's own joystick move (joy_*, `joystick 1`)
    -- would otherwise walk Spike on a tilt the game ignores; the keyboard keys are kept
    if l and not keys then cmd:SetForwardMove(0); cmd:SetSideMove(0) end
    return
  end
  cmd:SetButtons(bit.band(cmd:GetButtons(), bit.bnot(MOVE_KEYS)))
  cmd:SetForwardMove(fwd)
  cmd:SetSideMove(side)
end)

-- ------------------------------------------------------------------ Slingback Shooter (docs/slingback.md)
-- Ammo type: vanilla R3 (EXE 0x8009ADA8: pad bit 0x400 pressed -> next type, sound 3). Pad: the right stick's click
-- (KEY_XBUTTON_STICK2); keyboard: the reload key (+reload, R by default). The server cycles and answers with NW ints.
function M.HoldingSling(ply)
  if not IsValid(ply) then return false end
  local w = ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_slingback" and SpikeGmod.IsSpike(ply)
end
-- Both come through the input sources' r3 button (GMod pad KEY_XBUTTON_STICK2, spikepad bit 0x400) and the bind hook
-- above (+reload). helper/controls: the module's R3 was not read before.
function M.SlingAmmo()
  net.Start("spikegmod_sling_ammo")
  net.SendToServer()
end

-- helper/rccar (begin): the RC Car's put down (input_sv.lua IN.RCCarPut) and the stick strength the camera reads.
function M.HoldingRCCar(ply)
  if not IsValid(ply) then return false end
  local w = ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_rccar" and SpikeGmod.IsSpike(ply)
end
function M.RCCarPut()
  net.Start("spikegmod_rccar")
  net.SendToServer()
end
function M.RightM() return g.m or 0 end
-- helper/rccar (end)

-- ------------------------------------------------------------------ Start / Select
-- Start (EXE 0x8005C314: pressed -> pause menu 0x8007292C(1), sound 2): GMod cannot pause a multiplayer game, so it
-- opens GMod's own menu (CHOICE). Select (EXE 0x8005C31C: pressed -> gadget menu 0x8007292C(0xA), sound 2): the
-- gadget assignment menu (spikegmod/gadget_menu.lua).
function M.Start()
  if gui.ActivateGameUI then gui.ActivateGameUI() end
end
function M.Select()
  local GM_ = SpikeGmod.GadgetMenu
  if GM_ and GM_.Toggle then GM_.Toggle() end
end

-- Read-only snapshot for tests (test bridge `lua`, client realm).
function M.Debug()
  return {source = reg.current, state = g.state, m = g.m, sum = g.sum, pushSeq = S.pushSeq, pushAim = S.pushAim,
          look = S.look,
          captured = S.captured, stick = {flickSample.x, flickSample.y}}
end

return M
