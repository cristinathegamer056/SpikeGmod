-- [helper/monkeylamp] core/monkey_lamp.lua (the helmet lamp flare, EXE 0x80039C38 / 0x8006ABF0) and its client glue in
-- entities/spike_monkey.lua (queued to GadgetDraw.Later, one roll per 30 Hz tick), on stubs.
local L = dofile("addon/spikegmod/lua/spikegmod/core/monkey_lamp.lua")
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

-- ---------------------------------------------------------------- core
function T.narrow_is_two_flares_at_the_lamp_with_base_size_6_to_13()
  for seed = 1, 50 do
    local a, b = L.seed(seed, seed * 7)
    local fl = L.flares(0, 1, a, b)
    eq(#fl, 2)
    for _, f in ipairs(fl) do
      eq(f.off, 0); assert(not f.ring)
      local w, h = f.w / (2 * L.HALF_W), f.h / (2 * L.HALF_H)
      assert(w >= 6 - 1e-9 and w <= 13 + 1e-9 and math.abs(w - math.floor(w + 0.5)) < 1e-9, "w " .. w)
      assert(h >= 6 - 1e-9 and h <= 13 + 1e-9, "h " .. h)
    end
  end
end

function T.wide_is_eight_flares_on_a_line_48_psx_apart_and_k2_is_the_ring()
  local a, b = L.seed(3, 100)
  local fl = L.flares(2, 4, a, b)
  eq(#fl, 8)
  local offs = {}
  for i, f in ipairs(fl) do
    local k = math.floor((i - 1) / 2)
    near(math.abs(f.off), k * 12, 1e-9, "48 PSX x 0.25")
    eq(f.ring, k == 2)
    local base = f.w / (2 * L.HALF_W)
    assert(base >= 4 * k + 6 - 1e-9 and base <= 4 * k + 13 + math.floor(15 * k / 4) + 1e-9, "w range k " .. k)
    offs[#offs + 1] = f.off
  end
  eq(offs[3], -12); eq(offs[4], 12)
end

function T.colours_per_light_match_the_exe_ranges()
  for seed = 1, 200 do
    local a, b = L.seed(seed, 1)
    local f0 = L.flares(0, 1, a, b)[1]
    eq(f0.r, 24); assert(f0.g >= 24 and f0.g <= 55); assert(f0.b >= 64 and f0.b <= 95)
    local f1 = L.flares(1, 1, a, b)[1]
    assert(f1.r >= 40 and f1.r <= 71); assert(f1.g >= 32 and f1.g <= 63); eq(f1.b, 16)
    local f2 = L.flares(2, 1, a, b)[1]
    assert(f2.r >= 56 and f2.r <= 87); eq(f2.g, 20); assert(f2.b >= 8 and f2.b <= 23)
  end
end

function T.wide_scales_colour_by_one_and_a_half_down_to_three_quarters()
  local a, b = L.seed(9, 9)
  local fl = L.flares(1, 4, a, b)
  eq(fl[1].b, 4 + math.floor(16 * 5 / 4), "k 0: 16 -> 24")
  eq(fl[3].b, 4 + math.floor(16 * 4 / 4), "k 1: 20")
  eq(fl[5].b, 4 + math.floor(16 * 3 / 4), "k 2: 16")
  eq(fl[7].b, 4 + math.floor(16 * 2 / 4), "k 3: 12")
end

function T.same_monkey_same_tick_same_roll_next_tick_new_roll()
  local a1, b1 = L.seed(5, 40)
  local a2, b2 = L.seed(5, 40)
  eq(a1, a2); eq(b1, b2)
  local f1 = L.flares(0, 4, a1, b1)
  local diff = false
  for t = 41, 45 do
    local a, b = L.seed(5, t)
    local f = L.flares(0, 4, a, b)
    for i = 1, 8 do if f[i].w ~= f1[i].w or f[i].g ~= f1[i].g then diff = true end end
  end
  assert(diff, "the flicker changes from tick to tick")
end

function T.sweep_turns_once_every_16_ticks_in_22_5_degree_steps()
  local c0, s0 = L.dir(0)
  near(c0, 1); near(s0, 0)
  local c4, s4 = L.dir(4)
  near(c4, 0, 1e-9); near(s4, 1)
  local c16, s16 = L.dir(16)
  near(c16, c0); near(s16, s0)
  local c1 = L.dir(1)
  near(c1, math.cos(math.pi / 8))
end

function T.count_needs_wide_and_the_camera_height_within_0x335_psx()
  eq(L.count(true, 0), 4); eq(L.count(true, 200), 4); eq(L.count(true, -205), 4)
  eq(L.count(true, 206), 1); eq(L.count(false, 0), 1)
end

function T.colour_change_flashes_wide_for_10_ticks_and_not_at_first_sight()
  local st = {}
  assert(not L.flash(st, 0, 100), "first sight: no flash")
  assert(not L.flash(st, 0, 101))
  assert(L.flash(st, 2, 102), "changed")
  assert(L.flash(st, 2, 111), "tick 10 of 10")
  assert(not L.flash(st, 2, 112))
end

function T.wide_states_are_calm_idle_looks_attacks_and_stuns()
  for _, s in ipairs({"idle", "burst", "attack", "stunned", "flinch"}) do assert(L.state_wide(s), s) end
  for _, s in ipairs({"walk", "flee", "alert", "laugh", "trick", "flee_stop", "caught"}) do
    assert(not L.state_wide(s), s)
  end
  assert(L.state_wide("flee", "look"), "flee look-back (CHOICE)")
end

function T.lamp_sits_at_the_lamp_top_and_1_5_u_lower()
  near(L.LAMP_LOCAL[3], -25); eq(L.LAMP_BONE, 5); near(L.DROP, -1.5)
  near(L.HALF_W * 2 * 6, 10, 1e-9, "6 units -> 10 GMod units wide")
end

-- ---------------------------------------------------------------- client glue
local function vec(x, y, z)
  local V = {}
  V.__index = V
  V.__add = function(p, q) return vec(p.x + q.x, p.y + q.y, p.z + q.z) end
  V.__sub = function(p, q) return vec(p.x - q.x, p.y - q.y, p.z - q.z) end
  function V.LengthSqr(p) return p.x * p.x + p.y * p.y + p.z * p.z end
  return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V)
end

local function loadClient(now)
  local env = setmetatable({}, {__index = _G})
  env.SERVER, env.CLIENT = false, true
  env.RENDERGROUP_OPAQUE, env.RENDERGROUP_BOTH = 6, 7
  env.ENT = {}
  env.AddCSLuaFile = function() end
  env.Vector, env.Angle = vec, function() return {} end
  env.Color = function(r, g, b, a) return {r = r, g = g, b = b, a = a} end
  env.CurTime = function() return now[1] end
  env.IsValid = function(e) return e ~= nil end
  env.EyePos = function() return vec(0, 0, 0) end
  env.Material = function(n) return {name = n, IsError = function() return false end} end
  env.LocalToWorld = function(off, _, pos) return pos + off end
  env.hook = {Run = function() end, Add = function() end}
  env.CreateConVar, env.GetConVar = function() end, function() return nil end
  local queue, sprites, mats = {}, {}, {}
  env.render = {SetMaterial = function(m) mats[#mats + 1] = m.name end,
                DrawSprite = function(p, w, h, c) sprites[#sprites + 1] = {p = p, w = w, h = h, c = {c.r, c.g, c.b}} end}
  env.SpikeGmod = {MonkeyBrain = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua"), MonkeyLamp = L,
                   Flee = dofile("addon/spikegmod/lua/spikegmod/core/flee.lua"), MODELS = {}, Log = function() end,
                   GadgetDraw = {Later = function(fn) queue[#queue + 1] = fn end}}
  env.SpikeGmod.MonkeyAttack = env.SpikeGmod.MonkeyBrain.Attack
  local chunk = assert(loadfile("addon/spikegmod/lua/entities/spike_monkey.lua"))
  setfenv(chunk, env)
  chunk()
  local function run() local q = queue; queue = {}; for _, f in ipairs(q) do f() end end
  return env, run, sprites, mats, queue
end

local function monkey(env, opts)
  local m = setmetatable({}, {__index = env.ENT})
  m.idx, m.light, m.wide, m.caught = opts.idx or 1, opts.light or 0, opts.wide or false, opts.caught or false
  function m:EntIndex() return self.idx end
  function m:GetLight() return self.light end
  function m:GetLampWide() return self.wide end
  function m:GetCaught() return self.caught end
  function m:GetBoneMatrix(b) assert(b == 5); return {GetTranslation = function() return vec(0, 0, 100) end,
                                                      GetAngles = function() return {} end} end
  function m:DrawModel() end
  function m:DrawHeld() end
  return m
end

function T.client_queues_every_monkey_once_and_draws_them_in_one_later()
  local now = {10}
  local env, run, sprites, mats = loadClient(now)
  eq(env.ENT.RenderGroup, env.RENDERGROUP_OPAQUE, "no translucent pass of its own")
  eq(env.ENT.DrawTranslucent, nil)
  local a, b = monkey(env, {idx = 1}), monkey(env, {idx = 2, wide = true})
  a:Draw(); a:Draw(); b:Draw()
  run()
  eq(#sprites, 2 + 8, "narrow 2 + wide 8, the twice-drawn monkey once")
  near(sprites[1].p.z, 100 - 25 - 1.5)
  eq(mats[1], "spikegmod/fx/monkey_lamp_glow")
  local ring = false
  for _, m in ipairs(mats) do if m == "spikegmod/fx/monkey_lamp_ring" then ring = true end end
  assert(ring, "the k = 2 pair uses the ring texture")
end

function T.client_rolls_once_per_tick_and_skips_caught_monkeys()
  local now = {10}
  local env, run, sprites = loadClient(now)
  local a = monkey(env, {idx = 4})
  a:Draw(); run()
  local w1 = sprites[1].w
  now[1] = 10 + 0.2 / 30; a:Draw(); run()
  eq(sprites[3].w, w1, "same tick: same flare")
  local c = monkey(env, {idx = 5, caught = true})
  local n = #sprites
  c:Draw(); run()
  eq(#sprites, n, "caught: no lamp (the NextBot is removed at once)")
end

function T.client_colour_change_flashes_wide()
  local now = {10}
  local env, run, sprites = loadClient(now)
  local a = monkey(env, {idx = 6})
  a:Draw(); run(); eq(#sprites, 2)
  a.light = 2; now[1] = 10 + 1 / 30 + 1e-6
  a:Draw(); run(); eq(#sprites, 2 + 8, "10 wide ticks after a colour change")
  now[1] = 10 + 12 / 30 + 1e-6
  a:Draw(); run(); eq(#sprites, 2 + 8 + 2)
end

function T.server_networks_the_wide_state()
  local src = assert(io.open("addon/spikegmod/lua/entities/spike_monkey.lua")):read("*a")
  assert(src:find('NetworkVar%("Bool", 1, "LampWide"%)'))
  assert(src:find("MonkeyLamp.state_wide%(self.brain.state, self.brain.phase%)"))
end
return T
