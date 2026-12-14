-- Pipo Monkey NextBot. Behaviour lives in SpikeGmod.MonkeyBrain; this is glue.
AddCSLuaFile()
ENT.Base = "base_nextbot"
ENT.Type = "nextbot"
ENT.PrintName = "Pipo Monkey"
ENT.Category = "Ape Escape"
ENT.Spawnable = false
ENT.ModelKey = "monkey"
ENT.SpikeMonkey = true
ENT.RenderGroup = RENDERGROUP_OPAQUE   -- [helper/monkeylamp] the lamp flare is queued to the translucent pass (GadgetDraw.Later)

-- Speeds come from the brain (vanilla: walk = record +0x02, flee = record +0x04 scaled by distance; MonkeyBrain).
-- Routing (docs/monkeys_study.md section 6): vanilla monkeys walk and flee along the level's path graph, one segment
-- at a time. GMod maps have none (CHOICE): with a navmesh, a segment's end is a nav area about one segment away, picked
-- by the vanilla flee rule (Flee.pick_flee = EXE 0x80038A9C: the candidate most directly away from Spike, 5 % early
-- pick among those > 60 deg off); without one, a straight line (fleeing: straight away from Spike, aimed once per
-- segment as vanilla aims at a node; walking: a random heading).
-- Facing (helper/monkeys2, EXE 0x8003C204): the body moves straight at the segment's end while the facing turns at a
-- fixed rate per gait (MonkeyBrain.turn_plan) and the speed is cut while it turns; then the facing follows the move.
-- Jumps (helper/monkeys2, EXE 0x800364BC): the flee hop flies its whole segment on the vanilla arc; a step the path
-- cannot walk (navmesh climb / gap / drop segment, or a ledge or drop found by traces) is taken as a vanilla leap
-- edge (0x10000). Vanilla monkeys never fall or climb otherwise (their height is the level's height map).
local MIN_TARGET = 24       -- CHOICE: a flee target is never closer than this (keeps the straight line moving)
local STEP_UP = 18          -- GMod NextBot default step height: higher steps need a leap
local LEAP_MAX_UP = 64      -- CHOICE: highest leap = the monkey's body height (+0x46 = 256 PSX)
local LEAP_MAX_DOWN = 256   -- CHOICE: deepest drop taken as a leap; deeper drops are refused (vanilla never falls)
local LEAP_REACH = 40       -- CHOICE: distance from a climb / gap / drop where the leap starts
local PREV_R = 32           -- CHOICE: a flee candidate this close to the last node counts as "where it came from"
local EYE_Z = 32            -- line-of-sight ray height above both feet: the game's monkey body centre (64 u / 2)
local STEP = 0.1            -- brain / re-evaluation interval, s
local BOUNDS_MIN, BOUNDS_MAX = Vector(-10, -10, 0), Vector(10, 10, 40) -- GUESS
-- [helper/monkeyface] loco acceleration / deceleration (u/s^2). MEASURED (conductor, gm_construct, 2026-12-10): the
-- NextBot loco runs once per NextBot update (~0.105 s = 7 server ticks there) and moves ~accel * dt^2 per update with
-- no cap at the desired speed: 20000 made monkeys teleport ~215 u back and forth across their goal every update
-- (yaw flipping 180; the reported loco velocity stayed at the desired speed). Back to GMod's default 400 (CHOICE: the
-- value every NextBot uses; 400 * 0.105^2 = 4.4 u, under the 8 u walk arrival radius, so no ping-pong at a goal).
-- Vanilla takes a new direction at once; here the loco needs a few updates (the facing follows the real motion).
local MOVE_ACCEL = 400     -- the loco no longer moves the body on the ground (ENT:StepBody); kept for its other uses
local NB_INTERVAL = 0.105   -- MEASURED (conductor, gm_construct): one NextBot loco update every 7 server ticks
ENT.NBInterval = NB_INTERVAL
ENT.MoveAccel = MOVE_ACCEL

local function hasFile(p) return file.Exists(p, "GAME") end

-- Vanilla attacks (core/monkey_attack.lua): 1 = the record's action groups run (Fossil Field monkeys drop banana peels
-- and now and then throw a tantrum; the fighter variants shoot), 0 = no monkey ever attacks.
if SERVER and CreateConVar then
  CreateConVar("spike_monkey_attacks", "1", {FCVAR_ARCHIVE, FCVAR_NOTIFY},
    "Pipo Monkeys fight back as in Ape Escape (1) or never attack (0).")
end
-- NOT VANILLA (user request 2026-12-10): monkey walk/flee speed multiplier; 1 = Ape Escape's speed.
-- Host only (user rule 2026-12-10): a server ConVar with FCVAR_REPLICATED, so in multiplayer only the server/host
-- console (or rcon / an admin mod the host installs) can change it; a client gets "Can't change replicated ConVar".
-- Nothing else in the addon sets it (no net message, no menu that sends it).
-- Default 2 (user, 2026-12-10: the mod's default is twice vanilla speed; CHOICE, NOT VANILLA). 1 = Ape Escape's speed.
local SPEED_DEFAULT = 2   -- local: the ENT global is gone once the entity file has loaded
ENT.SPEED_DEFAULT = SPEED_DEFAULT
if CreateConVar then
  CreateConVar("spike_monkey_speed", "2", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
    "Pipo Monkey walk/flee speed multiplier: 2 = default (twice Ape Escape's speed), 1 = as in Ape Escape (vanilla). Host/server only. NOT VANILLA when not 1.",
    0.25, 4)
end
function ENT.SpeedMult()
  local cv = GetConVar and GetConVar("spike_monkey_speed")
  local m = cv and cv:GetFloat() or SPEED_DEFAULT
  if m ~= m or m <= 0 then return SPEED_DEFAULT end
  return math.min(math.max(m, 0.25), 4)
end

-- [helper/aggression] NOT VANILLA when not 1 (user request 2026-12-10): how readily monkeys attack (core/monkey_attack.lua
-- aggr_*): 0 = never, 1 = Ape Escape (default), up to 3 = chance x3 (max 100 %), trigger distances x sqrt(3), missile
-- cooldown / 3, and an attack may start right at the alert. Host only, as spike_monkey_speed (server ConVar,
-- FCVAR_REPLICATED; Monkey Hunt's host menu sets it through its host-checked mh_settings message).
if CreateConVar then
  CreateConVar("spike_monkey_aggression", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
    "Pipo Monkey aggression: 0 = never attack, 1 = as in Ape Escape (default, vanilla), up to 3 = attack much more " ..
    "often and from further away. Host/server only. NOT VANILLA when not 1.", 0, 3)
end
function ENT.Aggression()
  local cv = GetConVar and GetConVar("spike_monkey_aggression")
  local A = SpikeGmod and SpikeGmod.MonkeyAttack
  local v = cv and cv:GetFloat() or 1
  return A and A.aggr_clamp(v) or v
end
-- [helper/aggression] (end)

-- [helper/monkeyai] Improved monkey AI (core/monkey_ai.lua; user decision 2026-12-10, docs/ROADMAP.md): hearing,
-- better sight, warnings, search. 1 = improved (default, NOT VANILLA), 0 = the exact vanilla detection. Host only,
-- as spike_monkey_speed (server ConVar, FCVAR_REPLICATED).
if CreateConVar then
  CreateConVar("spike_monkey_ai", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
    "Pipo Monkey AI: 1 = improved (hearing, line of sight, warning each other, search; NOT VANILLA, default), " ..
    "0 = as in Ape Escape. Host/server only.", 0, 1)
end
function ENT.AIOn()
  local cv = GetConVar and GetConVar("spike_monkey_ai")
  return cv == nil or cv:GetBool()
end
-- [helper/monkeyai] (end)

function ENT:SetupDataTables()
  self:NetworkVar("Bool", 0, "Caught")
  self:NetworkVar("Int", 0, "Light")      -- helmet light state 0 blue / 1 yellow / 2 red (MonkeyBrain.light)
  self:NetworkVar("Int", 1, "TypeCode")   -- monkey type (record +0x00) + 1; 0 = not set yet
  self:NetworkVar("Bool", 1, "LampWide")  -- [helper/monkeylamp] the lamp's wide beacon state (MonkeyLamp.state_wide)
  self:NetworkVar("Bool", 2, "Swimming")  -- [helper/monkeyswim] in water (core/monkey_swim.lua)
end
function ENT:GetMonkeyType()
  local c = self:GetTypeCode()
  if c and c > 0 then return c - 1 end
end

function ENT:Initialize()
  local path = SpikeGmod and SpikeGmod.MODELS[self.ModelKey]
  if not path then return end
  if SERVER then
    if not hasFile(path) then
      SpikeGmod.Log("monkey model missing (" .. path .. "), removing " .. tostring(self))
      self:Remove()
      return
    end
    self:SetModel(path)
    self:SetCollisionBounds(BOUNDS_MIN, BOUNDS_MAX)
    -- [helper/monkeyhead] vanilla bodies are not floor (EXE 0x800777AC: Spike is pushed out sideways). DEBRIS(_TRIGGER): player
    -- movement passes through (nobody stands on a monkey; the push is spikegmod/monkey_push.lua), plain traces
    -- (gadgets, bullets) still hit it. Monkeys also pass through each other (vanilla never pushes them apart).
    self:SetCollisionGroup(COLLISION_GROUP_DEBRIS_TRIGGER)   -- DEBRIS that still touches triggers
    local B = SpikeGmod.MonkeyBrain
    self.loco:SetDesiredSpeed(B.flee_speed(0))
    self.loco:SetMaxYawRate(0)      -- the facing is ours (vanilla turn rates, ENT:TickFacing)
    -- [helper/monkeyface] vanilla sets the velocity outright each tick (dir * s, EXE 0x8003C114): no acceleration, so a
    -- new segment's direction is taken at once. GMod's loco accelerates toward the move direction (default 400 u/s^2:
    -- a 140 u/s monkey reversing slid ~0.7 s the old way). MOVE_ACCEL: see its note (too high = teleporting).
    if self.loco.SetAcceleration then self.loco:SetAcceleration(MOVE_ACCEL) end
    if self.loco.SetDeceleration then self.loco:SetDeceleration(MOVE_ACCEL) end
    -- [helper/monkeyface] (end)
    self.faceYaw = self:GetAngles().y
    self.pendingStun = false
    -- [helper/monkeyai] the noise registry (spikegmod/monkey_ai_sv.lua), warning record, staggered sight clock
    SpikeGmod.MonkeyRegistry = SpikeGmod.MonkeyRegistry or {}
    SpikeGmod.MonkeyRegistry[self] = true
    self.aiWarn, self.losNext = {}, CurTime() + math.random() * 0.3
    -- Profile: set by spike_scenario before Spawn, else the Fossil Field mix (one wary monkey in four).
    self.Profile = self.Profile or self.DefaultProfile or B.PROFILE_MIX[math.random(#B.PROFILE_MIX)]
    local cvA = GetConVar("spike_monkey_attacks")
    self.brain = B.new(math.random, {dur = self:BrainDurations(), profile = self.Profile, stay = self.Stay,
                                     fight = cvA == nil or cvA:GetBool()})
    self:SetNWString("SpikeProfile", self.brain.profileName)   -- the client draws the held items from it
    self:SetTypeCode((self.brain.profile.type or 0x80) + 1)
    -- helper/monkeyeyes: the eyes the game draws on the head, by type (core/eyes.lua MONKEY_EYES)
    local E = SpikeGmod.Eyes
    local bg = E and self.FindBodygroupByName and self:FindBodygroupByName(E.MONKEY_EYE_BODYGROUP) or -1
    if bg >= 0 then self:SetBodygroup(bg, E.monkey_eye_model(self.brain.profile.type or 0x80)) end
    -- /helper/monkeyeyes
    self:ApplyColours()
  elseif hasFile(path) then
    self:SetModel(path)
  end
end

if SERVER then
  local ONESHOTS = {
    "look_left_start", "look_left_end", "look_right_start", "look_right_end",
    "look_back_start", "look_back_end", "scratch_head_start", "scratch_head_end",
    "flip", "laugh_bend", "flee_stop",
  }
  -- look_left_start and alert are deliberately not overridden: the brain uses
  -- its own fixed NOTICE/ALERT times for them.
  function ENT:BrainDurations()
    local d = {}
    for _, name in ipairs(ONESHOTS) do
      local seq = self:LookupSequence(name)
      if seq and seq >= 0 and name ~= "look_left_start" then
        local len = self:SequenceDuration(seq)
        if len and len > 0 then d[name] = len end
      end
    end
    return d
  end

  -- Lamp and pants colours (EXE 0x80019BCC: CLUT row + light * 7 + type >> 6 on every textured face). The builder
  -- writes the row variants (<material>_k<row>); ours pick them with SetSubMaterial (networked).
  local function vmtExists(name) return file.Exists("materials/" .. name .. ".vmt", "GAME") end
  function ENT:ApplyColours()
    local B = SpikeGmod.MonkeyBrain
    local row = B.clut_row(self:GetLight(), self:GetMonkeyType() or 0x80)
    if self.colourRow == row then return end
    self.colourRow = row
    for i, m in ipairs(self:GetMaterials() or {}) do
      if m:find("_c%x%x%x%x$") then
        local want = B.row_material(m, row, vmtExists)
        self:SetSubMaterial(i - 1, want ~= m and want or "")
      end
    end
  end

  -- A club hit: kind "stun" (swing, attack type 0x24) or "flinch" (spin, 0x14). The brain refuses it while the
  -- monkey is stunned, flinching or in its 30-tick club immunity (MonkeyBrain.hit); then nothing plays. An accepted
  -- hit plays the same sounds and sparks for both kinds (EXE 0x80035BD0 runs for every attack type: monkey cry 71
  -- queued, club hit 78 at the monkey, hit effect 0x8006B3CC). Returns true when taken.
  function ENT:Hit(kind)
    if not self.brain then return false end
    local ok, class = SpikeGmod.MonkeyBrain.hit(self.brain, kind)
    if not ok then return false end
    self.pendingStun = true                -- breaks MoveToward / LookAt at once
    -- [helper/monkeyswim] swimming: hit class 1 (EXE 0x8004209C): the flinch anim only, no sound, no sparks
    if class == SpikeGmod.MonkeySwim.HIT_CLASS then return true end
    hook.Run(kind == "flinch" and "SpikeMonkeyFlinched" or "SpikeMonkeyStunned", self) -- sounds (sound_events.lua)
    local fx = EffectData()
    -- [helper/monkeys3] 0x80035CF0: the hit effect sits 0x80 = 128 PSX (32 u) above the monkey's feet (was OBB top + 4)
    fx:SetOrigin(self:GetPos() + Vector(0, 0, 128 * SpikeGmod.MonkeyBrain.U))
    util.Effect("spikegmod_stun", fx)
    return true
  end
  function ENT:Stun() return self:Hit("stun") end
  function ENT:Flinch() return self:Hit("flinch") end
  -- [helper/monkeys3] attack type 0x3x (Magic Punch 0x836, explosive Slingback 0xE36): the long stun (state 0x41, EXE
  -- 0x800420C4; 85 ticks, 90-tick immunity; MonkeyBrain.STUN_LONG_PARTS). Same sounds and effect as the stun.
  function ENT:StunLong() return self:Hit("long_stun") end
  -- [helper/monkeys3] running dust (MonkeyBrain.dust_ticks, EXE 0x80038F00; effects/spikegmod_dust.lua, look GUESS)
  function ENT:Dust()
    if self.swimming then return end   -- [helper/monkeyswim] no dust in states 0x0C / 0x24 (EXE 0x80038F84)
    local fx = EffectData()
    fx:SetOrigin(self:GetPos() + Vector(0, 0, SpikeGmod.MonkeyBrain.DUST_UP))
    util.Effect("spikegmod_dust", fx)
  end
  local function gameTick() return math.floor(CurTime() * 30) end
  -- once at the alert / hop / leap start: only when the global tick is a multiple of 3 (0x80038F00)
  function ENT:DustOnce()
    if SpikeGmod.MonkeyBrain.dust_tick_now(gameTick()) then self:Dust() end
  end
  -- every tick of the flee cycles: the ticks since the last call that are multiples of 3
  function ENT:DustRun()
    local now = gameTick()
    local n = SpikeGmod.MonkeyBrain.dust_ticks(self.dustTick, now)
    self.dustTick = now
    if n > 0 then self:Dust() end
  end
  -- /helper/monkeys3

  ENT.CATCH_REMOVE_DELAY = 0.5   -- [s12] seconds the caught NextBot stays (hidden) for the clients' capture copy
  function ENT:Catch(byPly)
    if self:GetCaught() then return false end
    self:SetCaught(true)
    -- [helper/monkeyface] the removal is queued first and the rest is protected: an error in a hook (sounds) used to
    -- leave a monkey caught but never removed, standing in its last anim (user: "a script error when capturing").
    -- [s12] Not at once: with delay 0 the removal reached the clients in the same update as the capture effect, so
    -- their effect saw no entity and made no copy (live probe: data:GetEntity() invalid; user: the monkey vanished,
    -- the net stayed empty). Hidden and not solid now, removed CATCH_REMOVE_DELAY s later (CHOICE).
    if self.SetNoDraw then self:SetNoDraw(true) end
    if self.SetNotSolid then self:SetNotSolid(true) end
    timer.Simple(self.CATCH_REMOVE_DELAY or 0.5, function() if IsValid(self) then self:Remove() end end)
    -- [helper/catchfx] the vanilla capture effect (effects/spikegmod_catch.lua): origin = the feet, a seed for the
    -- vanilla LCG, this monkey + flag 1 = the client draws its capture copy (the NextBot goes now, see above).
    -- [helper/capture] a Spike player's catch: he is frozen 38 ticks, the copy struggles in his net (flag 2 + his
    -- entity index in Start.x), his view circles him (spikegmod/capture.lua). A Water Net catch: the copy stays here.
    local CA = SpikeGmod.Capture
    local water = IsValid(byPly) and SpikeGmod.WaterNet and SpikeGmod.WaterNet.Swimming and SpikeGmod.WaterNet.Swimming(byPly)
    local okCa, started = pcall(function() return CA and CA.Start(byPly, water) end)
    if not okCa then SpikeGmod.Log("capture start error: " .. tostring(started)); started = false end
    local okFx, errFx = pcall(function()
      local fx = EffectData()
      fx:SetOrigin(self:GetPos())
      fx:SetMagnitude(math.random(0, 65535))
      fx:SetEntity(self)
      local flags = 1
      if started and not water then
        flags = flags + CA.EFFECT_FLAG_CATCHER
        fx:SetStart(Vector(byPly:EntIndex(), 0, 0))
      end
      fx:SetFlags(flags)
      util.Effect("spikegmod_catch", fx)
    end)
    if not okFx then SpikeGmod.Log("monkey catch effect error: " .. tostring(errFx)) end
    -- [helper/catchfx] (end)
    local ok, err = pcall(function()
      hook.Run("SpikeMonkeyCaught", self, byPly)   -- sounds (spikegmod/sound_events.lua)
      if self.brain then SpikeGmod.MonkeyBrain.step(self.brain, 0, nil, {caught = true}) end
    end)
    if not ok then SpikeGmod.Log("monkey catch error (removed anyway): " .. tostring(err)) end
    -- [helper/monkeyface] (end)
    return true
  end

  function ENT:SetSeq(name)
    if self.curSeq == name then return end
    local seq = self:LookupSequence(name)
    if not seq or seq < 0 then
      if not self.warned then
        self.warned = true
        SpikeGmod.Log("monkey sequence missing: " .. tostring(name))
      end
      name = "idle"
      if self.curSeq == name then return end
      seq = self:LookupSequence(name)
      if not seq or seq < 0 then return end
    end
    self.curSeq = name
    self:ResetSequence(seq)
    self:SetCycle(0)   -- [helper/monkeyface] Source keeps the cycle when the old sequence loops: start every anim at frame 0
  end

  -- [helper/monkeyai] heard noises (spikegmod/monkey_ai_sv.lua): the stronger one is kept until the next brain step
  function ENT:Hear(n)
    if self:GetCaught() then return end
    self.heardPending = SpikeGmod.MonkeyAI.stronger(self.heardPending, n)
  end
  function ENT:OnRemove()
    if SpikeGmod.MonkeyRegistry then SpikeGmod.MonkeyRegistry[self] = nil end
  end

  function ENT:NearestPlayer()
    local best, bestD
    local me = self:GetPos()
    local spikeOnly = self.AIOn() and SpikeGmod.IsSpike   -- [helper/monkeyai] targets: Spike / Jake players only
    for _, ply in ipairs(player.GetAll()) do
      local gone = SpikeGmod.Victory and SpikeGmod.Victory.Hidden(ply)   -- [helper/victory-warp] warped out: not a target
      if IsValid(ply) and ply:Alive() and not gone and (not spikeOnly or SpikeGmod.IsSpike(ply)) then
        local d = me:Distance(ply:GetPos())
        if not bestD or d < bestD then best, bestD = ply, d end
      end
    end
    -- helper/rccar (EXE 0x80042564): while that Spike holds the RC car, his car is the threat when it is nearer
    -- (3-D, 0x80034684), with the idle posture (0x80040614; Sense below)
    local car = best and best.SpikeRCCarEnt
    local w = best and best:GetActiveWeapon()
    if IsValid(car) and car:Alive() and IsValid(w) and w:GetClass() == "spike_rccar" and SpikeGmod.RCCar then
      local c, p = car:GetPos(), best:GetPos()
      if SpikeGmod.RCCar.carIsNearer({x = me.x, y = me.y, z = me.z}, {x = p.x, y = p.y, z = p.z}, {x = c.x, y = c.y, z = c.z}) then
        return car, me:Distance(c)
      end
    end
    return best, bestD
  end

  -- Facing, one vanilla game tick at a time (EXE 0x8003C204 / 0x80034834): a planned turn rotates at its rate, then
  -- the facing follows the way the body moves.
  -- [helper/monkeyface] the move direction is the body's real displacement over the last 30 Hz tick (MonkeyBrain.
  -- move_yaw / facing_tick), not loco:GetVelocity(); the turn's end snaps onto it; the 30 Hz clock runs on across
  -- MoveToward calls (before: each 0.1 s call dropped the server tick it started on, ~10 % of the turn time).
  function ENT:PlanTurn(goal, gait)
    local B = SpikeGmod.MonkeyBrain
    local d = goal - self:GetPos()
    if d:Length2D() < 1 then return end
    if self.swimming then gait = SpikeGmod.MonkeySwim.GAIT end   -- [helper/monkeyswim] 0x16 per tick in water
    self.turn = B.turn_plan(self.faceYaw or self:GetAngles().y, math.deg(math.atan2(d.y, d.x)), B.TURN_RATE[gait])
    self.turnGait, self.turnFresh = gait, true   -- MoveToward re-aims it at the path's first leg (ENT:AimTurnAtLeg)
  end
  -- A fresh plan aimed at the straight line to the node re-aimed at the leg the path really takes first (vanilla: the
  -- move direction is the line to the next node, and the body takes it; here the PathFollower's first leg).
  function ENT:AimTurnAtLeg(legPos)
    if not self.turnFresh then return end
    self.turnFresh = nil
    local B = SpikeGmod.MonkeyBrain
    local t = self.turn
    if not (t and legPos) then return end
    local d = legPos - self:GetPos()
    if d:Length2D() < 8 then return end   -- CHOICE: a leg end this close says nothing about the way on
    self.turn = B.turn_plan(t.yaw, math.deg(math.atan2(d.y, d.x)), B.TURN_RATE[self.turnGait or "flee"])
  end
  local FACE_GAP = 0.2   -- CHOICE (s): a longer gap between facing calls (standing, a jump) restarts the move tracking
  function ENT:TickFacing(dt, follow)
    local B = SpikeGmod.MonkeyBrain
    local now, pos = CurTime(), self:GetPos()
    if not self.faceT or now - self.faceT > FACE_GAP or not self.faceFrom then
      self.faceFrom, self.turnAcc = pos, 0
    else
      self.turnAcc = math.min((self.turnAcc or 0) + (now - self.faceT), 0.5)
    end
    self.faceT = now
    while self.turnAcc >= B.TICK do
      self.turnAcc = self.turnAcc - B.TICK
      local moveDeg = B.move_yaw(pos.x - self.faceFrom.x, pos.y - self.faceFrom.y)
      self.faceFrom = pos
      self.faceYaw, self.turn = B.facing_tick(self.faceYaw or self:GetAngles().y, self.turn, moveDeg, follow)
    end
    if self.faceYaw then self:SetAngles(Angle(0, self.faceYaw, 0)) end
  end
  -- [helper/monkeyface] (end)

  -- Ground under a point (u): the hit position or nil.
  local function groundAt(self, p, up, down)
    local tr = util.TraceHull({start = p + Vector(0, 0, up), endpos = p - Vector(0, 0, down), mins = Vector(-8, -8, 0),
                               maxs = Vector(8, 8, 8), filter = self, mask = MASK_NPCSOLID})
    if tr.Hit and not tr.StartSolid then return tr.HitPos end
  end

  -- [helper/monkeyswim] Water over the point (x, y) for a body whose origin is at fz: surface z and depth (surface to
  -- the floor, u), or nil. GMod water = brush contents (MASK_WATER); vanilla marks swim edges in the level data.
  function ENT:WaterAt(p, fz, maxDrop)   -- maxDrop: deepest surface under fz (default SW.ENTER_DROP; dives deeper)
    local SW = SpikeGmod.MonkeySwim
    maxDrop = maxDrop or SW.ENTER_DROP
    local tr = util.TraceLine({start = Vector(p.x, p.y, fz + SW.PROBE_UP), endpos = Vector(p.x, p.y, fz - maxDrop - 1),
                               mask = MASK_WATER})
    if not tr.Hit then return nil end
    local surface = tr.HitPos.z
    if tr.StartSolid then
      -- the probe's top is already in water (the body deep under it, e.g. spawned on a pool's floor): the surface
      -- higher up, the monkey goes up to it (CHOICE)
      local tr2 = util.TraceLine({start = Vector(p.x, p.y, fz + 1024), endpos = Vector(p.x, p.y, fz), mask = MASK_WATER})
      if not tr2.Hit or tr2.StartSolid then return nil end
      surface = tr2.HitPos.z
    elseif not SW.surface_ok(surface, fz, maxDrop) then
      return nil
    end
    -- [helper/monkeydive fix] only OPEN water: nothing solid (world or props) from the surface up to the feet (live
    -- bug: water under a floor, a bridge or a dock counted, and monkeys dived through the floor / swam on it)
    local top = math.max(fz, surface) + SW.OPEN_ABOVE
    local up = util.TraceLine({start = Vector(p.x, p.y, surface + 1), endpos = Vector(p.x, p.y, top),
                               mask = MASK_SOLID, filter = self})
    if up.Hit then return nil end
    local fl = util.TraceLine({start = Vector(p.x, p.y, surface), endpos = Vector(p.x, p.y, surface - 4096),
                               mask = MASK_NPCSOLID_BRUSHONLY, filter = self})
    return surface, fl.Hit and (surface - fl.HitPos.z) or 4096
  end
  -- Swimming on / off: the brain's flag, the networked flag, the splash on every change (EXE 0x80039248: effect
  -- 0x100 + sound 114 one tick later, 3-D at the monkey).
  function ENT:SetSwim(on)
    on = on and true or false
    if self.brain then self.brain.swimming = on end
    if (self.swimming or false) == on then self.swimming, self.swimInit = on, true return end
    local SW = SpikeGmod.MonkeySwim
    if SW.splashes(self.swimming, on) and self.swimInit then
      local fx = EffectData()
      fx:SetOrigin(self:GetPos() + Vector(0, 0, on and SW.SINK or 0))
      fx:SetScale(8)
      util.Effect("watersplash", fx)
      timer.Simple(SW.SPLASH_DELAY / 30, function()
        if IsValid(self) then SpikeGmod.MonkeySound(self, self:GetPos(), SW.SPLASH_SOUND) end
      end)
    end
    self.swimInit = true
    self.swimming = on
    self:SetSwimming(on)
    if on then self.jump = nil else self.swimZ = nil end
    -- [helper/monkeyswim fix] no gravity while swimming (live: a standing swimmer sank to the floor and snapped back)
    local loco = self:SafeLoco()
    if loco and loco.SetGravity then
      if on then
        if self.landGravity == nil and loco.GetGravity then self.landGravity = loco:GetGravity() end
        loco:SetGravity(0)
      elseif self.landGravity ~= nil then
        loco:SetGravity(self.landGravity); self.landGravity = nil
      end
    end
  end
  -- [helper/monkeyswim fix] Every server tick (ENT:Think), whatever the state: a swimmer stays on its surface line
  -- (self.swimZ, set where it last swam) with no loco velocity. Before, only moving (StepBody) or the brain's
  -- standing wait held it: standing (idle / burst / looks) it sank to the pool floor and snapped back every ~2.5 s
  -- (MEASURED live, gm_construct pool, conductor's recording).
  function ENT:SwimHold()
    if not self.swimming or self.jump or not self.swimZ then return end
    if self.GetCaught and self:GetCaught() then return end
    local p = self:GetPos()
    if math.abs(p.z - self.swimZ) > 0.05 then self:SetPos(Vector(p.x, p.y, self.swimZ)) end
    local loco = self:SafeLoco()
    if loco then loco:SetVelocity(vector_origin) end
  end
  function ENT:Think()
    self:SwimHold()
    self:NextThink(CurTime())
    return true
  end
  -- Ripples while swimming (EXE 0x80041D70: effect 0x14 at the monkey, global tick % 50 < 10). GMod "waterripple"
  -- (look GUESS, as the RC car's); at most one per call.
  function ENT:SwimRipples()
    if not self.swimming then self.rippleTick = nil return end
    local now = math.floor(CurTime() * 30)
    local n = SpikeGmod.MonkeySwim.ripple_ticks(self.rippleTick, now)
    self.rippleTick = now
    if n > 0 then
      local fx = EffectData()
      fx:SetOrigin(self:GetPos() + Vector(0, 0, SpikeGmod.MonkeySwim.SINK))
      fx:SetScale(6)
      util.Effect("waterripple", fx)
    end
  end
  -- Standing still (look / alert / idle): stay on the surface, or start / stop swimming where the monkey stands.
  function ENT:SwimHere()
    local me = self:GetPos()
    local surf, depth = self:WaterAt(me, me.z)
    local on = SpikeGmod.MonkeySwim.swims(self.swimming, depth)
    if on then
      local z = SpikeGmod.MonkeySwim.body_z(surf)
      self.swimZ = z
      if math.abs(z - me.z) > 0.5 then self:SetPos(Vector(me.x, me.y, z)) end
    elseif self.swimming then
      local g = groundAt(self, me, STEP_UP, 64)
      if g then self:SetPos(g) end
    end
    self:SetSwim(on)
  end
  -- [helper/monkeyswim] (end)

  -- [helper/monkeydive] A hop / leap ends: on the water (swims, splash: vanilla's swim edge after the leap) or on the
  -- ground.
  function ENT:LandAt()
    local SW = SpikeGmod.MonkeySwim
    local me = self:GetPos()
    local surf, depth = self:WaterAt(me, me.z)
    if SW.swims(false, depth) then
      self.swimZ = SW.body_z(surf)
      self:SetPos(Vector(me.x, me.y, self.swimZ))
      self:SetSwim(true)
      return
    end
    local g = groundAt(self, me, 8, LEAP_MAX_UP)
    if g then self:SetPos(g) end
  end
  -- Deep water just ahead of a bank (CHOICE rule, SW.is_dive): leap in with the vanilla leap (anims 33-35, arc
  -- 0x800364BC), landing on the surface a little way out. True when the dive started.
  function ENT:DiveAhead(dir)
    local SW = SpikeGmod.MonkeySwim
    local me = self:GetPos()
    for s = 16, SW.DIVE_REACH, 16 do
      local p = me + dir * s
      local surf, depth = self:WaterAt(p, me.z, SW.DIVE_MAX_DROP)
      if surf then
        if not SW.is_dive(surf, me.z, depth) then return false end   -- a beach / shallow water: walked into
        local land, ls = p + dir * SW.DIVE_OUT, surf
        local s2, d2 = self:WaterAt(land, me.z, SW.DIVE_MAX_DROP)
        if s2 and SW.swims(false, d2) then ls = s2 else land = p end
        land = Vector(land.x, land.y, SW.body_z(ls))
        if not self:ArcClear(me, land) then return false end   -- [helper/monkeydive fix] the flight must be clear
        return self:TryLeap(land)
      end
    end
    return false
  end
  -- [helper/monkeydive fix] The leap's flight from `from` to `land` (the arc TryLeap will fly, 8 legs) is clear of
  -- solids for the monkey's hull.
  function ENT:ArcClear(from, land)
    local B = SpikeGmod.MonkeyBrain
    local rise, h = (land.z - from.z) / B.U, from:Distance2D(land) / B.U
    local arc = B.jump_arc(rise, h)
    local dir = Vector(land.x - from.x, land.y - from.y, 0):GetNormalized()
    local lift = Vector(0, 0, 2)
    local prev = from + lift
    for i = 1, 8 do
      local x, y = B.jump_pos(arc, arc.T * i / 8, rise, h)
      local q = from + dir * (x * B.U) + Vector(0, 0, y * B.U) + lift
      local tr = util.TraceHull({start = prev, endpos = q, mins = BOUNDS_MIN, maxs = BOUNDS_MAX, filter = self,
                                 mask = MASK_SOLID})
      if tr.Hit then return false end
      prev = q
    end
    return true
  end
  -- Open deep water reachable by walking, within `len` (8 headings marched in SW.SEEK_STEP steps: a clear hull at
  -- step height from the last point, ground under every dry point, stop at a drop or a wall). Each candidate:
  -- {x, y, z = the water's surface, edge = the last dry point (where it walks to), dir = the heading}. The dive
  -- choice's candidates (SW.pick_water). [helper/monkeydive fix] Before: any water at len or len / 2, even under a
  -- floor or behind a wall.
  function ENT:WaterCandidates(len)
    local SW = SpikeGmod.MonkeySwim
    local me = self:GetPos()
    local out = {}
    local up = Vector(0, 0, STEP_UP + 1)
    for k = 0, 7 do
      local a = k * math.pi / 4
      local dir = Vector(math.cos(a), math.sin(a), 0)
      local last = me
      for r = SW.SEEK_STEP, len, SW.SEEK_STEP do
        local p = me + dir * r
        local tr = util.TraceHull({start = last + up, endpos = Vector(p.x, p.y, last.z) + up, mins = BOUNDS_MIN,
                                   maxs = BOUNDS_MAX - up, filter = self, mask = MASK_NPCSOLID})
        if tr.Hit then break end                                    -- a wall: no way on
        local surf, depth = self:WaterAt(p, last.z, SW.DIVE_MAX_DROP)
        if surf then
          if SW.swims(false, depth) then
            out[#out + 1] = {x = p.x, y = p.y, z = surf, edge = last, dir = dir}
          end
          break
        end
        local g = groundAt(self, Vector(p.x, p.y, last.z), STEP_UP, STEP_UP + 2)
        if not g then break end                                     -- a drop (not water): no way on
        last = g
      end
    end
    return out
  end
  -- [helper/monkeydive] (end)

  -- Start a vanilla leap to `land` (MonkeyBrain.start_leap; the brain plays leap_start / leap / leap_land and the
  -- entity flies the arc in ENT:Airborne). False when out of reach or the brain is busy.
  function ENT:TryLeap(land)
    local B = SpikeGmod.MonkeyBrain
    local me = self:GetPos()
    local riseU = land.z - me.z
    if riseU > LEAP_MAX_UP or riseU < -LEAP_MAX_DOWN then return false end
    local h = me:Distance2D(land)
    local arc = B.jump_arc(riseU / B.U, h / B.U)
    if not B.start_leap(self.brain, arc, riseU / B.U, h / B.U) then return false end
    local dir = Vector(land.x - me.x, land.y - me.y, 0):GetNormalized()
    self.jump = {from = me, dir = dir, arc = arc, rise = riseU / B.U, h = h / B.U, kind = "leap"}
    self.faceYaw, self.turn = math.deg(math.atan2(dir.y, dir.x)), nil   -- 0x800364BC faces the edge at once
    self:SetAngles(Angle(0, self.faceYaw, 0))
    self:DustOnce()                                                 -- [helper/monkeys3] 0x80036964 -> 0x80038F00
    return true
  end

  -- Does the way on need a leap? Navmesh segments: climb up (2), jump over a gap (3), a drop (1) deeper than a step.
  local SEG_DROP, SEG_CLIMB, SEG_GAP = 1, 2, 3
  function ENT:LeapForSegment(g)
    if not g or not g.pos then return false end
    local me = self:GetPos()
    if g.type ~= SEG_CLIMB and g.type ~= SEG_GAP and not (g.type == SEG_DROP and me.z - g.pos.z > STEP_UP) then
      return false
    end
    -- [helper/monkeyswim] no leaps while swimming (the bank is climbed, SW.CLIMB) nor down into water (swum into)
    if self.swimming or self:WaterAt(g.pos, me.z) then return false end
    if me:Distance2D(g.pos) > LEAP_REACH + 64 then return false end
    local land = groundAt(self, g.pos, LEAP_MAX_UP, LEAP_MAX_DOWN + LEAP_MAX_UP) or g.pos
    return self:TryLeap(land)
  end
  -- Straight-line moves: a ledge (blocked at step height, a top within LEAP_MAX_UP) or a drop deeper than a step just
  -- ahead. Returns "leap" (started), "stop" (a drop too deep: vanilla never falls) or nil.
  function ENT:LedgeAhead(dir)
    local me = self:GetPos()
    if self.swimming or self:WaterAt(me + dir * LEAP_REACH, me.z) then return nil end   -- [helper/monkeyswim]
    local probe = me + dir * LEAP_REACH
    local blocked = util.TraceHull({start = me + Vector(0, 0, STEP_UP + 1), endpos = probe + Vector(0, 0, STEP_UP + 1),
                                    mins = BOUNDS_MIN, maxs = BOUNDS_MAX - Vector(0, 0, STEP_UP + 1), filter = self,
                                    mask = MASK_NPCSOLID})
    if blocked.Hit then
      local top = groundAt(self, probe + dir * 8, LEAP_MAX_UP + 8, LEAP_MAX_UP)
      if top and top.z - me.z > STEP_UP and self:TryLeap(top) then return "leap" end
      return nil
    end
    local floor = groundAt(self, probe, STEP_UP, LEAP_MAX_DOWN + STEP_UP)
    if not floor then return "stop" end
    if me.z - floor.z > STEP_UP then return self:TryLeap(floor) and "leap" or "stop" end
  end

  -- Move toward pos for up to STEP seconds, yielding every tick so the brain is not starved. Breaks early on stun,
  -- catch or a leap. Navmesh PathFollower when a path exists, else straight-line Approach. The facing is ours
  -- (TickFacing); the speed is cut while a planned turn runs (EXE 0x8003C068).
  function ENT:MoveToward(pos)
    local B = SpikeGmod.MonkeyBrain
    -- [helper/monkeydive fix] a water goal is walked to its edge (WaterCandidates) and dived from there
    local dv = self.diveEdge
    if dv and (not dv.goal or pos:Distance2D(dv.goal) > 1) then dv, self.diveEdge = nil, nil end   -- another goal now
    if dv and not self.swimming then
      if self:GetPos():Distance2D(dv.pos) <= SpikeGmod.MonkeySwim.SEEK_STEP then
        self.diveEdge = nil
        if self:DiveAhead(dv.dir) then return end
      else
        pos = dv.pos
      end
    end
    local path
    if navmesh and navmesh.GetNearestNavArea then
      local area = navmesh.GetNearestNavArea(pos)
      if IsValid(area) then
        pos = area:GetClosestPointOnArea(pos)
        path = Path("Follow")
        path:SetMinLookAheadDistance(100)
        if not path:Compute(self, pos) then path = nil end
      end
    end
    if not path and not self.warnedNav then
      self.warnedNav = true
      SpikeGmod.Log("no navmesh path, monkeys flee in a straight line")
    end
    -- [helper/monkeyface] the body moves itself at the vanilla speed (ENT:StepBody); the path only gives the legs
    local segs = path and path.GetAllSegments and path:GetAllSegments() or nil
    local si = 2
    local untilT = CurTime() + STEP
    while CurTime() < untilT and not self.pendingStun and not self:GetCaught() do
      self:TickFacing(nil, true)   -- [helper/monkeyface] own 30 Hz clock (ENT:TickFacing)
      local base = self.baseSpeed or B.flee_speed(0)
      if self.swimming then base = SpikeGmod.MonkeySwim.speed(B.walk_speed(self.brain and self.brain.profile)) end  -- [helper/monkeyswim]
      local speed = base * B.turn_speed_factor(self.turn, self.brain and self.brain.alerted)
        * self.SpeedMult()   -- spike_monkey_speed (NOT VANILLA when not 1)
      if self.brain and self.brain.state == "flee" and not self.brain.hopT then self:DustRun() end  -- [helper/monkeys3]
      local target = pos
      if segs and #segs > 0 then
        local me = self:GetPos()
        while si < #segs and me:Distance2D(segs[si].pos) < 2 do si = si + 1 end
        local g = segs[math.min(si, #segs)]
        if not self.swimming and g and g.pos then               -- [helper/monkeydive] deep water ahead of a bank
          local d = g.pos - self:GetPos(); d.z = 0
          if d:Length2D() > 1 and self:DiveAhead(d:GetNormalized()) then return end
        end
        if self:LeapForSegment(g) then return end
        self:AimTurnAtLeg(g.pos)                    -- the turn aims at the first leg
        target = g.pos
      else
        self.turnFresh = nil                        -- straight line: the plan's own target
        local d = pos - self:GetPos(); d.z = 0
        if d:Length2D() > 1 and not self.swimming and self:DiveAhead(d:GetNormalized()) then return end  -- [helper/monkeydive]
        if d:Length2D() > 1 then
          local ahead = self:LedgeAhead(d:GetNormalized())
          if ahead == "leap" then return end
          if ahead == "stop" then target = nil end
        else
          target = nil
        end
      end
      self:StepBody(target, speed)
      coroutine.yield()
    end
  end

  -- [helper/monkeyface] One server tick of the body's own move (vanilla 0x8003C114: velocity = dir * s outright, no
  -- acceleration, stops on the node). Before, GMod's loco accelerated (400 u/s^2; 20000 overshot ~215 u per NextBot
  -- update, MEASURED) and with the zig-zag never reached the speed (MEASURED 67-113 u/s fleeing). Moves speed * dt
  -- toward target (never past it, MonkeyBrain.step_toward), slides along a wall (hull at step height), stands on the
  -- ground found within a step; no ground there = no move (vanilla never falls; ledges / drops are leaps).
  function ENT:StepBody(target, speed)
    local B = SpikeGmod.MonkeyBrain
    local now = CurTime()
    local tick = (engine and engine.TickInterval and engine.TickInterval()) or 0.015
    local dt = self.stepT and (now - self.stepT) or tick
    if dt <= 0 or dt > 0.2 then dt = tick end
    self.stepT = now
    local loco = self:SafeLoco()                    -- [helper/monkeyface] NULL loco: move anyway
    if loco then loco:SetVelocity(vector_origin) end   -- the loco must not move it as well
    if not target then return end
    local me = self:GetPos()
    local SW = SpikeGmod.MonkeySwim
    self:SwimRipples()                              -- [helper/monkeyswim]
    local nx, ny = B.step_toward(me.x, me.y, target.x, target.y, speed * dt)
    local climb = self.swimming and SW.CLIMB or STEP_UP   -- [helper/monkeyswim] out of the water over a bank
    local up = Vector(0, 0, climb + 1)
    local want = Vector(nx, ny, me.z)
    local hull = {mins = BOUNDS_MIN, maxs = BOUNDS_MAX - up, filter = self, mask = MASK_NPCSOLID}
    hull.start, hull.endpos = me + up, want + up
    local tr = util.TraceHull(hull)
    if tr.Hit then
      if tr.StartSolid then return end
      local n = tr.HitNormal and Vector(tr.HitNormal.x, tr.HitNormal.y, 0) or Vector(0, 0, 0)
      local nl = n:Length2D()
      local mv = want - me
      if nl < 0.1 then return end
      n = n * (1 / nl)
      local into = mv.x * n.x + mv.y * n.y
      local slide = Vector(mv.x - n.x * into, mv.y - n.y * into, 0)
      local base = me + (want - me) * math.max(tr.Fraction - 0.01, 0)
      want = base + slide * (1 - tr.Fraction)
      hull.start, hull.endpos = base + up, want + up
      local tr2 = util.TraceHull(hull)
      if tr2.Hit then want = base + (want - base) * math.max(tr2.Fraction - 0.01, 0) end
    end
    -- [helper/monkeyswim] water first: deep enough = swim on the surface (never on the bottom), else the ground
    local surf, depth = self:WaterAt(want, me.z)
    if SW.swims(self.swimming, depth) then
      self.swimZ = SW.body_z(surf)
      self:SetPos(Vector(want.x, want.y, self.swimZ))
      self:SetSwim(true)
      return
    end
    local g = groundAt(self, want, climb, STEP_UP + 2 + (self.swimming and SW.SINK + SW.LEAVE_DEPTH or 0))
    if not g then return end
    self:SetPos(g)
    self:SetSwim(false)
  end
  -- [helper/monkeyface] (end)

  -- Hop / leap flight (EXE 0x8003F530 / 0x8003F86C): along the edge at vh per tick, height on the vanilla arc, never
  -- under the straight line to the landing; a wall stops the forward part (CHOICE). Lands on the ground at the end.
  function ENT:Airborne()
    local B = SpikeGmod.MonkeyBrain
    local j = self.jump
    local untilT = CurTime() + STEP
    while CurTime() < untilT and not self:GetCaught() and j and self.jump == j do
      local b = self.brain
      local inAir = (j.kind == "hop" and b.hopT ~= nil) or (j.kind == "leap" and b.leap and b.leap.phase == "air")
      if inAir then
        j.t0 = j.t0 or CurTime()
        local t = math.min((CurTime() - j.t0) * 30, j.arc.T)
        local x, y = B.jump_pos(j.arc, t, j.rise, j.h)
        if j.stopX then x = math.min(x, j.stopX) end
        local want = j.from + j.dir * (x * B.U) + Vector(0, 0, y * B.U)
        local cur = self:GetPos()
        local tr = util.TraceHull({start = cur, endpos = want, mins = BOUNDS_MIN, maxs = BOUNDS_MAX, filter = self,
                                   mask = MASK_NPCSOLID})
        if tr.Hit and not tr.StartSolid then
          want = tr.HitPos
          j.stopX = j.stopX or x                       -- blocked: no further forward
        end
        local loco = self:SafeLoco()                 -- [helper/monkeyface]
        if loco then loco:SetVelocity(vector_origin) end
        self:SetPos(want)
        if t >= j.arc.T then j.done = true end
      elseif j.t0 and not j.landed then
        j.landed = true
        self:LandAt()                                -- [helper/monkeydive] on water or ground
        local loco = self:SafeLoco()                 -- [helper/monkeyface]
        if loco then loco:SetVelocity(vector_origin) end
      end
      if j.kind == "hop" and b.hopEl then                      -- hold the hop's frame (EXE 0x8003F530)
        local T = b.hopArc and b.hopArc.T or 1
        local f = B.hop_frame_at(math.min((CurTime() - (j.t0 or CurTime())) * 30, T), T)
        self:SetPlaybackRate(0); self:SetCycle(f / (B.HOP_FRAMES - 1))
        if self:GetNWInt("SpikeHopF", -1) ~= f then self:SetNWInt("SpikeHopF", f) end   -- helper/smooth: drawn frame
      end
      self:SetAngles(Angle(0, self.faceYaw or self:GetAngles().y, 0))
      coroutine.yield()
    end
  end

  -- A new hop (brain.hopSeg, u): the landing is the segment's end straight ahead, on the ground there; the brain's
  -- hop time becomes the arc's T for the real rise.
  function ENT:StartHop(len, ply)
    local B = SpikeGmod.MonkeyBrain
    local me = self:GetPos()
    local goal = self.fleeGoal
    if not goal and IsValid(ply) then
      local t = SpikeGmod.Flee.flee_target({x = me.x, y = me.y, z = me.z}, {x = ply:GetPos().x, y = ply:GetPos().y}, len)
      goal = Vector(t.x, t.y, t.z)
    end
    goal = goal or (me + self:GetForward() * len)
    local dir = Vector(goal.x - me.x, goal.y - me.y, 0)
    if dir:Length2D() < 1 then dir = self:GetForward() end
    dir:Normalize()
    local land = me + dir * len
    local g = groundAt(self, land, LEAP_MAX_UP, LEAP_MAX_DOWN + LEAP_MAX_UP)
    local riseU = g and (g.z - me.z) or 0
    local arc = B.jump_arc(riseU / B.U, len / B.U)
    B.set_hop_arc(self.brain, arc, riseU / B.U, len / B.U)
    self.jump = {from = me, dir = dir, arc = arc, rise = riseU / B.U, h = len / B.U, kind = "hop"}
    self.faceYaw, self.turn = math.deg(math.atan2(dir.y, dir.x)), nil
    self:SetAngles(Angle(0, self.faceYaw, 0))
    self:DustOnce()                                                 -- [helper/monkeys3] 0x80035A7C -> 0x80038F00
  end

  -- Attack: the vanilla turn toward Spike (EXE 0x8003F100 -> 0x8003CC3C), standing.
  function ENT:AttackTurn(ply)
    local B = SpikeGmod.MonkeyBrain
    local untilT, last = CurTime() + STEP, CurTime()
    local rate = B.ATTACK_TURN[self.brain.atkG]
    self.turnAcc = 0
    while CurTime() < untilT and not self.pendingStun and not self:GetCaught() and IsValid(ply) do
      local now = CurTime()
      self.turnAcc = self.turnAcc + (now - last); last = now
      while self.turnAcc >= B.TICK do
        self.turnAcc = self.turnAcc - B.TICK
        local d = ply:GetPos() - self:GetPos()
        self.faceYaw = B.attack_turn(self.faceYaw or self:GetAngles().y, math.deg(math.atan2(d.y, d.x)), rate)
      end
      self:SetAngles(Angle(0, self.faceYaw or self:GetAngles().y, 0))
      coroutine.yield()
    end
  end

  -- Burst-flee pause (NOT vanilla, spike_monkey_burst): stand and turn to face the threat for up to STEP seconds.
  function ENT:LookAt(ply)
    local untilT = CurTime() + STEP
    while CurTime() < untilT and not self.pendingStun and not self:GetCaught() and IsValid(ply) do
      local d = ply:GetPos() - self:GetPos()
      self.faceYaw = math.deg(math.atan2(d.y, d.x))
      self:SetAngles(Angle(0, self.faceYaw, 0))
      coroutine.yield()
    end
  end

  -- What the monkey knows about the threat (pure inputs for the brain): distance, bearing from its facing,
  -- Spike's noise class (from the animation he would play now, AnimPick) and line of sight.
  function ENT:Sense(ply, dist)
    if not IsValid(ply) or not dist then return {} end
    local B = SpikeGmod.MonkeyBrain
    local me, p = self:GetPos(), ply:GetPos()
    local vel = ply:GetVelocity()
    local kind = ply.GetNWString and ply:GetNWString("SpikeSwingKind", "") or ""
    local swingSeq = ply.GetNWString and ply:GetNWString("SpikeSwingSeq", "") or ""
    -- vanilla movement on (spike_move 1): the core's gait (walk / jog / run, jump, fall) is the anim he plays, so it
    -- picks the noise class (walk 3, jog 2, run 1: GAME DATA); spike_move 0: guessed from the speed as before
    local mvst = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
    local anim = ply.SpikeRCCar and "idle" or SpikeGmod.AnimPick.pick({   -- helper/rccar: the car = posture 1 (idle)
      speed = vel:Length2D(), onGround = ply:OnGround(), jumpTime = 1, stillTime = 0,
      swingSeq = swingSeq, swing = (swingSeq == "" and kind ~= "") and kind or nil,
      swingTime = CurTime() - (ply.GetNWFloat and ply:GetNWFloat("SpikeSwingStart", CurTime()) or CurTime()),
      waterLevel = ply:WaterLevel(), crouching = ply:Crouching(), gait = mvst and mvst.anim,
    })
    local tr
    if self.AIOn() then
      -- [helper/monkeyai] walls AND solid props block the view; traced at most every LOS_EVERY s per monkey (staggered)
      local AIc = SpikeGmod.MonkeyAI
      local now = CurTime()
      if not self.losCache or now >= (self.losNext or 0) or self.losCache.ply ~= ply then
        local t = util.TraceLine({start = me + Vector(0, 0, EYE_Z), endpos = p + Vector(0, 0, EYE_Z),
                                  filter = {self, ply}, mask = MASK_SOLID})
        self.losCache = {ply = ply, hit = t.Hit}
        self.losNext = now + AIc.LOS_EVERY
      end
      tr = {Hit = self.losCache.hit}
    else
      tr = util.TraceLine({start = me + Vector(0, 0, EYE_Z), endpos = p + Vector(0, 0, EYE_Z),
                           mask = MASK_SOLID_BRUSHONLY})
    end
    -- for the attacks: positions (feet), Spike's velocity per game tick, and his invulnerability (pickers A / B
    -- return at once while Spike +0xEA != 0: vanilla 5 HP health's 60-tick window, spikegmod/health.lua)
    local inv = false
    local H, HC = SpikeGmod.Health, SpikeGmod.HealthCore
    if H and H.Managed and H.Managed(ply) and H.State and HC then inv = HC.invulnerable(H.State(ply), CurTime()) end
    local v = vel * (1 / 30)
    return {nearestDist = dist, angle = B.bearing(me.x, me.y, self:GetAngles().y, p.x, p.y),
            noise = B.noise_class(anim), noiseAnim = anim, los = not tr.Hit,
            mon = {x = me.x, y = me.y, z = me.z}, spike = {x = p.x, y = p.y, z = p.z}, spikeVel = {x = v.x, y = v.y, z = v.z},
            spikeInvulnerable = inv}
  end

  -- Nav areas whose centre is roughly `len` away (segment end candidates), as {x,y,z} tables.
  function ENT:NavCandidates(len)
    if not (navmesh and navmesh.Find and navmesh.IsLoaded and navmesh.IsLoaded()) then return nil end
    local me = self:GetPos()
    local out = {}
    for _, a in ipairs(navmesh.Find(me, len * 1.5, 64, 64) or {}) do
      local c = a:GetCenter()
      local d = c:Distance(me)
      if d >= len * 0.5 then out[#out + 1] = {x = c.x, y = c.y, z = c.z} end
    end
    return out
  end

  -- New flee segment (brain.fleeSeg) = a node: the vanilla chooser (Flee.pick_flee, EXE 0x80038A9C) over nav areas
  -- about a segment away, skipping the one it came from; no navmesh / no candidate: straight away from Spike (the
  -- c = -1 direction), aimed once here. Then the facing turn is planned (flee rate).
  function ENT:NewFleeTarget(ply, len)
    self.fleeGoal = nil
    if not IsValid(ply) then return end
    local me, th = self:GetPos(), ply:GetPos()
    local prev = self.lastNode
    self.lastNode = {x = me.x, y = me.y}
    -- [helper/monkeydive] NOT VANILLA: deep water about a segment away, not toward Spike, may be the escape (SW.pick_water)
    self.diveEdge = nil
    local SW = SpikeGmod.MonkeySwim
    if not self.swimming and math.random() < SW.DIVE_SEEK_FLEE then   -- roll first: the scan costs traces
      local w = SW.pick_water(self:WaterCandidates(len), {x = me.x, y = me.y}, {x = th.x, y = th.y}, math.random, 1)
      if w then
        self.fleeGoal = Vector(w.x, w.y, w.z)
        self.diveEdge = {pos = w.edge, dir = w.dir, goal = self.fleeGoal}
        self:PlanTurn(self.fleeGoal, "flee")
        return
      end
    end
    local cands = self:NavCandidates(len)
    if cands then
      -- [helper/monkeys3] a node's worth of neighbours (Flee.node_degree / sample_neighbours, CHOICE on GAME DATA)
      local F = SpikeGmod.Flee
      if F.sample_neighbours then cands = F.sample_neighbours(cands, F.node_degree(math.random()), math.random) end
      local c = SpikeGmod.Flee.pick_flee({x = me.x, y = me.y, z = me.z}, {x = th.x, y = th.y, z = th.z}, cands,
                                         math.random, prev, PREV_R)
      if c then self.fleeGoal = Vector(c.x, c.y, c.z) end
    end
    if not self.fleeGoal then
      local t = SpikeGmod.Flee.flee_target({x = me.x, y = me.y, z = me.z}, {x = th.x, y = th.y, z = th.z},
                                           math.max(len, MIN_TARGET))
      self.fleeGoal = Vector(t.x, t.y, t.z)
    end
    self:PlanTurn(self.fleeGoal, "flee")
  end

  function ENT:FleeFrom(ply)
    local me, th = self:GetPos(), ply:GetPos()
    if self.fleeGoal and me:Distance2D(self.fleeGoal) > MIN_TARGET then
      self:MoveToward(self.fleeGoal)
      return
    end
    -- arrived before the brain's segment ran out: keep going straight away (re-aimed)
    self.fleeGoal = nil
    local dist = math.max(self.brain.segLeft or MIN_TARGET, MIN_TARGET)
    local t = SpikeGmod.Flee.flee_target({x = me.x, y = me.y, z = me.z}, {x = th.x, y = th.y, z = th.z}, dist)
    self:MoveToward(Vector(t.x, t.y, t.z))
  end

  -- New calm walk segment (brain.walkSeg). [helper/monkeys3] EXE 0x8003D9D4 -> 0x8003B074(1, 0): at every node the calm
  -- walk runs the same chooser as the flee; with no node scores (GMod) that is the forced fallback 0x80038A9C over the
  -- node's few neighbours, measured against Spike (0x8003AC54): a node's worth of nav areas about a segment away
  -- (Flee.sample_neighbours, CHOICE), minus the one it came from, then Flee.pick_flee. No Spike: one at random. No
  -- navmesh: a random heading (CHOICE). (Before: any nav area at random.)
  function ENT:NewWalkTarget(len, ply)
    local me = self:GetPos()
    -- [helper/monkeydive] NOT VANILLA: a calm monkey near deep water may go for a swim (SW.pick_water)
    self.diveEdge = nil
    local SW = SpikeGmod.MonkeySwim
    if not self.swimming and math.random() < SW.DIVE_SEEK_WALK then
      local w = SW.pick_water(self:WaterCandidates(len), {x = me.x, y = me.y}, nil, math.random, 1)
      if w then
        self.walkGoal = Vector(w.x, w.y, w.z)
        self.diveEdge = {pos = w.edge, dir = w.dir, goal = self.walkGoal}
        self:PlanTurn(self.walkGoal, "walk")
        return
      end
    end
    local cands = self:NavCandidates(len)
    if cands and #cands > 0 then
      local F = SpikeGmod.Flee
      local prev = self.lastNode
      self.lastNode = {x = me.x, y = me.y}
      local c
      if IsValid(ply) and F.sample_neighbours then
        local th = ply:GetPos()
        c = F.pick_flee({x = me.x, y = me.y, z = me.z}, {x = th.x, y = th.y, z = th.z},
                        F.sample_neighbours(cands, F.node_degree(math.random()), math.random), math.random, prev, PREV_R)
      end
      c = c or cands[math.random(#cands)]
      self.walkGoal = Vector(c.x, c.y, c.z)
      self:PlanTurn(self.walkGoal, "walk")
      return
    end
    local t = SpikeGmod.Flee.wander_target({x = me.x, y = me.y, z = me.z}, len, math.random)
    local goal = Vector(t.x, t.y, t.z)
    local tr = util.TraceHull({start = me + Vector(0, 0, 8), endpos = goal + Vector(0, 0, 8), mins = BOUNDS_MIN,
                               maxs = BOUNDS_MAX - Vector(0, 0, 8), filter = self, mask = MASK_NPCSOLID})
    self.walkGoal = tr.Hit and (me + (goal - me) * math.max(tr.Fraction - 0.05, 0)) or goal
    self:PlanTurn(self.walkGoal, "walk")
  end

  -- [helper/monkeyai] Search: walk to brain.lastKnown (navmesh path in MoveToward when there is one); arriving tells
  -- the brain (brain.searchArrived), which then plays the looks.
  function ENT:SearchOn()
    local b = self.brain
    local k = b.lastKnown
    if not k then coroutine.wait(0.1) return end
    local goal = Vector(k.x, k.y, k.z)
    if b.searchSeg then b.searchSeg = nil; self:PlanTurn(goal, "walk") end
    if self:GetPos():Distance2D(goal) <= SpikeGmod.MonkeyAI.SEARCH_ARRIVE then
      b.searchArrived = true
      coroutine.wait(0.1)
    else
      self:MoveToward(goal)
    end
  end

  function ENT:WalkOn()
    if self.walkGoal and self:GetPos():Distance2D(self.walkGoal) > 8 then
      self:MoveToward(self.walkGoal)
    else
      coroutine.wait(0.1)   -- arrived early (wall or short segment): stand until the brain's segment time ends
    end
  end

  -- One attack event from the brain (MonkeyBrain.take_events): a shot, a tantrum blast, a drop or a sound.
  function ENT:OnAttackEvent(e, ply)
    local A = SpikeGmod.MonkeyAttack
    local me = self:GetPos()
    if e.kind == "shot" then
      SpikeGmod.SpawnMonkeyShot(e.shot, e.origin, e.vel, self, ply)
    elseif e.kind == "drop" then
      local mon = {x = me.x, y = me.y, z = me.z}
      local o, v
      if e.drop == "bomb" then
        local t = IsValid(ply) and ply:GetPos() or me + self:GetForward() * 100
        o, v = A.bomb_drop(mon, {x = t.x, y = t.y, z = t.z})
      else
        o, v = A.banana_drop(mon)
      end
      SpikeGmod.SpawnMonkeyShot(e.drop, o, v, self, ply)
      SpikeGmod.MonkeySound(self, me, "monkey_flee_cry")         -- 73 with the drop (EXE 0x8003429C)
    elseif e.kind == "pulse" then
      -- tantrum blast (kinds 3 / 4): a one-tick body of 200 PSX round the monkey
      for _, p in ipairs(player.GetAll()) do
        local pt = SpikeGmod.HitTarget and SpikeGmod.HitTarget(p) or {x = p:GetPos().x, y = p:GetPos().y, z = p:GetPos().z}
        if p:Alive() and A.pulse_hits({x = me.x, y = me.y, z = me.z}, pt) then   -- helper/hitshape: flat, 64 up
          if e.hit then
            SpikeGmod.MonkeyHurt(p, self, self, "pulse", me)
            local pv = A.push_velocity({x = me.x, y = me.y, z = me.z}, p:GetPos())
            p:SetVelocity(Vector(pv.x, pv.y, pv.z) * 30)            -- u / tick -> u / s
          else
            SpikeGmod.MonkeyBump(p, self)
          end
        end
      end
      -- helper/rcblast: both tantrum blasts are kind-6 bodies (0x80059A54: 64 PSX above the monkey, r 200): an RC car
      -- in one blows up (EXE 0x80078088), the bump (kind 3, no damage) too
      if SpikeGmod.RCCarAttack then
        SpikeGmod.RCCarAttack(self, {x = me.x, y = me.y, z = me.z + A.PULSE_UP, r = A.PULSE_RADIUS}, "tantrum")
      end
    elseif e.kind == "sound" then
      if (e.delay or 0) <= 0 then SpikeGmod.MonkeySound(self, self:GetPos(), e.name)
      else
        timer.Simple(e.delay / 30, function()
          if IsValid(self) then SpikeGmod.MonkeySound(self, self:GetPos(), e.name) end
        end)
      end
    end
  end

  -- spike_monkey_debug: what the brain sees, for the on-screen readout (scenario.lua draws it).
  function ENT:PublishDebug(see)
    local B, b = SpikeGmod.MonkeyBrain, self.brain
    local range = B.notice_range(see.noise or B.NOISE_DEFAULT, b.profile)
    self:SetNWString("SpikeDbg", string.format("%s %s | %s | %s noise %s -> notice %d u | bearing %s | los %s",
      b.state, self.curSeq or "?", (b.alerted and "ALERTED" or "calm") .. " light " .. self:GetLight(), b.profileName, tostring(see.noiseAnim or "-"),
      range, see.angle and string.format("%.0f", see.angle) or "-", tostring(see.los)))
    -- [helper/monkeyai] the last known spot for the debug view (spikegmod/monkey_ai_sv.lua draws it)
    local k = b.lastKnown
    self:SetNWVector("SpikeAILast", k and Vector(k.x, k.y, k.z) or Vector(0, 0, -32768))
  end

  -- [helper/monkeyface] Robust behaviour (user 2026-12-10: every plain monkey frozen "running in place", its
  -- BehaveThread gone after a script error, its loco NULL). One brain/move step runs under xpcall (LuaJIT yields
  -- across it): an error is logged (SpikeGmod.Log, once per 5 s per monkey) and the monkey goes on next step; a dead or
  -- missing thread is restarted by ENT:BehaveUpdate; a NULL loco is never needed to move (ENT:SafeLoco, ENT:StepBody).
  function ENT:RunBehaviour()
    self.behaveLast = CurTime()
    while true do
      local ok, err = xpcall(self.BehaveTick, debug and debug.traceback or tostring, self)
      if not ok then
        self:BehaveError(err)
        coroutine.wait(STEP)
      end
    end
  end
  function ENT:BehaveError(err)
    local now = CurTime()
    self.behaveErrors = (self.behaveErrors or 0) + 1
    if not self.behaveErrT or now - self.behaveErrT > 5 then
      self.behaveErrT = now
      SpikeGmod.Log("monkey " .. tostring(self) .. " behaviour error #" .. self.behaveErrors .. " (recovering): "
                    .. tostring(err))
    end
    self.jump, self.turn, self.stepT, self.faceT = nil, nil, nil, nil   -- start the move state afresh
  end
  -- base_nextbot's BehaveUpdate drops the thread for good on an error (ErrorNoHalt, BehaveThread = nil): restart it.
  function ENT:BehaveUpdate(interval)
    local th = self.BehaveThread
    if not th or coroutine.status(th) == "dead" then
      self.BehaveThread = nil
      local now = CurTime()
      if self:GetCaught() or (self.behaveRestartT and now < self.behaveRestartT) then return end
      self.behaveRestartT = now + 1
      if self.behaveStarted then SpikeGmod.Log("monkey " .. tostring(self) .. ": behaviour thread restarted") end
      self.behaveStarted = true
      th = coroutine.create(function() self:RunBehaviour() end)
      self.BehaveThread = th
    end
    local ok, msg = coroutine.resume(th)
    if not ok then
      self.BehaveThread = nil
      SpikeGmod.Log("monkey " .. tostring(self) .. " behaviour thread died: " .. tostring(msg))
    end
  end
  -- Lua autorefresh of this file (a new build copied in while the game runs) can leave old monkeys with stale state.
  function ENT:OnReloaded()
    self.stepT, self.faceT = nil, nil
    if not self:SafeLoco() then SpikeGmod.Log("monkey " .. tostring(self) .. ": loco is NULL after a reload") end
  end
  -- The NextBot loco when it can be used, else nil (a NULL CLuaLocomotion errors on any call).
  function ENT:SafeLoco()
    local l = self.loco
    if l == nil then return nil end
    local ok = pcall(function() return l:GetVelocity() end)
    return ok and l or nil
  end
  function ENT:BehaveTick()
    do
      local last = self.behaveLast or CurTime()
      local moved = false
      if IsValid(self) and self.brain and not self:GetCaught() then
        local now = CurTime()
        local dt = SpikeGmod.Flee.clamp_dt(now - last, 0.5)
        last = now
        self.behaveLast = now
        local ply, dist = self:NearestPlayer()
        local ev = {caught = false}      -- club hits reach the brain through MonkeyBrain.hit (ENT:Hit)
        self.pendingStun = false
        local cv = GetConVar("spike_monkey_burst")
        self.brain.bursts = (cv ~= nil) and cv:GetBool()   -- default 0 = vanilla (user decision 2026-12-09)
        local see = self:Sense(ply, dist)
        -- [helper/monkeyai] the improved inputs: on / off, the noise heard since the last step
        self.brain.ai = self.AIOn()
        if self.brain.ai and self.heardPending then
          local h = self.heardPending
          local me = self:GetPos()
          h.angle = SpikeGmod.MonkeyBrain.bearing(me.x, me.y, self:GetAngles().y, h.pos.x, h.pos.y)
          see.heard = h
        end
        self.heardPending = nil
        local cvA = GetConVar("spike_monkey_attacks")
        self.brain.fight = cvA == nil or cvA:GetBool()
        self.brain.aggr = self.Aggression()   -- [helper/aggression] 1 = vanilla
        -- [helper/monkeyface] the segment clocks run at the body's speed (turning slowdown, EXE 0x8003C068)
        self.brain.moveScale = SpikeGmod.MonkeyBrain.turn_speed_factor(self.turn, self.brain.alerted)
          * self.SpeedMult()   -- spike_monkey_speed: segments stay distances at any speed
        self.brain.swimming = self.swimming or false   -- [helper/monkeyswim]
        local seq, mode = SpikeGmod.MonkeyBrain.step(self.brain, dt, see, ev)
        if self.swimming then seq = SpikeGmod.MonkeySwim.seq(seq, mode, self.brain.state) end   -- [helper/monkeyswim]
        self:SetSeq(seq)
        -- [helper/monkeyai] warning: one screech per alert (the vanilla alert voice), heard by the monkeys around
        if self.brain.ai and SpikeGmod.MonkeyAI.warn_step(self.aiWarn, self.brain.alerted, CurTime(), self.brain.byScreech) then
          hook.Run("SpikeMonkeyAlerted", self)
          if SpikeGmod.MonkeyNoise then SpikeGmod.MonkeyNoise(self:GetPos(), "screech", self) end
        end
        if not self.brain.alerted then self.brain.byScreech = nil end
        -- gun attacks hold one aim pose of anim_27 (EXE 0x80034034 picks the frame); the others play their anim
        local aimed = mode == "attack" and SpikeGmod.MonkeyAttack.GROUPS[self.brain.atkG].aimed
        if aimed then self:SetPlaybackRate(0); self:SetCycle(self.brain.atkCycle or 0)
        elseif mode == "attack" then
          -- [helper/monkeyface] every attack anim follows the attack's game frame (MonkeyAttack.attack_cycle): the
          -- tantrum / throw replay from frame 0 instead of holding their last frame; 30 fps in between (1 frame a tick)
          self:SetPlaybackRate(1); self:SetCycle(self.brain.atkCycle or 0)
        else   -- spike_monkey_speed: walk/flee anims play faster with the body (1 = vanilla)
          local rate = (mode == "flee" or mode == "walk" or mode == "search") and self.SpeedMult() or 1
          if self.swimming and self.curSeq == SpikeGmod.MonkeySwim.SEQ then rate = SpikeGmod.MonkeySwim.rate(mode, self.SpeedMult()) end  -- [helper/monkeyswim]
          if mode ~= "hop" and self:GetPlaybackRate() ~= rate then self:SetPlaybackRate(rate) end
        end
        if mode ~= "hop" and self:GetNWInt("SpikeHopF", -1) ~= -1 then self:SetNWInt("SpikeHopF", -1) end   -- helper/smooth
        for _, e in ipairs(SpikeGmod.MonkeyBrain.take_events(self.brain)) do self:OnAttackEvent(e, ply) end
        local B = SpikeGmod.MonkeyBrain
        local light = B.light(self.brain)
        if light ~= self:GetLight() then self:SetLight(light); self:ApplyColours() end
        local wide = SpikeGmod.MonkeyLamp.state_wide(self.brain.state, self.brain.phase)   -- [helper/monkeylamp]
        if wide ~= self:GetLampWide() then self:SetLampWide(wide) end
        if self.brain.walkSeg then self:NewWalkTarget(self.brain.walkSeg, ply); self.brain.walkSeg = nil end
        if self.brain.fleeSeg then self:NewFleeTarget(ply, self.brain.fleeSeg); self.brain.fleeSeg = nil end
        if self.brain.hopSeg then self:StartHop(self.brain.hopSeg, ply); self.brain.hopSeg = nil end
        if self.jump and mode ~= "hop" and mode ~= "leap" then           -- flight over: stand on the ground
          if self.jump.t0 and not self.jump.landed then self:LandAt() end   -- [helper/monkeydive]
          self.jump = nil
        end
        -- [helper/monkeys3] the alert (EXE 0x80040170): dust at its start, and on its second tick the monkey turns to face
        -- Spike at once (facing straight at him; the planned turn is dropped)
        if self.brain.state == "alert" and self.lastBrainState ~= "alert" then self:DustOnce() end
        self.lastBrainState = self.brain.state
        if self.brain.faceThreat then
          self.brain.faceThreat = nil
          if IsValid(ply) then
            local d = ply:GetPos() - self:GetPos()
            if d:Length2D() > 1 then
              self.faceYaw, self.turn = math.deg(math.atan2(d.y, d.x)), nil
              self:SetAngles(Angle(0, self.faceYaw, 0))
            end
          end
        end
        -- /helper/monkeys3
        if self.brain.alertVoice then           -- the tantrum's pickA voice (g7, EXE 0x80037348)
          self.brain.alertVoice = nil
          hook.Run("SpikeMonkeyAlerted", self)  -- sound_events.lua plays the alert voice (pickA)
        end
        if SpikeGmod.MonkeyDebugOn and SpikeGmod.MonkeyDebugOn() then self:PublishDebug(see) end
        if (mode == "hop" or mode == "leap") and self.jump then
          self:Airborne()
          moved = true
        elseif mode == "flee" and ply then
          self.baseSpeed = B.flee_speed(dist, self.brain.profile)
          self:FleeFrom(ply)
          moved = true
        elseif mode == "walk" then
          self.baseSpeed = B.walk_speed(self.brain.profile)
          self:WalkOn()
          moved = true
        elseif mode == "search" then                   -- [helper/monkeyai] to the last known spot, calm walk speed
          self.baseSpeed = B.walk_speed(self.brain.profile)
          self:SearchOn()
          moved = true
        elseif mode == "look" and ply then
          self:LookAt(ply)
          moved = true
        elseif mode == "attack" and ply then
          self:AttackTurn(ply)  -- vanilla turn toward Spike per attack state (EXE 0x8003CC3C, helper/monkeys2)
          moved = true
        end
      end
      if not moved then
        if IsValid(self) and self.brain and not self:GetCaught() and not self.jump then self:SwimHere(); self:SwimRipples() end  -- [helper/monkeyswim]
        coroutine.wait(STEP)
      end
    end
  end
  -- [helper/monkeyface] (end)
end

if SERVER then
  -- A monkey hit on a player (vanilla Damage(1), core/monkey_attack.lua "hits in GMod"): GMod damage of
  -- MonkeyAttack.DAMAGE (10 = strength-1 bucket of sound_logic.HIT_STRENGTH_DMG; health.lua turns it into Damage(1)),
  -- type per kind. A Spike player hears the vanilla knockback sounds (95 + 137) instead of a strength sound.
  function SpikeGmod.MonkeyHurt(ply, monkey, inflictor, kind, from)
    local A = SpikeGmod.MonkeyAttack
    if IsValid(ply) and ply.SpikeRCCar then ply:EnemyHit() return end   -- helper/rccar: the car blows up (0x80099978)
    if not IsValid(ply) or not ply:Alive() then return end
    local dmg = DamageInfo()
    dmg:SetDamage(A.DAMAGE)
    dmg:SetDamageType(_G[A.DMG_TYPE[kind] or "DMG_CLUB"] or DMG_CLUB)
    dmg:SetAttacker(IsValid(monkey) and monkey or game.GetWorld())
    dmg:SetInflictor(IsValid(inflictor) and inflictor or game.GetWorld())
    dmg:SetDamagePosition(from)
    dmg:SetDamageForce(Vector(0, 0, 0))
    ply.SpikeHitSounds = A.HIT_SOUNDS
    ply:TakeDamageInfo(dmg)
    ply.SpikeHitSounds = nil
  end
  -- Banana peel (body 0x600): Spike trips (anim 47 + sound 74), no damage. The trip anim is the movement code's: hook
  -- SpikeTripped; here the player only loses his speed (CHOICE).
  function SpikeGmod.MonkeyTrip(ply, peel)
    if not IsValid(ply) or ply.SpikeRCCar then return end   -- the car does not trip (its trip body: spike_attack_shot)
    ply:SetVelocity(-ply:GetVelocity() * 0.8)
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(ply, ply:GetPos(), SpikeGmod.MonkeyAttack.TRIP_SOUNDS, ply) end
    hook.Run("SpikeTripped", ply, peel)
  end
  -- Tantrum bump (kind 3): Damage(0) and a zero-speed knock (anim 27 + 91 + voice 136). CHOICE: no GMod damage (our
  -- health turns any damage into Damage(1)); hook SpikeBumped for the anim.
  function SpikeGmod.MonkeyBump(ply, monkey)
    if IsValid(ply) and ply.SpikeRCCar then ply:GadgetHit(monkey, "tantrum") return end   -- helper/rcblast: blows up
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(ply, ply:GetPos(), SpikeGmod.MonkeyAttack.BUMP_SOUNDS, ply) end
    hook.Run("SpikeBumped", ply, monkey)
  end
  -- A monkey attack sound, 3D at pos (CHOICE: vanilla plays some of them 2D; one Spike there, many players here).
  function SpikeGmod.MonkeySound(ent, pos, name)
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(ent, pos, {name}) end
  end
end

if CLIENT then
  -- Held items (EXE 0x8003A214): every enabled group with an item draws it on its bone all the time (machine gun /
  -- blaster in the hand, missile pack on the back). Items are bone-space models (builder/monkeyattack.py), placed at
  -- the bone's matrix with no offset.
  local props = {}
  local function prop(path)
    local p = props[path]
    if p == nil then
      p = file.Exists(path, "GAME") and ClientsideModel(path) or false
      if p then p:SetNoDraw(true) end
      props[path] = p
    end
    return p
  end
  function ENT:DrawHeld()
    local A, B = SpikeGmod.MonkeyAttack, SpikeGmod.MonkeyBrain
    local prof = B.PROFILES[self:GetNWString("SpikeProfile", "")]
    if not prof or not prof.groups then return end
    self.heldList = self.heldList or A.held_items(prof.groups)
    for _, name in ipairs(self.heldList) do
      local spec = A.HELD[name]
      local bone = self:LookupBone(spec.bone)
      local m = bone and self:GetBoneMatrix(bone)
      local p = m and prop(A.MODELS[name])
      if p and IsValid(p) then
        p:SetPos(m:GetTranslation()); p:SetAngles(m:GetAngles()); p:SetupBones(); p:DrawModel()
      end
    end
  end
end

-- Monkeys are stunned and caught, never killed (no death ragdoll in the model).
hook.Add("EntityTakeDamage", "spikegmod_monkey_nodmg", function(ent)
  if IsValid(ent) and ent.SpikeMonkey == true then return true end
end)

if CLIENT then
  -- [helper/monkeylamp] Helmet lamp flare (vanilla, core/monkey_lamp.lua; research/NOTES.md "Monkey helmet lamp"):
  -- every 30 Hz tick 2 flares (or 8 in a line sweeping round, while calm idle / looking / attacking / stunned and the
  -- 10 ticks after a colour change, near the camera's height), fresh random size and colour per tick. Placed in
  -- ENT:Draw (the bones are current there) at the lamp top (bone 5 local (0, 0, -25) u) + 1.5 u down, drawn for all
  -- monkeys at once in the translucent pass (GadgetDraw.Later): additive camera-facing quads, unlit, no shadow.
  local LAMP = SpikeGmod.MonkeyLamp
  local LAMP_OFFSET = Vector(LAMP.LAMP_LOCAL[1], LAMP.LAMP_LOCAL[2], LAMP.LAMP_LOCAL[3])
  local ANG0 = Angle(0, 0, 0)
  local lampMats = {}
  local function lampMat(name)
    local m = lampMats[name]
    if m == nil then
      m = Material("spikegmod/fx/monkey_lamp_" .. name)
      if not m or m:IsError() then m = Material("sprites/light_glow02_add") end   -- a build without the textures
      lampMats[name] = m
    end
    return m
  end
  local lampList, lampN = {}, 0
  local lampCol = Color(0, 0, 0, 255)
  local function drawLampOf(ent, tick, eye, eyeZ, glow, ring)
    local pos = ent.lampPos
    if (pos - eye):LengthSqr() > LAMP.MAX_DEPTH * LAMP.MAX_DEPTH then return end   -- EXE: depth 1 .. 0xFFF
    if ent.lampTick ~= tick then        -- one roll a tick (vanilla redraws it at 30 Hz)
      ent.lampTick = tick
      ent.lampSt = ent.lampSt or {}
      local light = ent:GetLight() or 0
      local flash = LAMP.flash(ent.lampSt, light, tick)   -- EXE +0x150: 10 wide ticks after a colour change
      local wide = flash or ent:GetLampWide()
      local n = LAMP.count(wide, pos.z - eyeZ)
      local x1, x2 = LAMP.seed(ent:EntIndex(), tick)
      ent.lampFl = LAMP.flares(light, n, x1, x2)
      ent.lampCos, ent.lampSin = LAMP.dir(tick)
    end
    local fl, cx, sy = ent.lampFl, ent.lampCos, ent.lampSin
    local cur
    for i = 1, #fl do
      local f = fl[i]
      local m = f.ring and ring or glow
      if m ~= cur then render.SetMaterial(m); cur = m end
      lampCol.r, lampCol.g, lampCol.b = math.min(255, f.r * 2), math.min(255, f.g * 2), math.min(255, f.b * 2)
      local p = f.off ~= 0 and (pos + Vector(cx * f.off, sy * f.off, 0)) or pos
      render.DrawSprite(p, f.w, f.h, lampCol)
    end
    return cur
  end
  local function drawLamps()
    local list, n = lampList, lampN
    lampList, lampN = {}, 0
    local tick = math.floor(CurTime() * 30)
    local eye = EyePos()
    local glow, ring = lampMat("glow"), lampMat("ring")
    for i = 1, n do
      local ent = list[i]
      if IsValid(ent) then
        ent.lampQueued = false
        drawLampOf(ent, tick, eye, eye.z, glow, ring)
      end
    end
  end
  local function queueLamp(ent)
    if ent.lampQueued or ent:GetCaught() then return end
    local m = ent:GetBoneMatrix(LAMP.LAMP_BONE)
    if not m then return end
    local pos = LocalToWorld(LAMP_OFFSET, ANG0, m:GetTranslation(), m:GetAngles())
    pos.z = pos.z + LAMP.DROP
    ent.lampPos = pos
    local GD = SpikeGmod.GadgetDraw
    if not (GD and GD.Later) then return end
    ent.lampQueued = true
    lampN = lampN + 1
    lampList[lampN] = ent
    if lampN == 1 then GD.Later(drawLamps) end
  end
  -- helper/smooth (begin): the facing turns once a 30 Hz tick and the hop holds one frame a tick (server); drawn
  -- blended between ticks (spikegmod/smooth_draw.lua). Render angles / cycle only; bones redone for this draw.
  local function smoothMonkey(self)
    local SD = SpikeGmod.SmoothDraw
    if not (SD and SD.ApplyEntity) then return end
    SD.ApplyEntity(self, SD.MONKEY)
    local B = SpikeGmod.MonkeyBrain
    local c = B and SD.MonkeyHopCycle(self, B.HOP_FRAMES)
    if c then self:SetCycle(c); self:InvalidateBoneCache() end
  end
  function ENT:Draw() smoothMonkey(self); self:DrawModel(); self:DrawHeld(); queueLamp(self) end
  -- helper/smooth (end)
end
