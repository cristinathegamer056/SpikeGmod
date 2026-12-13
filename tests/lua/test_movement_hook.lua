-- spikegmod/movement.lua (the Move hook) on a small engine stub: the usercmd -> core path, buttons as the engine
-- keeps them. Regression for tb_run7 "jump held: rise 135.8 (vanilla 95.5)": the hook read mv:KeyPressed(IN_JUMP)
-- but strips IN_JUMP from the move buttons, and the engine saves the stripped buttons as the next command's old
-- buttons (CPlayerMove::FinishMove), so a held button read as a new press on every command -> double jump.
local T = {}
local function eq_flag(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local IN_JUMP = 2
local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateConVar", "GetConVar", "FrameTime", "Vector", "NULL",
           "IsValid", "IN_JUMP", "IN_FORWARD", "IN_BACK", "IN_MOVELEFT", "IN_MOVERIGHT", "IN_WALK", "IN_SPEED",
           "MOVETYPE_WALK", "OBS_MODE_NONE", "bit", "util", "CONTENTS_WATER", "MOVETYPE_LADDER", "MASK_PLAYERSOLID",
           "IN_DUCK", "IN_RELOAD", "DamageInfo", "game", "DMG_DROWN", "include", "AddCSLuaFile"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks = {}
  local ok, err = pcall(function()
    bit = require("bit")
    include, AddCSLuaFile = nil, nil             -- reactions.lua is tested on its own (test_reactions_hook.lua)
    SERVER, CLIENT = true, false
    _G.IN_JUMP, IN_FORWARD, IN_BACK, IN_MOVELEFT, IN_MOVERIGHT, IN_WALK, IN_SPEED = 2, 8, 16, 512, 1024, 262144, 131072
    MOVETYPE_WALK, OBS_MODE_NONE = 2, 0
    NULL = {}
    hook = {Add = function(name, id, f) hooks[name] = f end}
    local cvars = {sv_gravity = 600, sv_friction = 8, sv_stopspeed = 100, spike_move = 1, spike_dive = 1}
    local function cvobj(n) return {GetBool = function() return (cvars[n] or 0) ~= 0 end,
                                     GetFloat = function() return cvars[n] or 0 end} end
    CreateConVar = function(n) return cvobj(n) end
    GetConVar = function(n) return cvobj(n) end
    FrameTime = function() return 1 / 66 end
    local V = {}
    V.__index = V
    V.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
    V.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
    V.__mul = function(a, k) if type(a) == "number" then a, k = k, a end return Vector(a.x * k, a.y * k, a.z * k) end
    function V:Dot(b) return self.x * b.x + self.y * b.y + self.z * b.z end
    Vector = function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
    CONTENTS_WATER, MOVETYPE_LADDER, MASK_PLAYERSOLID, IN_DUCK, DMG_DROWN = 32, 9, 0x201400B, 4, 16384
    IN_RELOAD = 8192
    -- world: water up to _G.WATER_TOP (z), no solids
    util = {PointContents = function(p) return (WATER_TOP and p.z < WATER_TOP) and CONTENTS_WATER or 0 end,
            TraceHull = function(t) return {HitPos = t.endpos, Fraction = 1} end}
    IsValid = function(e) return e ~= nil and e ~= NULL end
    SpikeGmod = {IsSpike = function() return true end,
                 MoveCore = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")}
    local M = dofile("addon/spikegmod/lua/spikegmod/movement.lua")
    fn(M, hooks)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

-- A player standing on flat ground at z 0, with DT slots and the engine's own button history.
local function newPlayer()
  local p = {dtf = {}, dti = {}, nw = {}, z = 0, vz = 0, old = 0, ground = true}
  function p:GetDTFloat(i) return self.dtf[i] or 0 end
  function p:SetDTFloat(i, v) self.dtf[i] = v end
  function p:GetDTInt(i) return self.dti[i] or 0 end
  function p:SetDTInt(i, v) self.dti[i] = v end
  function p:Alive() return true end
  function p:InVehicle() return false end
  function p:GetObserverMode() return 0 end
  function p:GetMoveType() return 2 end
  function p:WaterLevel() return 0 end
  function p:OnGround() return self.ground end
  function p:SetGroundEntity() self.ground = false end
  function p:Crouching() return false end
  function p:GetNWBool(_, d) return d end
  function p:GetNWString(_, d) return d end
  function p:GetNWFloat(_, d) return d end
  function p:GetInfoNum(_, d) return d end
  function p:GetGravity() return 1 end
  function p:GetHull() return Vector(-12, -12, 0), Vector(12, 12, 50) end
  function p:GetViewOffset() return Vector(0, 0, 44) end
  function p:GetPos() return Vector(0, 0, self.z) end
  return p
end

-- One usercmd through SetupMove -> Move hook -> engine air move (gravity halves around the move) -> FinishMove,
-- with mv:KeyPressed as the engine computes it (buttons & ~old buttons) and the old buttons saved from the FINAL
-- move buttons, as CPlayerMove::FinishMove does.
local function command(hooks, p, buttons)
  local mv = {buttons = buttons, old = p.old, vel = Vector(0, 0, p.vz)}
  function mv:GetButtons() return self.buttons end
  function mv:SetButtons(b) self.buttons = b end
  function mv:KeyDown(k) return bit.band(self.buttons, k) ~= 0 end
  function mv:KeyPressed(k) return bit.band(self.buttons, k) ~= 0 and bit.band(self.old, k) == 0 end
  function mv:GetVelocity() return self.vel end
  function mv:GetOrigin() return Vector(0, 0, p.z) end
  function mv:SetOrigin(o) p.z = o.z; p.swum = true end
  function mv:SetVelocity(v) self.vel = v end
  function mv:GetForwardSpeed() return 0 end
  function mv:GetSideSpeed() return 0 end
  function mv:SetForwardSpeed() end
  function mv:SetSideSpeed() end
  function mv:SetUpSpeed() end
  function mv:GetMoveAngles() return {y = 0} end
  function mv:GetAngles() return {y = 0} end
  p.swum = false
  local own = hooks.Move(p, mv)
  local dt, g = 1 / 66, 600
  if own then
    p.vz = mv.vel.z; p.old = mv.buttons
    return
  end
  if not p.ground then
    local vz = mv.vel.z - g * dt / 2
    p.z = p.z + vz * dt
    vz = vz - g * dt / 2
    if p.z <= 0 and vz <= 0 then p.z, vz, p.ground = 0, 0, true end
    mv.vel.z = vz
  else
    mv.vel.z = 0
  end
  p.vz = mv.vel.z
  hooks.FinishMove(p, mv)
  p.old = mv.buttons
end

local function jumpRun(holdCmds, pressAgainAt)
  local top, anims = 0, {}
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end              -- settle on the ground
    for i = 1, 200 do
      local b = (i <= holdCmds) and IN_JUMP or 0
      if pressAgainAt and i >= pressAgainAt then b = IN_JUMP end
      command(hooks, p, b)
      if p.z > top then top = p.z end
      local st = M.State(p); anims[st.anim] = true
      if i > 5 and p.ground then break end
    end
  end)
  return top, anims
end

function T.held_jump_never_double_jumps()
  -- button held for the whole jump (the test plan's "jump held" and a player keeping the button down)
  local top, anims = jumpRun(200)
  assert(not anims.djump_start and not anims.djump, "held jump double-jumped")
  -- vanilla held rise 382 PSX = 95.5 u (MEASURED); the engine stub's half-tick steps give a little slack
  assert(math.abs(top - 95.5) < 4, "held rise " .. top)
end

function T.tap_jump_is_the_low_jump()
  local top, anims = jumpRun(2)                             -- released before the end of jump_start
  assert(not anims.djump_start, "tap double-jumped")
  assert(math.abs(top - 54) < 4, "tap rise " .. top)
end

function T.new_press_near_the_top_still_double_jumps()
  -- held 0.25 s, released, pressed again at ~0.5 s (vy small): vanilla cond 0x26 accepts a NEW press
  local top, anims = jumpRun(16, 34)
  assert(anims.djump_start, "second press did not double-jump")
  assert(top > 95.5 + 20, "double jump adds height, top " .. top)
end

-- the core-level edge: holding presses once
function T.core_jump_button_edge()
  local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  local s = Mv.new(0)
  Mv.jumpButton(s, true); assert(s.jumpPending)
  s.jumpPending = false
  for _ = 1, 10 do Mv.jumpButton(s, true) end
  assert(not s.jumpPending, "holding pressed again")
  Mv.jumpButton(s, false); Mv.jumpButton(s, true); assert(s.jumpPending, "release + press is a new press")
end

-- Swimming (helper/moves): deep water -> the core's swim; tread water rises 10 PSX/tick (75 u/s, EXE/MEASURED) to the
-- surface and holds at waist depth (waterlevel 2: CHOICE); no engine move while swimming.
function T.swim_tread_rises_to_the_surface()
  WATER_TOP = 200
  local ok, err = pcall(withStubs, function(M, hooks)
    local p = newPlayer()
    p.z, p.ground = 100, false
    for _ = 1, 66 do command(hooks, p, 0) end
    local st = M.State(p)
    assert(st.anim == "swim_idle", st.anim)
    -- waist (z + 25) above 200 -> held: depth 2 => z in (150, 175]
    assert(p.z > 150 and p.z <= 176, "floats at waist depth, z " .. p.z)
    assert(p.swum, "own move")
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

-- Live bug (2026-12-10, gm_construct pool): floating at the surface counted as deep (eye test), the air drained and
-- Spike drowned at the surface. Now the zones come from the feet's depth under the surface (vanilla PSX: deep > 256
-- = 64 u, jump out <= 200 = 50 u, tread equilibrium 156 = 39 u), with Spike's real hull (50) and view (44).
function T.water_zones_from_the_feet_depth()
  local Core = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  local function z(f) local w = Core.waterZones(f) return (w.surface and "S" or "-") .. (w.deep and "D" or "-") end
  assert(z(0) == "S-" and z(156) == "S-" and z(200) == "S-", "tread / near the surface: surface, not deep")
  assert(z(201) == "--" and z(256) == "--", "between: neither (no jump out, air refills)")
  assert(z(257) == "-D" and z(512) == "-D", "deep: air drains")
  -- the tread height leaves the eyes (44 u above the feet) out of the water: 156 PSX = 39 u < 44
  assert(Core.TREAD_FEET / 4 < 44, "eyes above water while treading")
end

function T.feet_depth_is_measured_from_the_surface()
  WATER_TOP = 1000
  local ok, err = pcall(withStubs, function(M)
    local d = M.WaterFeetDepth(Vector(0, 0, 961))
    assert(math.abs(d - 156) <= 1, "39 u under -> 156 PSX, got " .. d)
    assert(M.WaterFeetDepth(Vector(0, 0, 1001)) == 0, "dry")
    assert(M.WaterFeetDepth(Vector(0, 0, 500)) == 512, "far under: capped, deep")
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

function T.floating_at_the_surface_keeps_the_air_and_can_jump_out()
  WATER_TOP = 1000
  local ok, err = pcall(withStubs, function(M, hooks)
    local p = newPlayer()
    p.z, p.ground = 900, false                              -- 100 u under: deep
    for _ = 1, 66 * 3 do command(hooks, p, 0) end           -- rises to the surface (75 u/s)
    local d = M.Debug(p)
    assert(d.anim == "swim_idle", d.anim)
    local zs = {}
    for _ = 1, 66 * 30 do command(hooks, p, 0); zs[#zs + 1] = p.z end   -- 30 s floating (more than the 20 s of air)
    d = M.Debug(p)
    assert(d.anim == "swim_idle", "still floating, not drowned: " .. d.anim)
    eq_flag(d.air, 600)
    local feet = WATER_TOP - p.z
    assert(math.abs(feet - 39) <= 2, "tread holds the feet ~39 u under (vanilla 156 PSX), got " .. feet)
    assert(p.z + 44 > WATER_TOP, "eyes above the water")
    local lo, hi = math.huge, -math.huge
    for i = #zs - 330, #zs do lo = math.min(lo, zs[i]); hi = math.max(hi, zs[i]) end
    assert(hi - lo < 1, "settled, no bobbing: " .. (hi - lo))
    local z0 = p.z
    for _ = 1, 4 do command(hooks, p, IN_JUMP) end
    local an = M.Debug(p).anim
    assert(an == "jump_start" or an == "jump", "jump out at the surface (cond 48), got " .. an)
    for _ = 1, 10 do command(hooks, p, IN_JUMP) end
    assert(p.z > z0 + 5, "leaves the water upward")
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

function T.deep_under_water_drains_the_air()
  WATER_TOP = 1000
  local ok, err = pcall(withStubs, function(M, hooks)
    local p = newPlayer()
    p.z, p.ground = 500, false
    for _ = 1, 66 do command(hooks, p, IN_DUCK) end         -- diving: stays deep
    local a = M.Debug(p).air
    assert(a and a < 600 and a >= 600 - 32, "air -1 per tick when deep, got " .. tostring(a))
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

function T.swim_stroke_speed()
  WATER_TOP = 1000
  local ok, err = pcall(withStubs, function(M, hooks)
    local Core = SpikeGmod.MoveCore
    local s = Core.new(0); s.anim = "swim"; s.pitch = 0; s.vx, s.vy, s.vz = 0, 0, 0
    local st = {dx = 1, dy = 0, m = 125, class = 8}
    for _ = 1, 40 do Core.swimTick(s, {stick = st, deep = true, surface = false}) end
    local x = Core.stepInts(s)
    assert(x == 20 or x == 21, "21 PSX/tick (pitch -18: cos 1.6 deg), got " .. x)
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

-- Swim controls (helper/react, user play-test 2026-12-10). EXE turn type 4 (0x800618DC): body pitch target with the
-- pad word 0x800E5478: bit 0x200 (L3) -> +0x300 (dive, 67.5 deg nose down) with or without the stick; no stick + R1/R2
-- (0x0A) -> -0x300 (rise); stick -> magnitude * 6 - 0x300 (light stick = steep rise, full stick = level); no stick ->
-- 0. Pitch moves 0x20 per tick. L3 reaches the server as IN_DUCK (input.lua) = the crouch key.
function T.l3_dives_under_water()
  WATER_TOP = 1000
  local ok, err = pcall(withStubs, function(M, hooks)
    local p = newPlayer()
    p.z, p.ground = 500, false                                -- deep (eyes under water)
    for _ = 1, 10 do command(hooks, p, 0) end
    local z0 = p.z
    local pitches = {}
    for _ = 1, 60 do command(hooks, p, IN_DUCK); pitches[#pitches + 1] = M.State(p).pitch end
    local st = M.State(p)
    assert(st.anim == "swim", "L3 alone starts the stroke (cond 64 false), got " .. st.anim)
    assert(st.pitch == 0x300, "dive pitch +0x300, got " .. tostring(st.pitch))
    assert(p.z < z0 - 20, "dives down: z " .. z0 .. " -> " .. p.z)
    -- vanilla rate: 0x20 (2.8 deg) per tick -> 0x300 after 24 ticks (0.8 s)
    local first = nil
    for i, v in ipairs(pitches) do if v == 0x300 and not first then first = i end end
    assert(first and first >= 50 and first <= 56, "0x300 after 24 ticks (~53 commands at 66/s), got " .. tostring(first))
  end)
  WATER_TOP = nil
  if not ok then error(err, 0) end
end

function T.water_entry_does_not_sink_to_the_bottom()
  -- MEASURED (Stadium pool, research copy s8, docs/stadium.md): swim starts at feet 228 under the top, lowest 326
  -- (sinks ~98 more), then floats at 155. User s9: ours kept the fall speed and sank to the pool floor (768).
  local Core = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  local s = Core.new(0); s.anim = "fall"; s.vy = 64 * 4096; s.air = 600
  local feet, low = 228, 228
  for _ = 1, 300 do
    Core.swimTick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, feet = feet, deep = feet > 256, surface = feet <= 200})
    feet = feet + s.vy / 4096
    if feet > low then low = feet end
  end
  assert(low >= 300 and low <= 345, "lowest feet ~326 like vanilla, got " .. tostring(low))
  assert(math.abs(feet - 156) < 8, "floats at the tread depth (the tread target dead band is 8), got " .. tostring(feet))
end

function T.water_net_off_keeps_surface_swim()
  local Core = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  local s = Core.new(0); s.anim = "swim"; s.pitch = 0; s.air = 600
  for _ = 1, 30 do Core.swimTick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, dive = true, waterNet = false, deep = true}) end
  assert(s.pitch == 0, "no dive without the Water Net (spike_dive 0)")
end

function T.swim_pitch_from_stick_magnitude()
  local Core = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  local function settle(m, inp)
    local s = Core.new(0); s.anim = "swim"; s.pitch = 0; s.air = 600
    inp.stick = {dx = 1, dy = 0, m = m, class = Core.stickClass(m)}
    for _ = 1, 40 do Core.swimTick(s, inp) end
    return s
  end
  assert(settle(125, {deep = true}).pitch == 125 * 6 - 0x300, "full stick: nearly level (-18)")
  local light = settle(20, {deep = true})
  assert(light.pitch == 20 * 6 - 0x300, "light stick: steep rise (-648 = -57 deg)")
  assert(light.vy < 0, "rises")
  assert(settle(125, {deep = true, dive = true, waterNet = true}).pitch == 0x300, "L3 wins over the stick")
  local s = Core.new(0); s.anim = "swim"; s.pitch = 0
  Core.swimTick(s, {stick = {dx = 0, dy = 0, m = 0, class = 0}, jumpHeld = true, deep = true})
  assert(s.pitch == -0x20, "R1/R2 without stick: rise at 0x20/tick")
end

-- helper/react: a pending knock from the server (reactions.lua) goes through the Move hook: the tantrum blast
-- (0x201, 24 PSX/tick at 60 deg) throws Spike up and back, he lands in knock_land, the chain ends standing with the
-- blink; the bullet knock (0x200) keeps him on the ground.
function T.pending_knock_throws_and_lands()
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    p.SpikeReactPending = {dx = 1, dz = 0, code = 0x201}
    local top, seen = 0, {}
    for _ = 1, 400 do
      command(hooks, p, 0)
      if p.z > top then top = p.z end
      local st = M.State(p); seen[st.anim] = true
      if st.anim == "idle" and seen.knock_getup then break end
    end
    assert(seen.knock and seen.knock_air and seen.knock_land and seen.knock_lie and seen.knock_getup, "chain")
    -- vy 20.8 PSX/tick up, gravity 5.4: peak ~ 40 PSX = 10 u (vanilla integer steps: 15 + 10 + 4 = 29 .. 40)
    assert(top > 5 and top < 14, "knock height " .. top)
    eq_flag(M.State(p).blink, 15)
    local q = newPlayer()
    for _ = 1, 10 do command(hooks, q, 0) end
    q.SpikeReactPending = {dx = 1, dz = 0, code = 0x200}
    for _ = 1, 30 do command(hooks, q, 0); assert(q.z == 0, "bullet knock stays on the ground") end
  end)
end

function T.pending_trip_and_bump()
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    p.SpikeReactPending = {trip = true}
    command(hooks, p, 0)
    eq_flag(M.State(p).anim, "trip_end")                -- standing still: stops at once -> 48
    local q = newPlayer()
    for _ = 1, 10 do command(hooks, q, 0) end
    q.SpikeReactPending = {dx = 0, dz = 1, code = 0x102}
    command(hooks, q, 0)
    eq_flag(M.State(q).anim, "hurt_2")
    eq_flag(M.State(q).face, 90)
  end)
end

-- helper/react: L3 (IN_DUCK, the crouch key / pad L3) held in the air with the stick centred = ground pound; Spike
-- hangs 9 ticks, then drops at 40 PSX/tick (300 u/s) and lands in pound_land.
function T.l3_in_the_air_ground_pounds()
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    for _ = 1, 20 do command(hooks, p, IN_JUMP) end
    assert(not p.ground and p.z > 20, "in the air: " .. p.z)
    command(hooks, p, IN_DUCK)
    for _ = 1, 3 do command(hooks, p, IN_DUCK) end
    eq_flag(M.State(p).anim, "pound_start")
    local z0 = p.z
    for _ = 1, 8 do command(hooks, p, IN_DUCK) end
    assert(math.abs(p.z - z0) < 1.5, "hangs in the air: " .. z0 .. " -> " .. p.z)
    local seen = {}
    for _ = 1, 200 do command(hooks, p, 0); seen[M.State(p).anim] = true end
    assert(seen.pound_fall and seen.pound_land, "drops and lands")
    eq_flag(M.State(p).anim, "idle")
  end)
end

local function eq_dmg(a, b) if a ~= b then error("fall damage expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

-- Fall damage: the vanilla rule replaces GMod's for Spike (EXE 0x80066770: fall counter +0xFC >= 6 -> 1 HP).
local function dropRun(height, doubleJump)
  local dmg, anims
  withStubs(function(M, hooks)
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end
    if height then p.z, p.ground = height, false end
    local maxSpeed = 0
    for i = 1, 400 do
      local b = 0
      if doubleJump then b = (i <= 16 or i >= 34) and IN_JUMP or 0 end
      local wasAir = not p.ground
      command(hooks, p, b)
      if wasAir and p.ground then
        dmg = hooks.GetFallDamage(p, 0)
        break
      end
      if i > 5 and p.ground and not height then break end
    end
  end)
  return dmg
end

function T.double_jump_landing_deals_no_fall_damage()
  eq_dmg(dropRun(nil, true), 0)
end

function T.long_drop_deals_one_vanilla_hp()
  eq_dmg(dropRun(560), 20)        -- 2122 PSX = 530.5 u is the smallest hurting drop (core test); 560 u is past it
  eq_dmg(dropRun(500), 0)         -- below it: safe
end

function T.not_active_keeps_gmod_damage()
  withStubs(function(M, hooks)
    local p = newPlayer()
    eq_dmg(hooks.GetFallDamage(p, 900), nil)     -- the vanilla movement never ran for this player
  end)
end

-- [helper/spawnfx] the level-entry warp: held in the air (no gravity, anim 36 "fall", no input), then the vanilla
-- fall from 128 u lands without fall damage (2122 PSX is the smallest hurting drop), and a jump held through the warp
-- is not a new press.
function T.warp_holds_in_the_air_then_falls_and_lands_safely()
  withStubs(function(M, hooks)
    SpikeGmod.CatchFx = dofile("addon/spikegmod/lua/spikegmod/core/catch_fx.lua")
    SpikeGmod.SpawnFxCore = dofile("addon/spikegmod/lua/spikegmod/core/spawn_fx.lua")
    local SF = dofile("addon/spikegmod/lua/spikegmod/spawn_fx.lua")
    SpikeGmod.SpawnFx = SF
    local hold = false
    SF.Holding = function() return hold end
    local p = newPlayer()
    for _ = 1, 10 do command(hooks, p, 0) end              -- active on the ground
    hold = true
    p.z, p.ground = 128, false                             -- lifted by M.Start
    for _ = 1, 66 do
      command(hooks, p, IN_JUMP)                           -- jump held all through the warp
      if p.z ~= 128 then error("moved while held: " .. p.z) end
      local st = M.State(p)
      if st.anim ~= "fall" or st.vy ~= 0 then error("held state " .. st.anim .. " vy " .. st.vy) end
    end
    hold = false
    local top = p.z
    for _ = 1, 200 do
      command(hooks, p, IN_JUMP)
      top = math.max(top, p.z)
      if p.ground then break end
    end
    assert(p.ground, "landed")
    assert(top <= 128 + 1e-6, "no jump out of the warp: " .. top)
    if hooks.GetFallDamage(p, 400) ~= 0 then error("fall damage after the warp") end
    SpikeGmod.SpawnFx = nil
  end)
end

return T
