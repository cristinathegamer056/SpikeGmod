-- Spike player model glue (shared): registration, animation hooks, hull and view.
-- Needs SpikeGmod.AnimPick, AnimState and PlayerState (loaded by autorun before this file).
local MODELS = SpikeGmod.MODELS

-- Which playable character a player is: "spike", "jake" (helper/jake) or nil (any other model).
function SpikeGmod.CharacterOf(ply)
  if not IsValid(ply) then return nil end
  return SpikeGmod.CharacterOfModel(ply:GetModel())
end

-- Is a Spike-type character (Spike or Jake): every gameplay system (movement, camera, gadgets, health, sounds,
-- shadows, catch) goes through this, so Jake plays exactly like Spike.
function SpikeGmod.IsSpike(ply)
  return SpikeGmod.CharacterOf(ply) ~= nil
end

-- Registration, only when the content is installed.
-- file.Exists, not util.IsValidModel: models are not precached at autorun time (esp. client).
local ok, missing = SpikeGmod.HasContent(function(p) return file.Exists(p, "GAME") end)
SpikeGmod.ContentOK, SpikeGmod.ContentMissing = ok, missing
if ok then
  -- Spike always; Jake only when his model was built (optional content, not in HasContent's list).
  for _, kn in ipairs(SpikeGmod.CHARACTER_NAMES) do
    local key, name = kn[1], kn[2]
    if key == "spike" or file.Exists(MODELS[key], "GAME") then
      player_manager.AddValidModel(name, MODELS[key])
      list.Set("PlayerOptionsModel", name, MODELS[key])
    end
  end
else
  SpikeGmod.Log("content missing, Spike player model not registered: " .. table.concat(missing, ", "))
end

-- Hull / view. GUESS values (50 tall per design); defaults are the stock HL2 player.
local SPIKE = {
  hullMins = Vector(-12, -12, 0), hullMaxs = Vector(12, 12, 50),            -- GUESS
  duckMins = Vector(-12, -12, 0), duckMaxs = Vector(12, 12, 36),            -- GUESS
  view = Vector(0, 0, 44), viewDucked = Vector(0, 0, 30),                    -- GUESS
}
local DEFAULT = {
  hullMins = Vector(-16, -16, 0), hullMaxs = Vector(16, 16, 72),
  duckMins = Vector(-16, -16, 0), duckMaxs = Vector(16, 16, 36),
  view = Vector(0, 0, 64), viewDucked = Vector(0, 0, 28),
}

local function applyDims(ply, d)
  ply:SetHull(d.hullMins, d.hullMaxs)
  ply:SetHullDuck(d.duckMins, d.duckMaxs)
  ply:SetViewOffset(d.view)
  ply:SetViewOffsetDucked(d.viewDucked)
end

-- Compare against the LIVE values (the engine resets view/hull on spawn and death), not a cache.
function SpikeGmod.RefreshHull(ply)
  local isSpike = SpikeGmod.IsSpike(ply)
  if isSpike then ply.SpikeEverSpike = true end
  local d = isSpike and SPIKE or DEFAULT
  local _, maxs = ply:GetHull()
  local view = ply:GetViewOffset()
  local cur = {viewZ = view.z, maxsX = maxs.x, maxsZ = maxs.z}
  local target = {viewZ = d.view.z, maxsX = d.hullMaxs.x, maxsZ = d.hullMaxs.z}
  if SpikeGmod.PlayerState.needsHullApply(ply.SpikeEverSpike == true, isSpike, cur, target) then
    applyDims(ply, d)
  end
end

-- Per-player state, keyed by the player entity.
local states = setmetatable({}, {__mode = "k"})
local function stateFor(ply)
  local s = states[ply]
  if not s then s = SpikeGmod.PlayerState.new(); s.last = CurTime(); states[ply] = s end
  return s
end

-- Swing info: prefer the networked vars (Task 9 SWEPs set them), fall back to ply.SpikeSwing.
local function swingOf(ply)
  local kind = ply.GetNWString and ply:GetNWString("SpikeSwingKind", "") or ""
  if kind ~= "" then
    return kind, CurTime() - ply:GetNWFloat("SpikeSwingStart", CurTime())
  end
  local sw = ply.SpikeSwing
  if sw and sw.kind and sw.kind ~= "" then return sw.kind, CurTime() - (sw.start or CurTime()) end
  return nil, 0
end

hook.Add("CalcMainActivity", "spikegmod_calcmainactivity", function(ply, vel)
  if not SpikeGmod.IsSpike(ply) then return end
  local st = stateFor(ply)
  local now = CurTime()
  -- [helper/capture] the catcher's pose is held on its frame for the capture (vanilla 0x80014D70: drawn, not
  -- advanced); his anim counters do not run either (vanilla: Spike's update is skipped)
  if SpikeGmod.Capture and (SpikeGmod.Capture.Frozen or SpikeGmod.Capture.Locked)(ply) and ply.SpikeLastSeq and ply.SpikeLastSeq >= 0 then
    st.last = now
    ply.SpikeRate = 0
    return ply.CalcIdeal or ACT_MP_STAND_IDLE, ply.SpikeLastSeq
  end
  local dt = math.Clamp(now - st.last, 0, 0.2)
  st.last = now
  local onGround = ply:OnGround()
  local speed = vel:Length2D()
  SpikeGmod.PlayerState.update(st, speed, onGround, dt)
  -- vanilla gadget use (input_sv.lua) names the sequence itself; the old attack-button path goes by time
  local swingSeq = ply:GetNWString("SpikeSwingSeq", "")
  local swing, swingTime = nil, 0
  if swingSeq == "" then swing, swingTime = swingOf(ply) end
  local crouching = ply:Crouching()
  SpikeGmod.AnimState.track(st, crouching, dt)
  local mt = ply:GetMoveType()
  SpikeGmod.AnimState.trackLadder(st, mt == MOVETYPE_LADDER, vel.z, dt)
  local mvst = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)   -- vanilla gait (spike_move 1), else nil
  local stunEnd = ply:GetNWFloat("SpikeStunEnd", 0)   -- set by catch.lua while a club freeze runs
  -- vanilla fidget bank (helper/react, anim_pick.lua): drawn when the still count reaches 901 ticks, never the last one
  local AP = SpikeGmod.AnimPick
  if st.stillTime >= AP.FIDGET_AFTER then
    if not st.fidget then
      local tick = math.floor(CurTime() * 30)
      st.lastBank = AP.pickBank(tick, st.lastBank)
      st.fidget = AP.fidgetNew(st.lastBank, tick)
    end
  else
    st.fidget = nil
  end
  local vseq = SpikeGmod.Victory and SpikeGmod.Victory.Seq and SpikeGmod.Victory.Seq(ply)   -- [helper/victory-warp]
  if vseq and ply:LookupSequence(vseq) < 0 then vseq = nil end
  local name, rate = SpikeGmod.AnimState.pick({
    speed = speed, onGround = onGround, jumpTime = st.jumpTime, stillTime = st.stillTime, fidget = st.fidget,
    swing = swing, swingTime = swingTime, waterLevel = ply:WaterLevel(), swingSeq = swingSeq,
    crouching = crouching, crouchTime = st.crouchTime, uncrouchTime = st.uncrouchTime,
    ladderTime = st.ladderTime, climbDownTime = st.climbDownTime,
    speed3d = vel:Length(), vz = vel.z,
    moveType = (mt == MOVETYPE_NOCLIP and "noclip") or (mt == MOVETYPE_LADDER and "ladder") or "walk",
    stunned = stunEnd > now, stunTime = now - ply:GetNWFloat("SpikeStunStart", now), stunLeft = stunEnd - now,
    gait = mvst and mvst.anim, gaitRate = mvst and SpikeGmod.MoveCore.gaitRate(mvst.anim, mvst.m), gaitM = mvst and mvst.m,
    hold = IsValid(ply:GetActiveWeapon()) and SpikeGmod.AnimState.holdsGadget(ply:GetActiveWeapon():GetClass()),   -- helper/punch; helper/gadgetfix: radar + RC car too
    victory = SpikeGmod.Victory ~= nil and SpikeGmod.Victory.AnimActive(ply) and ply:LookupSequence("victory") >= 0,   -- [helper/victory]
    victorySeq = vseq,   -- [helper/victory-warp] the exit jump after the pose
  }, SpikeGmod.AnimPick.pick)
  ply.SpikeRate = rate
  local seq = ply:LookupSequence(name)
  local serial = swingSeq ~= "" and ply:GetNWInt("SpikeSwingSerial", 0) or nil
  if seq ~= ply.SpikeLastSeq or serial ~= ply.SpikeLastSerial then -- restart one-shots and each new swing phase
    ply.SpikeLastSeq, ply.SpikeLastSerial = seq, serial
    ply:SetCycle(0)
  end
  return ply.CalcIdeal or ACT_MP_STAND_IDLE, seq
end)

-- Vanilla: a swing stops a run (Spike slides to a stop during club:5) and he cannot walk while the gadget is up
-- (MEASURED, docs/controls_study.md 3; the net: GUESS, same). The server's swing state sets SpikeSwingLock; both
-- realms read it so prediction agrees. With vanilla movement on (spike_move 1) the slide is the movement core's
-- (gadget motion 6/8: target 0 through the 4/tick limiter, EXE; MEASURED club stop 27 -> 0 in ~8 ticks) and this
-- only clears analog input; spike_move 0: GMod's ground friction does the slide (GUESS). Jumping is left alone
-- (GUESS: not measured).
hook.Add("SetupMove", "spikegmod_swing_lock", function(ply, mv)
  if ply:GetNWBool("SpikeSwingLock", false) and SpikeGmod.IsSpike(ply) then
    mv:SetForwardSpeed(0)
    mv:SetSideSpeed(0)
  end
end)

hook.Add("UpdateAnimation", "spikegmod_updateanimation", function(ply)
  if not SpikeGmod.IsSpike(ply) then return end
  ply:SetPlaybackRate(ply.SpikeRate or 1)
  return true
end)

-- Hull / view: on spawn and when the model changes (throttled check, both realms so prediction matches).
hook.Add("PlayerSpawn", "spikegmod_hull_spawn", function(ply)
  SpikeGmod.RefreshHull(ply)
  if SERVER then timer.Simple(0, function() if IsValid(ply) then SpikeGmod.RefreshHull(ply) end end) end
end)

-- Start gadgets (user, 2026-12-10): vanilla Spike enters every level with the Stun Club and the Monkey Net (the
-- default slots: club on triangle, net on cross, core/input_src.lua DEFAULT_SLOTS) and the club in hand. A Spike
-- player gets both on every spawn, after the gamemode's own loadout (sandbox tools stay), and holds the club.
-- Every other gadget built so far is given too, unlocked (user, 2026-12-10); new gadgets add their class here
-- (vanilla menu order). Only classes that exist are given.
SpikeGmod.START_GADGETS = {"spike_club", "spike_net", "spike_radar", "spike_slingback",
                           "spike_hoop",   -- helper/hoop: vanilla menu index 4
                           "spike_punch",  -- helper/punch: vanilla menu index 5
                           "spike_flyer",  -- helper/flyer: vanilla menu index 6
                           "spike_rccar"}  -- helper/rccar: vanilla menu index 7
function SpikeGmod.GiveStartGadgets(ply)
  if not SpikeGmod.IsSpike(ply) or not ply:Alive() then return false end
  for _, cls in ipairs(SpikeGmod.START_GADGETS) do
    local exists = not weapons or not weapons.GetStored or weapons.GetStored(cls) ~= nil
    if exists and not ply:HasWeapon(cls) then ply:Give(cls) end
  end
  ply:SelectWeapon(SpikeGmod.START_GADGETS[1])
  return true
end
if SERVER then
  hook.Add("PlayerSpawn", "spikegmod_start_gadgets", function(ply)
    -- next tick: the model (PlayerSetModel) and the gamemode's loadout / weapon switch are done by then
    timer.Simple(0, function() if IsValid(ply) then SpikeGmod.GiveStartGadgets(ply) end end)
  end)
end

-- Every frame on both realms (cheap comparison) so a respawn reset is fixed at once.
hook.Add("Think", "spikegmod_hull_think", function()
  for _, ply in ipairs(player.GetAll()) do SpikeGmod.RefreshHull(ply) end
end)
