-- Client: the vanilla Ape Escape camera for Spike players (docs/camera_study.md). Non-Spike players keep GMod's view.
-- The camera itself is core/camera.lua (a tick-for-tick port of 0x800495F4 at a fixed 30 Hz in PSX integers);
-- this file feeds it, interpolates between ticks for smooth frames, moves Spike camera-relative and draws him.
-- Origin tags as in core/camera.lua. Movement needs no server code: GMod's server moves a player by the view angles
-- in his usercmd, which CreateMove sets here, so multiplayer works as is.
local Cam = SpikeGmod.Camera
local Ctl = SpikeGmod.CamCtl
local M = {}

local cvEnable = CreateClientConVar("spike_cam", "1", true, false,
  "1 = Ape Escape's own camera when you play Spike (vanilla). 0 = Garry's Mod's normal view.")
local cvMouse = CreateClientConVar("spike_cam_mouse", "0", true, false,
  "NOT VANILLA (Ape Escape has no mouse look). 1 = moving the mouse left/right orbits Spike's camera. 0 = vanilla: the mouse does not move the camera.")
local cvMouseSpeed = CreateClientConVar("spike_cam_mouse_speed", "1", true, false,
  "NOT VANILLA: mouse orbit speed for spike_cam_mouse 1 (1 = the same degrees per pixel as GMod's mouse look).")
-- [helper/capture] the vanilla capture camera (core/capture.lua): on a catch, this player's own view circles him.
-- [helper/victorycam] the same switch runs the two victory cameras (last_monkey_get, stage_clear) on a win.
local cvCapture = CreateClientConVar("spike_capture_cam", "1", true, false,
  "1 = the vanilla scripted cameras on your own view: the capture camera circles Spike when he catches a monkey and the victory cameras play when you win; 0 = off", 0, 1)
M.CaptureConVar = "spike_capture_cam"
local cvKey = {}
for _, a in ipairs(Ctl.ACTIONS) do
  cvKey[a.name] = CreateClientConVar("spike_key_" .. a.name, a.key, true, false,
    "Key for Spike's camera: " .. a.help .. " (vanilla " .. a.vanilla .. "). A GMod key name as in bind, \"\" = none.")
end

-- Hull trace for the eye (GMod has no terrain height map: closest faithful option, docs/camera_study.md step 6).
M.HULL = Vector(2, 2, 2)            -- GUESS: a 4-unit box around the eye
M.MASK = MASK_SOLID_BRUSHONLY       -- GUESS: world brushes only, like vanilla terrain (props do not push the camera)
M.MAX_TICKS = 8                     -- catch-up cap per frame
M.RESET_DIST = 256                  -- GUESS: Spike moved more than this (GMod units) in one tick = teleport, re-init

-- --------------------------------------------------------------------------------------------- state
local S = {active = false}
M.S = S
local held = {}                     -- +spike_cam_* console commands currently held
local edge = {}                     -- polled key state last frame (for press edges)
local lastMove = {forward = 0, side = 0}
local pendingOrbit = 0
local facing = setmetatable({}, {__mode = "k"})

local function vecOf(p) local x, y, z = Cam.toGmod(p) return Vector(x, y, z) end

-- Spike's world-space facing (render yaw) for any Spike player on this client.
-- [s12] The club spin sequences (core/swing.lua SEQ club10 / club11): while one runs vanilla's camera holds still
-- (MEASURED). The spin ends (club12 / 13) come after the stick is released: the still counter counts again there.
M.SPIN_SEQS = {club_spin_cw = true, club_spin_ccw = true}
function M.FacingYaw(ply)
  local v = ply:GetVelocity()
  local swinging = ply:GetNWString("SpikeSwingKind", "") ~= ""
  local eyeYaw = ply:EyeAngles().y
  if ply == LocalPlayer() and S.look then return Cam.yawToDeg(S.look.yaw) end
  -- ONE facing: with vanilla movement on (spike_move 1) it is the movement core's facing (movement.lua); during a
  -- gadget swing the core copies the swing machine's facing (SpikeFacing: 30 deg/tick toward the aim, input_sv.lua),
  -- so the camera recenters behind the same yaw Spike is drawn with (MEASURED, camera study).
  local mvYaw = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw(ply)
  if mvYaw then facing[ply] = mvYaw; return mvYaw end
  -- spike_move 0: vanilla gadget use still turns Spike to SpikeFacing; old attack-button path: eye yaw.
  local aim = eyeYaw
  if ply:GetNWString("SpikeSwingSeq", "") ~= "" then aim = ply:GetNWFloat("SpikeFacing", eyeYaw); swinging = true end
  local y = Ctl.facing(facing[ply], v.x, v.y, swinging, aim, ply:IsBot())
  facing[ply] = y
  return y
end

local function uiBusy()
  return gui.IsGameUIVisible() or gui.IsConsoleVisible() or vgui.GetKeyboardFocus() ~= nil
    or (IsValid(LocalPlayer()) and LocalPlayer():IsTyping())
end

local function menuOpen() return SpikeGmod.GadgetMenu ~= nil and SpikeGmod.GadgetMenu.IsOpen() end

local function keyDown(action)
  if menuOpen() then return false end                  -- the Select menu owns the D-pad / arrows
  if held[action] then return true end
  if SpikeGmod.Input and SpikeGmod.Input.PadDown and SpikeGmod.Input.PadDown(action) and not uiBusy() then
    return true                                        -- the pad's D-pad / L1 / L2 (spikegmod/input.lua)
  end
  local name = cvKey[action]:GetString()
  if name == "" or uiBusy() then return false end
  local code = input.GetKeyCode(name)
  if not code or code <= 0 then return false end
  return input.IsButtonDown(code)
end

local function pressed(action)
  local d = keyDown(action)
  local was = edge[action]
  edge[action] = d
  return d and not was
end

-- helper/death: while a Spike player lies dead (spikegmod/death.lua's corpse) the vanilla camera stays on, following
-- the corpse instead of GMod's death view. Vanilla: the camera tick (0x800495F4 and the rig code 0x80046000-0x8004C000)
-- has no case for the dead anims 34/35/73/74 or for HP (static search for reads of Spike +0x5E / +0x70 / +0xE8: only
-- anim 45 and the gadget sets are tested), so the follow rig simply keeps running on the motionless Spike.
-- A real spectator mode (another addon) still wins. Returns the subject's position and yaw (GMod) or nil: the corpse,
-- or the dead player himself for the moment before the corpse reaches this client.
function M.DeadSubject(ply)
  local D = SpikeGmod.Death
  if ply:Alive() or not D or not D.Managed(ply) then return nil end
  local om = ply:GetObserverMode()
  if om ~= OBS_MODE_NONE and om ~= OBS_MODE_DEATHCAM and om ~= OBS_MODE_FREEZECAM then return nil end
  local c = D.Corpse(ply)
  if c then return c:GetPos(), c:GetAngles().y end
  return ply:GetPos(), facing[ply] or ply:EyeAngles().y
end

function M.Active(ply)
  if not cvEnable:GetBool() or not IsValid(ply) or not SpikeGmod.IsSpike(ply) then return false end
  if not ply:Alive() then return M.DeadSubject(ply) ~= nil end
  if ply:InVehicle() or ply:GetObserverMode() ~= OBS_MODE_NONE then return false end
  -- noclip: GMod's own view (vanilla has no noclip; a fixed-pitch follow camera could not fly up or down)
  if ply:GetMoveType() == MOVETYPE_NOCLIP then return false end
  return true
end

-- The bridge's posed screenshots (DEV builds only) take the view; its "screen" shots keep ours.
local function bridgeShot()
  local tb = SpikeGmodTB
  if not tb or not tb.current_shot then return false end
  local s = tb.current_shot()
  return s ~= nil and not s.result and (s.args.mode or "screen") ~= "screen"
end

-- --------------------------------------------------------------------------------------------- world probes
local function ground(x, y, z)
  local gx, gy, gz = x / 4, z / 4, -y / 4
  local tr = util.TraceLine({start = Vector(gx, gy, gz), endpos = Vector(gx, gy, gz - 1024), mask = M.MASK})
  if tr.StartSolid then return y - 100000 end          -- inside terrain: "ground" far above
  if not tr.Hit then return nil end
  return math.floor(-tr.HitPos.z * 4 + 0.5)
end

local function blocked(tgt, eye)
  local tr = util.TraceHull({start = vecOf(tgt), endpos = vecOf(eye), mins = -M.HULL, maxs = M.HULL, mask = M.MASK})
  return tr.Hit
end
local WORLD = {ground = ground, blocked = blocked}

-- --------------------------------------------------------------------------------------------- tick
local function faceVec(deg) local a = Cam.degToYaw(deg) return {x = Cam.rcos(a), z = Cam.rsin(a)} end

local function reset(ply)
  local p = ply:GetPos()
  local dp, yaw = M.DeadSubject(ply)
  if dp then p = dp; S.dead = true else yaw = M.FacingYaw(ply) end
  local inp = {pos = Cam.toPsx(p.x, p.y, p.z), face = faceVec(yaw)}
  S.rig = Cam.new(inp)
  S.look, S.blend = nil, nil
  S.prev, S.cur = nil, nil
  S.acc = 0
end

local function finalView()
  local e, t
  if S.look then e, t = Cam.lookView(S.look) else e, t = S.rig.eye, S.rig.tgt end
  if S.blend then
    Cam.blendStep(S.blend)
    e, t = Cam.blendApply(S.blend, e, t)
    if S.blend.b <= 0 then S.blend = nil end
  end
  local se, stg = Cam.shakeTick(S.rig)                      -- 0x80048BBC: final eye / target only
  if se then
    e = {x = e.x + se.x, y = e.y + se.y, z = e.z + se.z}
    t = {x = t.x + stg.x, y = t.y + stg.y, z = t.z + stg.z}
  end
  return {eye = {x = e.x, y = e.y, z = e.z}, tgt = {x = t.x, y = t.y, z = t.z}}
end

function M.ToggleLook(silent)
  local ply = LocalPlayer()
  if not S.active or not S.rig then return end
  if M.RadarL2 and M.RadarL2(ply) then return end           -- helper/radar: L2 with the radar = the close-up
  local old = S.cur or finalView()
  if S.look then
    S.look = nil
  else
    local p = ply:GetPos()
    S.look = Cam.lookNew(Cam.toPsx(p.x, p.y, p.z), faceVec(M.FacingYaw(ply)), M.HoldingSling(ply))
  end
  S.blend = Cam.blendNew(old.eye, old.tgt)
  -- EXE 0x800877F8 (PlaySe): sound 4 entering look / targeting (0x80048414, 0x8004B4F4), 5 leaving (0x80048724,
  -- 0x8004B534). helper/sling.
  if not silent and SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.Play then
    SpikeGmod.SoundEvents.Play(S.look and "cam_look_on" or "cam_look_off", {self2d = true})
  end
end

-- helper/sling: L2 with the slingback held = vanilla "L2 targeting" (EXE 0x80048544: gadget 3 -> 0x8004B4B8 sets
-- control +0x46): the same first-person view; the right stick keeps working for the slingback (0x80060B44 copies the
-- right-stick state only in this mode) and the shot goes along the view (0x8007AB5C). spikegmod/input.lua and
-- input_sv.lua read M.Targeting().
function M.HoldingSling(ply)
  local I = SpikeGmod.Input
  return I ~= nil and I.HoldingSling ~= nil and I.HoldingSling(ply) or false
end
function M.Targeting() return S.look ~= nil and S.look.sling == true end

-- The camera core's yaw in GMod degrees (the yaw camera-relative movement and gadget aim use), or nil when off.
function M.Yaw()
  if not S.active or not S.view then return nil end
  return (S.view.tgt - S.view.eye):Angle().y
end

-- L1 (vanilla 0x80048640): recenter, only while the last recenter's countdown is below 15 (core/controls.lua), with
-- sound 4 (EXE 0x80048720, the same id as entering look mode).
function M.Recenter()
  if not (S.active and S.rig and not S.look) then return end
  if not SpikeGmod.Controls.recenterAllowed(S.rig.l1) then return end
  Cam.recenter(S.rig)
  if SpikeGmod.RCCarCamL1 then SpikeGmod.RCCarCamL1() end   -- helper/rccar: L1 stops the turn toward the car
  if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.Play then SpikeGmod.SoundEvents.Play("cam_look_on", {self2d = true}) end
end

-- The look mode the camera is in: nil, "look" (plain L2 look) or "target" (slingback L2 targeting).
function M.LookMode() return S.look and (S.look.sling and "target" or "look") or nil end

local function heldGadget(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  local c = IsValid(w) and w:GetClass() or ""
  return ({spike_club = "club", spike_net = "net", spike_slingback = "sling", spike_radar = "radar"})[c] or c
end

-- A shoulder button press, with the vanilla rules (core/controls.lua shoulder / lookEntry; EXE camera rig
-- 0x80048454): in look mode L1 or L2 leave it; L1 otherwise recenters; L2 enters look / targeting only from the
-- states the game allows, else (club / net) the refusal sound 0x30 (not exported yet: silent) with its 12-tick
-- cooldown.
function M.Shoulder(button)
  local C = SpikeGmod.Controls
  local ply = LocalPlayer()
  if S.vic then return end                    -- [helper/victorycam] no L1 / L2 during the victory camera (CHOICE)
  -- helper/radar: L2 with the radar held (or in its close-up) = the radar close-up (camera rig: gadget 2 has no
  -- plain look, core/controls.lua lookEntry -> nil; the close-up is its own L2 path, 0x80048D10).
  if button == "L2" and (S.radar or M.HoldingRadar(ply)) then M.RadarL2(ply) return "radar" end
  local act = C.shoulder(M.LookMode(), button, S.rig and S.rig.l1)
  if act == "exit" then M.ToggleLook() return "exit" end
  if act == "recenter" then M.Recenter() return "recenter" end
  if button ~= "L2" then return nil end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local e = C.lookEntry(heldGadget(ply), st and st.anim or nil)
  if e == "look" or e == "target" then M.ToggleLook() return e end
  if e == "deny" then
    local now = RealTime()
    if not S.denyAt or now - S.denyAt >= C.DENY_COOLDOWN * Cam.TICK then
      S.denyAt = now
      if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.Play then SpikeGmod.SoundEvents.Play("ui_denied", {self2d = true}) end
    end
    return "deny"
  end
  return nil
end

-- Spike's state for the camera overrides (helper/react): posture class, deep water, shake on a hit / hard landing.
-- Shake kind 0 = every knock path of the contact handler (0x80066FC8, not the trip), kind 1 = the hard landing
-- (0x8006B570 from landing action 12). Started when the state is entered (the client sees the predicted anim).
M.SHAKE_ON = {knock = 0, hurt = 0, hurt_2 = 0, launch = 0, swim_hurt = 0, hard_land = 1,
              pound_land = 1, pound_hurt = 1}   -- anim 69 landing: 0x8006BF84 always (EXE 0x80066794)
M.DEEP_UP = 64            -- EXE 0x8006B9F8: Spike y > water surface + 256 PSX (64 u; Spike's origin = feet: GUESS)
function M.StateInputs(ply, inp)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
  if not st then return inp end
  inp.class = st.class
  S.lastClass = st.class
  if st.class == 12 then
    inp.deep = bit.band(util.PointContents(ply:GetPos() + Vector(0, 0, M.DEEP_UP)), CONTENTS_WATER) ~= 0
  end
  if st.anim ~= S.lastAnim then
    local k = M.SHAKE_ON[st.anim]
    if k and S.rig then Cam.shake(S.rig, k) end
    S.lastAnim = st.anim
  end
  return inp
end

-- A contact (hit, knockback, banana peel, the hidden trap) leaves look mode: the contact handler clears the look flag
-- G+0x32 through 0x80048430 before its knock switch (EXE 0x8006726C; the anim-77 trap at 0x80062570). No sound.
-- Here: Spike entering one of the contact handler's states while the look is on (seen on the client).
M.LOOK_EXIT = {knock = true, hurt = true, hurt_2 = true, launch = true, trip = true, swim_hurt = true}
function M.LeaveLookOnHit(ply)
  if not S.look then return false end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
  if not st or st.anim == S.lastAnim or not M.LOOK_EXIT[st.anim] then return false end
  M.ToggleLook(true)          -- silent: the contact handler clears the look flag via 0x80048430 with no sound;
  return true                 -- the same spot ends slingback targeting (+0x46), which shares this view
end

-- helper/death: the camera's subject while dead = the corpse (position, facing; it does not move on its own).
local function deadTick(ply, p, yaw)
  if S.look then M.ToggleLook(true) end      -- GUESS: no look view on a dead Spike (vanilla L2 path not traced)
  S.radar = nil
  local mag, sx = Ctl.stick(lastMove.forward, lastMove.side)   -- the pad still reaches the camera (0x800E54A0)
  local inp = {pos = Cam.toPsx(p.x, p.y, p.z), vel = {x = 0, y = 0, z = 0}, stick = mag, stickx = sx, grounded = true,
               face = faceVec(yaw), class = 14}   -- class 0xE = dead (range flags)
  inp.left, inp.right = keyDown("cam_left"), keyDown("cam_right")
  inp.up, inp.down = keyDown("cam_up"), keyDown("cam_down")
  inp.orbit = math.floor(pendingOrbit + 0.5)
  pendingOrbit = pendingOrbit - inp.orbit
  S.lastClass = 14
  Cam.step(S.rig, inp, WORLD)
  S.prev = S.cur
  S.cur = finalView()
  S.prev = S.prev or S.cur
end
M.DeadTick = deadTick

local function tick(ply)
  local dp, dyaw = M.DeadSubject(ply)
  if dp then S.dead = true; deadTick(ply, dp, dyaw) return end
  if S.dead then S.dead = nil; reset(ply) end   -- the respawn re-inits the rig (vanilla restarts the level, mode 11)
  M.LeaveLookOnHit(ply)
  if M.VictoryCamOn(ply) then                     -- [helper/victorycam] the victory camera replaces look / radar views
    S.radar = nil
    if S.look then M.ToggleLook(true) end
  end
  if S.radar and M.RadarTick and M.RadarTick(ply) then return end   -- helper/radar: the close-up runs instead
  local p = ply:GetPos()
  local P = Cam.toPsx(p.x, p.y, p.z)
  if S.rig.last and math.abs(P.x - S.rig.last.x) + math.abs(P.y - S.rig.last.y) + math.abs(P.z - S.rig.last.z)
      > M.RESET_DIST * 4 then
    reset(ply)
  end
  local v = ply:GetVelocity()
  local mag, sx = Ctl.stick(lastMove.forward, lastMove.side)
  local inp = {pos = P, vel = Ctl.velToPsx(v.x, v.y, v.z), stick = mag, stickx = sx, grounded = ply:OnGround()}
  inp.spin = M.SPIN_SEQS[ply:GetNWString("SpikeSwingSeq", "")] == true   -- [s12] club spin: no recenter (core/camera.lua)
  if S.look and S.look.sling and not M.HoldingSling(ply) then S.look.sling = false end   -- put away: plain look (GUESS)
  if S.look then
    local lx, ly = Ctl.lookStick(lastMove.forward, lastMove.side)
    if lastMove.padX then lx, ly = lastMove.padX, lastMove.padY end   -- analog pad: proportional (EXE stick / 4, 2 y)
    -- D-pad in look mode (EXE 0x8004AD60..0x8004AE2C): yaw +-0x18, pitch +-0x100 per tick
    local dy, dp = SpikeGmod.Controls.lookDpad(keyDown("cam_left"), keyDown("cam_right"), keyDown("cam_up"),
      keyDown("cam_down"))
    local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
    S.look.crouch = st ~= nil and st.class == 8      -- EXE 0x8004AD38: eye 120 above the feet when crouched
    Cam.lookStep(S.look, lx, ly, dy, dp)
    inp.face = Cam.lookFace(S.look)                   -- Spike turns with the view (MEASURED l2c.json)
    inp.vel = {x = 0, y = 0, z = 0}
  else
    inp.face = faceVec(M.FacingYaw(ply))
    if SpikeGmod.RCCarCam then SpikeGmod.RCCarCam(ply, inp, S.rig) end   -- helper/rccar: the car camera (0x8004AA58)
    inp.left, inp.right = keyDown("cam_left"), keyDown("cam_right")
    inp.up, inp.down = keyDown("cam_up"), keyDown("cam_down")
    inp.orbit = math.floor(pendingOrbit + 0.5)
    pendingOrbit = pendingOrbit - inp.orbit
  end
  M.StateInputs(ply, inp)
  Cam.step(S.rig, inp, WORLD)
  S.prev = S.cur
  S.cur = finalView()
  S.prev = S.prev or S.cur
  M.CaptureTick(ply, P, inp.face)
  M.VictoryTick(ply, P, inp.face)
end

-- [helper/capture] The capture camera (vanilla, core/capture.lua; MEASURED bit for bit in the research copy). The
-- follow rig above keeps ticking under it (vanilla: rig 0 runs on in the background); this replaces the shown view:
-- a cut to the script's first tick, 38 ticks circling Spike (direction from the server: vanilla rand & 1), one held
-- tick, then blend mode 1 back to the follow view (b 120 .. 0). No collision (vanilla: none in the motion code).
-- Only the catching player's own view; spike_capture_cam 0 turns it off. Not with the look view or the radar.
function M.CaptureTick(ply, P, face)
  local CA, CC = SpikeGmod.Capture, SpikeGmod.CaptureCore
  if not (CA and CC) then S.cap = nil return end
  local start = CA.Start0(ply)
  if start == 0 or not cvCapture:GetBool() or S.look or S.radar then S.cap = nil; S.capT0 = start; return end
  if start ~= S.capT0 then                        -- a new capture: the script's first tick is a cut
    S.capT0 = start
    S.cap = nil
    if CA.Locked(ply) then
      local prevEye = (S.prev and S.prev.eye) or S.cur.eye  -- the final eye of the catch tick (0x800F45A8)
      S.cap = {cs = CC.camNew(CA.Dir(ply), prevEye, P, face)}
      S.prev = nil
    end
  end
  if not S.cap then return end
  S.cur = CC.viewTick(S.cap, S.cur)
  S.prev = S.prev or S.cur
  if S.cap.done then S.cap = nil end
end
function M.Capturing() return S.cap ~= nil end

-- [helper/victorycam] The victory cameras (vanilla, core/capture.lua victoryNew / victoryTick; MEASURED bit for bit in
-- the research copy, docs/victory.md). While this player's victory runs (NW SpikeVictoryStart, only the winners have
-- it, so only a winner's own view moves): "last_monkey_get" from the view shown the tick before (the capture camera's
-- after a last catch: vanilla has no blend back there) on port ticks 0..19, then at the pose (tick 20) a cut to
-- "stage_clear": in front of Spike, pulled back, the slow climb (22 4 .. 22 5), then held. The camera runs on the
-- victory clock (catching up if this client saw the start late). The follow rig keeps ticking under it; when the
-- victory ends (respawn, spike_victory's return, death) the view cuts back to it (CHOICE: vanilla ends the level).
-- spike_capture_cam 0 = off (the same switch as the capture camera).
M.VIC_CATCHUP = 400               -- ticks a late client may catch up at once (CHOICE)
function M.VictoryCamOn(ply)
  local V = SpikeGmod.Victory
  if not (V and V.Start0 and V.Phase and cvCapture:GetBool()) then return false end
  local start = V.Start0(ply)
  if start <= 0 or V.Phase(ply) == nil then return false end
  return S.vic ~= nil or start ~= S.vicT0
end
function M.VictoryTick(ply, P, face)
  local V, CC = SpikeGmod.Victory, SpikeGmod.CaptureCore
  if not (V and V.Start0 and CC and CC.victoryNew) then S.vic = nil return end
  local start = V.Start0(ply)
  local k = (start > 0 and V.Phase(ply) ~= nil) and V.Tick(ply) or nil
  if not k or not cvCapture:GetBool() or (S.vic and S.vicT0 ~= start) then
    if S.vic then S.vic, S.vicA, S.vicB, S.vicHist = nil, nil, nil, nil; S.prev = S.cur end   -- over: a cut back to the follow view
    if not k then return end
  end
  if not S.vic then
    if start == S.vicT0 then return end           -- this victory was declined (switch off at its start): stays off
    S.vicT0 = start
    if not cvCapture:GetBool() then return end
    local shown = S.prev or S.cur                 -- the view shown the tick before (0x800470CC: final eye 0x800F45A8)
    S.vic = CC.victoryNew(shown.eye)
    S.vicB = shown                                -- [s12] the blend's last tick: the view shown before
    S.cap = nil                                   -- vanilla: the new rig takes over from the capture camera
  end
  S.vicIn = {P = P, face = face}
  M.VictoryStep(k)
end
-- [s12] Steps the victory rig up to victory tick k, keeping its last two views (S.vicA -> S.vicB) for the frame blend,
-- and shows them. The blend runs on the victory clock (advance: M.VictoryAlpha), not the camera's own tick clock:
-- user, the zoom-in looked choppy (the two clocks out of phase held some frames and doubled others). Render only.
function M.VictoryStep(k)
  local CC = SpikeGmod.CaptureCore
  if not (S.vic and S.vicIn and CC) then return end
  local n = 0
  while S.vic.v < k and n < M.VIC_CATCHUP do
    local cutAt = S.vic.cut
    local view = CC.victoryTick(S.vic, S.vicIn)
    n = n + 1
    if view and view.tgt then
      local cut = S.vic.cut ~= cutAt or not S.vicB
      S.vicA = cut and view or S.vicB             -- the stage_clear cut: no blend across it
      S.vicB = view
      if cut or not S.vicHist then S.vicHist = {} end
      local H = S.vicHist                         -- [s12] the last views by rig tick, for the path average
      H[#H + 1] = {v = S.vic.v, eye = view.eye, tgt = view.tgt}
      if #H > M.VIC_AVG + 3 then table.remove(H, 1) end
    end
  end
  if S.vicB and S.vicB.tgt then S.prev, S.cur = S.vicA or S.vicB, S.vicB end
end
-- [s12] The shown view, averaged over the last VIC_AVG ticks of the rig's path (render only, CHOICE; spike_smooth 0 =
-- the plain blend). MEASURED in GMod (s12, 144 fps): vanilla's moves change speed in steps (+40..80 % every 3 ticks),
-- seen as hitches between smooth frames; the average spreads each change over the window (lag VIC_AVG / 2 ticks, only
-- in the scripted views). Same path and end points; nothing averaged across the stage_clear cut.
M.VIC_AVG = 3                     -- ticks (CHOICE)
M.VIC_SAMPLES = 24                -- samples over the window (CHOICE)
local function histAt(H, tau, key)  -- the path at rig time tau: linear between the stored ticks, clamped at both ends
  local first, last = H[1], H[#H]
  if tau <= first.v then return first[key] end
  if tau >= last.v then return last[key] end
  for i = #H - 1, 1, -1 do
    local a, b = H[i], H[i + 1]
    if tau >= a.v then
      local f = (tau - a.v) / math.max(1, b.v - a.v)
      local p, q = a[key], b[key]
      return {x = p.x + (q.x - p.x) * f, y = p.y + (q.y - p.y) * f, z = p.z + (q.z - p.z) * f}
    end
  end
  return first[key]
end
local function histAvg(H, t1, key)
  local x, y, z, n = 0, 0, 0, M.VIC_SAMPLES
  for i = 0, n - 1 do
    local p = histAt(H, t1 - M.VIC_AVG * (i + 0.5) / n, key)
    x, y, z = x + p.x, y + p.y, z + p.z
  end
  return {x = x / n, y = y / n, z = z / n}
end
-- The blend fraction into the current victory tick (nil: none running), after stepping the rig to this frame's tick;
-- or, with the path average on, the averaged eye and target as a second and third result (S.prev / S.cur then as is).
function M.VictoryAlpha(ply)
  local V = SpikeGmod.Victory
  if not (S.vic and V and V.Start0) then return nil end
  local start = V.Start0(ply)
  if start <= 0 then return nil end
  local x = (CurTime() - start) * 30 + 1e-6
  local k = math.floor(x)
  M.VictoryStep(k)
  if not (S.vicB and S.vicB.tgt) then return nil end
  local alpha = math.max(0, math.min(1, x - k))
  local Sm = SpikeGmod.Smooth
  local H = S.vicHist
  if H and #H > 0 and not (Sm and Sm.on and not Sm.on()) then
    local t1 = S.vic.v - 1 + alpha                  -- the window ends where the plain blend is (data up to S.vic.v)
    return alpha, histAvg(H, t1, "eye"), histAvg(H, t1, "tgt")
  end
  return alpha
end
function M.VictoryCam() return S.vic ~= nil end

-- Runs the fixed ticks due this frame; returns the interpolated eye and target (GMod vectors).
local function advance(ply)
  if not S.active or not S.rig then
    S.active = true
    reset(ply)
    S.lastT = RealTime()
  end
  local frozen = SpikeGmod.Capture ~= nil and (SpikeGmod.Capture.Frozen or SpikeGmod.Capture.Locked)(ply)   -- [helper/capture] no L1 / L2 either
  frozen = frozen or S.vic ~= nil                     -- [helper/victorycam] nor during the victory camera (CHOICE)
  if ply:Alive() and not frozen then                  -- helper/death: no L1 / L2 on a dead Spike (GUESS)
    if pressed("recenter") then M.Shoulder("L1") end
    if pressed("look") then M.Shoulder("L2") end
  end
  local now = RealTime()
  local n, acc, alpha = Ctl.ticks(S.acc, now - (S.lastT or now), Cam.TICK, M.MAX_TICKS)
  S.lastT, S.acc = now, acc
  if not S.cur then tick(ply); alpha = 1 end
  for _ = 1, n do tick(ply) end
  local va, ve, vt = M.VictoryAlpha(ply)            -- [s12] the victory camera blends on its own clock
  if ve then return vecOf(ve), vecOf(vt) end
  alpha = va or alpha
  local e0, e1 = vecOf(S.prev.eye), vecOf(S.cur.eye)
  local t0, t1 = vecOf(S.prev.tgt), vecOf(S.cur.tgt)
  return LerpVector(alpha, e0, e1), LerpVector(alpha, t0, t1)
end

-- --------------------------------------------------------------------------------------------- hooks
hook.Add("CalcView", "spikegmod_camera", function(ply, origin, angles, fov)
  if not M.Active(ply) then S.active = false; S.look = nil; S.radar = nil; return end
  if bridgeShot() then return end
  local eye, tgt = advance(ply)
  S.view = {eye = eye, tgt = tgt}
  return {origin = eye, angles = (tgt - eye):Angle(), fov = Cam.FOV, drawviewer = S.look == nil}
end)

hook.Add("CreateMove", "spikegmod_camera_move", function(cmd)
  local ply = LocalPlayer()
  if not S.active or not M.Active(ply) or not S.view then return end
  lastMove.forward, lastMove.side = cmd:GetForwardMove(), cmd:GetSideMove()
  lastMove.padX, lastMove.padY = nil, nil
  if not ply:Alive() then return end                  -- helper/death: dead, the stick only reaches the camera
  -- [helper/capture] frozen for the capture (vanilla mode 8): no movement, no buttons; the view angles stay
  if SpikeGmod.Capture and (SpikeGmod.Capture.Frozen or SpikeGmod.Capture.Locked)(ply) then
    cmd:ClearMovement()
    cmd:RemoveKey(bit.bor(IN_JUMP, IN_DUCK, IN_ATTACK, IN_ATTACK2, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT))
    lastMove.forward, lastMove.side = 0, 0
    local a = (S.view.tgt - S.view.eye):Angle()
    cmd:SetViewAngles(Angle(0, a.y, 0))
    return
  end
  if S.look and SpikeGmod.Input and SpikeGmod.Input.PadLeftLook then
    lastMove.padX, lastMove.padY = SpikeGmod.Input.PadLeftLook()   -- vanilla: the left stick turns the look view
  end
  -- R1 / R2 in plain look mode: Spike jumps and the jump leaves look mode (EXE 0x80060AF0 mask 0xFA keeps R1/R2,
  -- jump action 0x80065C74 calls the look exit). Not in the slingback's targeting (mask 0x2F0). New presses only.
  local jumpDown = cmd:KeyDown(IN_JUMP) or (SpikeGmod.Input ~= nil and SpikeGmod.Input.S ~= nil and SpikeGmod.Input.S.jump == true)
  local jumpNew = jumpDown and not S.jumpWas
  S.jumpWas = jumpDown
  if S.look and jumpNew and SpikeGmod.Controls.lookJump(M.LookMode()) then
    M.ToggleLook()
    cmd:AddKey(IN_JUMP)
  end
  if S.radar then                                            -- helper/radar: the close-up (block below)
    M.RadarMove(cmd)
    return
  end
  if S.look then
    -- look mode: Spike stands still; the move keys turn the view (MEASURED); right stick does nothing (MEASURED;
    -- EXE 0x80060A30: Spike's input gets no stick and no L1/L2/R1/R2 in look mode), so no club / net swing;
    -- jump/duck blocked too. Slingback targeting (M.Targeting): the right stick still pulls (spikegmod/input.lua).
    cmd:ClearMovement()
    cmd:RemoveKey(bit.bor(IN_JUMP, IN_DUCK, IN_ATTACK, IN_ATTACK2, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT))
    local e, t = Cam.lookView(S.look)
    local p, y = Ctl.viewAngles(e, t)
    cmd:SetViewAngles(Angle(p, y, 0))
    return
  end
  -- while the mouse drives the gadget (mouse flick, spikegmod/input.lua) it does not orbit the camera
  if cvMouse:GetBool() and not (SpikeGmod.Input and SpikeGmod.Input.MouseCaptured()) then
    pendingOrbit = pendingOrbit + Ctl.mouseOrbit(cmd:GetMouseX(), GetConVarNumber("sensitivity"),
      GetConVarNumber("m_yaw"), cvMouseSpeed:GetFloat())
  end
  -- camera-relative movement: forward = away from the camera, pitch 0 (vanilla)
  local a = (S.view.tgt - S.view.eye):Angle()
  cmd:SetViewAngles(Angle(0, a.y, 0))
end)

hook.Add("ShouldDrawLocalPlayer", "spikegmod_camera_draw", function(ply)
  if S.active and M.Active(ply) then return S.look == nil end
end)

-- No first-person gadget view model: vanilla has none (docs/camera_study.md); the gadget is seen in Spike's hand.
hook.Add("PreDrawViewModel", "spikegmod_camera_noviewmodel", function(vm, ply)
  if S.active and M.Active(ply) then return true end
end)

-- Vanilla has no crosshair.
hook.Add("HUDShouldDraw", "spikegmod_camera_crosshair", function(name)
  if name == "CHudCrosshair" and S.active and M.Active(LocalPlayer()) then return false end
end)

-- Spike's body faces where he runs (not the camera): render angles from Ctl.facing. In the water the body is also
-- pitched by the swim pitch (vanilla: anims 70/71 take their root orientation from the body vector +0x80, EXE
-- 0x80063764; pitch +0x300 = 67.5 deg nose down while diving, negative = rising). Source pitch is also + = down.
-- helper/smooth (begin): the yaw Spike is DRAWN with, without stepping anything (the shadow copy asks too, earlier in
-- the frame, shadow_proxy.lua BodyAngles). tickDriven = it is a 30 Hz value (the movement core's facing, the L2 look
-- yaw) that spikegmod/smooth_draw.lua blends between ticks; nil, false = the spike_move 0 fallback (drawn as is).
function M.DrawYawSource(ply)
  if ply == LocalPlayer() and S.look then return Cam.yawToDeg(S.look.yaw), true end
  local mvYaw = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw(ply)
  if mvYaw then return mvYaw, true end
  return nil, false
end
-- helper/smooth (end)

hook.Add("PrePlayerDraw", "spikegmod_camera_facing", function(ply)
  if not SpikeGmod.IsSpike(ply) then return end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
  local pitch = (st and st.pitch) and st.pitch * 360 / 4096 or 0
  local yaw = M.FacingYaw(ply)
  -- helper/smooth (begin): blend the 30 Hz yaw / swim pitch between ticks (render only; FacingYaw itself unchanged)
  local SD = SpikeGmod.SmoothDraw
  if SD then
    local _, tickDriven = M.DrawYawSource(ply)
    pitch, yaw = SD.BodyAngles(ply, yaw, pitch, tickDriven)
  end
  -- helper/smooth (end)
  local a = Angle(pitch, yaw, 0)
  ply.spikeRenderAng = a        -- helper/rttshadow: read by the shadow copy (shadow_proxy.lua) and its self-check
  ply:SetRenderAngles(a)
end)

-- Actions for `bind` (the spike_key_* ConVars are polled as well).
for _, a in ipairs({"cam_left", "cam_right", "cam_up", "cam_down"}) do
  concommand.Add("+spike_" .. a, function() held[a] = true end)
  concommand.Add("-spike_" .. a, function() held[a] = nil end)
end
concommand.Add("spike_cam_recenter", function() M.Shoulder("L1") end, nil, "Spike camera: behind Spike (vanilla L1).")
concommand.Add("spike_cam_look", function() M.Shoulder("L2") end, nil, "Spike camera: look mode on/off (vanilla L2).")

-- A key used by Spike's camera must not also run its GMod bind (e.g. G = impulse 201, the spray, in GMod's default
-- config): the bind is swallowed while Spike's camera is on.
hook.Add("PlayerBindPress", "spikegmod_camera_keys", function(ply, bind, pressed, code)
  if not code or not (S.active and M.Active(ply)) then return end
  for _, a in ipairs(Ctl.ACTIONS) do
    local name = cvKey[a.name]:GetString()
    if name ~= "" and input.GetKeyCode(name) == code then return true end
  end
end)

-- ============================================================================================ helper/radar
-- Monkey Radar L2 close-up (camera rig type 3, EXE 0x8004875C; core/radar.lua, docs/radar.md). A separate block: the
-- rest of this file only calls M.RadarL2 (L2), M.RadarTick (tick) and M.RadarMove (CreateMove).
-- L2 with the radar held (allowed-predicate 0x800468EC: gadget 2 held, normal play) and a remembered monkey
-- (0x80047E8C: target only when +0x1C is set) -> on: plain look off (+0x32 = 0), sound 4, the darkening flash
-- 0x80046978(3, 200, -60), a follow rig (core/camera.lua, the same 0x800495F4) on the monkey, snapped on its first
-- tick with dist 1120 and yaw = ratan2(mfz, mfx) (in front of the monkey). L2 again -> off: the flash, sound 5. No
-- remembered monkey -> nothing at all. Radar put away / monkey gone -> silent exit. The normal rig is not stepped
-- meanwhile (0x8004836C skips type 1), so it resumes where it was.
M.RADAR_FOCUS_UP = 128      -- EXE 0x80047EE0: focus y - 128 (PSX y down); core/radar.lua closeup_input
M.RADAR_SNAP = 819          -- EXE 0x80048D10: the snapped eye's distance from the focus
S.radar = nil
S.radarFlash = nil

function M.HoldingRadar(ply)
  if not IsValid(ply) or not ply.GetActiveWeapon then return false end
  local w = ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_radar" and SpikeGmod.IsSpike(ply)
end
function M.RadarCloseup() return S.radar ~= nil end
function M.RadarTarget() return S.radar and S.radar.mon or nil end
-- RealTime of the last switch (the flash runs 3 ticks from it), or nil.
function M.RadarFlashStart() return S.radarFlash end

local function radarMonkeyOK(mon)
  return IsValid(mon) and not (mon.GetCaught and mon:GetCaught())
end

local function radarSubject(mon)
  local p, v = mon:GetPos(), mon:GetVelocity()
  local a = Cam.degToYaw(mon:GetAngles().y)
  return SpikeGmod.Radar.closeup_input(Cam.toPsx(p.x, p.y, p.z), Cam.rcos(a), Cam.rsin(a), Ctl.velToPsx(v.x, v.y, v.z))
end

local function radarSwitch(on, mon)
  S.radarFlash = RealTime()
  S.prev, S.cur, S.blend = nil, nil, nil            -- a cut (the flash covers it), no interpolation across it
  if on then
    S.look = nil
    local sub = radarSubject(mon)
    local rig = Cam.new(sub)                               -- dist 1120, +0x33 = 1 (first-tick snap in core/camera.lua)
    -- 0x80048D10 (rig snap): target = the focus at the rig's target height, eye 819 units from it along the subject's
    -- facing (here minus the monkey's: in front of it). Eye height: GUESS, the follow rig's rest height.
    local P, F = sub.pos, sub.face
    rig.tgt = {x = P.x, y = P.y + Cam.TGT_H, z = P.z}
    rig.eye = {x = P.x - Cam.trunc(F.x * M.RADAR_SNAP, 4096), y = P.y + Cam.EYE_H + Cam.H_BIAS,
               z = P.z - Cam.trunc(F.z * M.RADAR_SNAP, 4096)}
    S.radar = {mon = mon, rig = rig}
  else
    S.radar = nil
  end
  if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.Play then
    SpikeGmod.SoundEvents.Play(on and "cam_look_on" or "cam_look_off", {self2d = true})
  end
end

-- L2 pressed: true when the radar took it (held or in the close-up), false = the normal look toggle.
function M.RadarL2(ply)
  if S.radar then radarSwitch(false) return true end
  if not M.HoldingRadar(ply) or not SpikeGmod.Radar then return false end
  local mon = ply:GetNWEntity("SpikeRadarTarget", NULL)
  if radarMonkeyOK(mon) then radarSwitch(true, mon) end
  return true
end

-- One camera tick of the close-up. Returns true when it ran (the normal rig is skipped).
function M.RadarTick(ply)
  local R = S.radar
  if not M.HoldingRadar(ply) or not radarMonkeyOK(R.mon) or not SpikeGmod.Radar then
    S.radar = nil; S.prev, S.cur = nil, nil                -- silent exit
    return false
  end
  local inp = radarSubject(R.mon)
  local mag, sx = Ctl.stick(lastMove.forward, lastMove.side)
  local ly = lastMove.forward > 0 and -128 or (lastMove.forward < 0 and 127 or 0)   -- PS1 pad: up = negative
  local sr, sl, su, sd = SpikeGmod.Radar.closeup_dpad(mag, sx, ly)
  inp.right, inp.left = keyDown("cam_right") or sr, keyDown("cam_left") or sl
  inp.up, inp.down = keyDown("cam_up") or su, keyDown("cam_down") or sd
  inp.stick = 0                                            -- GUESS: the follow rig's own stick counters see none
  Cam.step(R.rig, inp, WORLD)
  S.prev = S.cur
  S.cur = {eye = {x = R.rig.eye.x, y = R.rig.eye.y, z = R.rig.eye.z}, tgt = {x = R.rig.tgt.x, y = R.rig.tgt.y, z = R.rig.tgt.z}}
  S.prev = S.prev or S.cur
  return true
end

-- CreateMove in the close-up: Spike gets no stick and no R1/R2 (EXE 0x80060A30 keeps buttons & 0x2F0: face buttons
-- and L3). The move keys / left stick drive the camera's D-pad (RadarTick). The view yaw is the close-up camera's, so
-- the radar's stick direction stays camera-relative (spikegmod/input.lua).
function M.RadarMove(cmd)
  lastMove.forward, lastMove.side = cmd:GetForwardMove(), cmd:GetSideMove()
  if SpikeGmod.Input and SpikeGmod.Input.PadLeftMove then
    local f, s = SpikeGmod.Input.PadLeftMove()
    if f then lastMove.forward, lastMove.side = f, s end
  end
  cmd:ClearMovement()
  cmd:RemoveKey(bit.bor(IN_JUMP, IN_ATTACK, IN_ATTACK2, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT))
  local a = (S.view.tgt - S.view.eye):Angle()
  cmd:SetViewAngles(Angle(0, a.y, 0))
end

-- The switch flash: a full-screen subtractive grey rectangle (PSX semi-transparency mode 2: screen - value), value
-- 200, 140, 80 on the 3 ticks after the switch.
hook.Add("HUDPaint", "spikegmod_radar_flash", function()
  if not S.radarFlash or not SpikeGmod.Radar then return end
  local v = SpikeGmod.Radar.flash_value(math.floor((RealTime() - S.radarFlash) * 30))
  -- helper/smooth: the flash fades between its 3 tick values (spikegmod/smooth_draw.lua FlashValue)
  if SpikeGmod.SmoothDraw then v = SpikeGmod.SmoothDraw.FlashValue((RealTime() - S.radarFlash) * 30) end
  if not v then S.radarFlash = nil return end
  render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT)
  surface.SetDrawColor(v, v, v, 255)
  surface.DrawRect(0, 0, ScrW(), ScrH())
  render.OverrideBlend(false)
end)

-- Read-only snapshot for tests (test bridge `lua` on the client realm): GMod units.
function M.Debug()
  local ply = LocalPlayer()
  if not S.active or not S.rig or not IsValid(ply) then return {active = false} end
  local p = ply:GetPos()
  local e, t = S.view and S.view.eye or vecOf(S.rig.eye), S.view and S.view.tgt or vecOf(S.rig.tgt)
  return {active = true, look = S.look ~= nil, blend = S.blend and S.blend.b or 0,
          feet = {p.x, p.y, p.z}, eye = {e.x, e.y, e.z}, tgt = {t.x, t.y, t.z},
          yaw = S.rig.yaw, base = S.rig.base, off = Cam.signed(S.rig.yaw - S.rig.base), dist = S.rig.dist,
          still = S.rig.still, fov = Cam.FOV, drawself = S.look == nil,
          shake = S.rig.shake and S.rig.shake.n or 0, class = S.lastClass,
          radar = S.radar ~= nil, radarTarget = S.radar and IsValid(S.radar.mon) and S.radar.mon:EntIndex() or nil}
end

return M
