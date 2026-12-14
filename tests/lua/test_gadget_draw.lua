local D = dofile("addon/spikegmod/lua/spikegmod/gadget_draw.lua")
local T = {}

-- ---------------------------------------------------------------- minimal GMod math stubs (Source conventions)
-- Vector: x, y, z with + - and * scalar. Angle(p, y, r): Forward/Right/Up as Source AngleVectors; RotateAroundAxis
-- = right-handed rotation of the angle's frame about a world axis (VMatrix MatrixBuildRotationAboutAxis).
local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function(a, b)
  if type(a) == "number" then a, b = b, a end
  return vec(a.x * b, a.y * b, a.z * b)
end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function cross(a, b) return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end

local A = {}
A.__index = A
local rad, deg = math.rad, math.deg
local function ang(p, y, r) return setmetatable({p = p or 0, y = y or 0, r = r or 0}, A) end
function A:Forward()
  local p, y = rad(self.p), rad(self.y)
  return vec(math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), -math.sin(p))
end
function A:Right()
  local p, y, r = rad(self.p), rad(self.y), rad(self.r)
  local sp, cp, sy, cy, sr, cr = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(r), math.cos(r)
  return vec(-sr * sp * cy + cr * sy, -sr * sp * sy - cr * cy, -sr * cp)
end
function A:Up()
  local p, y, r = rad(self.p), rad(self.y), rad(self.r)
  local sp, cp, sy, cy, sr, cr = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(r), math.cos(r)
  return vec(cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp)
end
local function rotate(v, axis, a)   -- Rodrigues, axis unit length, a radians
  local c, s = math.cos(a), math.sin(a)
  return v * c + cross(axis, v) * s + axis * (dot(axis, v) * (1 - c))
end
local function fromBasis(f, l, u)   -- MatrixAngles
  local xy = math.sqrt(f.x * f.x + f.y * f.y)
  if xy > 0.001 then
    return deg(math.atan2(-f.z, xy)), deg(math.atan2(f.y, f.x)), deg(math.atan2(l.z, u.z))
  end
  return deg(math.atan2(-f.z, xy)), deg(math.atan2(-l.x, l.y)), 0
end
function A:RotateAroundAxis(axis, d)
  local f, l, u = self:Forward(), self:Right() * -1, self:Up()
  local a = rad(d)
  self.p, self.y, self.r = fromBasis(rotate(f, axis, a), rotate(l, axis, a), rotate(u, axis, a))
end

-- model-local point (x fwd, y left, z up) -> world, for an entity at pos with angles a
local function toWorld(pos, a, p)
  return pos + a:Forward() * p[1] + a:Right() * (-p[2]) + a:Up() * p[3]
end
local function near(a, b, eps) return math.abs(a - b) < (eps or 1e-3) end
local function nearV(a, b, eps) return near(a.x, b.x, eps) and near(a.y, b.y, eps) and near(a.z, b.z, eps) end

-- ---------------------------------------------------------------- GMod globals stubbed while a test runs
local log
local function withStubs(fn)
  local names = {"Angle", "Vector", "IsValid", "ClientsideModel", "SpikeGmod"}
  local old = {}
  for _, k in ipairs(names) do old[k] = _G[k] end
  Angle, Vector = ang, vec
  IsValid = function(e) return e ~= nil and e ~= false and not e.removed end
  ClientsideModel = function(model)
    local e = {model = model}
    for _, k in ipairs({"SetNoDraw", "SetPos", "SetAngles", "SetupBones", "DrawModel"}) do
      e[k] = function(_, v) log[#log + 1] = {k, v} end
    end
    return e
  end
  SpikeGmod = {IsSpike = function(ply) return ply.spike end}
  log = {}; D.props = {}
  local ok, err = pcall(fn)
  for _, k in ipairs(names) do _G[k] = old[k] end
  if not ok then error(err, 0) end
end

local function fakeOwner(spike, bones, bpos, bang)
  return {spike = spike,
    LookupBone = function(_, name) return bones[name] end,
    GetBoneMatrix = function()
      return {GetTranslation = function() return vec(bpos.x, bpos.y, bpos.z) end,
              GetAngles = function() return ang(bang.p, bang.y, bang.r) end}
    end}
end
local function fakeWep(owner, model)
  return {GetOwner = function() return owner end, GetModel = function() return model end,
          DrawModel = function() log[#log + 1] = {"wep:DrawModel"} end}
end
local function logged(name)
  for _, e in ipairs(log) do if e[1] == name then return e[2] end end
end

-- ---------------------------------------------------------------- tests
function T.test_spike_hand_is_bone_14_with_no_offset()
  -- measured: the game draws every held gadget with Spike's bone-14 matrix as is (research/NOTES.md)
  assert(D.HandBoneName(true) == "spike_b14")
  local h = D.HandOffsets(true)
  for _, k in ipairs({"forward", "right", "up", "pitch", "yaw", "roll"}) do assert(h[k] == 0, k) end
end

function T.test_stock_hand_keeps_its_guess()
  assert(D.HandBoneName(false) == "ValveBiped.Bip01_R_Hand")
  local h = D.HandOffsets(false)
  assert(h.pitch == 90)   -- turns the model's -Z head along the stock hand (GUESS)
end

function T.test_world_draw_uses_a_copy_at_the_hand_bone_not_the_bone_merged_weapon()
  -- The bug seen in game (build/tb_run3/19_club_3p): the bone-merged weapon was drawn at the owner's hull centre.
  -- The gadget must be drawn by a client-side copy placed exactly at the hand bone, bones set up after placing.
  withStubs(function()
    local bpos, bang = vec(10, -16, 29), ang(-30, 40, 75)
    D.DrawWorld(fakeWep(fakeOwner(true, {spike_b14 = 14}, bpos, bang), "models/spikegmod/club.mdl"), "club")
    local order = {}
    for i, e in ipairs(log) do order[e[1]] = order[e[1]] or i end
    assert(not order["wep:DrawModel"], "the bone-merged weapon itself must not be drawn")
    assert(D.props["models/spikegmod/club.mdl"].model == "models/spikegmod/club.mdl")
    assert(nearV(logged("SetPos"), bpos), "copy not at the hand bone")
    local a = logged("SetAngles")
    assert(near(a.p, bang.p) and near(a.y, bang.y) and near(a.r, bang.r), "copy not turned like the hand bone")
    assert(logged("SetNoDraw") == true, "the copy must not draw on its own")
    assert(order.SetPos < order.SetupBones and order.SetAngles < order.SetupBones and order.SetupBones < order.DrawModel)
  end)
end

function T.test_net_is_drawn_in_the_translucent_pass()
  -- The net's mesh is additive (no depth write): drawn in the opaque pass, later models behind it painted over it.
  -- It is placed at PostPlayerDraw time but drawn from PostDrawTranslucentRenderables (not the depth/skybox passes).
  withStubs(function()
    local bpos, bang = vec(10, -16, 29), ang(-30, 40, 75)
    D.queue = {}
    D.DrawWorld(fakeWep(fakeOwner(true, {spike_b14 = 14}, bpos, bang), "models/spikegmod/net.mdl"), "net")
    assert(logged("DrawModel") == nil and #D.queue == 1, "net not drawn in the opaque pass")
    assert(D.RunQueue(true, false) == 0 and D.RunQueue(false, true) == 0)
    assert(#D.queue == 1, "depth / skybox passes leave the queue")
    assert(D.RunQueue(false, false) == 1)
    assert(nearV(logged("SetPos"), bpos) and #D.queue == 0, "drawn at the hand in the translucent pass")
    log = {}
    D.DrawWorld(fakeWep(fakeOwner(true, {spike_b14 = 14}, bpos, bang), "models/spikegmod/club.mdl"), "club")
    local drew = false
    for _, e in ipairs(log) do drew = drew or e[1] == "DrawModel" end
    assert(drew, "the opaque club still draws right away")
    assert(#D.queue == 1, "[helper/clubglow] only the club's glow band waits for the translucent pass")
  end)
end

function T.test_world_draw_head_follows_the_bone_axes()
  -- Spike: the model's -Z head goes along the bone's -Up, whatever the bone angles (no offset, no turn).
  withStubs(function()
    local bang = ang(20, -70, 130)
    D.DrawWorld(fakeWep(fakeOwner(true, {spike_b14 = 14}, vec(0, 0, 0), bang), "m"), "club")
    assert(nearV(toWorld(vec(0, 0, 0), logged("SetAngles"), {0, 0, -1}), bang:Up() * -1), "head not along -Up")
  end)
end

function T.test_stock_hand_puts_the_head_along_the_bone()
  -- stock: pitch 90 about the bone's right turns the -Z head onto the bone's forward axis, 2 units out (GUESS values)
  withStubs(function()
    local bang = ang(10, 30, -20)
    D.DrawWorld(fakeWep(fakeOwner(false, {["ValveBiped.Bip01_R_Hand"] = 5}, vec(1, 2, 3), bang), "m"), "club")
    assert(nearV(logged("SetPos"), vec(1, 2, 3) + bang:Forward() * 2))
    assert(nearV(toWorld(vec(0, 0, 0), logged("SetAngles"), {0, 0, -1}), bang:Forward()), "stock head not along forward")
  end)
end

function T.test_falls_back_to_the_weapon_without_owner_or_bone()
  withStubs(function()
    D.DrawWorld(fakeWep(nil, "m"), "club")
    assert(#log == 1 and log[1][1] == "wep:DrawModel")
    log = {}
    D.DrawWorld(fakeWep(fakeOwner(true, {}, vec(), ang()), "m"), "club")
    assert(#log == 1 and log[1][1] == "wep:DrawModel")
  end)
end

function T.test_held_gadget_draws_after_its_owner_not_from_the_weapon()
  -- Spike's body yaw is set in PrePlayerDraw; the weapon's own draw could come first and read stale hand bones,
  -- so a held gadget waits for the owner's PostPlayerDraw (user: gadget trailed the hand while turning)
  withStubs(function()
    local owner = fakeOwner(true, {spike_b14 = 14}, vec(1, 2, 3), ang(0, 90, 0))
    local wep = fakeWep(owner, "models/spikegmod/club.mdl")
    wep.GetClass = function() return "spike_club" end
    D.WorldModel(wep, "club")
    assert(#log == 0, "weapon draw of a held gadget must draw nothing")
    owner.GetActiveWeapon = function() return wep end
    D.DrawHeld(owner)
    assert(logged("DrawModel") ~= nil or #log > 0, "PostPlayerDraw draws the gadget")
    assert(nearV(logged("SetPos"), vec(1, 2, 3)), "at the hand bone")
    log = {}
    local dropped = fakeWep(nil, "m")
    D.WorldModel(dropped, "club")
    assert(logged("wep:DrawModel") ~= nil or log[1][1] == "wep:DrawModel", "dropped gadget draws itself")
    log = {}
    local other = fakeWep(owner, "m"); other.GetClass = function() return "weapon_physgun" end
    owner.GetActiveWeapon = function() return other end
    D.DrawHeld(owner)
    assert(#log == 0, "other weapons are not drawn by us")
  end)
end

function T.test_victory_warp_out_draws_nothing_in_hand()
  -- user 2026-12-14: the warp-out showed the Water Net in his hand (HideGadget true -> swim branch); vanilla: nothing
  withStubs(function()
    local owner = fakeOwner(true, {spike_b14 = 14}, vec(1, 2, 3), ang(0, 90, 0))
    local wep = fakeWep(owner, "models/spikegmod/club.mdl")
    wep.GetClass = function() return "spike_club" end
    owner.GetActiveWeapon = function() return wep end
    local old = SpikeGmod.Victory
    SpikeGmod.Victory = {Warping = function() return true end}
    local ok, err = pcall(function()
      assert(D.HideGadget(owner) == true)
      log = {}
      D.DrawHeld(owner)
      assert(#log == 0, "nothing drawn during the warp-out")
    end)
    SpikeGmod.Victory = old
    assert(ok, err)
  end)
end

function T.test_no_first_person_view_model_code()
  -- vanilla plays in third person (docs/camera_study.md): the view-model placement is gone for good
  assert(D.VIEW == nil and D.ViewModelPosition == nil)
  for _, kind in ipairs({"club", "net"}) do
    local f = assert(io.open("addon/spikegmod/lua/weapons/spike_" .. kind .. ".lua", "rb"))
    local src = f:read("*a"); f:close()
    assert(not src:find("GetViewModelPosition", 1, true), kind .. " still places a view model")
    assert(src:find("function SWEP:PreDrawViewModel() return true end", 1, true), kind .. " draws a view model")
  end
end

-- [helper/netsway] the held net is net_sway.mdl with its 3 bones set from core/net_sway.lua
local NS = dofile("addon/spikegmod/lua/spikegmod/core/net_sway.lua")
local function netStubs(fn)
  withStubs(function()
    local oldM, oldCT, oldOk = Matrix, CurTime, D.NetSwayOk
    Matrix = function(rows) return {rows = rows} end
    local now = 1000 / 30 + 0.001
    CurTime = function() return now end
    SpikeGmod.NetSway = NS
    D.NetSwayOk = function() return true end
    local made = {}
    local cm = ClientsideModel
    ClientsideModel = function(model)
      local e = cm(model)
      e.LookupBone = function(_, n) return ({net_handle = 0, net_bag = 1, net_tip = 2})[n] end
      e.AddCallback = function(self, name, f) self.cb = {name, f} end
      e.SetBoneMatrix = function(self, i, m) self.bones = self.bones or {}; self.bones[i] = m end
      e.SetupBones = function(self) log[#log + 1] = {"SetupBones"}; if self.cb then self.cb[2](self, 3) end end
      made[#made + 1] = e
      return e
    end
    local ok, err = pcall(fn, made, function(t) now = t end)
    Matrix, CurTime, D.NetSwayOk = oldM, oldCT, oldOk
    D.netState = setmetatable({}, {__mode = "k"})
    if not ok then error(err, 0) end
  end)
end

function T.test_net_sway_model_gets_its_three_bones()
  netStubs(function(made, setTime)
    local bpos, bang = vec(10, -16, 29), ang(-30, 40, 75)
    local owner = fakeOwner(true, {spike_b14 = 14}, bpos, bang)
    D.queue = {}
    D.DrawWorld(fakeWep(owner, "models/spikegmod/net.mdl"), "net")
    assert(#D.queue == 1 and logged("DrawModel") == nil, "translucent pass, as the plain net")
    D.RunQueue(false, false)
    local p = D.props[D.NET_SWAY_MODEL]
    assert(p and p.cb and p.cb[1] == "BuildBonePositions", "net_sway.mdl drawn, bones set in its callback")
    assert(p.bones and p.bones[0] and p.bones[1] and p.bones[2], "all 3 bones set")
    assert(p.spikeNetBones == nil, "bone data cleared after the draw (shared copy)")
    -- the handle bone = the hand frame (columns = forward, left, up; translation = the hand)
    local h = p.bones[0].rows
    local F, R, U = bang:Forward(), bang:Right(), bang:Up()
    for a, c in ipairs({"x", "y", "z"}) do
      assert(near(h[a][1], F[c]) and near(h[a][2], -R[c]) and near(h[a][3], U[c]) and near(h[a][4], bpos[c]), "handle " .. c)
    end
    -- first tick: s = the droop alone; bag translation = hand * (6, 0, -46) (the sway turns it, never moves it)
    local b = p.bones[1].rows
    local want = toWorld(bpos, bang, {6, 0, -46})
    assert(near(b[1][4], want.x) and near(b[2][4], want.y) and near(b[3][4], want.z), "bag position")
  end)
end

function T.test_net_sway_trails_a_moving_hand()
  -- hand turned yaw 90: the bag hangs along -y; a hand moving +x (= PSX world +x) swings the tip back (-x).
  -- (Vanilla quirk, MEASURED: only the world x / y (vertical) parts of s count; MatrixNormal rebuilds row 2, so the
  -- PSX world z part, GMod y, is lost. GMod x / y / z = PSX x / z / -y, as the levels are built.)
  netStubs(function(made, setTime)
    local bang, bpos = ang(0, 90, 0), vec(0, 0, 0)
    local wep = fakeWep(fakeOwner(true, {spike_b14 = 14}, bpos, bang), "m")   -- one player (its sway state)
    local function drawAt(x, t)
      setTime(t)
      bpos.x = x
      D.queue = {}
      D.DrawWorld(wep, "net")
      D.RunQueue(false, false)
      local tip = D.props[D.NET_SWAY_MODEL].bones[2].rows
      return tip[1][4] - x
    end
    local rest = drawAt(0, 1000 / 30 + 0.001)
    assert(near(drawAt(0, 1001 / 30 + 0.001), rest), "still: the rest droop")
    local early = drawAt(4, 1002 / 30 + 0.01 / 30)   -- start of the tick: still near last tick's s (blend)
    local late = drawAt(4, 1002 / 30 + 0.99 / 30)    -- end of the tick: this tick's s
    assert(late < rest - 1, "the tip trails behind a hand moving +x: " .. late .. " vs " .. rest)
    assert(early > late, "blended between ticks: " .. early .. " / " .. late)
  end)
end

function T.test_net_switch_keeps_the_vanilla_equip_jerk()
  netStubs(function(made, setTime)
    local owner = fakeOwner(true, {spike_b14 = 14}, vec(0, 0, 0), ang(0, 0, 0))
    owner.GetNWString = function(_, _, d) return d end
    local net, club = fakeWep(owner, "n"), fakeWep(owner, "c")
    net.GetClass = function() return "spike_net" end
    club.GetClass = function() return "spike_slingback" end
    owner.GetActiveWeapon = function() return net end
    setTime(500 / 30 + 0.001); D.DrawHeld(owner); D.RunQueue(false, false)
    owner.GetActiveWeapon = function() return club end
    for k = 501, 520 do setTime(k / 30 + 0.001); D.DrawHeld(owner); D.RunQueue(false, false) end
    local moved = fakeOwner(true, {spike_b14 = 14}, vec(200, 0, 0), ang(0, 0, 0))
    local net2 = fakeWep(moved, "n"); net2.GetClass = net.GetClass
    moved.GetActiveWeapon = function() return net2 end
    D.netState[moved] = D.netState[owner]
    setTime(521 / 30 + 0.001); D.DrawHeld(moved); D.RunQueue(false, false)
    local st = D.netState[moved]
    assert(st.s1[1] == -NS.LIMIT, "stale prev after a switch: one clamped jerk (vanilla), got " .. tostring(st.s1[1]))
  end)
end

function T.test_queued_draws_start_at_full_blend_and_colour()
  -- [s12] Bug (user, in game): during the double jump the net's solid handle + rim vanished, the see-through mesh
  -- stayed. In the air Spike's hidden shadow copies are RENDERMODE_TRANSALPHA with the height-fade alpha
  -- (shadow_proxy.lua); the engine's translucent pass sets render blend / colour modulation per entity from that and
  -- leaves the last value (Source SDK 2013 viewrender.cpp DrawTranslucentRenderable). The queue then drew the net's
  -- solid faces at that blend (an additive mesh ignores it). Every queued draw must start at blend 1, colour 1, and
  -- the pass's own state comes back afterwards.
  withStubs(function()
    local oldRender = render
    local blend, col = 0.1, {0.3, 0.4, 0.5}
    local seen = {}
    render = {GetBlend = function() return blend end, SetBlend = function(b) blend = b end,
              GetColorModulation = function() return col[1], col[2], col[3] end,
              SetColorModulation = function(r, g, b) col = {r, g, b} end}
    local ok, err = pcall(function()
      D.queue = {}
      D.Later(function() seen[#seen + 1] = {blend, col[1], col[2], col[3]}; blend = 0.2; col = {0, 0, 0} end)
      D.Later(function() seen[#seen + 1] = {blend, col[1], col[2], col[3]} end)
      assert(D.RunQueue(false, false) == 2)
      for i = 1, 2 do
        local v = seen[i]
        assert(v[1] == 1 and v[2] == 1 and v[3] == 1 and v[4] == 1,
          "queued draw " .. i .. " ran at blend " .. v[1] .. " colour " .. v[2] .. "," .. v[3] .. "," .. v[4])
      end
      assert(blend == 0.1 and col[1] == 0.3 and col[2] == 0.4 and col[3] == 0.5, "pass state not restored")
    end)
    render = oldRender
    if not ok then error(err, 0) end
  end)
end

return T
