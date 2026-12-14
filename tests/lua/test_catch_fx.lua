-- [helper/catchfx] core/catch_fx.lua (the vanilla Time Net capture effect) and effects/spikegmod_catch.lua (smoke).
local F = dofile("addon/spikegmod/lua/spikegmod/core/catch_fx.lua")
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

local function run(seed)
  local st, out = F.new(seed or 1234), {}
  for _ = 1, 200 do
    out[#out + 1] = F.step(st)
    if F.done(st) then return out, st end
  end
  error("the effect never ends")
end
local function names(snap)
  local n = {}
  for _, r in ipairs(snap.rings) do n[r.name] = (n[r.name] or 0) + 1 end
  return n
end

function T.timeline_follows_the_exe_countdowns()
  local s = run()
  -- E = 30 (tick 0): tilted rings delays 0 / 1 / 2, the flat green ring, the sphere
  local n0 = names(s[1])
  eq(n0.burst_tilt, 1); eq(n0.burst_flat, 1); eq(#s[1].spheres, 1)
  eq(names(s[2]).burst_tilt, 2); eq(names(s[3]).burst_tilt, 3)
  -- nothing new until E = 5 (tick 25): two growing rings, delays 9 and 3 -> first drawn at ticks 28 and 34
  for t = 18, 28 do eq(#s[t].rings, 0, "tick " .. (t - 1)) end
  eq(names(s[29]).burst_grow, 1, "tick 28")
  eq(names(s[35]).burst_grow, 2, "tick 34")
  -- E = 1 (tick 29): column b at once, column a after 2 ticks; the 20 sparks show from tick 30
  eq(names(s[30]).column_b, 1); eq(names(s[30]).column_a, nil); eq(names(s[32]).column_a, 1)
  local sparks = 0
  for _, sp in ipairs(s[31].sprites) do if sp.tex == "spark" then sparks = sparks + 1 end end
  assert(sparks >= 20 + 12, "20 x 0x29 + the 0x112 sparks: " .. sparks)
  assert(#s[30].streaks > 0, "the streak emitters draw on their first run")
end

function T.rings_step_like_the_ticker()
  local s = run()
  -- 0x800B1AE0: ro 900 -80 (x15/16 truncated), ri 300 -32, rgb (96, 96, 128) - (6, 6, 8), 16 draws
  local f = {}
  for t = 1, 20 do for _, r in ipairs(s[t].rings) do if r.name == "burst_flat" then f[#f + 1] = r end end end
  eq(#f, 16, "life 16")
  eq(f[1].ro, 900); eq(f[2].ro, 820); eq(f[3].ro, 745)
  eq(f[1].ri, 300); eq(f[2].ri, 268); eq(f[3].ri, 238)
  eq(f[2].rgb[1], 90); eq(f[2].rgb[3], 120); eq(f[16].rgb[1], 6)
  -- 0x800B193C column: z -200, dz -120 x 7/8 truncated; spin -2730 x 7/8
  local c = {}
  for t = 1, #s do for _, r in ipairs(s[t].rings) do if r.name == "column_a" then c[#c + 1] = r end end end
  eq(#c, 16)
  eq(c[1].z, -200); eq(c[2].z, -320); eq(c[3].z, -425)
  eq(c[1].spin, -2730); eq(c[2].spin, -2388)
end

function T.sphere_shrinks_from_600_in_15_ticks()
  local s = run()
  local r = {}
  for t = 1, 20 do for _, sp in ipairs(s[t].spheres) do r[#r + 1] = sp end end
  eq(#r, 15)
  eq(r[1].r, 600); eq(r[2].r, 525); eq(r[3].r, 459); eq(r[1].grey, 90); eq(r[15].grey, 6)
end

function T.monkey_copy_held_then_squashed_and_gone()
  for s = 0, 29 do local m = F.monkey(s); eq(m.sxz, 1); eq(m.sy, 1); eq(m.turn, 0) end
  local m = F.monkey(30)                   -- C = 8: (8 << 12) / 9 = 3640
  near(m.sxz, 3640 / 4096); near(m.sy, (8192 - 3640) / 4096); near(m.turn, 2 * 3640 / 4096)
  m = F.monkey(37)                         -- C = 1
  near(m.sxz, 455 / 4096); near(m.sy, (8192 - 455) / 4096)
  eq(F.monkey(38), nil, "gone at C = 0 (38 ticks)")
  eq(F.monkey(100), nil)
end

function T.particles_follow_the_scripts()
  local st = F.new(7)
  F.step(st)                               -- tick 0 spawns 0x112 + 0x108
  local kinds = {}
  for _, p in ipairs(st.parts) do kinds[p.kind] = (kinds[p.kind] or 0) + 1 end
  assert(kinds[0x2A] >= 12 and kinds[0x2A] <= 15, "0x2A: 12 + rand 4")
  assert(kinds[0x2B] >= 6 and kinds[0x2B] <= 7, "0x2B: 6 + rand 2")
  assert(kinds[0x0B] >= 18 and kinds[0x0B] <= 21, "0x0B: (12 + rand 4) + 6")
  for _, p in ipairs(st.parts) do
    if p.kind == 0x2A then
      -- after one run: size 40 + rand 44 then x 3481/4096 next time; speed per axis in [-64, 63]
      assert(p.w >= 40 and p.w <= 83 and p.w == p.h, "size " .. p.w)
      for a = 1, 3 do assert(p.vel[a] >= -64 and p.vel[a] <= 63) end
      eq(p.rgb[1], 110 - p.fade)
      assert(p.fade >= 4 and p.fade <= 7)
    elseif p.kind == 0x0B then
      eq(p.tex, nil, "streak emitters draw no sprite (rgb 0)")
    end
  end
end

function T.same_seed_same_effect_other_seed_differs()
  local a, b, c = run(99), run(99), run(100)
  eq(#a, #b)
  for t = 1, #a do
    eq(#a[t].sprites, #b[t].sprites)
    for i, sp in ipairs(a[t].sprites) do eq(sp.pos[1], b[t].sprites[i].pos[1]); eq(sp.w, b[t].sprites[i].w) end
  end
  local diff = false
  for t = 1, math.min(#a, #c) do
    if #a[t].sprites ~= #c[t].sprites or (a[t].sprites[1] and c[t].sprites[1]
       and a[t].sprites[1].pos[1] ~= c[t].sprites[1].pos[1]) then diff = true end
  end
  assert(diff, "a different seed draws different sparks")
end

function T.ends_within_two_seconds_and_a_half()
  for seed = 0, 20 do
    local s = run(seed * 3001)
    assert(#s <= 75 and #s >= 45, "ticks " .. #s)
  end
end

function T.ring_geometry_level_discs_and_rising_columns()
  local pts = F.ringPoints({name = "burst_flat", ro = 900, ri = 300, z = 0, spin = 0})
  eq(#pts, F.SEGMENTS + 1)
  for _, p in ipairs(pts) do near(p.inner[2], 0); near(p.outer[2], 0) end   -- level (PSX y = 0)
  near(math.sqrt(pts[1].outer[1] ^ 2 + pts[1].outer[3] ^ 2), 900, 1e-6)
  eq(pts[1].u, 0); eq(pts[#pts].u, 63)
  local col = F.ringPoints({name = "column_a", ro = 128, ri = 128, z = -200, spin = -2730})
  for _, p in ipairs(col) do near(p.outer[2], -200); near(p.inner[2], 0) end  -- y down: -200 = up
  local x, y, z = F.toGmod({0, -200, 0})
  eq(x, 0); eq(y, 0); eq(z, 50)
  -- a tilted ring lies in the plane normal to its vector
  local n = {1000, 2000, 500}
  local tl = F.ringPoints({name = "burst_tilt", ro = 700, ri = 10, z = 0, spin = -91, normal = n})
  for _, p in ipairs(tl) do near(p.outer[1] * n[1] + p.outer[2] * n[2] + p.outer[3] * n[3], 0, 1e-6) end
end

function T.blend_moves_toward_the_next_tick()
  local s = run()
  local a, b = s[2], s[3]
  local m = F.blend(a, b, 0.5)
  local ra, rb, rm
  for _, r in ipairs(a.rings) do if r.name == "burst_flat" then ra = r end end
  for _, r in ipairs(b.rings) do if r.name == "burst_flat" then rb = r end end
  for _, r in ipairs(m.rings) do if r.name == "burst_flat" then rm = r end end
  near(rm.ro, (ra.ro + rb.ro) / 2)
  eq(F.blend(a, nil, 0.5), a); eq(F.blend(a, b, 0), a)
end

-- ---------------------------------------------------------------- the GMod effect, with stubs (no GMod here)
local VMT = {}
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VMT) end
VMT.__index = VMT
VMT.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
VMT.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
VMT.__mul = function(a, k) return vec(a.x * k, a.y * k, a.z * k) end
VMT.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
function VMT.Cross(a, b) return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
function VMT.LengthSqr(a) return a.x * a.x + a.y * a.y + a.z * a.z end
function VMT.Normalize(a) local l = math.sqrt(a:LengthSqr()); a.x, a.y, a.z = a.x / l, a.y / l, a.z / l end

local function effectEnv(now)
  local env = setmetatable({}, {__index = _G})
  local log = {verts = 0, begins = 0, ends = 0, removed = 0, models = {}, queued = {}}
  env.Vector = vec
  env.Angle = function(p, y, r) return {p = p, y = y, r = r} end
  env.Matrix = function() return {Scale = function() end} end
  env.CurTime = function() return now[1] end
  env.IsValid = function(e) return e ~= nil and e ~= false and not e.removed end
  env.Material = function() return {IsError = function() return false end} end
  env.render = {SetMaterial = function() end}
  env.mesh = {Begin = function() log.begins = log.begins + 1 end, End = function() log.ends = log.ends + 1 end,
              Position = function() end, TexCoord = function() end, Color = function() end,
              AdvanceVertex = function() log.verts = log.verts + 1 end}
  env.EyePos = function() return vec(0, -300, 100) end
  env.EyeAngles = function() return {Right = function() return vec(1, 0, 0) end, Up = function() return vec(0, 0, 1) end} end
  env.math = setmetatable({Clamp = function(x, a, b) return math.min(math.max(x, a), b) end}, {__index = math})
  env.bit = bit or require("bit")
  env.timer = {Simple = function() end}
  env.RENDERGROUP_OPAQUE = 6
  env.ClientsideModel = function(mdl)
    local c = {mdl = mdl}
    function c:SetPos(p) self.pos = p end function c:SetAngles(a) self.ang = a end function c:SetSkin() end
    function c:SetBodygroup() end function c:SetSubMaterial() end function c:SetColor() end
    function c:DrawShadow(b) self.shadow = b end
    function c:LookupSequence(n) self.looked = n; return 2 end function c:ResetSequence() end function c:SetCycle(x) self.cycle = x end
    function c:DisableMatrix() self.matrix = nil end
    function c:GetSequence() return 2 end function c:SequenceDuration() return 0.3 end
    function c:EnableMatrix(n) self.matrix = n end
    function c:SetRenderBounds() end   -- [helper/capture]
    function c:Remove() self.removed = true; log.removed = log.removed + 1 end
    log.models[#log.models + 1] = c
    return c
  end
  env.SpikeGmod = {CatchFx = F, GadgetDraw = {Later = function(fn) log.queued[#log.queued + 1] = fn end}}
  local draw = assert(loadfile("addon/spikegmod/lua/spikegmod/fx_draw.lua"))   -- [helper/spawnfx] shared drawers
  setfenv(draw, env)
  env.SpikeGmod.FxDraw = draw()
  env.EFFECT = {}
  local chunk = assert(loadfile("addon/spikegmod/lua/effects/spikegmod_catch.lua"))
  setfenv(chunk, env)
  chunk()
  return env, log
end

local function monkeyEnt()
  local m = {}
  function m:GetModel() return "models/spikegmod/monkey.mdl" end
  function m:GetPos() return vec(10, 20, 30) end
  function m:GetAngles() return {y = 45} end
  function m:GetSkin() return 0 end
  function m:GetBodyGroups() return {{id = 1}} end
  function m:GetBodygroup() return 2 end
  function m:GetMaterials() return {"a", "b_c1234"} end
  function m:GetSubMaterial(i) return i == 1 and "b_c5678" or "" end
  function m:GetColor() return {r = 255, g = 255, b = 255, a = 255} end
  function m:SetNoDraw(b) self.nodraw = b end
  return m
end

local function data(ent, flags, start)
  return {GetOrigin = function() return vec(10, 20, 30) end, GetMagnitude = function() return 4321 end,
          GetFlags = function() return flags end, GetEntity = function() return ent end,
          GetStart = function() return start or vec(0, 0, 0) end}
end

function T.effect_runs_to_the_end_and_removes_the_copy()
  local now = {100}
  local env, log = effectEnv(now)
  local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = env.EFFECT})
  local ent = monkeyEnt()
  fx:Init(data(ent, 1))
  eq(#log.models, 1, "the capture copy"); assert(ent.nodraw, "the NextBot is hidden on the client")
  eq(log.models[1].shadow, false, "no shadow")
  near(fx.Centre.z, 30 + 16, 1e-9, "centre 64 PSX above the feet")
  local alive, squashed = true, false
  for i = 0, 200 do
    now[1] = 100 + i / 60                   -- 60 fps
    alive = fx:Think()
    if log.models[1].matrix then squashed = true end
    fx:Render()
    for _, f in ipairs(log.queued) do f() end
    log.queued = {}
    if not alive then break end
  end
  assert(not alive, "the effect ends")
  assert(squashed, "the copy squashes in the last 8 ticks")
  eq(log.removed, 1, "the copy is removed")
  assert(log.models[1].removed)
  assert(log.verts > 0 and log.verts % 3 == 0, "triangles drawn: " .. log.verts)
  eq(log.begins, log.ends)
end

function T.effect_without_copy_flag_or_entity_draws_only()
  local now = {5}
  local env, log = effectEnv(now)
  local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = env.EFFECT})
  fx:Init(data(nil, 1))
  eq(#log.models, 0)
  local fx2 = setmetatable({SetRenderBoundsWS = function() end}, {__index = env.EFFECT})
  fx2:Init(data(monkeyEnt(), 0))
  eq(#log.models, 0, "flag 0: no copy (players / NPCs)")
  now[1] = 5.1
  assert(fx:Think())
  fx:Render(); for _, f in ipairs(log.queued) do f() end
  assert(log.verts > 0)
end

function T.copy_is_removed_when_the_monkey_leaves_even_if_the_effect_lingers()
  local now = {0}
  local env, log = effectEnv(now)
  local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = env.EFFECT})
  fx:Init(data(monkeyEnt(), 1))
  now[1] = 38 / 30 + 0.001
  assert(fx:Think(), "rings and sparks still going")
  assert(log.models[1].removed, "the copy is gone at C = 0")
end

-- [helper/capture] flag 2 + start.x = the catcher: the copy plays the struggle inside his net (core/capture.lua)
function T.copy_struggles_in_the_catchers_net()
  local now = {50}
  local env, log = effectEnv(now)
  local CC = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua")
  env.SpikeGmod.CaptureCore = CC
  env.SpikeGmod.IsSpike = function() return true end
  local hand = vec(100, 200, 50)
  local ang = {Forward = function() return vec(1, 0, 0) end, Right = function() return vec(0, -1, 0) end,
               Up = function() return vec(0, 0, 1) end}
  env.SpikeGmod.GadgetDraw.HandFrame = function() return hand, ang end
  local catcher = {IsPlayer = function() return true end}
  env.Entity = function(i) return i == 7 and catcher or nil end
  VMT.AngleEx = function(f, u) return {fwd = f, up = u} end
  local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = env.EFFECT})
  fx:Init(data(monkeyEnt(), 3, vec(7, 0, 0)))
  local c = log.models[1]
  eq(c.looked, "capture_struggle")
  assert(env.SpikeGmod.CaptureCopies[catcher].copy == c, "the net finds its copy")
  now[1] = 50 + 2 / 30
  assert(fx:Think())
  -- midpoint of net points 0 and 8 in the hand frame: PSX (24, 181.5, 0) -> GMod (24, 0, -181.5) x 0.25
  near(c.pos.x, 100 + 6, 1e-9); near(c.pos.y, 200, 1e-9); near(c.pos.z, 50 - 181.5 * 0.25, 1e-9)
  near(c.cycle, 3 / 9, 1e-9, "frame 3 on tick 2")
  assert(c.ang.fwd and c.ang.up, "angles from forward + up")
  -- up = -U = toward net point 81 (GMod hand-frame (-29, 3.5, -37.25)) from the midpoint: head toward the bag's tip
  local l = math.sqrt(35 ^ 2 + 3.5 ^ 2 + 8.125 ^ 2)
  near(c.ang.up.x, -35 / l, 1e-9); near(c.ang.up.y, 3.5 / l, 1e-9); near(c.ang.up.z, 8.125 / l, 1e-9)
  -- forward = toward net point 0 (6, -6.75, -29) from the midpoint, made square to up
  assert(math.abs(c.ang.fwd.x * c.ang.up.x + c.ang.fwd.y * c.ang.up.y + c.ang.fwd.z * c.ang.up.z) < 1e-9, "square")
  assert(c.ang.fwd.z > 0.8 and c.ang.fwd.y < 0, "forward along net point 0")
  now[1] = 50 + 32 / 30                     -- C = 6: squashed in world axes, angles zeroed
  assert(fx:Think())
  eq(c.matrix, "RenderMultiply"); eq(c.ang.y, 0)
  VMT.AngleEx = nil
end

return T
