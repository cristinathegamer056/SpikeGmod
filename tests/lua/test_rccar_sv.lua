-- RC Car server glue (helper/rccar, docs/rccar.md): input_sv.lua (RCCarStick, RCCarPut) and the car entity
-- (entities/spike_rccar_car.lua) on the GMod stub (tests/lua/tb_stubs.lua) with a flat floor and a wall.
local Stubs = dofile("tests/lua/tb_stubs.lua")
local T = {}
local L = "addon/spikegmod/lua/spikegmod/"

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg) if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

-- a fuller Vector than the stub's (the car uses the arithmetic)
local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return vec(a.x * b, a.y * b, a.z * b) end
function V.Dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
function V.LengthSqr(a) return a:Dot(a) end
function V.Length(a) return math.sqrt(a:Dot(a)) end
function V.Length2D(a) return math.sqrt(a.x * a.x + a.y * a.y) end
function V.Distance(a, b) return (a - b):Length() end
function V.Normalize(a) local l = a:Length() if l > 0 then a.x, a.y, a.z = a.x / l, a.y / l, a.z / l end end
function V.AngleEx(f) local a = {y = math.deg(math.atan2(f.y, f.x))}
  function a.Up() return vec(0, 0, 1) end
  function a.RotateAroundAxis(s, _, d) s.y = s.y + d end
  return a end

local function setup(opts)
  opts = opts or {}
  local W = Stubs.install("sv")
  Vector = vec
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GadgetRules = dofile(L .. "core/gadget_rules.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.RCCar = dofile(L .. "core/rccar.lua")
  SpikeGmod.NpcDamageCore = dofile(L .. "core/npc_damage.lua")
  SpikeGmod.GestureOn = function() return true end
  W.hits, W.snd, W.fx, W.blasts = {}, {}, {}, {}
  SpikeGmod.Catch = {HitTest = function() end, SlingHit = function(by, e, a) W.hits[#W.hits + 1] = {e, a} end}
  SpikeGmod.SoundEvents = {SendSounds = function(_, _, list) for _, s in ipairs(list) do W.snd[#W.snd + 1] = s end end}
  W.anim, W.class = "idle", 1
  SpikeGmod.Movement = {State = function() return {anim = W.anim, class = W.class} end, FacingYaw = function() return W.face or 0 end}
  local recv, rd = {}, {}
  util = {AddNetworkString = function() end}
  net = {Receive = function(n, fn) recv[n] = fn end,
         ReadUInt = function() return table.remove(rd, 1) end, ReadFloat = function() return table.remove(rd, 1) end}
  bit = bit or require("bit")
  RealTime = function() return W.clock end
  hook.Run = function() end
  -- the world: a floor at z = 0, a wall at x = W.wallX (if set), water where x > W.waterX (if set)
  W.wallX = opts.wallX
  MASK_SOLID, MASK_SOLID_BRUSHONLY, CONTENTS_WATER = 1, 2, 32
  util.TraceLine = function(t)
    if t.start.z >= 0 and t.endpos.z <= 0 then
      local f = t.start.z / (t.start.z - t.endpos.z)
      return {Hit = true, HitPos = vec(t.start.x, t.start.y, 0), HitNormal = vec(0, 0, 1), Fraction = f}
    end
    return {Hit = false, HitPos = t.endpos, Fraction = 1}
  end
  util.TraceHull = function(t)
    local wx = W.wallX
    if wx and t.endpos.x + t.maxs.x > wx and t.start.x + t.maxs.x <= wx + 1e-9 then
      local f = (wx - t.maxs.x - t.start.x) / (t.endpos.x - t.start.x)
      return {Hit = true, Fraction = f, HitPos = t.start + (t.endpos - t.start) * f, HitNormal = vec(-1, 0, 0)}
    end
    return {Hit = false, Fraction = 1, HitPos = t.endpos}
  end
  util.PointContents = function(p) return (W.waterX and p.x > W.waterX) and CONTENTS_WATER or 0 end
  util.IsInWorld = function() return true end
  util.Effect = function(n) W.fx[#W.fx + 1] = n end
  EffectData = function() local e = {} function e.SetOrigin() end function e.SetScale() end function e.SetMagnitude() end return e end
  table.HasValue = function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
  math.Clamp = function(v, a, b) return math.max(a, math.min(b, v)) end
  file.Exists = function() return false end
  ents.FindInSphere = function(c, r)
    local o = {}
    for _, e in ipairs(ents.GetAll()) do if (e.pos - c):Length() <= r then o[#o + 1] = e end end
    return o
  end
  -- the car entity class from its file
  ENT = {}
  dofile("addon/spikegmod/lua/entities/spike_rccar_car.lua")
  local CAR = ENT
  ENT = nil
  ents.Create = function(c)
    assert(c == "spike_rccar_car")
    local e = W.add_ent(c)
    local base = getmetatable(e).__index
    setmetatable(e, {__index = function(_, k) local v = CAR[k] if v ~= nil then return v end return base[k] end})
    e.nw = {}
    function e.SetSpike(s, p) s.nw.Spike = p end
    function e.GetSpike(s) return s.nw.Spike end
    function e.SetMotor(s, v) s.nw.Motor = v end
    function e.SetPitch(s, v) s.nw.Pitch = v end
    function e.SetPsxVel(s, v) s.nw.PsxVel = v end
    function e.SetOwner() end
    function e.SetMoveType() end
    function e.SetSolid() end
    function e.SetCollisionBounds() end
    function e.SetCollisionGroup() end
    function e.DrawShadow() end
    function e.NextThink() end
    function e.Spawn(s) s:Initialize() end
    return e
  end
  SpikeGmod.SpawnSlingShot = function(owner, kind, o) W.blasts[#W.blasts + 1] = {owner, kind, o}
    return W.add_ent("spike_slingback_shot", {shot = {kind = kind}}) end
  local IN = dofile(L .. "input_sv.lua")
  local p = W.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool, mt.SetNWEntity = mt.SetNWString, mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.GetNWEntity = mt.GetNWBool
  p.eye = {p = 0, y = 0, r = 0}
  p.pos = vec(0, 0, 0)
  p:Give("spike_rccar")
  local function msg(m, look)
    rd = {1, (m or 0) > 0 and 64 or 0, look or 0, look or 0, 0, m or 0, 0}
    recv["spikegmod_gesture"](0, p)
  end
  local function press() recv["spikegmod_rccar"](0, p) end
  return W, IN, p, msg, press
end

-- run the car's 30 Hz ticks for n ticks
local function run(W, car, n, every)
  for _ = 1, n do
    if every then every() end
    W.ctime = W.ctime + 1 / 30
    if IsValid(car) then car:Think() end
  end
end

function T.put_down_needs_the_remote_and_plays_46()
  local W, IN, p, _, press = setup()
  p.wep = setmetatable({class = "spike_club", idx = 901}, getmetatable(p))
  press(); eq(p.SpikeRCCarEnt, nil, "not holding the remote")
  p:Give("spike_rccar")
  W.ctime = W.ctime + 0.1                 -- one press a tick at most
  press()
  local car = p.SpikeRCCarEnt
  assert(IsValid(car)); eq(p.nw.SpikeRCCar, car)
  eq(W.snd[#W.snd], "rccar_put")
  W.ctime = W.ctime + 0.1
  press(); eq(p.SpikeRCCarEnt, car, "still launching: nothing (EXE +0x78 > 0)")
  run(W, car, 10)
  W.ctime = W.ctime + 0.1
  press()
  assert(p.SpikeRCCarEnt ~= car and car.removed, "the old car is taken away, a new one put down")
  W.class = 12; W.ctime = W.ctime + 0.1
  local c2 = p.SpikeRCCarEnt
  for _ = 1, 10 do W.ctime = W.ctime + 1 / 30; c2:Think() end
  press(); eq(p.SpikeRCCarEnt, c2, "swimming (posture 0xC): refused")
  W.run("PlayerSpawn", p); assert(c2.removed and p.SpikeRCCarEnt == nil, "a respawn takes it away")
  IN = IN
end

function T.stick_is_read_fresh_only()
  local W, IN, p, msg = setup()
  msg(100, 45)
  local m, look = IN.RCCarStick(p); eq(m, 100); eq(look, 45)
  W.ctime = W.ctime + IN.STALE + 0.1
  m = IN.RCCarStick(p); eq(m, 0, "a silent client: centred")
end

function T.launch_then_drive_at_41_a_tick()
  local W, IN, p, msg, press = setup()
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)
  near(car.pos.x, 160 / 4, 1e-6, "launched 160 PSX ahead (10 x 16)")
  eq(car.pos.z, 0, "sits on the floor")
  local x0 = car.pos.x
  run(W, car, 30, function() msg(125, 0) end)
  eq(car.car.vx, 41)
  local x1 = car.pos.x
  run(W, car, 1, function() msg(125, 0) end)
  near(car.pos.x - x1, 41 / 4, 1e-6, "41 PSX = 10.25 u a tick")
  assert(x1 > x0)
  eq(car.nw.Motor, true); assert(car.nw.Pitch > 0xD00)
  -- stick released: brakes 4 a tick, then the motor stops
  run(W, car, 12, function() msg(0, 0) end)
  eq(car.car.vx, 0); eq(car.nw.Motor, false)
end

function T.turns_toward_the_stick_and_hits_when_fast()
  local W, IN, p, msg, press = setup()
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)
  local mon = W.add_ent("spike_monkey", {SpikeMonkey = true, pos = vec(160, 0, 0)})
  function mon.GetCaught() return false end
  run(W, car, 20, function() msg(125, 0) end)
  assert(#W.hits >= 1, "the monkey in the way got the stun body")
  eq(W.hits[1][1], mon); eq(W.hits[1][2], 0x22)
  local n = #W.hits
  run(W, car, 3, function() msg(125, 0) end)
  eq(#W.hits, n, "once per 30 ticks")
  run(W, car, 4, function() msg(125, 90) end)
  near(car.car.yaw, 90, 1e-9, "29.97 deg a tick: 90 on the fourth")
end

function T.wall_stops_the_car_but_not_its_velocity()
  local W, IN, p, msg, press = setup({wallX = 120})
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 40, function() msg(125, 0) end)
  near(car.pos.x, 120 - 16, 1e-6, "against the wall (box radius 16 u)")
  eq(car.car.vx, 41, "the engine keeps pushing (EXE: walls do not change the velocity)")
end

function T.parked_when_the_remote_is_put_away()
  local W, IN, p, msg, press = setup()
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)
  run(W, car, 20, function() msg(125, 0) end)
  p.wep = setmetatable({class = "spike_club", idx = 901}, getmetatable(p))
  local x = car.pos.x
  run(W, car, 5)
  eq(car.pos.x, x); assert(not car.removed)
end

function T.water_takes_it_after_31_ticks()
  local W, IN, p, msg, press = setup()
  W.waterX = 100
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)
  local n = 0
  while not car.removed and n < 200 do run(W, car, 1, function() msg(125, 0) end); n = n + 1 end
  assert(car.removed)
  local has = {}
  for _, s in ipairs(W.snd) do has[s] = true end
  assert(has.rccar_splash and has.rccar_poof)
end

function T.enemy_hit_blasts()
  local W, IN, p, msg, press = setup()
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)
  car:EnemyHit()
  run(W, car, 1)
  assert(car.removed); eq(#W.blasts, 1); eq(W.blasts[1][1], p, "the blast is Spike's"); eq(W.blasts[1][2], 2)
end

-- ---------------------------------------------------------------- helper/rcblast: hits that blow the car up
-- the real catch.lua (club / net hit tests, SlingHit) on this stub
local function realCatch(W)
  MASK_SHOT = 3
  GetConVar = function(n) if n == "spike_pvp" then return {GetBool = function() return false end} end end
  timer.Create = function() end
  local mkang = Angle
  Angle = function(pi, y, r)
    local a = mkang(pi, y, r)
    a.Forward = function(self) return vec(math.cos(math.rad(self.y)), math.sin(math.rad(self.y)), 0) end
    return a
  end
  dofile(L .. "catch.lua")
  return SpikeGmod.Catch
end

local function carOut(W, p, press)
  press()
  local car = p.SpikeRCCarEnt
  run(W, car, 10)                                  -- launched: 40 u ahead of Spike (facing 0)
  return car
end

local function blewUp(W, car, n0)
  run(W, car, 1)
  assert(car.removed, "the car is gone")
  eq(#W.blasts, (n0 or 0) + 1, "the kind-6 blast")
  local has = {}
  for _, s in ipairs(W.snd) do has[s] = true end
  assert(has.rccar_poof, "sound 121")
  local fx = false
  for _, f in ipairs(W.fx) do if f == "Explosion" then fx = true end end
  assert(fx, "effect 0x102")
end

function T.club_blade_blows_up_its_owners_car_and_a_new_one_can_be_put_down()
  local W, IN, p, msg, press = setup()
  local Catch = realCatch(W)
  local car = carOut(W, p, press)
  near(car.pos.x, 40, 1e-6)
  Catch.HitTest(p, "club", {yaw = 0, vol = "club_f4", done = {}})
  Catch.HitTest(p, "club", {yaw = 0, vol = "club_f5", done = {}})
  assert(not car.pendingHit, "club:5 frames 4 / 5 swing over a car on the ground")
  Catch.HitTest(p, "club", {yaw = 0, vol = "club_f6", done = {}})
  assert(car.pendingHit, "the frame-6 blade bodies reach it (EXE 0x8007C468, kind 6)")
  blewUp(W, car)
  W.ctime = W.ctime + 0.1
  press()
  assert(IsValid(p.SpikeRCCarEnt) and p.SpikeRCCarEnt ~= car, "the remote puts a new car down at once")
end

function T.spin_and_crawl_swing_blow_it_up_the_net_does_not()
  local W, IN, p, msg, press = setup()
  local Catch = realCatch(W)
  local car = carOut(W, p, press)
  Catch.HitTest(p, "net", {yaw = 0, vol = "net_f9", done = {}})
  Catch.HitTest(p, "net", {yaw = 0, vol = "crawl_net", done = {}})
  assert(not car.pendingHit, "the net (kind 8) only reaches monkeys")
  Catch.HitTest(p, "club", {yaw = 180, vol = "spin", done = {}})
  assert(car.pendingHit, "the spin ring, facing away")
  car.pendingHit = nil
  Catch.HitTest(p, "club", {yaw = 0, vol = "crawl_club", done = {}})
  assert(car.pendingHit, "the crawl swing")
  blewUp(W, car)
end

function T.another_players_club_and_gmod_damage()
  local W, IN, p, msg, press = setup()
  local Catch = realCatch(W)
  local car = carOut(W, p, press)
  local b = W.add_player("tb_b", true)
  b.pos = vec(-10, 0, 0); b.eye = {p = 0, y = 0, r = 0}
  p.pos = vec(-5000, 0, 0)                         -- the owner walked off (players: another test's business)
  Catch.HitTest(b, "club", {yaw = 0, vol = "club_f6", done = {}})
  assert(car.pendingHit, "CHOICE: another player's club, pvp off (the monkey-attack rule)")
  car.pendingHit = nil
  car:OnTakeDamage({GetAttacker = function() return p end})
  assert(not car.pendingHit, "the owner's GMod damage (e.g. his explosive's blast): no")
  car:OnTakeDamage({GetAttacker = function() return b end})
  assert(car.pendingHit, "anyone else's bullets / explosions: yes")
end

function T.sling_pellet_finds_the_car_and_does_not_ricochet_off_it()
  local W, IN, p, msg, press = setup()
  local Catch = realCatch(W)
  local car = carOut(W, p, press)
  local keep = SpikeGmod.SpawnSlingShot
  ENT = {}
  dofile("addon/spikegmod/lua/entities/spike_slingback_shot.lua")
  local SHOT = ENT
  ENT = nil
  SpikeGmod.SpawnSlingShot = keep
  GetConVar = function(n) return {GetBool = function() return false end} end
  local pel = setmetatable({Spike = p, done = {}}, {__index = SHOT})
  local env = pel:Env()
  eq(env.hit({x = 40 + 31, y = 0, z = 20}, 16), car, "pellet r 64 PSX vs the car body: < 32 u across, < 24 u up")
  eq(env.hit({x = 40 + 33, y = 0, z = 20}, 16), nil)
  pel.done[car] = true
  eq(env.hit({x = 40, y = 0, z = 8}, 16), nil, "each target once")
  -- the world trace skips the car's box (it is a body, not a wall)
  local seen
  util.TraceLine = function(t) seen = t.filter return {Hit = false} end
  env.trace({x = 0, y = 0, z = 20}, {x = 80, y = 0, z = 20})
  eq(seen(car), false, "the car is not a wall")
  eq(seen(W.add_ent("prop_physics", {})), true)
  eq(Catch.SlingHit(p, car, 0xD02, {source = "pellet"}), "car", "the owner's pellet blows it up")
  assert(car.pendingHit)
  car.pendingHit = nil
  eq(Catch.SlingHit(p, car, 0xE36, {source = "blast"}), nil, "the explosive's blast (kind 17) never reaches it")
  assert(not car.pendingHit)
end

function T.monkey_tantrum_and_other_cars_bodies()
  local W, IN, p, msg, press = setup()
  local car = carOut(W, p, press)
  local A = dofile(L .. "core/monkey_attack.lua")
  local mon = {}
  -- tantrum body: 16 u above the monkey, r 50 u: a car within 66 u across
  eq(SpikeGmod.RCCarAttack(mon, {x = 40 + 70, y = 0, z = A.PULSE_UP, r = A.PULSE_RADIUS}, "tantrum"), 0)
  eq(SpikeGmod.RCCarAttack(mon, {x = 40 + 60, y = 0, z = A.PULSE_UP, r = A.PULSE_RADIUS}, "tantrum"), 1)
  assert(car.pendingHit)
  car.pendingHit = nil
  eq(SpikeGmod.RCCarAttack(mon, {x = 40, y = 0, z = 8, r = 30}, "body"), 0, "bodies do not hit bodies")
  eq(SpikeGmod.RCCarAttack(mon, {x = 40, y = 0, z = 8, r = 30}, "net"), 0)
  -- a second player's car in the fast car's body (kind 6, owner car 1): car 2 blows, car 1 not (its own body)
  local b = W.add_player("tb_b", true)
  b.model = SpikeGmod.MODELS.spike
  local car2 = SpikeGmod.SpawnRCCar(b)
  car2.pos = vec(60, 0, 0)
  b.pos = vec(5000, 0, 0)
  car.car.vx = 41
  car:BodyHits({up = 32, r = 80, attack = 0x22}, car.pos)
  assert(car2.pendingHit and not car.pendingHit)
end

function T.monkey_bullet_passing_the_car_blows_it_up()
  local W, IN, p, msg, press = setup()
  local car = carOut(W, p, press)
  p.pos = vec(-5000, 0, 0)
  SpikeGmod.MonkeyAttack = dofile(L .. "core/monkey_attack.lua")
  ENT = {}
  dofile("addon/spikegmod/lua/entities/spike_attack_shot.lua")
  local SHOT = ENT
  ENT = nil
  local hurt = {}
  SpikeGmod.MonkeyHurt = function(ply) hurt[#hurt + 1] = ply; if ply.SpikeRCCar then ply:EnemyHit() end end
  SpikeGmod.MonkeySound = function() end
  local mon = {}
  local shot = setmetatable({Monkey = mon, nextTick = W.ctime, shot = SpikeGmod.MonkeyAttack.new_shot("bullet",
    {x = 0, y = 0, z = 20}, {x = 32, y = 0, z = 0})}, {__index = SHOT})
  for _, k in ipairs({"SetPos", "SetAngles", "NextThink", "Remove"}) do shot[k] = function() end end
  V.Angle = V.Angle or function() return {} end
  shot:Think()
  eq(#hurt, 1, "a bullet aimed at Spike that passes through the car hits it (kind-6 body, EXE 0x80059AE4)")
  eq(hurt[1], car); assert(car.pendingHit and shot.shot.dead)
  blewUp(W, car)
end

-- [helper/dispenser] catch.lua sends club volumes and SlingHit to a cookie dispenser (never the net, never a blast)
function T.club_and_pellet_reach_a_cookie_dispenser()
  local W, IN, p = setup()
  local Catch = realCatch(W)
  SpikeGmod.DispenserCore = dofile(L .. "core/dispenser.lua")
  SpikeGmod.DispenserHit = function(by, e, src) return e:GadgetHit(by, src) end
  local d = W.add_ent("spike_cookie_dispenser")
  d.pos = vec(40, 0, 0); d.SpikeDispenser = true
  local got = {}
  d.GadgetHit = function(_, by, src) got[#got + 1] = src return true end
  Catch.HitTest(p, "net", {yaw = 0, vol = "net_f9", done = {}})
  eq(#got, 0, "the net (kind 8) never")
  local done = {}
  Catch.HitTest(p, "club", {yaw = 0, vol = "club_f6", done = done})
  eq(got[1], "club"); assert(done[d], "once per swing")
  Catch.HitTest(p, "club", {yaw = 180, vol = "spin", done = {}})
  eq(got[2], "spin")
  eq(Catch.SlingHit(p, d, 0xD02, {source = "pellet"}), "dispenser")
  eq(got[3], "pellet")
  eq(Catch.SlingHit(p, d, 0xE36, {dtype = "blast"}), nil, "the blast (kind 17) never")
  eq(#got, 3)
  SpikeGmod.DispenserCore, SpikeGmod.DispenserHit = nil, nil
end

return T
