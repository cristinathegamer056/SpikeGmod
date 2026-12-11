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

return T
