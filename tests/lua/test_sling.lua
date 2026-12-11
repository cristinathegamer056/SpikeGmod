-- Slingback Shooter: the vanilla rules (core/gadget_rules.lua M.SLING*), the pull / aim / release machine
-- (core/swing.lua stepSling) and the server glue (spikegmod/input_sv.lua) on the GMod stub. docs/slingback.md.
local G = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")
local W = dofile("addon/spikegmod/lua/spikegmod/core/swing.lua")
local Ge = dofile("addon/spikegmod/lua/spikegmod/core/gesture.lua")
local T = {}

local function near(a, b, e) return math.abs(a - b) <= (e or 1e-6) end

-- ------------------------------------------------------------------------------------------------ rules
function T.test_numbers_are_the_vanilla_ones()
  local S = G.SLING
  assert(near(S.SPEED, 51.2) and S.LIFE == 30 and S.LIFE_HOMING == 90 and S.MAX == 4)
  assert(near(S.RADIUS, 16) and near(S.UP, 20.5) and near(S.SPREAD, 14.94140625))
  assert(near(S.AIM_CHORD, 400 / 4096) and S.LOCK_MAX == 3)
  assert(G.SLING_KIND[1].attack == 0xD02 and G.SLING_KIND[2].attack == 0xE36 and G.SLING_KIND[3].attack == 0xF24)
  assert(G.SLING_SOUNDS[G.SLING_KIND[1].hit] == "sling_hit" and G.SLING_SOUNDS[G.SLING_KIND[1].wall] == "sling_wall")
end

function T.test_attack_words_map_to_the_monkey_reactions()
  assert(G.attack_effect(0xD02) == "flinch")      -- normal pellet: & 0xF0 = 0x00
  assert(G.attack_effect(0xF24) == "stun")        -- homing: 0x20
  assert(G.attack_effect(0xE36) == "long_stun")   -- explosive and its blast: 0x30
end

function T.test_ammo_kinds_and_cycle()
  local a = {type = 0, [1] = 2, [2] = 0}
  assert(G.sling_fire_kind(a) == 1 and a[1] == 2)              -- type 0: normal, nothing taken
  assert(G.sling_cycle(a) == 1)
  assert(G.sling_fire_kind(a) == 2 and a[1] == 1)              -- explosive takes one
  assert(G.sling_fire_kind(a) == 2 and a[1] == 0)
  assert(G.sling_fire_kind(a) == 1)                            -- empty -> normal
  assert(G.sling_cycle(a) == 2 and G.sling_fire_kind(a) == 1)  -- no homing shots -> normal
  assert(G.sling_cycle(a) == 0)                                -- wraps (type + 1) % 3
end

function T.test_autoaim_cone_and_nearest()
  local feet, f = {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0}
  local tg = {{pos = {x = 500, y = 20, z = 32}}, {pos = {x = 300, y = 10, z = 32}}, {pos = {x = 100, y = 60, z = 32}}}
  -- 3: 31 deg off -> out; 2: 2 deg / 6 deg vertical (halved) -> in and nearest of the two in the cone
  assert(G.sling_autoaim(feet, f, tg) == 2)
  local d, i = G.sling_dir(feet, f, tg)
  assert(i == 2 and near(d.x * d.x + d.y * d.y + d.z * d.z, 1) and d.y > 0 and d.z > 0)
  local d2, i2 = G.sling_dir(feet, f, {})
  assert(i2 == nil and d2.x == 1 and d2.y == 0)
  -- the vertical part counts half: 9 deg straight above is inside (chord 0.157 / 2 < 0.098) ...
  assert(G.sling_autoaim(feet, f, {{pos = {x = 100, y = 0, z = 100 * math.tan(math.rad(9))}}}) == 1)
  -- ... 9 deg to the side is not
  assert(G.sling_autoaim(feet, f, {{pos = {x = 100, y = 100 * math.tan(math.rad(9)), z = 0}}}) == nil)
end

function T.test_flight_lifetime_and_distance()
  local s = G.sling_new(1, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  local n, ev = 0, nil
  repeat ev = G.sling_tick(s, {}); n = n + 1 until s.dead
  assert(n == 30 and ev[1][1] == "timeout")
  assert(near(s.pos.x, 29 * 51.2), s.pos.x)                   -- moves 29 times: ~1485 u (5939 PSX)
end

function T.test_hit_wall_and_ricochet()
  -- a monkey 3 ticks out: hit event, then the normal pellet ricochets back and up and falls
  local s = G.sling_new(1, {x = 0, y = 0, z = 50}, {x = 1, y = 0, z = 0})
  local who = {}
  local env = {hit = function(p, r) if p.x > 140 then return who end end, ground = function() return 0 end,
               rand = function() return 0.5 end}
  local ev = G.sling_tick(s, env); assert(#ev == 0)
  ev = G.sling_tick(s, env); assert(#ev == 0)
  ev = G.sling_tick(s, env)
  assert(ev[1][1] == "hit" and ev[1][2] == who and s.state == "rico")
  assert(near(s.vel.x, -51.2 / 8) and near(s.vel.z, 32 * 0.25))   -- -v/8, up (rand 0.5 -> 32 PSX)
  local bounced, t = false, 0
  repeat
    ev = G.sling_tick(s, env); t = t + 1
    for _, e in ipairs(ev) do if e[1] == "bounce" then bounced = true end end
  until s.dead
  assert(t <= 60 and s.pos.x < 153.6)
  -- a wall: stays where it was (wall event at the old position)
  local s2 = G.sling_new(3, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  ev = G.sling_tick(s2, {trace = function() return true end})
  assert(ev[1][1] == "wall" and ev[1][2].x == 0 and ev[2][1] == "gone" and s2.dead)
end

function T.test_explosive_blast_grows()
  local s = G.sling_new(2, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  local ev = G.sling_tick(s, {hit = function() return {} end})
  assert(ev[1][1] == "hit" and ev[2][1] == "explode" and s.state == "blast")
  local radii = {}
  repeat
    ev = G.sling_tick(s, {})
    if ev[1][1] == "blast" then radii[#radii + 1] = ev[1][2] end
  until s.dead
  assert(#radii == 9 and near(radii[1], 12) and near(radii[9], 108))   -- 48 * t PSX, t = 1..9
end

function T.test_homing_turns_toward_its_target()
  local s = G.sling_new(3, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0}, true)
  assert(s.life == 90 and near(s.vel.z, 15))
  local env = {target = {x = 0, y = 400, z = 0}}
  for _ = 1, 20 do G.sling_tick(s, env) end
  assert(s.vel.y > 0 and math.abs(s.vel.x) <= 24 and math.abs(s.vel.y) <= 24 + 1e-9)
end

function T.test_lock_slots()
  local L = {}
  assert(G.sling_lock(L, "a") and not G.sling_lock(L, "a"))
  assert(G.sling_lock(L, "b") and G.sling_lock(L, "c") and not G.sling_lock(L, "d"))
  assert(#L == 3)
end

-- ------------------------------------------------------------------------------------------------ machine
local function run(sw, inputs)
  local log = {}
  for _, inp in ipairs(inputs) do
    W.step(sw, inp)
    log[#log + 1] = {seq = sw.seq or "", fire = sw.fire, facing = sw.facing}
  end
  return log
end
local function rep(list, n, inp) for _ = 1, n do list[#list + 1] = inp end return list end
local function runs(log)
  local out, cur = {}, nil
  for _, l in ipairs(log) do
    if cur and cur[1] == l.seq then cur[2] = cur[2] + 1 else cur = {l.seq, 1}; out[#out + 1] = cur end
  end
  local s = {}
  for _, r in ipairs(out) do s[#s + 1] = r[1] .. "x" .. r[2] end
  return table.concat(s, " ")
end

function T.test_pull_aim_release_fires_once()
  local sw = W.new("sling", 0)
  local ins = rep({}, 20, {held = true, look = 180})   -- stick pulled toward -x: Spike aims +x (no turn needed)
  rep(ins, 14, {held = false, look = 180})
  local log = run(sw, ins)
  local s = runs(log)
  -- latency 1, then 128 x4, 129 x1, 130 x6, 131 until the release arrives, 132 x10, idle
  assert(s == "x1 sling_pull_startx4 sling_pullx1 sling_stretchx6 sling_aimx9 sling_firex10 x3", s)
  local fires = 0
  for i, l in ipairs(log) do if l.fire then fires = fires + 1; assert(l.seq == "sling_fire" and i == 22) end end
  assert(fires == 1)
end

function T.test_letting_go_in_129_cancels()
  local sw = W.new("sling", 0)
  local ins = rep({}, 5, {held = true, look = 180})
  rep(ins, 10, {held = false})
  local log = run(sw, ins)
  local s = runs(log)
  assert(s == "x1 sling_pull_startx4 sling_pullx1 x9", s)
  for _, l in ipairs(log) do assert(not l.fire) end
end

function T.test_aim_loops_without_a_time_limit()
  local sw = W.new("sling", 0)
  local log = run(sw, rep({}, 200, {held = true, look = 180}))
  assert(log[#log].seq == "sling_aim" and not log[#log].fire)
end

function T.test_turns_away_from_the_stick_at_vanilla_speed()
  local sw = W.new("sling", 0)
  local log = run(sw, rep({}, 30, {held = true, look = 0}))   -- stick along the facing: Spike turns around
  -- tick 1 = latency, tick 2 enters 128, then 4.921875 deg per tick (EXE 0x38 / 4096 turn)
  assert(near(math.abs(log[3].facing), 4.921875), log[3].facing)
  assert(near(math.abs(log[11].facing), 9 * 4.921875), log[11].facing)
  local sw2 = W.new("sling", 0)
  local l2 = run(sw2, rep({}, 60, {held = true, look = 90}))
  assert(near(l2[#l2].facing, -90) or near(l2[#l2].facing, 270), l2[#l2].facing)
end

function T.test_crouch_needs_a_back_push()
  local sw = W.new("sling", 0)
  local log = run(sw, rep({}, 5, {held = true, look = 90, crouch = true}))
  assert(runs(log) == "x5", runs(log))                  -- crouching, stick sideways: nothing (row 17 needs cond 33)
  local ins = {{held = true, look = 180, crouch = true, backPush = true}}
  rep(ins, 40, {held = true, look = 180, crouch = true})
  rep(ins, 14, {held = false, crouch = true})
  local log2 = run(sw, ins)
  local s = runs(log2)
  assert(s == "x1 sling_crouch_pullx10 sling_crouch_aimx31 sling_crouch_firex12 x1", s)
  local fires = 0
  for _, l in ipairs(log2) do if l.fire then fires = fires + 1; assert(l.seq == "sling_crouch_fire") end end
  assert(fires == 1)
  assert(Ge.isBackPush(180, 0) and not Ge.isBackPush(90, 0) and not Ge.isBackPush(0, 0))
end

-- ------------------------------------------------------------------------------------------------ server glue
local Stubs = dofile("tests/lua/tb_stubs.lua")
local function setup()
  local Wd = Stubs.install("sv")
  local L = "addon/spikegmod/lua/spikegmod/"
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GadgetRules = G
  SpikeGmod.GestureOn = function() return true end
  SpikeGmod.Catch = {HitTest = function() end}
  local shots, played = {}, {}
  SpikeGmod.SpawnSlingShot = function(owner, kind, origin, dir, target)
    local e = {kind = kind, origin = origin, dir = dir, target = target, IsValid = function() return true end}
    shots[#shots + 1] = e
    return e
  end
  SpikeGmod.SoundEvents = {SendSounds = function(_, _, list) for _, n in ipairs(list) do played[#played + 1] = n end end}
  local recv = {}
  util = {AddNetworkString = function() end}
  net = {Receive = function(n, fn) recv[n] = fn end, ReadUInt = function() end, ReadFloat = function() end}
  bit = bit or require("bit")
  RealTime = function() return Wd.clock end
  local IN = dofile(L .. "input_sv.lua")
  local p = Wd.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool = mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.Crouching = function() return false end
  p.eye = Angle(0, 90, 0)
  p:Give("spike_slingback")
  return Wd, IN, p, shots, played, recv
end

function T.test_server_pull_and_release_spawns_a_pellet()
  local Wd, IN, p, shots, played, recv = setup()
  for _ = 1, 2 do Wd.tick(1 / 30 + 1e-6) end
  -- drive the record as the client message would: stick held, then released
  local d
  for i = 1, 40 do
    IN._rec(p).held, IN._rec(p).look, IN._rec(p).netTime = i <= 20, 270, Wd.ctime or 0
    Wd.tick(1 / 30 + 1e-6)
  end
  d = IN.Debug(p)
  assert(#shots == 1 and shots[1].kind == 1, #shots)
  assert(d.sling.last and d.sling.last.kind == 1 and d.sling.last.fired == 1)
  assert(near(shots[1].origin.z - p.pos.z, 20.5))
  -- ammo button: cycles the type and plays the vanilla sound 3
  recv["spikegmod_sling_ammo"](0, p)
  assert(p.nw.SpikeSlingType == 1 and played[#played] == "sling_ammo")
end

-- ------------------------------------------------------------------------------------------------ L2 targeting
function T.test_targeting_look_down_limit_and_view()
  local C = dofile("addon/spikegmod/lua/spikegmod/core/camera.lua")
  assert(C.LOOK.TY_MAX_SLING == 0x400 and C.LOOK.TY_MAX == 0x734)
  local lk = C.lookNew({x = 0, y = 0, z = 0}, {x = 4096, z = 0}, true)
  local plain = C.lookNew({x = 0, y = 0, z = 0}, {x = 4096, z = 0})
  for _ = 1, 60 do C.lookStep(lk, 0, 1); C.lookStep(plain, 0, 1) end   -- stick up = look down
  assert(lk.ty == 0x400 - 2 and plain.ty == 0x734 - 2, lk.ty .. " " .. plain.ty)   -- eased into the clamp
end

function T.test_targeting_no_stick_turn_no_crouch_row()
  local sw = W.new("sling", 0)
  local log = run(sw, rep({}, 30, {held = true, look = 0, target = true}))
  for _, l in ipairs(log) do assert(l.facing == 0, l.facing) end      -- the view turns Spike, not the stick
  assert(log[#log].seq == "sling_aim")
  local sw2 = W.new("sling", 0)
  local l2 = run(sw2, rep({}, 10, {held = true, look = 180, crouch = true, backPush = true, target = true}))
  assert(runs(l2) == "x10", runs(l2))
end

function T.test_look_ref_points_at_the_camera_target()
  -- level view along +x: target 512 u ahead, 50 u up from the feet -> 5.6 deg up
  local r = G.sling_look_ref({x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  assert(near(math.deg(math.atan(r.z / r.x)), math.deg(math.atan(50 / 512)), 1e-6))
  -- pitched 20 deg down: target 512 ahead, 50 - 512 tan 20 below the feet line
  local a = math.rad(-20)
  local r2 = G.sling_look_ref({x = 0, y = 0, z = 0}, {x = math.cos(a), y = 0, z = math.sin(a)})
  assert(near(r2.z / r2.x, (50 + 512 * math.tan(a)) / 512, 1e-9))
end

function T.test_server_targeting_fires_along_the_view_with_pitch()
  local Wd, IN, p, shots = setup()
  p.eye = Angle(-30, 45, 0)                 -- GMod pitch -30 = looking 30 deg up, yaw 45
  local A = getmetatable(p.eye).__index
  A.Forward = A.Forward or function(a)      -- GMod Angle:Forward (the stub has none)
    local pr, yr = math.rad(a.p), math.rad(a.y)
    return Vector(math.cos(pr) * math.cos(yr), math.cos(pr) * math.sin(yr), -math.sin(pr))
  end
  IN.SetTargeting(p, true)
  for i = 1, 40 do
    IN._rec(p).held, IN._rec(p).look, IN._rec(p).netTime = i <= 20, 90, Wd.ctime or 0
    Wd.tick(1 / 30 + 1e-6)
  end
  assert(#shots == 1, #shots)
  local d, f = shots[1].dir, p.eye:Forward()
  assert(near(d.x, f.x, 1e-6) and near(d.y, f.y, 1e-6) and near(d.z, f.z, 1e-6), d.z)
  assert(near(p.nw.SpikeFacing, 45), p.nw.SpikeFacing)
  assert(IN.Debug(p).sling.targeting == true)
end

-- ------------------------------------------------------------------------------------------------ ammo (helper/ammohud)
-- EXE fire 0x8007AA98: type 1 / 2 with shots left -> kind 2 / 3 and one shot taken; an empty selected type -> kind 1,
-- nothing taken, the type stays (R3 cycles through empty types too, 0x8007AD48).
function T.test_server_ammo_kinds_take_one_shot_each()
  local Wd, IN, p, shots = setup()
  local r, a = IN._rec(p), IN.SlingAmmo(p)
  a[1], a[2], a.type = 2, 1, 1
  local function fire() r.shots = {}; local n0 = #shots; IN.SlingFire(p, r, {facing = 0}); return n0 end
  local n0 = fire()
  assert(#shots == n0 + 1 and shots[#shots].kind == 2, "explosive pellet")
  assert(a[1] == 1 and p.nw.SpikeSlingAmmo1 == 1 and a.type == 1)
  a.type = 2
  n0 = fire()
  assert(#shots == n0 + 3, "homing fires 3 pellets, got " .. (#shots - n0))
  for i = n0 + 1, #shots do assert(shots[i].kind == 3) end
  assert(a[2] == 0 and p.nw.SpikeSlingAmmo2 == 0, "one homing shot taken for the 3 pellets")
  n0 = fire()                                               -- homing empty -> normal, nothing taken, type kept
  assert(#shots == n0 + 1 and shots[#shots].kind == 1 and a.type == 2 and a[1] == 1 and a[2] == 0)
  a.type = 1
  fire(); fire()                                            -- the last explosive, then empty -> normal
  assert(shots[#shots - 1].kind == 2 and shots[#shots].kind == 1 and a[1] == 0 and p.nw.SpikeSlingAmmo1 == 0)
end

-- the cycle runs through empty types (vanilla: no skip), and the NW ints follow
function T.test_server_cycle_includes_empty_types()
  local Wd, IN, p, shots, played, recv = setup()
  local a = IN.SlingAmmo(p)
  a[1], a[2] = 0, 0
  for want = 1, 3 do
    Wd.ctime = Wd.ctime + 1
    recv["spikegmod_sling_ammo"](0, p)
    assert(p.nw.SpikeSlingType == want % 3, p.nw.SpikeSlingType)
  end
end

-- picking the slingback resets the type to normal (0x8007ADB4); a respawn keeps the counts (save block 0x80095E08)
function T.test_server_select_resets_type_respawn_keeps_counts()
  local Wd, IN, p = setup()
  local a = IN.SlingAmmo(p)
  a[1], a[2], a.type = 3, 4, 2
  IN._rec(p).locks = {"m1"}
  IN.SlingSelect(p)
  assert(a.type == 0 and p.nw.SpikeSlingType == 0 and #IN._rec(p).locks == 0)
  assert(a[1] == 3 and a[2] == 4 and p.nw.SpikeSlingAmmo1 == 3 and p.nw.SpikeSlingAmmo2 == 4)
  Wd.hooks.PlayerSpawn.spikegmod_sling_ammo(p)
  assert(IN.SlingAmmo(p) == a and a[1] == 3 and a[2] == 4 and p.nw.SpikeSlingAmmo2 == 4)
end

-- the pellets themselves differ by kind: explosive -> blast, homing -> curves to its lock, normal -> ricochet
function T.test_kinds_end_differently()
  local hit = {hit = function() return {} end, rand = function() return 0.5 end}
  local s1 = G.sling_new(1, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  local e1 = G.sling_tick(s1, hit)
  assert(e1[1][1] == "hit" and s1.state == "rico" and s1.vel.x < 0)
  local s2 = G.sling_new(2, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  local e2 = G.sling_tick(s2, hit)
  assert(e2[2][1] == "explode" and s2.state == "blast")
  local s3 = G.sling_new(3, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0})
  local e3 = G.sling_tick(s3, hit)
  assert(e3[2][1] == "gone" and s3.dead)
  local straight = G.sling_new(3, {x = 0, y = 0, z = 0}, {x = 1, y = 0, z = 0}, false)   -- no lock: straight, life 30
  G.sling_tick(straight, {target = {x = 0, y = 500, z = 0}})
  assert(straight.life == 29 and straight.vel.y == 0)
end

return T
