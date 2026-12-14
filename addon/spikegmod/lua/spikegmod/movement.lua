-- Spike's vanilla movement in Garry's Mod (shared, predicted). The model is core/movement.lua (one vanilla 30 Hz
-- tick at a time, PSX units); this file runs it from the Move hook for Spike players only and hands the result to
-- the engine's own walk/air move, which keeps GMod's collision, stairs and slopes.
--
-- How (CHOICE, the closest faithful option the engine allows):
--  * State lives in DT vars on the player (predicted by the engine). Slots 26-31 (Float), 28-31 (Int): the sandbox
--    player class uses none; another addon that uses these slots on players would clash.
--  * The usercmd's view yaw is the camera yaw (camera.lua), so the stick is camera-relative as in the game.
--  * Stick strength travels in the usercmd: analog forward/side (gamepads, the input helper via
--    SpikeGmod.MoveCore.cmdFromStick, bots) or the movement keys (a digital stick, modes in spike_kb_gait).
--  * The engine must not add its own speed: forward/side/up move are zeroed after reading them, IN_JUMP is removed
--    (we jump ourselves), ground friction is pre-compensated (MoveCore.unfriction) and in the air half a tick of
--    engine gravity is added back so the engine's StartGravity/FinishGravity cancel out.
local Core = SpikeGmod.MoveCore
local M = {}

local cvMove = CreateConVar("spike_move", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
  "1 = Spike moves as in Ape Escape (vanilla speeds, turning, jump, double jump). 0 = Garry's Mod's own movement.")
if CLIENT then
  CreateClientConVar("spike_kb_gait", "2", true, true,
    "Keyboard gaits for Spike (no analog stick on keys). 0 = keys run, Walk key (+walk, Alt) walks. "
    .. "1 = keys run, Walk key jogs. 2 = keys jog, Sprint key (+speed, Shift) runs, Walk key walks.")
  CreateClientConVar("spike_kb_walk_m", tostring(Core.KB_WALK_M), true, true,
    "Stick strength 1-70 used for walking on keys (vanilla walk = 1-70; speed = m/8 units per tick).")
  CreateClientConVar("spike_kb_jog_m", tostring(Core.KB_JOG_M), true, true,
    "Stick strength 71-124 used for jogging on keys (vanilla jog = 71-124).")
end

-- DT slots
local F_FACE, F_VX, F_VZ, F_VY, F_ACC, F_DJ = 26, 27, 28, 29, 30, 31
local I_ANIM, I_T, I_FLAGS, I_M = 28, 29, 30, 31
M.ANIMS = {"idle", "walk", "jog", "run", "jump_start", "jump", "djump_start", "djump", "djump_land", "fall",
           "fall_land", "crawl", "swing", "swim_idle", "swim",
           -- helper/react (appended: ids of the older states stay the same)
           "swim_hurt", "hurt", "hurt_2", "knock", "knock_air", "knock_land", "knock_lie", "knock_getup", "launch",
           "trip", "trip_end", "hard_land",
           -- helper/react, controls TODO (appended)
           "pound_start", "pound", "pound_fall", "pound_land", "pound_hurt", "crouch_up", "hide_start", "hide",
           "hide_end", "crawl_swing",
           -- helper/hoop (appended): the Super Hoop's poses 128-140 and its run 141
           "hoop", "hoop_run",
           -- helper/flyer (appended): the Sky Flyer's anims 128-133
           "fly_spin", "fly_spin_walk", "fly_spin_run", "fly_takeoff", "fly", "fly_land",
           -- helper/moves2 (appended): push 38-42, wall stop 66 / 67, ledge 14 / 15, bars 61-65
           "push_start", "push_contact", "push_begin", "push_wall", "push", "wall_stop", "wall_stop_end",
           "ledge_hang", "ledge_climb", "bar_grab", "bar_hang", "bar_hang_2", "bar_move", "bar_move_2",
           -- helper/punch (appended): the Magic Punch's crouch punch 129
           "punch_crouch",
           -- [helper/race] (appended): main anim 6, the dash zone's run (Spike Race's speed rings)
           "dash",
           -- [helper/stadium-map] (appended): main anim 77, the hurting floor's hold before the bounce
           "lava"}
local ANIM_ID = {}
for i, n in ipairs(M.ANIMS) do ANIM_ID[n] = i end
local FL_EE, FL_JUMP, FL_ACTIVE, FL_DJYAW, FL_JDOWN = 1, 2, 4, 8, 16
local FALL_SHIFT = 8                                  -- bits 8-15 of the flags: the vanilla fall counter (+0xFC)
local AIR_SHIFT = 16                                  -- bits 16-25: the air meter (0..600) while swimming
local BUMP_SHIFT = 5                                  -- bits 5-7: hits in a row while hurt (vanilla +0xEF, 0..7)
local BLINK_SHIFT = 26                                -- bits 26-29: the blink counter (vanilla HUD +0x1E, 0..15)
local FL_FLYN = 1073741824                            -- bit 30 (helper/flyer): Sky Flyer counter +0x100 >= FLY_T (= 1)

-- Spike can leave the ground this tick: a jump, or a knock that throws him up (core RISE states with vy < 0).
local function airborne(s) return Core.AIR[s.anim] or (Core.RISE[s.anim] and s.vy < 0) or false end
M.Airborne = airborne


function M.Active(ply)
  if not cvMove:GetBool() or not SpikeGmod.IsSpike(ply) or not ply:Alive() then return false end
  if ply:InVehicle() or ply:GetObserverMode() ~= OBS_MODE_NONE then return false end
  local mt = ply:GetMoveType()
  if mt ~= MOVETYPE_WALK then return false end      -- noclip, ladder, drive...: GMod's own
  return true
end

-- Water depth for Spike (both realms, from the world, not the engine's m_nWaterLevel: the swim move replaces the
-- engine move, which is what updates that): 0 dry, 1 feet, 2 waist (hull middle), 3 eyes (view offset) under water.
function M.WaterDepth(ply, pos)
  pos = pos or ply:GetPos()
  local _, maxs = ply:GetHull()
  local function wet(z) return bit.band(util.PointContents(pos + Vector(0, 0, z)), CONTENTS_WATER) ~= 0 end
  if not wet(2) then return 0 end
  if not wet(maxs.z * 0.5) then return 1 end
  if not wet(ply:GetViewOffset().z) then return 2 end
  return 3
end

-- Feet depth under the water surface in PSX units (0 = feet dry), from the world: the surface is found by bisecting
-- PointContents up to 128 u above the feet (deeper than that = 512, deep anyway). helper/react, live bug fix.
M.SURFACE_SCAN = 128
function M.WaterFeetDepth(pos)
  local function wet(z) return bit.band(util.PointContents(pos + Vector(0, 0, z)), CONTENTS_WATER) ~= 0 end
  if not wet(0.5) then return 0 end
  if wet(M.SURFACE_SCAN) then return M.SURFACE_SCAN * 4 end
  local lo, hi = 0.5, M.SURFACE_SCAN
  for _ = 1, 10 do
    local mid = (lo + hi) / 2
    if wet(mid) then lo = mid else hi = mid end
  end
  return math.floor(lo * 4 + 0.5)
end

-- Vanilla swim (cond 44: deep water and not standing): waist deep off the ground, or fully under (CHOICE mapping;
-- vanilla: feet more than 192 PSX = 48 u under the surface; wading on the ground stays walking, cond 46).
function M.Swimming(ply, depth, grounded)
  return depth >= 3 or (depth >= 2 and not grounded)
end

-- Default 1 (user decision 2026-12-10: the sandbox has no level progress, so Spike always has the Water Net).
-- Named spike_dive (was spike_water_net): GMod restores saved server settings from cfg/server.vdf, and the old
-- name kept the old default 0 there, so diving stayed off after the user chose "always able to dive".
local cvWaterNet = CreateConVar("spike_dive", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
  "1 = Spike has the Water Net: L3 (pad) / crouch (keys) dives under water. 0 = surface swimming only (before the Water Net).")
M.cvWaterNet = cvWaterNet

local function load(ply)
  local flags = ply:GetDTInt(I_FLAGS)
  local s = {
    anim = M.ANIMS[ply:GetDTInt(I_ANIM)] or "idle", t = ply:GetDTInt(I_T),
    face = ply:GetDTFloat(F_FACE), vx = ply:GetDTFloat(F_VX), vz = ply:GetDTFloat(F_VZ), vy = ply:GetDTFloat(F_VY),
    ee = bit.band(flags, FL_EE) ~= 0, jumpPending = bit.band(flags, FL_JUMP) ~= 0, m = ply:GetDTInt(I_M),
    active = bit.band(flags, FL_ACTIVE) ~= 0, acc = ply:GetDTFloat(F_ACC),
    jumpDown = bit.band(flags, FL_JDOWN) ~= 0,
    fallCap = bit.rshift(flags, FALL_SHIFT) % 256,
    air = bit.rshift(flags, AIR_SHIFT) % 1024,
    bumps = bit.rshift(flags, BUMP_SHIFT) % 8,
    blink = bit.rshift(flags, BLINK_SHIFT) % 16,
    flyN = bit.band(flags, FL_FLYN) ~= 0 and Core.FLY_T or 0,   -- helper/flyer
  }
  if bit.band(flags, FL_DJYAW) ~= 0 then s.djYaw = ply:GetDTFloat(F_DJ) end
  if Core.swimming(s) then s.pitch = ply:GetDTFloat(F_DJ) end   -- F_DJ = pitch in water
  if Core.PUSH and Core.PUSH[s.anim] then s.pushYaw = ply:GetDTFloat(F_DJ) end   -- helper/moves2: F_DJ = push facing
  if Core.BAR and Core.BAR[s.anim] then s.barT = ply:GetDTFloat(F_DJ) end        -- helper/moves2: F_DJ = bar t
  return s
end

local function save(ply, s)
  ply:SetDTInt(I_ANIM, ANIM_ID[s.anim] or 1)
  ply:SetDTInt(I_T, math.min(s.t, 100000))
  ply:SetDTFloat(F_FACE, s.face)
  ply:SetDTFloat(F_VX, s.vx); ply:SetDTFloat(F_VZ, s.vz); ply:SetDTFloat(F_VY, s.vy)
  ply:SetDTFloat(F_ACC, s.acc or 0)
  ply:SetDTInt(I_M, s.m or 0)
  local f = 0
  if s.ee then f = bit.bor(f, FL_EE) end
  if s.jumpPending then f = bit.bor(f, FL_JUMP) end
  if s.active then f = bit.bor(f, FL_ACTIVE) end
  if s.jumpDown then f = bit.bor(f, FL_JDOWN) end
  if s.djYaw then f = bit.bor(f, FL_DJYAW); ply:SetDTFloat(F_DJ, s.djYaw) end
  f = bit.bor(f, bit.lshift(math.min(s.fallCap or 0, 255), FALL_SHIFT))
  f = bit.bor(f, bit.lshift(math.max(0, math.min(1023, math.floor(s.air or Core.AIR_MAX))), AIR_SHIFT))
  f = bit.bor(f, bit.lshift(math.max(0, math.min(7, s.bumps or 0)), BUMP_SHIFT))
  f = bit.bor(f, bit.lshift(math.max(0, math.min(15, s.blink or 0)), BLINK_SHIFT))
  if Core.swimming(s) and not s.djYaw then ply:SetDTFloat(F_DJ, s.pitch or 0) end
  if Core.PUSH and Core.PUSH[s.anim] and not s.djYaw then ply:SetDTFloat(F_DJ, s.pushYaw or s.face) end   -- helper/moves2
  if Core.BAR and Core.BAR[s.anim] and not s.djYaw then ply:SetDTFloat(F_DJ, s.barT or 2048) end         -- helper/moves2
  if (s.flyN or 0) >= Core.FLY_T then f = bit.bor(f, FL_FLYN) end   -- helper/flyer
  ply:SetDTInt(I_FLAGS, f)
end

-- Read-only view for animation, camera and tests (both realms).
function M.State(ply)
  if not IsValid(ply) then return nil end
  local flags = ply:GetDTInt(I_FLAGS)
  if bit.band(flags, FL_ACTIVE) == 0 then return nil end
  local anim = M.ANIMS[ply:GetDTInt(I_ANIM)] or "idle"
  local pitch = nil
  if Core.swimming({anim = anim}) then pitch = ply:GetDTFloat(F_DJ) end   -- body pitch, 4096 = 360 deg
  return {anim = anim, face = ply:GetDTFloat(F_FACE), m = ply:GetDTInt(I_M), t = ply:GetDTInt(I_T), pitch = pitch,
          blink = bit.rshift(flags, BLINK_SHIFT) % 16, class = Core.CLASS[anim],
          vy = ply:GetDTFloat(F_VY)}   -- helper/rcblast: vertical speed (4096 = 1 PSX a tick, y down): the flyer's body
end

-- The vanilla air meter (0..600 ticks, HUD +0x18) while Spike swims, else nil (helper/gadgethud: the HUD's air dial).
function M.Air(ply)
  local st = M.State(ply)
  if not st or not Core.swimming(st) then return nil end
  return bit.rshift(ply:GetDTInt(I_FLAGS), AIR_SHIFT) % 1024
end

function M.FacingYaw(ply)
  local st = M.State(ply)
  return st and st.face or nil
end

-- The keyboard gait ConVars are userinfo: the server reads the player's own values; the predicting client reads its
-- local ones.
local function info(ply, name, default)
  if CLIENT and ply == LocalPlayer() then
    local cv = GetConVar(name)
    return cv and cv:GetFloat() or default
  end
  return ply:GetInfoNum(name, default)
end

local function stickOf(ply, mv)
  local buttons = mv:GetButtons()
  local keys
  if bit.band(buttons, bit.bor(IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT)) ~= 0 then
    local f, sd = 0, 0
    if bit.band(buttons, IN_FORWARD) ~= 0 then f = f + 1 end
    if bit.band(buttons, IN_BACK) ~= 0 then f = f - 1 end
    if bit.band(buttons, IN_MOVERIGHT) ~= 0 then sd = sd + 1 end
    if bit.band(buttons, IN_MOVELEFT) ~= 0 then sd = sd - 1 end
    keys = {fwd = f, side = sd}
  end
  local kb = keys and {
    mode = info(ply, "spike_kb_gait", 2),
    walk = bit.band(buttons, IN_WALK) ~= 0, sprint = bit.band(buttons, IN_SPEED) ~= 0,
    walkM = math.Clamp(info(ply, "spike_kb_walk_m", Core.KB_WALK_M), 1, Core.WALK_MAX),
    jogM = math.Clamp(info(ply, "spike_kb_jog_m", Core.KB_JOG_M), Core.WALK_MAX + 1, Core.JOG_MAX),
  }
  return Core.stickInput(mv:GetForwardSpeed(), mv:GetSideSpeed(), mv:GetMoveAngles().y, keys, kb)
end

local cv = {}
local function cvar(name)
  local c = cv[name]
  if not c then c = GetConVar(name); cv[name] = c end
  return c and c:GetFloat() or 0
end

local function engineGravity(ply)
  local g = ply:GetGravity()
  if not g or g == 0 then g = 1 end
  return g * cvar("sv_gravity")
end

hook.Add("Move", "spikegmod_movement", function(ply, mv)
  -- [helper/spawnfx] the level-entry warp (vanilla mode 12, 30 ticks): held in the air, anim 36, no input, no gravity
  -- (spikegmod/spawn_fx.lua; both movement modes)
  local SF = SpikeGmod.SpawnFx
  if SF and SF.Holding(ply) then
    local s = M.Active(ply) and load(ply) or nil
    SF.HoldMove(ply, mv, s and s.active and s or nil)
    if s and s.active then save(ply, s) end
    return true
  end
  -- [helper/victory] the stage-clear pose (vanilla game mode 9, spikegmod/victory.lua): no input, velocity 0 (EXE
  -- 0x8007B7EC zeroes it); gravity and landing stay (CHOICE: a GMod player can win in the air). Both movement modes.
  -- [helper/capture] the catching player is frozen for the capture (vanilla mode 8; spikegmod/capture.lua). The
  -- movement state is left as it was (vanilla: Spike's update does not run), both movement modes.
  local CA = SpikeGmod.Capture
  if CA and (CA.Frozen or CA.Locked)(ply) then return CA.HoldMove(ply, mv) end
  local VI = SpikeGmod.Victory
  -- [helper/victory-warp] from the idle (tick 103) on: the vanilla exit jump / double jump, frozen at the warp, and
  -- held there while hidden (spikegmod/victory.lua HoldMove; both movement modes)
  if VI and VI.Holding and VI.Holding(ply) then
    local s = M.Active(ply) and load(ply) or nil
    VI.HoldMove(ply, mv, s and s.active and s or nil)
    if s and s.active then save(ply, s) end
    return true
  end
  if VI and VI.Locked(ply) then
    VI.LockMove(mv)
    if M.Active(ply) then
      local vs = load(ply)
      if vs.active then vs.vx, vs.vz, vs.jumpPending = 0, 0, false; save(ply, vs) end
    end
  end
  if not M.Active(ply) then
    if bit.band(ply:GetDTInt(I_FLAGS), FL_ACTIVE) ~= 0 then ply:SetDTInt(I_FLAGS, 0) end
    return
  end
  local s = load(ply)
  if not s.active then                                  -- first tick: start from the current facing and velocity
    local v = mv:GetVelocity()
    s = Core.new(mv:GetAngles().y)
    s.vx, s.vz = v.x / Core.UPS_PER_PSX_TICK * 4096, v.y / Core.UPS_PER_PSX_TICK * 4096
    s.acc = 0
    s.active = true
    s.jumpDown = mv:KeyDown(IN_JUMP)                  -- a button already held is not a new press
  end
  -- NOT mv:KeyPressed: IN_JUMP is stripped below, so the engine's saved old buttons never hold it and KeyPressed
  -- would fire on every command while the button is held (tb_run7: held jump double-jumped). Core.jumpButton.
  Core.jumpButton(s, mv:KeyDown(IN_JUMP))
  local wasAir = airborne(s)
  -- a hit, bump or banana peel seen by the server since the last move (spikegmod/reactions.lua): the vanilla contact
  -- handler runs inside Spike's tick, so it is applied here, before this command's ticks (server only: the client
  -- gets the new state through the DT vars)
  local pend = ply.SpikeReactPending
  if pend then
    ply.SpikeReactPending = nil
    if pend.trip then Core.trip(s) else Core.react(s, pend.dx, pend.dz, pend.code) end
  end
  -- helper/hoop: a hoop body touched something last tick (input_sv.lua HoopTick; EXE 0x80098988): knock + anim 36
  local hk = ply.SpikeHoopKnock
  if hk then ply.SpikeHoopKnock = nil; Core.hoopKnock(s, hk.vx, hk.vz, hk.vy) end
  -- [helper/race] a dash zone (Spike Race speed ring, spikegmod/gm/boost.lua) took Spike since the last move: anim 6
  local dz = ply.SpikeDashPending
  if dz then ply.SpikeDashPending = nil; Core.dashStart(s, dz.yaw) end
  local stick = stickOf(ply, mv)
  local grounded = ply:OnGround()
  -- [helper/stadium-map] a hurting floor (Stadium Attack's lava, levels/hazards.lua): anim 77, then the bounce
  local HZ, LD = SpikeGmod.Hazards, SpikeGmod.LevelData
  if HZ and LD and LD.volumes then
    local o = mv:GetOrigin()
    local lava = HZ.lavaLanding(LD, {x = o.x, y = o.y, z = o.z}, grounded, s.vy)
    if lava and Core.lavaHit(s) and SERVER and SpikeGmod.LavaHurt then SpikeGmod.LavaHurt(ply, lava) end
  end
  local depth = M.WaterDepth(ply, mv:GetOrigin())
  local inWater = Core.swimming(s)
  local leaving = Core.AIR[s.anim] and s.vy < 0          -- jumped out (cond 48): rising, not caught again
  if not leaving and (M.Swimming(ply, depth, grounded and not inWater) or (inWater and depth >= 2)) then
    return M.SwimMove(ply, mv, s, stick, depth)
  elseif inWater then
    s.anim, s.t = grounded and "idle" or "jump", 0      -- cond -45 (left the water) -> anim 8 without its action
    s.pitch = nil
  end
  -- helper/moves2: bars (vanilla mode 6) replace the engine move like the swim; a bar is grabbed in the air
  local X = SpikeGmod.Moves2
  if X and (Core.BAR[s.anim] or X.BarStart(ply, mv, s, grounded)) then
    local own = X.BarMove(ply, mv, s, stick, save, FrameTime())
    if own then return true end
    return
  end
  -- gadget use: the vanilla swing machine (input_sv.lua) sets SpikeSwingLock for its whole run (gap ticks included)
  -- and SpikeFacing = its facing, which becomes Spike's (one facing). Old attack-button swing: SpikeSwingKind only.
  local lock = ply:GetNWBool("SpikeSwingLock", false)
  local swinging = lock or ply:GetNWString("SpikeSwingKind", "") ~= ""
  local inp = {stick = stick, jumpHeld = mv:KeyDown(IN_JUMP), grounded = grounded, swing = swinging,
               aimYaw = mv:GetMoveAngles().y, swingFacing = lock and ply:GetNWFloat("SpikeFacing", 0) or nil,
               crouch = ply:Crouching(), l3 = mv:KeyDown(IN_DUCK), swingSeq = ply:GetNWString("SpikeSwingSeq", ""),    -- l3: ground pound (cond 11, L3 held)
               r3 = mv:KeyDown(IN_RELOAD)}                  -- r3: crawl hide (cond 4, R3 held)
  -- helper/hoop: the hoop machine's state (input_sv.lua HoopTick): pose anim 128-140, charged (cond 66), first run tick
  if ply.GetNWInt then
    local hp = ply:GetNWInt("SpikeHoopPose", 0)
    inp.hoopPose = hp > 0 and hp or nil
    inp.hoopOn = ply:GetNWBool("SpikeHoopOn", false)
    inp.hoopFirst = ply:GetNWBool("SpikeHoopFirst", false)
  end
  -- helper/punch: the punch held = the main "hold" family (core/movement.lua: hold idle has no walk row)
  if ply.GetActiveWeapon then
    local w = ply:GetActiveWeapon()
    -- helper/gadgetfix: radar / punch / RC car (EXE 0x80065694, core/anim_state.lua HOLD_GADGETS)
    inp.hold = IsValid(w) and SpikeGmod.AnimState.holdsGadget(w:GetClass()) or nil
  end
  -- helper/flyer: the Sky Flyer's right-stick conds (input_sv.lua FlyerTick): spinning (cond 5), |spin sum|, activity
  if ply.GetNWBool and ply:GetNWBool("SpikeFlyOn", false) then
    inp.fly = {spin = ply:GetNWBool("SpikeFlySpin", false), sum = ply:GetNWInt("SpikeFlySum", 0),
               act = ply:GetNWInt("SpikeFlyAct", 0)}
  end

  -- helper/moves2: ledge grab (CHOICE trigger) and the terrain inputs (ground gradient, wall / block ahead, bump)
  if X then
    if X.LedgeGrab(ply, mv, s) then grounded = true; inp.grounded = true end
    X.Inputs(ply, mv, s, inp, grounded)
  end

  s.acc = (s.acc or 0) + FrameTime()
  local n = 0
  while s.acc >= Core.TICK and n < 4 do
    Core.tick(s, inp)
    s.acc = s.acc - Core.TICK
    n = n + 1
    inp.grounded = grounded and not airborne(s)           -- after take-off the engine has not moved us yet
  end
  if s.acc > Core.TICK then s.acc = 0 end                  -- hitch: drop the backlog
  if X then X.After(ply, mv, s, inp) end                    -- helper/moves2: let go of a ledge, push the block, sound

  -- hand the vanilla velocity to the engine
  local vx, vy, vz = Core.gmodVelocity(s)
  local takeoff = airborne(s) and not wasAir and grounded
  if takeoff then ply:SetGroundEntity(NULL) end
  local air = takeoff or not grounded                     -- engine: grounded -> friction, airborne -> gravity
  if air then
    vz = vz + engineGravity(ply) * FrameTime() * 0.5
  else
    local sp = math.sqrt(vx * vx + vy * vy)
    if sp > 0 then
      local k = Core.unfriction(sp, cvar("sv_friction"), cvar("sv_stopspeed"), FrameTime()) / sp
      vx, vy = vx * k, vy * k
    end
    vz = 0
  end
  mv:SetVelocity(Vector(vx, vy, vz))
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(IN_JUMP)))
  ply.SpikeMoveWant = {x = Core.trunc(s.vx / 4096), z = Core.trunc(s.vz / 4096), up = air and s.vy < 0}
  if SERVER and M.OnTicked then M.OnTicked(ply, s) end
  if s.hoopDashed then s.hoopDashed = nil; if SERVER then hook.Run("SpikeHoopDash", ply) end end   -- helper/hoop
  -- helper/flyer: the last SetRumble of this command's ticks (actions 6 / 7 replace the motor's value and countdown)
  if s.flyRumble then local r = s.flyRumble; s.flyRumble = nil; if SERVER then hook.Run("SpikeFlyerRumble", ply, r) end end
  save(ply, s)
end)

-- Vanilla swimming (core swimTick). The engine's water move (its own accel, friction and 60 u/s sink) cannot be fed a
-- velocity it keeps, so the swim replaces the engine move (Move returns true) and slides the hull itself (CHOICE).
-- Air (vanilla 20 s, then death) replaces GMod's drowning (EntityTakeDamage below).
local function slide(ply, mv, vel, dt)
  local pos = mv:GetOrigin()
  local mins, maxs = ply:GetHull()
  local left = vel * dt
  for _ = 1, 3 do
    local tr = util.TraceHull({start = pos, endpos = pos + left, mins = mins, maxs = maxs,
                               mask = MASK_PLAYERSOLID, filter = ply})
    pos = tr.HitPos
    if tr.Fraction >= 1 or tr.StartSolid then break end
    local nrm = tr.HitNormal
    left = left * (1 - tr.Fraction)
    left = left - nrm * left:Dot(nrm)
    vel = vel - nrm * vel:Dot(nrm)
  end
  mv:SetOrigin(pos)
  return vel
end

function M.SwimMove(ply, mv, s, stick, depth)
  local feet = M.WaterFeetDepth(mv:GetOrigin())
  local z = Core.waterZones(feet)                        -- feet depth, not the eye test (which said deep at the surface)
  local inp = {stick = stick, jumpHeld = mv:KeyDown(IN_JUMP), dive = mv:KeyDown(IN_DUCK), feet = feet,
               deep = z.deep, surface = z.surface, waterNet = cvWaterNet:GetBool()}
  s.acc = (s.acc or 0) + FrameTime()
  local n, res = 0, nil
  while s.acc >= Core.TICK and n < 4 do
    res = Core.swimTick(s, inp)
    s.acc = s.acc - Core.TICK
    n = n + 1
    if res then break end
  end
  if s.acc > Core.TICK then s.acc = 0 end
  if res == "drown" and SERVER then
    local d = DamageInfo()                               -- vanilla Damage(5) = all HP: death
    d:SetDamage(ply:Health() + 1000); d:SetDamageType(DMG_DROWN or 16384)
    d:SetAttacker(game.GetWorld()); d:SetInflictor(game.GetWorld())
    ply.SpikeOwnDrown = true
    ply:TakeDamageInfo(d)
    ply.SpikeOwnDrown = nil
    s.air = Core.AIR_MAX
  end
  local vx, vy, vz = Core.gmodVelocity(s)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(IN_JUMP)))
  if res == "jump" then                                   -- out of the water: the normal move takes over
    ply:SetGroundEntity(NULL)
    mv:SetVelocity(Vector(vx, vy, vz + engineGravity(ply) * FrameTime() * 0.5))
    mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
    save(ply, s)
    return
  end
  mv:SetVelocity(slide(ply, mv, Vector(vx, vy, vz), FrameTime()))
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  if SERVER and M.OnTicked then M.OnTicked(ply, s) end
  save(ply, s)
  return true
end

if SERVER then
  -- GMod's own drowning (engine, waterlevel 3) is replaced by the vanilla air meter for Spike under the vanilla move.
  hook.Add("EntityTakeDamage", "spikegmod_no_engine_drown", function(ent, dmg)
    if not (IsValid(ent) and ent:IsPlayer() and SpikeGmod.IsSpike(ent)) or ent.SpikeOwnDrown then return end
    if bit.band(dmg:GetDamageType(), DMG_DROWN or 16384) == 0 then return end
    if bit.band(ent:GetDTInt(I_FLAGS), FL_ACTIVE) ~= 0 then return true end
  end)
end

-- Ladders (GMod MOVETYPE_LADDER) = the vanilla climb mode (0x80067CAC; CHOICE: vanilla climbs poles/vines that are
-- level objects, GMod has ladders). Speed from the stick as vanilla: up trunc(ly/8) PSX/tick (full 15 = 112.5 u/s),
-- down twice that (full 32 = 240 u/s): Core.climbSpeed. The engine keeps its ladder move (direction from the view and
-- the ladder normal, getting on/off, jump-off push: GMod's, CHOICE); only its climb speed is set per command.
hook.Add("SetupMove", "spikegmod_ladder_speed", function(ply, mv)
  if not cvMove:GetBool() or ply:GetMoveType() ~= MOVETYPE_LADDER or not SpikeGmod.IsSpike(ply) then return end
  if not ply.SetLadderClimbSpeed then return end
  local st = stickOf(ply, mv)
  local _, ly = Core.rawFromCmd(mv:GetForwardSpeed(), mv:GetSideSpeed())
  local b = mv:GetButtons()
  if bit.band(b, IN_FORWARD) ~= 0 then ly = 127 elseif bit.band(b, IN_BACK) ~= 0 then ly = -128 end
  if st.m == 0 then ly = 0 end
  if bit.band(b, bit.bor(IN_FORWARD, IN_BACK)) == 0 and ly ~= 0 then   -- analog stick: the engine reads buttons
    mv:SetButtons(bit.bor(b, ly > 0 and IN_FORWARD or IN_BACK))
  end
  local v = Core.climbSpeed(ly) * Core.UPS_PER_PSX_TICK
  ply:SetLadderClimbSpeed(math.max(math.abs(v), 1))
  ply.SpikeClimbV = v
end)

-- After the engine move: a wall that stopped Spike becomes his previous velocity (vanilla reads it back as +0x114
-- at the next tick, 0x80061310). Unblocked: keep the exact fixed-point value (its fraction matters).
hook.Add("FinishMove", "spikegmod_movement_finish", function(ply, mv)
  local want = ply.SpikeMoveWant
  if not want then return end
  ply.SpikeMoveWant = nil
  if bit.band(ply:GetDTInt(I_FLAGS), FL_ACTIVE) == 0 then return end
  local v = mv:GetVelocity()
  local ax, az = v.x / Core.UPS_PER_PSX_TICK, v.y / Core.UPS_PER_PSX_TICK
  if math.abs(ax - want.x) > 0.5 then ply:SetDTFloat(F_VX, ax * 4096) end
  if math.abs(az - want.z) > 0.5 then ply:SetDTFloat(F_VZ, az * 4096) end
  if want.up and v.z <= 0 then ply:SetDTFloat(F_VY, 0) end    -- head hit a ceiling (GUESS: vanilla not checked)
end)

-- Fall damage (server). Vanilla (EXE landing handler 0x80066770): a landing hurts only when the fall counter
-- (Spike +0xFC, ticks in a row at the 128 PSX/tick falling cap) is >= 6; then Damage(1) of 5 HP. GMod would apply its
-- own fall damage above ~526 u/s, which our vanilla gravity passes after a double jump: for Spike players under the
-- vanilla movement the engine's damage is replaced by the vanilla rule. 1 vanilla HP = 20 GMod health (CHOICE:
-- 5 HP -> 100 health). The engine still deals it as DMG_FALL (hurt sound and rumble hooks see it as a fall).
-- Non-Spike players, and Spike with spike_move 0 or outside the vanilla walk (noclip, ladder, water), keep GMod's.
M.HEALTH_PER_HP = 20                                  -- CHOICE (vanilla max HP 5, GMod 100)
function M.FallDamage(ply)
  local flags = ply:GetDTInt(I_FLAGS)
  if bit.band(flags, FL_ACTIVE) == 0 then return nil end
  local cap = bit.rshift(flags, FALL_SHIFT) % 256
  if cap >= Core.HARD_LAND_TICKS then return Core.HARD_LAND_DAMAGE * M.HEALTH_PER_HP end
  return 0
end

hook.Add("GetFallDamage", "spikegmod_fall_damage", function(ply, speed)
  if not SpikeGmod.IsSpike(ply) then return end
  return M.FallDamage(ply)
end)

-- Test bridge / debug: the movement state in plain numbers (GMod units).
function M.Debug(ply)
  local st = M.State(ply)
  if not st then return {active = false} end
  return {active = true, anim = st.anim, face = st.face, m = st.m, t = st.t,
          fallCap = bit.rshift(ply:GetDTInt(I_FLAGS), FALL_SHIFT) % 256, blink = st.blink,
          air = Core.swimming(st) and bit.rshift(ply:GetDTInt(I_FLAGS), AIR_SHIFT) % 1024 or nil,
          vx = ply:GetDTFloat(F_VX) / 4096 * Core.UPS_PER_PSX_TICK, vy = ply:GetDTFloat(F_VZ) / 4096 * Core.UPS_PER_PSX_TICK,
          vz = -ply:GetDTFloat(F_VY) / 4096 * Core.UPS_PER_PSX_TICK}
end

-- Reactions (helper/react): hits, bumps, banana peels -> the core's vanilla reaction states, plus the blink.
-- Loaded from here so the init list stays as it is (no include in the stubbed hook tests).
if include then
  if SERVER and AddCSLuaFile then AddCSLuaFile("spikegmod/reactions.lua") end
  SpikeGmod.Reactions = include("spikegmod/reactions.lua")
  if SERVER and SpikeGmod.Reactions then M.OnTicked = SpikeGmod.Reactions.Protect end
  -- helper/moves2: slopes, wall bump, pushing, ledge hang, bars (GMod traces for the core's vanilla rules)
  if SERVER and AddCSLuaFile then AddCSLuaFile("spikegmod/moves2.lua") end
  SpikeGmod.Moves2 = include("spikegmod/moves2.lua")
end

return M
