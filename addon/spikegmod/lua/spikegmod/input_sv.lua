-- Server: vanilla gadget use for Spike players. Runs core/swing.lua once per 30 Hz game tick for every Spike
-- holding the Stun Club or Monkey Net, from the gesture state each client sends (spikegmod/input.lua) or from
-- samples injected on the server (test bridge, bots). Sets the networked swing state the animation, camera and
-- movement code read, turns Spike (the facing the camera reads), and runs the hit tests on the vanilla hit ticks.
-- Docs: docs/input.md. Non-Spike players, and everyone with spike_gesture 0, keep the old attack-button swing
-- (weapons/spike_*.lua -> Catch.StartSwing).
local Gesture = SpikeGmod.Gesture
local Swing = SpikeGmod.Swing
local Ctl = SpikeGmod.CamCtl
local IN = {}
SpikeGmod.InputSV = IN

util.AddNetworkString("spikegmod_gesture")

IN.STALE = 0.5        -- GUESS: seconds without a client message before a held stick counts as released
IN.MAX_MSGS = 90      -- GUESS: messages per second accepted from one client (it sends at most 30)
IN.LOG_MAX = 400      -- ticks of history kept per player for tests (Debug)

local recs = setmetatable({}, {__mode = "k"})
local function rec(ply)
  local r = recs[ply]
  if not r then
    r = {seq = nil, held = false, spin = 0, pushAim = nil, look = nil, netTime = 0, push = false, msgs = 0, msgSec = 0,
         facing = nil, sw = nil, done = {}, log = {}, tick = 0}
    recs[ply] = r
  end
  return r
end

local GADGET = {spike_club = "club", spike_net = "net", spike_slingback = "sling", spike_radar = "radar",
                spike_hoop = "hoop",   -- helper/hoop
                spike_punch = "punch", -- helper/punch
                spike_flyer = "flyer", -- helper/flyer
                spike_rccar = "rccar"} -- helper/rccar
local function gadgetKind(ply)
  local w = ply:GetActiveWeapon()
  return IsValid(w) and GADGET[w:GetClass()] or nil
end

-- ------------------------------------------------------------------ client messages
-- u8 push counter (one per push the client's engine saw), u8 flags (1 held, 2 spin clockwise, 4 spin
-- counter-clockwise), float push aim and float look (world yaws in degrees: camera yaw + stick angle on the client,
-- at the last push and now; look = toward the camera while the stick is centred).
net.Receive("spikegmod_gesture", function(_, ply)
  if not IsValid(ply) then return end
  local r = rec(ply)
  local now = RealTime()
  if math.floor(now) ~= r.msgSec then r.msgSec, r.msgs = math.floor(now), 0 end
  r.msgs = r.msgs + 1
  if r.msgs > IN.MAX_MSGS then return end
  local seq = net.ReadUInt(8)
  local flags = net.ReadUInt(8)
  local function yaw(v) if v ~= v or v == math.huge or v == -math.huge then return nil end return Swing.norm(v) end
  local pushAim, look = yaw(net.ReadFloat()), yaw(net.ReadFloat())
  if seq ~= (r.seq or 0) then r.push = true; r.pushAim = pushAim; r.flick = bit.band(flags, 32) ~= 0 end  -- the client's counter starts at 0; helper/punch: flick
  r.seq = seq
  r.held = bit.band(flags, 1) ~= 0
  if bit.band(flags, 8) ~= 0 then r.backPush = true end     -- slingback crouch row: a push against the facing
  if not r.inj then r.target = bit.band(flags, 16) ~= 0 end  -- slingback L2 targeting (camera.lua M.Targeting)
  r.spin = bit.band(flags, 2) ~= 0 and 1 or (bit.band(flags, 4) ~= 0 and -1 or 0)
  r.look = look or r.look
  -- helper/hoop: |spin sum| (pad +0x1B4) and the stick strength m (+0x182), appended (older clients: 0)
  r.sum, r.m = net.ReadUInt(8) or 0, net.ReadUInt(8) or 0
  r.act = net.ReadUInt(16) or 0      -- helper/flyer: right-stick activity (pad +0x1BC, core/gesture.lua activity)
  r.netTime = CurTime()
end)

-- ------------------------------------------------------------------ injection (test bridge / bots)
-- samples: list of {x, y} raw right-stick samples (1/60 s each, y up), played 2 per tick through a server-side copy
-- of the gesture engine. camYaw: the camera yaw the stick is relative to (default: the player's eye yaw at each
-- sample, which for a bot is where it looks).
function IN.Inject(ply, samples, camYaw)
  if not IsValid(ply) then return false end
  local r = rec(ply)
  -- queue[head..tail]: played samples are set to nil, so the queue keeps an explicit tail (Lua's # of a table with
  -- leading holes may read 0: it dropped every sample after the first idle tick, tb_run6 "push during the recovery")
  r.inj = r.inj or {g = Gesture.new(), queue = {}, head = 1, tail = 0}
  r.inj.camYaw = camYaw
  local j = r.inj
  for _, s in ipairs(samples) do j.tail = j.tail + 1; j.queue[j.tail] = {s[1], s[2]} end
  return j.tail - j.head + 1
end

-- deg: stick angle (0 = right, 90 = up = away from the camera); hold: samples at the rim.
function IN.InjectFlick(ply, deg, hold, camYaw)
  return IN.Inject(ply, Gesture.flickSamples(deg or 90, hold or 4, 1, 2), camYaw)
end

-- period: samples per turn (12 = 0.20 s); n samples; dir 1 = clockwise.
function IN.InjectCircle(ply, period, n, dir, camYaw)
  return IN.Inject(ply, Gesture.circleSamples(period or 12, n or 60, dir or 1, 90, 2), camYaw)
end

local function injTick(ply, r)
  local j = r.inj
  for _ = 1, 2 do
    local s
    if j.head <= j.tail then s = j.queue[j.head]; j.queue[j.head] = nil; j.head = j.head + 1 else s = {0, 0} end
    local st, push = Gesture.sample(j.g, s[1], s[2])
    local cam = j.camYaw or ply:EyeAngles().y
    r.look = j.g.m > 0 and Gesture.aimYaw(cam, s[1], s[2]) or Swing.norm(cam + 180)
    if push then r.push, r.pushAim = true, r.look end
    if push then r.flick = push == "flick" end                       -- helper/punch
    if push and r.facing and Gesture.isBackPush(r.look, r.facing) then r.backPush = true end
    r.held, r.spin = Gesture.isHeld(st), Gesture.spinDir(st)
    r.sum, r.m = math.min(math.abs(j.g.sum or 0), 255), j.g.m or 0   -- helper/hoop
    r.act = math.min(Gesture.activity(j.g), 65535)                   -- helper/flyer
  end
  if j.head > j.tail and j.g.state == Gesture.IDLE then r.inj = nil end
end

-- ------------------------------------------------------------------ the tick
local function setNW(ply, sw, kind)
  local seq = sw and sw.seq or ""
  if ply:GetNWString("SpikeSwingSeq", "") ~= seq then ply:SetNWString("SpikeSwingSeq", seq) end
  local serial = sw and sw.serial or 0
  if ply:GetNWInt("SpikeSwingSerial", 0) ~= serial then ply:SetNWInt("SpikeSwingSerial", serial) end
  local lock = sw ~= nil and sw.lock or false
  if ply:GetNWBool("SpikeSwingLock", false) ~= lock then ply:SetNWBool("SpikeSwingLock", lock) end
  local k = (sw and sw.phase ~= "idle") and kind or ""
  if ply:GetNWString("SpikeSwingKind", "") ~= k then
    ply:SetNWString("SpikeSwingKind", k)
    if k ~= "" then ply:SetNWFloat("SpikeSwingStart", CurTime()) end
  end
  local blade = sw and sw.blade or 0
  if ply:GetNWFloat("SpikeBlade", 0) ~= blade then ply:SetNWFloat("SpikeBlade", blade) end
end

function IN.Reset(ply)
  if not IsValid(ply) then return end
  local r = recs[ply]
  if r then r.sw, r.push, r.done = nil, false, {} end
  setNW(ply, nil, nil)
end

local function logTick(r, sw)
  r.tick = r.tick + 1
  local last = r.log[#r.log]
  local seq = sw and sw.seq or ""
  local f = sw and math.floor(sw.facing + 0.5) or nil
  r.log[#r.log + 1] = {r.tick, seq, f, sw and sw.hit ~= nil or false}
  if #r.log > IN.LOG_MAX then table.remove(r.log, 1) end
  return last
end

-- [helper/monkeyhit] Spike in a reaction state (core/controls.lua M.REACTION: hurt, knockdown, trip, hard landing...)
-- has no gadget anim (MEASURED: the bump replaced the net swing 128 within the tick): the running club / net /
-- slingback swing (spin and pull included) and the punch are dropped, so no hit test runs and nothing is caught
-- while he is held. A push made meanwhile waits (GateStart's pending rule) and starts the swing once he is free, as
-- vanilla did on the tick anim 0 came back. Radar: its own allowed check (0x8007CA48). Hoop / flyer / RC car: not
-- touched (GUESS: not measured).
function IN.ReactionCancel(ply, r)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local C = SpikeGmod.Controls
  if not (st and C and C.reacting and C.reacting(st.anim)) then return false end
  local cancelled = false
  if r.sw and r.sw.phase ~= "idle" then
    local push = r.push
    IN.Reset(ply)
    if push then r.pending = true end
    cancelled = true
  end
  if r.punch and r.punch.anim then IN.PunchClear(ply, r); cancelled = true end
  return cancelled
end

local function tickPlayer(ply)
  local r = rec(ply)
  -- [helper/capture] the capture freezes the catcher (vanilla mode 8 does not run Spike's update): the gadget state
  -- is paused, not reset (the swing goes on where it was); pushes made meanwhile are dropped (no input: GUESS-strong)
  if SpikeGmod.Capture and (SpikeGmod.Capture.Frozen or SpikeGmod.Capture.Locked)(ply) then
    if r.inj then injTick(ply, r) end
    r.push, r.backPush, r.flick = false, false, false
    return
  end
  if r.inj then injTick(ply, r) end
  IN.ReactionCancel(ply, r)                                -- [helper/monkeyhit] a hurt / knock ends the gadget anim
  if r.held and r.netTime > 0 and not r.inj and CurTime() - r.netTime > IN.STALE then r.held, r.spin = false, 0 end
  -- helper/flyer: the client sends while its activity changes; a silent client counts as a quiet stick (GUESS)
  if (r.act or 0) > 0 and r.netTime > 0 and not r.inj and CurTime() - r.netTime > IN.STALE then r.act = 0 end
  -- Spike's facing when no swing runs: the same one the client draws him with. Vanilla movement on (spike_move 1):
  -- the movement core's facing (ONE facing: during the swing the core copies SpikeFacing back, movement.lua).
  -- spike_move 0: the old rule (core/cam_ctl.lua facing).
  local v = ply:GetVelocity()
  if not (r.sw and r.sw.phase ~= "idle") then
    local mv = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw(ply)
    r.facing = mv and Swing.norm(mv) or Ctl.facing(r.facing, v.x, v.y, false, ply:EyeAngles().y, ply:IsBot())
  end
  local kind = gadgetKind(ply)
  -- [helper/sounds2] swimming: vanilla skips the held gadget's step (0x80063BAC -> the Water Net instead,
  -- spikegmod/waternet.lua), so no swing / radar / hoop / flyer / punch tick in water (their states are dropped: CHOICE)
  if kind and SpikeGmod.WaterNet and SpikeGmod.WaterNet.Swimming(ply) then kind = nil end
  -- [helper/spawnfx] the level-entry warp holds every control (vanilla mode 12): no gadget step while it runs
  if kind and SpikeGmod.SpawnFx and SpikeGmod.SpawnFx.Holding(ply) then kind = nil end
  -- [helper/victory] the stage-clear pose holds every control too (vanilla game mode 9)
  if kind and SpikeGmod.Victory and SpikeGmod.Victory.Locked(ply) then kind = nil end
  if kind ~= "radar" and r.radar and r.radar.held then IN.RadarClear(ply, r) end
  if kind ~= "hoop" and r.hoop then IN.HoopClear(ply, r) end      -- helper/hoop
  if (kind ~= "flyer" or not ply:Alive()) and r.fly then IN.FlyerClear(ply, r) end   -- helper/flyer
  if (kind ~= "punch" or not ply:Alive() or ply:IsFrozen()) and r.punch then IN.PunchClear(ply, r) end   -- helper/punch
  if not kind or not ply:Alive() or ply:IsFrozen() then
    if r.sw then IN.Reset(ply) end
    if r.hoop and not ply:Alive() then IN.HoopClear(ply, r) end   -- helper/hoop: HP 0 (0x8007CA48) drops the charge
    r.push = false
    r.poundDone = nil
    return
  end
  IN.PoundTick(ply, r, kind)                               -- helper/poundnet: before every gadget's own tick
  if kind == "radar" then                                  -- no swing machine: the radar has its own tick
    if r.sw then IN.Reset(ply); r.sw = nil end
    r.push, r.backPush = false, false
    IN.RadarTick(ply, r)
    return
  end
  if kind == "hoop" then                                   -- helper/hoop: no swing machine, its own tick
    if r.sw then IN.Reset(ply); r.sw = nil end
    r.push, r.backPush = false, false
    IN.HoopTick(ply, r)
    return
  end
  if kind == "punch" then                                  -- helper/punch: its own machine (core/punch.lua)
    if r.sw then IN.Reset(ply); r.sw = nil end
    IN.PunchTick(ply, r)
    r.push, r.backPush, r.flick = false, false, false
    return
  end
  if kind == "rccar" then                                  -- helper/rccar: no swing machine; the car reads the stick
    if r.sw then IN.Reset(ply); r.sw = nil end
    r.push, r.backPush = false, false
    return
  end
  if kind == "flyer" then                                  -- helper/flyer: no swing machine; the core flies
    if r.sw then IN.Reset(ply); r.sw = nil end
    r.push, r.backPush = false, false
    IN.FlyerTick(ply, r)
    return
  end
  if not r.sw or r.sw.kind ~= kind then r.sw = Swing.new(kind, r.facing or ply:EyeAngles().y); r.done = {} end
  local sw = r.sw
  if sw.phase == "idle" and r.facing then sw.facing = r.facing end
  -- slingback L2 targeting: Spike faces the view (EXE 0x8004AD7C turns his facing with the look camera; the stick
  -- turning, mode 5 at 0x8006179C, is skipped there). The client's view angles are the look view (camera.lua).
  local targeting = kind == "sling" and r.target == true
  if targeting then sw.facing = Swing.norm(ply:EyeAngles().y) end
  -- crawl swing (main anim 52): turn type 1, the left stick turns Spike (core/movement.lua, EXE 0x80061854); the
  -- swing keeps the movement core's facing (ONE facing), so the draw and the frame-7 hit follow the turn.
  if sw.phase == Swing.SEQ.crawl then
    local mv = SpikeGmod.Movement and SpikeGmod.Movement.FacingYaw and SpikeGmod.Movement.FacingYaw(ply)
    if mv then sw.facing = Swing.norm(mv) end
  end
  IN.GateStart(ply, r, sw, kind)
  local lastId = sw.swingId
  Swing.step(sw, {push = r.push, pushAim = r.pushAim, held = r.held, spin = r.spin, look = r.look,
                  flick = r.flick == true, sum = r.sum or 0,   -- [helper/clubglow] blade length (core/swing.lua)
                  crouch = kind == "sling" and ply:Crouching(), backPush = r.backPush, target = targeting,
                  air = kind == "sling" and not ply:OnGround(),
                  crawl = kind ~= "sling" and IN.Crawling(ply)})   -- club / net from 17 / 19: crawl swing 52
  r.push, r.backPush = false, false
  r.facing = sw.facing
  if sw.swingId ~= lastId then r.done = {} end
  setNW(ply, sw, kind)
  if ply:GetNWFloat("SpikeFacing", 0) ~= sw.facing then ply:SetNWFloat("SpikeFacing", sw.facing) end
  logTick(r, sw)
  if kind == "sling" then IN.SlingTick(ply, r, sw) return end
  if sw.hit then SpikeGmod.Catch.HitTest(ply, kind, {yaw = sw.facing, vol = sw.hit.vol, done = r.done}) end
end

-- ------------------------------------------------------------------ the ground pound's gadget body (helper/poundnet)
-- Vanilla (core/gadget_rules.lua POUND_*, docs/moves_study.md "Ground pound"): the held gadget's event list has anim 23
-- (pound_fall) frame 0, live on every tick of the fall: the Time Net a catch body (kind 8, 128 PSX up, r 200), every
-- other gadget a long-stun body at the feet (kind 6, r 200, attack 0x0734). No gadget: nothing. The same Catch.HitTest
-- as the swings (capture effect, counters, Monkey Hunt scoring, NPCs, RC cars, dispensers). One hit per target per
-- pound (the done set lives while the fall lasts): vanilla re-tests every tick, but a caught monkey is gone and a
-- stunned one is club-immune for 90 ticks (0x30, EXE 0x80035BD0), longer than any fall (GUESS-strong equivalence).
function IN.PoundTick(ply, r, kind)
  local GR = SpikeGmod.GadgetRules
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  if not (GR and st and GR.pound_live(st.anim)) then r.poundDone = nil return end
  local hitKind, vol = GR.pound_volume(kind)
  if not hitKind then return end
  r.poundDone = r.poundDone or {}
  -- the bodies are centred on Spike (no forward offset): the yaw only feeds the RC car / dispenser volume helpers
  SpikeGmod.Catch.HitTest(ply, hitKind, {yaw = r.facing or ply:EyeAngles().y, vol = vol, done = r.poundDone})
end

-- ------------------------------------------------------------------ which Spike state may start a gadget
-- helper/controls (core/controls.lua gadgetStart, EXE transition rows of the club / net / slingback sets): no gadget
-- use while walking (stick m 1-70), swimming, landing, hurt, knocked down, tripped... A push in such a state is kept
-- while the stick stays out: the club's rows test "right stick not idle" (cond -8), so the swing starts as soon as
-- Spike is in an allowed state (also the net and slingback from standing: their idle rows are cond -8 too; from
-- jog / run / air they need a fresh push, cond 43). Crouch / crawl: the crawl swing (main anim 52, core/swing.lua
-- S.crawl, helper/react).
-- Crouched / crawling in the movement core (main anims 17 / 19): the club / net rows go to the crawl swing 52.
function IN.Crawling(ply)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st ~= nil and st.anim == "crawl"
end

function IN.GateStart(ply, r, sw, kind)
  if sw.phase ~= "idle" then r.pending = nil return end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local anim = st and st.anim or nil
  local ok = SpikeGmod.Controls.gadgetStart(kind, anim) ~= nil
  if r.push and not ok then
    r.push, r.pending = false, true
  elseif r.pending then
    if not r.held then r.pending = nil
    elseif ok and (kind == "club" or anim == "idle") then
      r.push, r.pushAim, r.pending = true, r.look, nil
    end
  end
  r.gated = not ok
end

-- ------------------------------------------------------------------ Slingback Shooter (docs/slingback.md)
-- core/swing.lua stepSling runs the vanilla pull / aim / release; here: the lock-on while aiming, the shot itself and
-- the ammo type. Numbers: core/gadget_rules.lua M.SLING (EXE / MEASURED, each cited there).
util.AddNetworkString("spikegmod_sling_ammo")
local G = SpikeGmod.GadgetRules
local cvAmmo = CreateConVar and CreateConVar("spike_sling_ammo_start", "0", {FCVAR_ARCHIVE, FCVAR_NOTIFY},
  "Explosive and homing slingback shots a Spike starts with (first spawn; kept across deaths like vanilla). Vanilla: 0, they come from pickups (CHOICE for tests).")

function IN.SlingAmmo(ply)
  local a = ply.SpikeSlingAmmo
  if not a then
    local n = cvAmmo and cvAmmo:GetInt() or 0
    a = {type = 0, [1] = n, [2] = n}
    ply.SpikeSlingAmmo = a
  end
  return a
end
local function ammoNW(ply)
  local a = IN.SlingAmmo(ply)
  ply:SetNWInt("SpikeSlingType", a.type)
  ply:SetNWInt("SpikeSlingAmmo1", a[1])
  ply:SetNWInt("SpikeSlingAmmo2", a[2])
end
-- helper/ammohud: the counts survive a death (vanilla keeps 0x800F51C1 / C2 in the save block, 0x80095E08; no death
-- path writes them), so a respawn only re-sends them; the cvar start applies to a player's first spawn.
if hook and hook.Add then
  hook.Add("PlayerSpawn", "spikegmod_sling_ammo", function(ply) ammoNW(ply) end)
end
-- helper/ammohud: picking the slingback from another gadget (weapons/spike_slingback.lua Deploy) resets the type to
-- normal and drops the locks (EXE 0x8007AC64 -> 0x8007ADB4: +0xA0 = 0, panel x = 400; hud.lua slides it in).
function IN.SlingSelect(ply)
  if not IsValid(ply) then return end
  IN.SlingAmmo(ply).type = 0
  rec(ply).locks = {}
  ammoNW(ply)
end

local function sounds(ply, list)
  if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.SendSounds then
    SpikeGmod.SoundEvents.SendSounds(ply, ply:GetPos(), list, ply)
  end
end

-- Auto-aim targets: free monkeys, their body centre (the game uses the monkey's +0x1C point: GUESS = body centre).
-- CHOICE: players are never auto-aim targets (vanilla has no other players).
-- helper/npcdmg CHOICE: GMod NPCs / NextBots are targets too (auto-aim, homing lock-on), at their body centre, after
-- the monkeys; none while spike_gadget_damage is 0 (spikegmod/npc_damage.lua).
function IN.SlingTargets(ply)
  local out = {}
  for _, e in ipairs(ents.FindByClass("spike_monkey*")) do
    if IsValid(e) and e.SpikeMonkey == true and not (e.GetCaught and e:GetCaught()) then
      local p = e:GetPos()
      out[#out + 1] = {ent = e, pos = {x = p.x, y = p.y, z = p.z + G.MONKEY_HALF_H}}
    end
  end
  if SpikeGmod.NpcDamage then SpikeGmod.NpcDamage.SlingTargets(ply, out) end   -- helper/npcdmg
  return out
end

local function facingVec(yaw) local a = math.rad(yaw) return {x = math.cos(a), y = math.sin(a), z = 0} end

function IN.SlingFire(ply, r, sw)
  r.shots = r.shots or {}
  local alive = {}
  for _, e in ipairs(r.shots) do if IsValid(e) then alive[#alive + 1] = e end end
  r.shots = alive
  local ammo = IN.SlingAmmo(ply)
  local kind = G.sling_fire_kind(ammo)
  ammoNW(ply)
  local p = ply:GetPos()
  local feet = {x = p.x, y = p.y, z = p.z}
  local dir
  if r.target then
    -- EXE 0x8007AB5C: in L2 targeting the shot goes from the camera eye toward its target (yaw AND pitch), no
    -- auto-aim. The client's view angles are that eye -> target direction.
    local f = ply:EyeAngles():Forward()
    dir = G.unit3({x = f.x, y = f.y, z = f.z})
  else
    dir = G.sling_dir(feet, facingVec(sw.facing), IN.SlingTargets(ply))
  end
  local origin = {x = p.x, y = p.y, z = p.z + G.SLING.UP}
  local spread = kind == 3 and {0, -G.SLING.SPREAD, G.SLING.SPREAD} or {0}
  local fired = 0
  for i, a in ipairs(spread) do
    if #r.shots >= G.SLING.MAX then break end   -- EXE 0x800852C4: no free record -> no pellet
    local tgt = kind == 3 and r.locks and r.locks[i] or nil
    if tgt ~= nil and not IsValid(tgt) then tgt = nil end
    local e = SpikeGmod.SpawnSlingShot and SpikeGmod.SpawnSlingShot(ply, kind, origin, G.rot_yaw(dir, a), tgt)
    if e then r.shots[#r.shots + 1] = e; fired = fired + 1 end
  end
  r.locks = {}
  r.lastShot = {kind = kind, dir = dir, fired = fired, tick = r.tick}
  if fired > 0 and hook and hook.Run then hook.Run("SpikeSlingFired", ply, kind, fired) end  -- rumble (rumble.lua)
  return fired
end

-- Bots / test bridge: slingback L2 targeting on or off (a client sends it with its gesture messages, flag 16).
function IN.SetTargeting(ply, on)
  if not IsValid(ply) then return end
  rec(ply).target = on == true
end

-- The attack-button fallback (non-Spike player models, spike_gesture 0; weapons/spike_slingback.lua): one shot along
-- the eye yaw, same pellet rules (no pull, no lock-on).
function IN.SlingFireButton(ply)
  if not IsValid(ply) then return 0 end
  return IN.SlingFire(ply, rec(ply), {facing = ply:EyeAngles().y})
end

function IN.SlingTick(ply, r, sw)
  if not sw.aiming then r.locks = {} end                 -- EXE 0x8009AE08: locks dropped outside anim 131
  local ammo = IN.SlingAmmo(ply)
  if sw.aiming and ammo.type == 2 and ammo[2] > 0 then   -- EXE 0x8009ADC0: lock-on in 131 with homing shots left
    r.locks = r.locks or {}
    local p = ply:GetPos()
    local tg = IN.SlingTargets(ply)
    local ref = facingVec(sw.facing)
    if r.target then ref = G.sling_look_ref(p, ply:EyeAngles():Forward()) end   -- EXE 0x8007A350
    local i = G.sling_autoaim({x = p.x, y = p.y, z = p.z}, ref, tg)
    if i and G.sling_lock(r.locks, tg[i].ent) then sounds(ply, {"sling_lock"}) end
  end
  if sw.fire then IN.SlingFire(ply, r, sw) end
end

-- Ammo type (vanilla R3, EXE 0x8009ADA8 -> 0x8007AC64(3, 3) -> 0x8007AD48: type = (type + 1) % 3, sound 3, locks
-- dropped). The client sends it (spikegmod/input.lua).
net.Receive("spikegmod_sling_ammo", function(_, ply)
  if not IsValid(ply) or gadgetKind(ply) ~= "sling" then return end
  local r = rec(ply)
  local now = CurTime()
  if r.ammoAt and now - r.ammoAt < 0.1 then return end
  r.ammoAt = now
  G.sling_cycle(IN.SlingAmmo(ply))
  r.locks = {}
  ammoNW(ply)
  sounds(ply, {"sling_ammo"})
end)

-- Slingback ammo pickups (entities/spike_ammo_*.lua): vanilla Pickup kinds 6 / 7 (EXE 0x80078C14 / 0x80078C50) add
-- 1 to counter 0x800F51C1 (explosive) / 0x800F51C2 (homing) while it is below its cap G+0x154 / G+0x156 (u16 at
-- 0x800F44A4 / 0x800F44A6 = 9 / 9 in every capture: MEASURED gadget_club_ram / gadget_net_ram / fossil_field_ram1).
-- kind: 1 = explosive, 2 = homing. Returns true when the counter went up (vanilla takes the pickup either way).
IN.SLING_AMMO_CAP = {9, 9}
function IN.AddSlingAmmo(ply, kind, n)
  if not IsValid(ply) or (kind ~= 1 and kind ~= 2) then return false end
  local a = IN.SlingAmmo(ply)
  local before = a[kind]
  a[kind] = math.min(IN.SLING_AMMO_CAP[kind], a[kind] + (n or 1))
  if a[kind] < before then a[kind] = before end         -- a start value above the cap (cvar) is kept
  ammoNW(ply)
  return a[kind] ~= before
end

-- ------------------------------------------------------------------ Monkey Radar (docs/radar.md)
-- core/radar.lua per 30 Hz tick: the beam (on while the right stick is out: the gesture's held state; vanilla reads
-- the stick state +0x17A != 0), its yaw (turns 30 deg/tick toward the stick, back toward Spike's facing when off),
-- the signal n and the remembered monkey. Networked for the draws (weapons/spike_radar.lua) and the L2 close-up
-- (camera.lua): SpikeRadarOn, SpikeRadarN, SpikeRadarYaw, SpikeRadarTarget. Rumble: hook SpikeRadarSignal(ply, value)
-- (rumble.lua) on the ticks vanilla calls SetRumble(1, 40 + 4 n, 2).
-- The allowed check 0x8007CA48: alive and not in the movement core's hurt / knockdown / trip states (anims 27-33,
-- 47 / 48; core/radar.lua M.allowed). Not ported: anims 14 / 15, 66 / 67 and the game modes (no such state in GMod).
-- The not-loaded monkey groups of the level (n = 1) do not exist.
local function radarMonkeys()
  local out = {}
  for _, e in ipairs(ents.FindByClass("spike_monkey*")) do
    if IsValid(e) and e.SpikeMonkey == true and not (e.GetCaught and e:GetCaught()) then
      local p = e:GetPos()
      out[#out + 1] = {x = p.x, y = p.y, ent = e}
    end
  end
  return out
end

local function radarValid(e) return IsValid(e) and not (e.GetCaught and e:GetCaught()) end

-- Put away: beam off, sounds off. The beam yaw and the remembered monkey stay (vanilla keeps them in the radar state
-- 0x800F5120; GUESS that a gadget switch does not clear them: only a caught monkey does, 0x8009A17C).
function IN.RadarClear(ply, r)
  local st = r.radar
  if st then st.held, st.on, st.n, st.audio = false, false, 0, {} end
  if not IsValid(ply) then return end
  ply:SetNWBool("SpikeRadarOn", false)
  ply:SetNWInt("SpikeRadarN", 0)
end

function IN.RadarTick(ply, r)
  local Rd = SpikeGmod.Radar
  if not Rd then return end
  local face = r.facing or ply:EyeAngles().y
  local st = r.radar
  if not st then st = Rd.new(face); st.audio = {}; r.radar = st end
  st.held = true
  local p = ply:GetPos()
  local mst = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  Rd.step(st, {on = r.held == true and Rd.allowed(ply:Alive(), mst and mst.anim), stickYaw = r.look, facing = face, spike = {x = p.x, y = p.y},
               monkeys = radarMonkeys()})
  Rd.forget(st, radarValid)
  local a = Rd.audio(st.audio, st.on, st.n)             -- the same sound state the client plays: rumble ticks
  if a.rumble and hook and hook.Run then hook.Run("SpikeRadarSignal", ply, a.rumble) end
  if ply:GetNWBool("SpikeRadarOn", false) ~= st.on then ply:SetNWBool("SpikeRadarOn", st.on) end
  if ply:GetNWInt("SpikeRadarN", 0) ~= st.n then ply:SetNWInt("SpikeRadarN", st.n) end
  if ply:GetNWFloat("SpikeRadarYaw", 0) ~= st.yaw then ply:SetNWFloat("SpikeRadarYaw", st.yaw) end
  local tgt = st.target
  if ply:GetNWEntity("SpikeRadarTarget", NULL) ~= (tgt or NULL) then ply:SetNWEntity("SpikeRadarTarget", tgt or NULL) end
end

-- ------------------------------------------------------------------ Super Hoop (helper/hoop, docs/hoop.md)
-- core/hoop.lua per 30 Hz tick: the charge (state 0 / 1, counter c), the three shield bodies while charged, the knock
-- back when one touched something, and the poses 128-140 (hoop set rows). Networked for the movement core
-- (SpikeHoopPose, SpikeHoopOn = cond 66, SpikeHoopFirst = +6) and the draws (SpikeHoopC, SpikeHoopOX / OY), the pose's
-- sequence in SpikeSwingSeq / SpikeSwingSerial (player.lua plays it; SpikeSwingKind stays "": no swing lock).
-- Rumble: hook SpikeHoopCharge(ply, value) (rumble.lua) on the ticks vanilla calls SetRumble(1, value, 2). The hoop
-- run's first tick: hook SpikeHoopDash (movement.lua) -> sound 39 here.
-- Bodies touch monkeys (the club's flinch, attack 0x12) and, with spike_pvp, other players (the club's player flinch,
-- CHOICE). Vanilla +0x2C (contact) is set by whatever object tests list 6: here a free monkey or an affectable player
-- counts (GUESS: props and walls do not).
-- helper/npcdmg (docs/npc_damage.md): GMod NPCs / NextBots touched take a flinch-weight hit and a knock away from
-- Spike, once per 30 ticks each (CHOICE), and count as contact (Spike bounces as off a monkey: GUESS); props are
-- pushed the same way but are no contact.
local function hoopTargets(ply)
  local out = {}
  for _, e in ipairs(ents.FindByClass("spike_monkey*")) do
    if IsValid(e) and e.SpikeMonkey == true and not (e.GetCaught and e:GetCaught()) then
      local p = e:GetPos()
      out[#out + 1] = {ent = e, x = p.x, y = p.y, z = p.z + G.MONKEY_HALF_H, r = G.MONKEY_RADIUS, halfH = G.MONKEY_HALF_H}
    end
  end
  local pvp = GetConVar and GetConVar("spike_pvp")
  if pvp and pvp:GetBool() then
    for _, o in ipairs(player.GetAll()) do
      if o ~= ply and IsValid(o) and o:Alive() then
        -- helper/hitshape: Spike's vanilla body (posture rules) or the AABB cylinder (catch.lua HitBody)
        local hb = SpikeGmod.HitBody and SpikeGmod.HitBody(o)
        if hb then out[#out + 1] = {ent = o, x = hb.x, y = hb.y, z = hb.z, r = hb.r, halfH = hb.halfH, isPlayer = true}
        else
          local c = o:WorldSpaceCenter()
          out[#out + 1] = {ent = o, x = c.x, y = c.y, z = c.z, r = 16, isPlayer = true}   -- GUESS: player body r 16 u
        end
      end
    end
  end
  if SpikeGmod.NpcDamage then                                      -- helper/npcdmg: NPCs, NextBots, props
    for _, t in ipairs(SpikeGmod.NpcDamage.Near(ply, 200)) do out[#out + 1] = t end
  end
  if SpikeGmod.RCCars then                                         -- helper/rcblast: RC cars (Spike's own too)
    for _, c in ipairs(SpikeGmod.RCCars()) do
      local p = c:GetPos()
      out[#out + 1] = {ent = c, car = true, x = p.x, y = p.y, z = p.z, r = 0}   -- x / y / z = the car's feet
    end
  end
  if SpikeGmod.Dispensers then                                     -- [helper/dispenser] cookie dispensers
    for _, d in ipairs(SpikeGmod.Dispensers()) do
      local p = d:GetPos()
      out[#out + 1] = {ent = d, disp = true, x = p.x, y = p.y, z = p.z, r = 0}   -- x / y / z = its base
    end
  end
  return out
end

-- [helper/rcblast] A hoop / punch / flyer body w = {x, y, z, r} on target t: an RC car by the vanilla flat body test
-- (core/rccar.lua touches: these bodies are kind 6 / 12 / 13 attacks, EXE 0x80078088), the rest by the gadget's own
-- test (the hoop's / punch's sphere).
local function bodyTouches(test, w, t)
  if t.car then return SpikeGmod.RCCar ~= nil and SpikeGmod.RCCar.touches(w, t) end
  if t.disp then return SpikeGmod.DispenserCore ~= nil and SpikeGmod.DispenserCore.touches(w, t) end   -- [helper/dispenser]
  return test(w, t)
end

local function nwSet(ply, kind, k, v)
  local get = ply["GetNW" .. kind]
  if get(ply, k) ~= v then ply["SetNW" .. kind](ply, k, v) end
end

function IN.HoopClear(ply, r)
  -- EXE 0x8007AD40: a gadget change clears the counter (0x800F5128 = 0); the rest of the state goes with it (GUESS)
  r.hoop, r.hoopHits = nil, nil
  if not IsValid(ply) then return end
  nwSet(ply, "Bool", "SpikeHoopOn", false); nwSet(ply, "Bool", "SpikeHoopFirst", false)
  nwSet(ply, "Int", "SpikeHoopPose", 0); nwSet(ply, "Int", "SpikeHoopC", 0)
  if ply:GetNWString("SpikeSwingSeq", ""):sub(1, 5) == "hoop_" then ply:SetNWString("SpikeSwingSeq", "") end
end

function IN.HoopTick(ply, r)
  local H = SpikeGmod.Hoop
  if not H then return end
  local h = r.hoop
  if not h then h = H.new(); r.hoop = h end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local anim = st and st.anim or nil
  local tick = math.floor(CurTime() * 30)                 -- the logic counter (the client spins the ring with it)
  local m = r.held and (r.m or 0) or 0
  local out = H.step(h, {allowed = H.allowed(ply:Alive(), anim), sum = r.held and (r.sum or 0) or 0, m = m, stickYaw = r.look,
                         anim = anim, tick = tick, hits = r.hoopHits})
  r.hoopHits = nil
  if out.knock then
    local k = ply.SpikeHoopKnock
    if k then k.vx, k.vz, k.vy = k.vx + out.knock.vx, k.vz + out.knock.vz, k.vy + out.knock.vy
    else ply.SpikeHoopKnock = out.knock end
  end
  if out.rumble and hook and hook.Run then hook.Run("SpikeHoopCharge", ply, out.rumble) end
  -- the bodies: test now, applied next tick as vanilla (the contact word is read by the next hoop tick)
  if #out.bodies > 0 then
    local p = ply:GetPos()
    local tg = hoopTargets(ply)
    local hits, done = {}, {}
    for _, b in ipairs(out.bodies) do
      local w = {x = p.x + b.x * 0.25, y = p.y + b.y * 0.25, z = p.z + b.up * 0.25, r = b.r * 0.25}
      local touched = false
      for _, t in ipairs(tg) do
        if bodyTouches(H.touches, w, t) then
          -- helper/npcdmg: props are no contact; helper/rcblast: a car is (the body's +0x2C is set: Spike bounces)
          touched = touched or (not t.gmod and not t.disp) or t.npc == true   -- [helper/dispenser] no bounce: GUESS
          if not done[t.ent] then
            done[t.ent] = true
            if t.gmod then SpikeGmod.NpcDamage.HoopHit(ply, t.ent)    -- helper/npcdmg
            elseif SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
              SpikeGmod.Catch.SlingHit(ply, t.ent, H.BODY_ATTACK, {source = "hoop"})
            end
          end
        end
      end
      if touched then hits[#hits + 1] = {cx = b.cx, cy = b.cy} end
    end
    if #hits > 0 then r.hoopHits = hits end
    r.hoopBodies = out.bodies
  else
    r.hoopBodies = nil
  end
  -- poses (the hoop set's rows from idle)
  local dot, cross = H.stickVsFacing(r.look, r.facing or ply:EyeAngles().y)
  local pose = H.poseStep(h, anim, {spinning = r.spin ~= 0 and r.spin ~= nil, m = m, dot = dot, cross = cross})
  nwSet(ply, "Bool", "SpikeHoopOn", h.st == 1)
  nwSet(ply, "Bool", "SpikeHoopFirst", h.first == true)
  nwSet(ply, "Int", "SpikeHoopC", math.max(h.c, 0))
  nwSet(ply, "Int", "SpikeHoopPose", pose or 0)
  nwSet(ply, "Float", "SpikeHoopOX", h.ox * 0.25)
  nwSet(ply, "Float", "SpikeHoopOY", h.oz * 0.25)
  nwSet(ply, "String", "SpikeSwingSeq", pose and H.SEQ[pose] or "")
  nwSet(ply, "Int", "SpikeSwingSerial", h.serial or 0)
  r.hoopLast = out
end

-- The first hoop-run tick of a charge (core/movement.lua hoopRunTarget, motion 16 with +6 set): +6 cleared, sound 39.
function IN.HoopDash(ply)
  local r = IsValid(ply) and recs[ply]
  if r and r.hoop then r.hoop.first = false end
  if IsValid(ply) then nwSet(ply, "Bool", "SpikeHoopFirst", false) end
  sounds(ply, {"hoop_dash"})
end
if hook and hook.Add then hook.Add("SpikeHoopDash", "spikegmod_hoop_dash", IN.HoopDash) end

-- ------------------------------------------------------------------ Sky Flyer (helper/flyer, docs/flyer.md)
-- The flyer's per-tick code (EXE 0x8009B1C0) only loops sounds and draws; the flight is Spike's own anims, rows and
-- actions (core/movement.lua flyer block), run in the Move hook. This tick hands that hook the right stick's conds
-- through NW vars: SpikeFlyOn (the flyer is held), SpikeFlySpin (state & 0x30, cond 5), SpikeFlySum (|spin sum|,
-- cond 34 / action 7) and SpikeFlyAct (activity +0x1BC, cond 62 / action 7). Rumble: movement.lua runs
-- SpikeFlyerRumble (rumble.lua). Sounds 29 / 30: the client (weapons/spike_flyer.lua, from the core's anim).
function IN.FlyerClear(ply, r)
  r.fly = nil
  if not IsValid(ply) then return end
  nwSet(ply, "Bool", "SpikeFlyOn", false); nwSet(ply, "Bool", "SpikeFlySpin", false)
  nwSet(ply, "Int", "SpikeFlySum", 0); nwSet(ply, "Int", "SpikeFlyAct", 0)
end

function IN.FlyerTick(ply, r)
  local spin = r.held == true and (r.spin or 0) ~= 0
  r.fly = {spin = spin, sum = r.held and (r.sum or 0) or 0, act = r.act or 0}
  nwSet(ply, "Bool", "SpikeFlyOn", true)
  nwSet(ply, "Bool", "SpikeFlySpin", spin)
  nwSet(ply, "Int", "SpikeFlySum", r.fly.sum)
  nwSet(ply, "Int", "SpikeFlyAct", r.fly.act)
  IN.FlyerBody(ply, r)
end

-- [helper/rcblast] The flyer's rotor body (EXE 0x800631F0..0x80063284, core/rccar.lua flyer_body): while Spike flies
-- up (anim fly, rising faster than 7 PSX a tick) a kind-6 attack 256 PSX above his feet, r 128, attack 0x12 (the
-- hoop's: monkey flinch). It hits what is above him: monkeys / pvp players (flinch), GMod NPCs / props (the hoop's
-- hit), RC cars (blast). Each target once a tick (as the hoop; the monkey's own flinch rules gate repeats).
function IN.FlyerBody(ply, r)
  local RC = SpikeGmod.RCCar
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local b = RC and st and ply:Alive() and RC.flyer_body(st.anim, st.vy) or nil
  r.flyBody = b
  if not b then return end
  local p = ply:GetPos()
  local w = {x = p.x, y = p.y, z = p.z + b.up, r = b.r}
  for _, t in ipairs(hoopTargets(ply)) do
    if bodyTouches(SpikeGmod.Hoop and SpikeGmod.Hoop.touches or function() return false end, w, t) then
      if t.gmod then SpikeGmod.NpcDamage.HoopHit(ply, t.ent)
      elseif SpikeGmod.Catch and SpikeGmod.Catch.SlingHit then
        SpikeGmod.Catch.SlingHit(ply, t.ent, b.attack, {source = "flyer"})
      end
    end
  end
end

-- ------------------------------------------------------------------ Magic Punch (helper/punch, docs/punch.md)
-- core/punch.lua per 30 Hz tick: the punch set's rows (128 punch, 129 crouch punch, 130 recover), the extension e and
-- the two one-tick hit bodies. Networked like a club swing (SpikeSwingSeq / Serial / Lock / Kind "punch" and
-- SpikeFacing: the movement core stops Spike and takes the facing, player.lua plays the sequence) plus SpikePunchE (e,
-- for the draw, weapons/spike_punch.lua). Bodies: tested now against monkeys / pvp players / NPCs / props (the hoop's
-- target list), each target once per punch (CHOICE: vanilla's monkey has its own 90-tick immunity after the long
-- stun); attack 0x836 -> Catch.SlingHit (monkey long stun = the club stun, CHOICE of helper/sling; NPCs / props the
-- long-stun damage 25, core/npc_damage.lua). Contact (state 2, sound 28, rumble 200 / 4): the glove body touched a
-- prop (CHOICE for vanilla's "world hit object" class 0xA: GMod props are the hit objects; monkeys, NPCs, players and
-- walls do not stop the glove), read on the next tick as vanilla. Hook SpikePunchHit(ply) -> rumble.lua.
function IN.PunchClear(ply, r)
  r.punch, r.punchHit, r.punchBodies, r.punchDone = nil, nil, nil, nil
  if not IsValid(ply) then return end
  setNW(ply, nil, nil)
  nwSet(ply, "Int", "SpikePunchE", 0)
end

function IN.PunchTick(ply, r)
  local P = SpikeGmod.Punch
  if not P then return end
  local p = r.punch
  if not p then p = P.new(r.facing or ply:EyeAngles().y); r.punch = p end
  if not p.anim and r.facing then p.facing = r.facing end
  -- contact of the last tick's glove body (EXE: read at the start of this tick, after the anim rules: here first, the
  -- rules then see state 2 one tick later: GUESS, one tick)
  if r.punchHit then
    r.punchHit = nil
    local c = P.contact(p)
    r.punchContacts = (r.punchContacts or 0) + 1
    sounds(ply, {c.sound})
    if hook and hook.Run then hook.Run("SpikePunchHit", ply) end
  end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local lastId = p.punchId
  local out = P.step(p, {flick = r.push and r.flick == true, push = r.push == true, held = r.held == true,
                         m = r.m or 0, look = (r.m or 0) > 0 and r.look or nil, from = st and st.anim or "idle",
                         allowed = ply:Alive() and not P.HIDE[st and st.anim or ""]})
  if p.punchId ~= lastId then r.punchDone = {} end
  r.facing = p.facing
  setNW(ply, p, "punch")
  if ply:GetNWFloat("SpikeFacing", 0) ~= p.facing then ply:SetNWFloat("SpikeFacing", p.facing) end
  nwSet(ply, "Int", "SpikePunchE", p.e)
  logTick(r, p)
  r.punchBodies = #out.bodies > 0 and out.bodies or nil
  if not r.punchBodies then return end
  local pos = ply:GetPos()
  local tg = hoopTargets(ply)
  local done = r.punchDone or {}
  r.punchDone = done
  for k, b in ipairs(out.bodies) do
    local w = P.bodyWorld(b, pos.x, pos.y, pos.z, p.facing)
    for _, t in ipairs(tg) do
      if bodyTouches(P.touches, w, t) then
        if k == 1 and t.gmod and not t.npc then r.punchHit = true end   -- the glove body on a prop: contact
        if k == 1 and t.disp then r.punchHit = true end   -- [helper/dispenser] a world hit object: contact (0xA)
        if not done[t.ent] then
          done[t.ent] = true
          r.punchHits = (r.punchHits or 0) + 1
          local dir = Vector(t.x - pos.x, t.y - pos.y, 0)
          SpikeGmod.Catch.SlingHit(ply, t.ent, P.BODY_ATTACK, {dtype = "club", dir = dir, pos = Vector(w.x, w.y, w.z),
                                                               source = "punch"})   -- helper/rcblast: source
        end
      end
    end
  end
end

-- ------------------------------------------------------------------ RC Car (helper/rccar, docs/rccar.md)
-- The car (entities/spike_rccar_car.lua) reads its owner's right stick each tick: strength m (pad +0x182) and its world
-- yaw (+0x19C, the client's look). A silent client counts as a centred stick (GUESS, as the flyer's activity).
function IN.RCCarStick(ply)
  local r = recs[ply]
  if not r then return 0, nil end
  if not r.inj and (r.netTime or 0) > 0 and CurTime() - r.netTime > IN.STALE then return 0, nil end
  return r.m or 0, r.look
end

-- The remote's button pressed again, or R3 (EXE 0x8007ADF4 / 0x8006328C): put the car down at Spike's feet; a car
-- already out is taken away first (no sound or effect of its own). Sound 46. Returns the new car or nil.
function IN.RCCarPut(ply)
  local RC = SpikeGmod.RCCar
  if not RC or not IsValid(ply) or not SpikeGmod.IsSpike(ply) or gadgetKind(ply) ~= "rccar" then return nil end
  local car = ply.SpikeRCCarEnt
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
  local what = RC.put(IsValid(car) and car.car or nil, ply:Alive(), st ~= nil and st.class == 12)   -- class 0xC: swim
  if not what then return nil end
  if IsValid(car) then car:Remove() end
  local e = SpikeGmod.SpawnRCCar and SpikeGmod.SpawnRCCar(ply)
  if not IsValid(e) then return nil end
  ply.SpikeRCCarEnt = e
  ply:SetNWEntity("SpikeRCCar", e)
  sounds(ply, {RC.SND_PUT})
  return e
end

util.AddNetworkString("spikegmod_rccar")
net.Receive("spikegmod_rccar", function(_, ply)
  if not IsValid(ply) then return end
  local now = CurTime()
  if ply.SpikeRCCarNet and now - ply.SpikeRCCarNet < 0.05 then return end   -- GUESS: at most one press a tick
  ply.SpikeRCCarNet = now
  IN.RCCarPut(ply)
end)

-- A respawn (vanilla: the level restarts, 0x800323BC) or leaving takes the car away.
local function rccarRemove(ply)
  if IsValid(ply) and IsValid(ply.SpikeRCCarEnt) then ply.SpikeRCCarEnt:Remove() end
  if IsValid(ply) then ply.SpikeRCCarEnt = nil end
end
IN.RCCarRemove = rccarRemove
hook.Add("PlayerSpawn", "spikegmod_rccar", rccarRemove)
hook.Add("PlayerDisconnected", "spikegmod_rccar", rccarRemove)

local acc, last = 0, nil
hook.Add("Think", "spikegmod_input_tick", function()
  local now = CurTime()
  local dt = last and now - last or 0
  last = now
  if not SpikeGmod.GestureOn() then return end
  local n
  n, acc = Ctl.ticks(acc, dt, Swing.TICK, 4)
  for _ = 1, n do
    for _, ply in ipairs(player.GetAll()) do
      if SpikeGmod.IsSpike(ply) then tickPlayer(ply)
      elseif recs[ply] and recs[ply].sw then IN.Reset(ply); recs[ply].sw = nil end
    end
  end
end)

-- Read-only snapshot for tests (test bridge `lua`). log = {tick, seq, facing, hit} per tick, newest last.
function IN.Debug(ply)
  local r = IsValid(ply) and recs[ply]
  if not r then return {} end
  local sw = r.sw
  return {phase = sw and sw.phase or "none", seq = sw and sw.seq or "", t = sw and sw.t or 0,
          facing = sw and sw.facing or r.facing, lock = sw and sw.lock or false, blade = sw and sw.blade or 0,
          held = r.held, spin = r.spin, look = r.look, aim = sw and sw.aim, injecting = r.inj ~= nil, tick = r.tick, log = r.log,
          gated = r.gated == true, pending = r.pending == true,
          sling = {last = r.lastShot, targeting = r.target == true, locks = r.locks and #r.locks or 0, shots = r.shots and #r.shots or 0,
                   ammo = ply.SpikeSlingAmmo},
          radar = r.radar and {on = r.radar.on, n = r.radar.n, yaw = r.radar.yaw, target = r.radar.target} or nil,
          fly = r.fly and {spin = r.fly.spin, sum = r.fly.sum, act = r.fly.act} or nil,   -- helper/flyer
          punch = r.punch and {anim = r.punch.anim, frame = r.punch.frame, e = r.punch.e, target = r.punch.target,
                               st = r.punch.st, facing = r.punch.facing, bodies = r.punchBodies and #r.punchBodies or 0,
                               hits = r.punchHits or 0, contacts = r.punchContacts or 0} or nil,   -- helper/punch
          rccar = IsValid(ply.SpikeRCCarEnt) and ply.SpikeRCCarEnt.car and (function(c)       -- helper/rccar
            local p = ply.SpikeRCCarEnt:GetPos()
            return {x = p.x, y = p.y, z = p.z, vx = c.vx, vy = c.vy, vz = c.vz, yaw = c.yaw, launch = c.launch,
                    motor = c.motor, pitch = c.pitch, body = c.body ~= nil, water = c.water, m = r.m, look = r.look}
          end)(ply.SpikeRCCarEnt.car) or nil,
          hoop = r.hoop and {st = r.hoop.st, c = r.hoop.c, first = r.hoop.first, pose = r.hoop.pose, ox = r.hoop.ox,
                             oz = r.hoop.oz, sum = r.sum, m = r.m, bodies = r.hoopBodies and #r.hoopBodies or 0,
                             rumble = r.hoopLast and r.hoopLast.rumble} or nil}
end

IN._rec = rec   -- tests (tests/lua/test_sling.lua)

function IN.ClearLog(ply)
  local r = IsValid(ply) and recs[ply]
  if r then r.log = {} end
end

return IN
