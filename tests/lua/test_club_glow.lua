-- core/club_glow.lua (the Stun Club's glow band, vanilla EXE 0x8002020C) and its glue in gadget_draw.lua.
local G = dofile("addon/spikegmod/lua/spikegmod/core/club_glow.lua")
local V = G.vec
local T = {}

local function near(a, b, eps) return math.abs(a - b) < (eps or 1e-6) end
local function nearP(a, b, eps) return near(a[1], b[1], eps) and near(a[2], b[2], eps) and near(a[3], b[3], eps) end

function T.test_convar_levels()
  assert(G.CVAR == "spike_club_glow" and G.DEFAULT == 1, "default = vanilla")
  assert(G.level(nil) == 1 and G.level("x") == 1)
  assert(G.level(0) == 0 and G.level(-2) == 0)
  assert(G.level(1) == 1 and G.level("2") == 2 and G.level(2.7) == 2)
  assert(G.level(3) == 3 and G.level(9) == 3)
end

function T.test_pulse_is_the_exe_triangle_24_to_40_every_32_ticks()
  -- EXE 0x8009AD00..: a = counter & 31; a > 16 -> 32 - a; size = a + 24
  local want = {[0] = 24, [1] = 25, [15] = 39, [16] = 40, [17] = 39, [31] = 25, [32] = 24, [48] = 40}
  for c, s in pairs(want) do assert(G.size(c) == s, "counter " .. c .. " -> " .. G.size(c)) end
  for c = 0, 200 do assert(G.size(c) == G.size(c + 32)) end
end

function T.test_colour_vanilla_and_choice_levels()
  local c = G.colour(1, false)
  assert(c[1] == 128 and c[2] == 128 and c[3] == 255, "vanilla: GPU colour word 0x00FF8080")
  local cs = G.colour(1, true)
  assert(cs[1] == 128 and cs[2] == 128 and cs[3] == 255, "vanilla has no swing boost")
  assert(G.colour(0, false) == nil and G.colour(0, true) == nil, "level 0: no band")
  local c2, c2s, c3 = G.colour(2, false), G.colour(2, true), G.colour(3, false)
  assert(c2[1] > c[1] and c2s[1] > c2[1] and c3[1] > c2[1], "stronger levels, stronger again in a swing")
  for _, x in ipairs({c2, c2s, c3, G.colour(3, true)}) do for i = 1, 3 do assert(x[i] <= 255) end end
  assert(G.LEVELS[3].width > G.LEVELS[2].width and G.LEVELS[2].width > G.LEVELS[1].width and G.LEVELS[1].width == 1)
end

function T.test_blade_line_in_the_model_frame()
  -- blade origin (16, 74, -8) + 0.5 x vertex 8 (0, 208, 0) / vertex 9 (0, 1, 0); model = (x, z, -y) x 0.25
  local tip, base = G.line()
  assert(nearP(tip, {4, -2, -44.5}), "tip")
  assert(nearP(base, {4, -2, -18.625}), "base")
  local tip1 = G.line(1.0)
  assert(nearP(tip1, {4, -2, -70.5}), "full-length blade")
end

-- blade along +z from 0 to 10 (tip at z 10), seen from +x at 100 units
local TIP, BASE, EYE = {0, 0, 10}, {0, 0, 0}, {100, 0, 5}

function T.test_band_shape_matches_the_exe()
  local size = 32
  local tris = G.build(TIP, BASE, EYE, size, {bias = 0})
  assert(#tris == 12, "6 quads = 12 triangles")
  local s = size * G.U
  local maxBelow, maxAbove, maxSideTip, maxSideBase = 0, 0, 0, 0
  for _, t in ipairs(tris) do
    for i = 1, 3 do
      local p, lit = t[i][1], t[i][2]
      assert(near(p[1], 0), "the band lies across the view (screen plane)")
      if lit == 1 then
        assert(nearP(p, TIP) or nearP(p, BASE), "bright only on the blade line")
      end
      if p[3] > 10 then maxAbove = math.max(maxAbove, p[3] - 10) end
      if p[3] < 0 then maxBelow = math.max(maxBelow, -p[3]) end
      if near(p[3], 10) then maxSideTip = math.max(maxSideTip, math.abs(p[2])) end
      if near(p[3], 0) then maxSideBase = math.max(maxSideBase, math.abs(p[2])) end
    end
  end
  assert(near(maxSideTip, 0.75 * s), "tip half width 3/4 size")
  assert(near(maxSideBase, 1.0 * s), "base half width = size")
  assert(near(maxAbove, 0.375 * s), "cap past the tip 3/8 size")
  assert(near(maxBelow, 0.5 * s), "cap past the base 1/2 size")
end

function T.test_bias_moves_every_vertex_toward_the_eye_on_its_own_ray()
  local a = G.build(TIP, BASE, EYE, 32, {bias = 0})
  local b = G.build(TIP, BASE, EYE, 32)
  assert(#a == #b)
  for k = 1, #a do
    for i = 1, 3 do
      local pa, pb = V.sub(a[k][i][1], EYE), V.sub(b[k][i][1], EYE)
      assert(near(V.len(pa) - V.len(pb), G.BIAS * G.U, 1e-6), "80 PSX nearer")
      assert(nearP(V.unit(pa), V.unit(pb), 1e-9), "same spot on screen")
      assert(a[k][i][2] == b[k][i][2])
    end
  end
  -- a camera right at the club: never more than half way to the eye
  local c = G.build(TIP, BASE, {12, 0, 5}, 32)
  for _, t in ipairs(c) do for i = 1, 3 do assert(V.len(V.sub(t[i][1], {12, 0, 5})) > 0) end end
end

function T.test_end_on_blade_draws_nothing()
  assert(#G.build(TIP, BASE, {0, 0, 100}, 32) == 0)
end

function T.test_plan()
  local id = function(p) return {p[1], p[2], p[3]} end
  assert(G.plan(0, 0, false, id, {100, 0, -30}) == nil, "level 0 draws nothing")
  local p1 = G.plan(1, 16, false, id, {100, 0, -30})
  assert(p1 and #p1.tris == 12 and p1.colour[3] == 255)
  local p3 = G.plan(3, 16, true, id, {100, 0, -30})
  local function width(p)
    local m = 0
    for _, t in ipairs(p.tris) do for i = 1, 3 do m = math.max(m, math.abs(t[i][1][2])) end end
    return m
  end
  assert(width(p3) > width(p1), "level 3 is wider")
end

-- ------------------------------------------------------------------ glue (gadget_draw.lua) on stubs
local function stubbed(fn, cvar, split, blade)
  local names = {"Angle", "Vector", "IsValid", "ClientsideModel", "SpikeGmod", "GetConVar", "EyePos", "CurTime",
                 "LocalToWorld", "CreateMaterial", "render", "mesh", "angle_zero", "file", "Matrix"}
  local old = {}
  for _, k in ipairs(names) do old[k] = _G[k] end
  local calls = {}
  local VM = {}
  local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VM) end
  VM.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
  VM.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return vec(a.x * b, a.y * b, a.z * b) end
  Vector = vec; Angle = function(p, y, r) return {p = p, y = y, r = r} end; angle_zero = Angle(0, 0, 0)
  IsValid = function(e) return e ~= nil end
  local props = {}
  ClientsideModel = function(model)
    local e = {model = model}
    for _, k in ipairs({"SetNoDraw", "SetPos", "SetAngles", "SetupBones", "DrawModel"}) do
      e[k] = function(_, v) calls[#calls + 1] = k; e[k .. "Arg"] = v end
    end
    function e:EnableMatrix(kind, m) self.matrix = m; calls[#calls + 1] = "EnableMatrix:" .. kind end
    props[model] = e
    return e
  end
  file = {Exists = function() return split == true end}
  Matrix = function() return {Scale = function(self, v) self.scale = v end} end
  SpikeGmod = {IsSpike = function() return true end, ClubGlow = G, Swing = dofile("addon/spikegmod/lua/spikegmod/core/swing.lua"),
               props = props}
  GetConVar = function(n) assert(n == G.CVAR) return {GetFloat = function() return cvar end} end
  EyePos = function() return vec(100, 0, -30) end
  CurTime = function() return 1.0 end
  LocalToWorld = function(p, a, pos) return vec(p.x + pos.x, p.y + pos.y, p.z + pos.z) end   -- angles 0 here
  CreateMaterial = function(name, shader, kv) calls[#calls + 1] = "mat:" .. shader; return {kv = kv} end
  local verts = 0
  render = {SetMaterial = function(m) calls[#calls + 1] = "SetMaterial"; assert(m.kv["$additive"] == 1) end}
  mesh = {Begin = function(_, n) calls[#calls + 1] = "Begin" .. n end, End = function() calls[#calls + 1] = "End" end,
          Position = function() end, TexCoord = function() end, Color = function() end,
          AdvanceVertex = function() verts = verts + 1 end}
  local D = dofile("addon/spikegmod/lua/spikegmod/gadget_draw.lua")
  local ok, err = pcall(fn, D, calls, function() return verts end)
  for _, k in ipairs(names) do _G[k] = old[k] end
  if not ok then error(err, 0) end
end

function T.test_glow_queued_after_the_club_and_drawn_in_the_translucent_pass()
  stubbed(function(D, calls, verts)
    assert(D.Glow == G)
    local owner = {LookupBone = function() return 14 end, GetNWString = function() return "" end,
      GetNWFloat = function() return 0 end,
      GetBoneMatrix = function()
        local a = {p = 0, y = 0, r = 0}
        function a.Forward() return Vector(1, 0, 0) end
        function a.Right() return Vector(0, -1, 0) end
        function a.Up() return Vector(0, 0, 1) end
        return {GetTranslation = function() return Vector(0, 0, 0) end, GetAngles = function() return a end}
      end}
    local wep = {GetOwner = function() return owner end, GetModel = function() return "models/spikegmod/club.mdl" end}
    D.queue = {}
    D.DrawWorld(wep, "club")
    assert(#D.queue == 1, "glow queued")
    assert(D.RunQueue(false, false) == 1)
    local s = table.concat(calls, ",")
    assert(s:find("mat:UnlitGeneric", 1, true) and s:find("Begin12", 1, true) and verts() == 36, s)
    D.queue = {}
    D.DrawWorld(wep, "net")
    D.RunQueue(false, false)
    assert(verts() == 36, "no glow on the net")
  end, 1)
end

local function fakeOwnerAt(bpos, blade)
  return {LookupBone = function() return 14 end, GetNWString = function() return "club" end,
    GetNWFloat = function(_, k, d) if k == "SpikeBlade" then return blade end return d end,
    GetBoneMatrix = function()
      local a = {p = 0, y = 0, r = 0}
      function a.Forward() return Vector(1, 0, 0) end
      function a.Right() return Vector(0, -1, 0) end
      function a.Up() return Vector(0, 0, 1) end
      return {GetTranslation = function() return Vector(bpos[1], bpos[2], bpos[3]) end, GetAngles = function() return a end}
    end}
end

function T.test_split_club_blade_grows_with_SpikeBlade_and_the_glow_follows()
  -- [helper/clubglow] handle + blade models; blade at BLADE_ORIGIN scaled (1, 1, s); glow tip = scaled blade tip
  stubbed(function(D, calls, verts)
    local tipZ
    local wep = {GetOwner = function() return fakeOwnerAt({10, 20, 30}, 2912) end,
                 GetModel = function() return "models/spikegmod/club.mdl" end}
    D.queue = {}
    local oldBuild = G.build
    G.build = function(tip, base, eye, size, opt) tipZ = tip[3]; return oldBuild(tip, base, eye, size, opt) end
    D.DrawWorld(wep, "club")
    local P = SpikeGmod.props
    assert(P[D.CLUB_HANDLE] and P[D.CLUB_BLADE] and not P["models/spikegmod/club.mdl"], "split models used")
    local h, b = P[D.CLUB_HANDLE], P[D.CLUB_BLADE]
    assert(h.SetPosArg.x == 10 and h.SetPosArg.z == 30, "handle at the hand")
    assert(b.SetPosArg.x == 14 and b.SetPosArg.y == 18 and b.SetPosArg.z == 11.5, "blade at BLADE_ORIGIN")
    assert(b.matrix and b.matrix.scale.x == 1 and b.matrix.scale.y == 1 and b.matrix.scale.z == 1.0, "full length")
    assert(#D.queue == 1 and D.RunQueue(false, false) == 1 and verts() == 36)
    G.build = oldBuild
    -- tip: 30 + (-(74 + 208 x 1.0) / 4) = -40.5
    assert(math.abs(tipZ - (30 - 70.5)) < 1e-9, "glow tip on the grown blade " .. tostring(tipZ))
  end, 1, true)
end

function T.test_old_build_falls_back_to_club_mdl()
  stubbed(function(D)
    local wep = {GetOwner = function() return fakeOwnerAt({0, 0, 0}, 0) end,
                 GetModel = function() return "models/spikegmod/club.mdl" end}
    D.queue = {}
    D.DrawWorld(wep, "club")
    assert(SpikeGmod.props["models/spikegmod/club.mdl"] and not SpikeGmod.props[D.CLUB_BLADE])
  end, 1, false)
end

function T.test_glow_off_at_level_0()
  stubbed(function(D, calls, verts)
    assert(D.GlowLevel() == 0)
    assert(D.DrawGlow({x = 0, y = 0, z = 0}, {p = 0, y = 0, r = 0}, nil) == false and verts() == 0)
  end, 0)
end

function T.test_glow_casts_no_shadow()
  -- The shadow copies carry only the club model; the band is a mesh drawn in the translucent pass.
  local Core = dofile("addon/spikegmod/lua/spikegmod/core/shadow_proxy.lua")
  local parts = Core.parts("club", {wepModel = "models/spikegmod/club.mdl"})
  assert(#parts == 1 and parts[1].model == "models/spikegmod/club.mdl")
  -- [helper/clubglow] split club: handle + blade copies (own slots), the blade placed and scaled like the draw
  local sp = Core.parts("club", {wepModel = "models/spikegmod/club.mdl", clubSplit = true})
  assert(#sp == 2 and sp[1].slot == "c1" and sp[1].model == "models/spikegmod/club_handle.mdl" and sp[1].at == "hand")
  assert(sp[2].slot == "c2" and sp[2].model == "models/spikegmod/club_blade.mdl" and sp[2].at == "club_blade")
  for _, q in ipairs(sp) do assert(not q.model:find("glow")) end
  local f = assert(io.open("addon/spikegmod/lua/spikegmod/shadow_proxy.lua", "rb"))
  local src = f:read("*a"); f:close()
  assert(not src:find("ClubGlow", 1, true) and not src:find("DrawGlow", 1, true))
  assert(src:find("D.BladePlace(hpos, hang, D.ClubScale(ply))", 1, true), "the blade copy uses the draw's placement and scale")
  assert(src:find("ManipulateBoneScale(0, Vector(sv[1], sv[2], sv[3]))", 1, true), "grown in its bones (shadow pass)")
end

return T
