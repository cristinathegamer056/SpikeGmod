-- core/shadow_proxy.lua and spikegmod/shadow_proxy.lua (GMod's shadow following the drawn Spike) on stubs.
-- Says nothing about the engine (whether a hidden copy really casts the RTT shadow): that is the live check
-- (SpikeGmod.ShadowDebug(), test plan step rttshadow).
local C = dofile("addon/spikegmod/lua/spikegmod/core/shadow_proxy.lua")
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, m) if math.abs(a - b) > 1e-6 then error((m or "") .. " expected " .. b .. " got " .. tostring(a), 2) end end
local T = {}

-- ------------------------------------------------------------------------------------------ core
function T.modes_and_fallback()
  local m, n = C.mode(nil); eq(n, 1); eq(m.hide, "override"); eq(m.body, true)
  m, n = C.mode(9); eq(n, 1, "unknown mode -> default")
  m, n = C.mode("2"); eq(n, 2); eq(m.hide, "alpha")
  eq(C.mode(3).hide, "none"); eq(C.mode(4).body, false); eq(C.mode(5).parent, true)
end

function T.body_angles_follow_the_drawn_yaw_not_the_eye()
  local p, y, r = C.bodyAngles(90, nil, 10, 0); eq(y, 90, "movement facing first"); eq(p, 0); eq(r, 0)
  p, y = C.bodyAngles(nil, nil, 10, 0); eq(y, 10, "spike_move 0: last applied yaw")
  p, y = C.bodyAngles(nil, nil, nil, 33); eq(y, 33, "nothing else: eye yaw")
  p, y = C.bodyAngles(45, 0x300, nil, 0); near(p, 67.5, "swim pitch 0x300 = 67.5 deg"); eq(y, 45)
end

function T.plan_rules()
  local base = {proxyOn = true, vanillaOn = false, isSpike = true, drawn = true, mode = 1}
  local function with(t) local o = {} for k, v in pairs(base) do o[k] = v end for k, v in pairs(t) do o[k] = v end return C.plan(o) end
  local p = with({}); eq(p.body, true); eq(p.gadgets, true); eq(p.ownShadow, false)
  p = with({proxyOn = false}); eq(p.body, false); eq(p.gadgets, false); eq(p.ownShadow, nil, "off: GMod's plain shadow")
  p = with({vanillaOn = true}); eq(p.body, false); eq(p.gadgets, false); eq(p.ownShadow, nil, "vanilla blob decides")
  p = with({drawn = false}); eq(p.body, false); eq(p.gadgets, false); eq(p.ownShadow, false, "not drawn: no shadow at all")
  p = with({isSpike = false}); eq(p.body, false); eq(p.gadgets, true, "other models: gadget copies only"); eq(p.ownShadow, nil)
  p = with({mode = 4}); eq(p.body, false); eq(p.gadgets, true); eq(p.ownShadow, nil, "mode 4 keeps his own")
end

function T.weapon_shadow_rule()
  eq(C.weaponShadow("spike_club", true, false), false); eq(C.weaponShadow("spike_hoop", false, true), false)
  eq(C.weaponShadow("spike_net", false, false), true, "both off: GMod's"); eq(C.weaponShadow("weapon_pistol", true, false), nil)
end

function T.parts_per_gadget()
  eq(#C.parts("club", {wepModel = "c.mdl"}), 1); eq(C.parts("net", {wepModel = "n.mdl"})[1].at, "hand")
  local r = C.parts("radar", {wepModel = "r.mdl", radarDrawn = true}); eq(#r, 4)
  eq(r[2].at, "screen1"); eq(r[3].at, "screen2"); eq(r[4].at, "tip")
  eq(#C.parts("radar", {wepModel = "r.mdl", radarDrawn = false}), 1, "climbing / other model: the stick only")
  eq(C.parts("flyer", {})[1].model, C.FLYER_MODEL, "still propeller, never the blur disc")
  eq(C.parts("hoop", {})[1].at, "hips"); eq(#C.parts("hoop", {hoopOn = true}), 0, "additive ring: none")
  eq(#C.parts("hoop", {hoopHidden = true}), 0, "crawl hide anims"); eq(#C.parts("spoon", {}), 0)
  local pp = C.parts("punch", {})                                     -- helper/punch: glove + spring on bone 0
  eq(#pp, 2); eq(pp[1].model, C.PUNCH_GLOVE); eq(pp[1].at, "punch_glove"); eq(pp[2].at, "punch_spring")
  eq(#C.parts("punch", {punchHidden = true}), 0); eq(C.KIND.spike_punch, "punch")
  eq(C.parts(C.KIND.spike_rccar, {wepModel = "rc.mdl"})[1].at, "hand", "helper/rccar: the remote in the hand")
  assert(C.GADGET_CLASSES.spike_rccar)
end

-- helper/gadgetfix: a gadget with copies whose SWEP keeps its own engine shadow casts a second, wrong one (bone-merged
-- at the hull centre with the eye angles): the Magic Punch's bug (user 2026-12-10).
function T.every_kind_has_its_weapon_shadow_off()
  for cls in pairs(C.KIND) do
    assert(C.GADGET_CLASSES[cls], cls .. " has shadow copies but its SWEP shadow stays on")
    eq(C.weaponShadow(cls, true, false), false, cls)
  end
  eq(C.weaponShadow("spike_punch", true, false), false, "the punch SWEP casts none while the copies do")
end

-- helper/gadgetfix: the punch copies carry a scale / RenderMultiply; they never share a slot with another gadget's copy
function T.punch_copies_have_their_own_slots()
  local used = {}
  for _, k in ipairs({"club", "net", "slingback", "rccar", "radar", "flyer", "hoop"}) do
    for _, p in ipairs(C.parts(k, {wepModel = "x.mdl", radarDrawn = true})) do used[p.slot] = true end
  end
  for _, p in ipairs(C.parts("punch", {})) do assert(not used[p.slot], "punch slot " .. p.slot .. " is shared") end
end

function T.diff_copies_cycle_always_rest_on_change()
  local s = {model = "a", seq = 3, cycle = 0.5, skin = 0, scale = 1, bodygroups = {[0] = 1}}
  local ch = table.concat(C.diff(s, {}), ",")
  eq(ch, "model,seq,cycle,skin,scale,bodygroups")
  eq(table.concat(C.diff(s, s), ","), "cycle", "same frame data: only the cycle")
  local d = {model = "a", seq = 2, cycle = 0, skin = 0, scale = 1, bodygroups = {[0] = 1}}
  eq(table.concat(C.diff(s, d), ","), "seq,cycle")
end

function T.yaw_diff_wraps()
  eq(C.yawDiff(10, 350), 20); eq(C.yawDiff(350, 10), -20); eq(C.yawDiff(90, 90), 0)
end

-- ------------------------------------------------------------------------------------------ glue (stubbed)
local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
local function ang(p, y, r) return {p = p or 0, y = y or 0, r = r or 0} end

local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateClientConVar", "GetConVar", "IsValid", "Vector", "Angle",
           "Color", "ClientsideModel", "player", "LocalPlayer", "file", "RENDERMODE_NORMAL", "RENDERMODE_TRANSALPHA",
           "RENDERGROUP_OPAQUE", "EF_NOSHADOW", "CurTime", "UnPredictedCurTime", "WorldToLocal", "MOVETYPE_LADDER", "FrameNumber", "Matrix", "LocalToWorld"}

local Ent = {}
Ent.__index = Ent
local function newEnt(t)
  t = t or {}
  t.calls = t.calls or {}
  t.pos = t.pos or vec(); t.ang = t.ang or ang()
  t.effects = t.effects or {}
  return setmetatable(t, Ent)
end
function Ent:log(n) self.calls[n] = (self.calls[n] or 0) + 1 end
function Ent:IsValid() return not self.removed end
function Ent:GetPos() return self.pos end
function Ent:SetPos(p) self.pos = p end
function Ent:GetAngles() return self.ang end
function Ent:SetAngles(a) self.ang = a end
function Ent:SetLocalPos(p) self.lpos = p end
function Ent:SetLocalAngles(a) self.lang = a end
function Ent:GetModel() return self.model end
function Ent:SetModel(m) self.model = m end
function Ent:GetSequence() return self.seq or 0 end
function Ent:SetSequence(s) self.seq = s end
function Ent:GetCycle() return self.cycle or 0 end
function Ent:SetCycle(c) self.cycle = c end
function Ent:SetPlaybackRate(r) self.rate = r end
function Ent:GetSkin() return self.skin or 0 end
function Ent:SetSkin(s) self.skin = s end
function Ent:GetModelScale() return self.scale or 1 end
function Ent:SetModelScale(s) self.scale = s end
function Ent:GetNumBodyGroups() return 1 end
function Ent:GetBodygroup(i) return (self.bg or {})[i] or 0 end
function Ent:SetBodygroup(i, v) self.bg = self.bg or {}; self.bg[i] = v end
function Ent:SetNoDraw(b) self.nodraw = b end
function Ent:GetNoDraw() return self.nodraw == true end
function Ent:DrawShadow(on) self.effects.noshadow = not on; self:log(on and "shadowOn" or "shadowOff") end
function Ent:IsEffectActive(f) return f == EF_NOSHADOW and self.effects.noshadow == true end
function Ent:CreateShadow() self:log("CreateShadow") end
function Ent:SetRenderMode(m) self.rmode = m end
function Ent:GetRenderMode() return self.rmode or 0 end
function Ent:SetColor(c) self.color = c end
function Ent:GetColor() return self.color or {a = 255} end
function Ent:InvalidateBoneCache() self:log("InvalidateBoneCache") end
function Ent:SetupBones() self:log("SetupBones") end
function Ent:MarkShadowAsDirty() self:log("MarkShadowAsDirty") end
function Ent:GetParent() return self.parent end
function Ent:SetParent(p) self.parent = p end
function Ent:Remove() self.removed = true end
function Ent:EntIndex() return -1 end
function Ent:EyeAngles() return self.eye or ang() end
function Ent:GetActiveWeapon() return self.wep end
function Ent:GetClass() return self.class end
function Ent:Nick() return self.nick or "p" end
function Ent:SetRenderAngles(a) self.renderAng = a; self:log("SetRenderAngles") end
function Ent:GetMoveType() return 0 end
function Ent:GetNWFloat(_, d) return d end
function Ent:GetNWBool(_, d) return d end
function Ent:IsPlayer() return self.isPlayer == true end
function Ent:IsDormant() return false end
function Ent:Alive() return true end
-- helper/gadgetfix: bones / scale stubs for the punch copies
function Ent:LookupBone() return 0 end
function Ent:GetBoneMatrix() local e = self
  return {GetTranslation = function() return e.pos end, GetAngles = function() return e.ang end} end
function Ent:ManipulateBoneScale(i, v) self.bscale = self.bscale or {}; self.bscale[i] = v; self:log("ManipulateBoneScale") end
function Ent:EnableMatrix(n, m) self.matrix = m; self:log("EnableMatrix") end
function Ent:DisableMatrix() self.matrix = nil; self:log("DisableMatrix") end
function Ent:GetNWInt(_, d) return d end

local function withStubs(world, fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, made = {}, {}
  local ok, err = pcall(function()
    CLIENT, SERVER = true, false
    RENDERMODE_NORMAL, RENDERMODE_TRANSALPHA, RENDERGROUP_OPAQUE, EF_NOSHADOW, MOVETYPE_LADDER = 0, 4, 7, 16, 9
    Vector, Angle = vec, ang
    Color = function(r, g, b, a) return {r = r, g = g, b = b, a = a} end
    IsValid = function(e) return e ~= nil and (type(e) ~= "table" or not e.removed) end
    CurTime = function() return 1 end
    FrameNumber = function() return 7 end
    WorldToLocal = function(p, a, op, oa) return vec(p.x - op.x, p.y - op.y, p.z - op.z), ang(a.p, a.y - oa.y, a.r) end
    hook = {Add = function(n, id, f) hooks[n] = f end}
    CreateClientConVar = function() end
    GetConVar = function(n) local v = world.cv[n] return v ~= nil and {GetInt = function() return v end} or nil end
    file = {Exists = function() return true end}
    ClientsideModel = function(m) local e = newEnt({model = m, csent = true}) made[#made + 1] = e return e end
    player = {GetAll = function() return world.players end}
    LocalPlayer = function() return world.players[1] end
    SpikeGmod = {
      IsSpike = function(p) return p.spike == true end,
      Shadow = {On = function() return world.vanilla == true end, Drawn = function(p) return p.drawn ~= false end,
                Sync = function(p) world.synced = (world.synced or 0) + 1 end},
      Movement = {State = function(p) return p.face and {face = p.face, anim = "run"} or nil end},
      GadgetDraw = {SPIKE_HAND = "spike_b14",
                    HandFrame = function(src, spike) world.handSrc = src
                      return src:GetPos() + vec(0, 0, 20), ang(0, src:GetAngles().y, 0) end},
    }
    local M = dofile("addon/spikegmod/lua/spikegmod/shadow_proxy.lua")
    SpikeGmod.ShadowProxy = M
    fn(M, hooks, made)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function spikeWorld()
  local club = newEnt({class = "spike_club", model = "models/spikegmod/club.mdl"})
  local ply = newEnt({isPlayer = true, spike = true, model = "models/spikegmod/spike.mdl", pos = vec(100, 50, 0),
                      eye = ang(0, 0, 0), face = 90, seq = 12, cycle = 0.25, wep = club})
  return {cv = {spike_shadow_proxy = 1, spike_shadow_proxy_mode = 1}, players = {ply}}, ply, club
end

function T.glue_body_copy_takes_the_drawn_yaw_and_frame()
  local world, ply, club = spikeWorld()
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    local body = M.sets[ply].body
    eq(body.model, ply.model); eq(body.ang.y, 90, "body yaw (movement facing), not the eye yaw 0")
    eq(body.pos, ply.pos); eq(body.seq, 12); eq(body.cycle, 0.25); eq(body.rate, 0, "frozen: follows the player only")
    eq(body.nodraw, false, "never EF_NODRAW (that kills its shadow)"); eq(body.effects.noshadow, false)
    eq(type(body.RenderOverride), "function", "mode 1: empty RenderOverride hides it on screen")
    eq(body.calls.MarkShadowAsDirty, 1); eq(body.calls.SetupBones, 1)
    eq(M.OwnShadowOff(ply), true, "the player's own shadow goes off")
    eq(world.synced, 1, "shadow.lua Sync asked every frame")
    ply.cycle = 0.5; ply.face = 120
    hooks.PreRender()
    eq(body.cycle, 0.5); eq(body.ang.y, 120); eq(body.calls.MarkShadowAsDirty, 2, "dirty every frame")
  end)
end

function T.glue_gadget_copy_sits_on_the_body_copys_hand()
  local world, ply, club = spikeWorld()
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    local set = M.sets[ply]
    eq(world.handSrc, set.body, "hand read from the body copy (the drawn pose), not the player")
    local g = set.g1
    eq(g.model, club.model); near(g.pos.z, 20); eq(g.ang.y, 90); eq(g.calls.MarkShadowAsDirty, 1)
    eq(club.effects.noshadow, true, "the SWEP's own (hull-centre) shadow off")
    ply.wep = nil
    hooks.PreRender(); hooks.PreRender()
    eq(g.nodraw, false, "[helper/shadowfix] 2 frames unused: kept (no shadow destroy / re-create on a flip)")
    hooks.PreRender()
    eq(g.nodraw, true, "gadget put away: its copy parked after PARK_FRAMES (no shadow)"); eq(set.body.nodraw, false)
  end)
end

function T.glue_modes_switch_live()
  local world, ply = spikeWorld()
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    local body = M.sets[ply].body
    world.cv.spike_shadow_proxy_mode = 2; hooks.PreRender()
    eq(body.RenderOverride, nil); eq(body.rmode, RENDERMODE_TRANSALPHA or 4); eq(body.color.a, 0)
    world.cv.spike_shadow_proxy_mode = 3; hooks.PreRender()
    eq(body.RenderOverride, nil); eq(body.color.a, 255, "debug: visible")
    world.cv.spike_shadow_proxy_mode = 5; hooks.PreRender()
    eq(M.sets[ply].g1.parent, body, "gadget parented to the body copy"); eq(M.sets[ply].g1.lpos.z, 20)
    eq(body.parent, nil)
    world.cv.spike_shadow_proxy_mode = 4; hooks.PreRender()
    eq(body.nodraw, true, "mode 4: no body copy"); eq(ply.renderAng.y, 90, "render angles set before the frame")
    eq(ply.calls.MarkShadowAsDirty, 1); eq(M.OwnShadowOff(ply), false, "his own shadow stays")
    eq(world.handSrc, ply, "gadget on the player's own bones"); eq(M.sets[ply].g1.parent, nil, "unparented")
  end)
end

function T.glue_off_and_vanilla_park_everything()
  local world, ply, club = spikeWorld()
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    world.cv.spike_shadow_proxy = 0; hooks.PreRender()
    eq(M.sets[ply].body.nodraw, true); eq(M.sets[ply].g1.nodraw, true); eq(M.OwnShadowOff(ply), false)
    eq(club.effects.noshadow, false, "SWEP shadow back to GMod's")
    world.cv.spike_shadow_proxy = 1; world.vanilla = true; hooks.PreRender()
    eq(M.sets[ply].body.nodraw, true, "vanilla blob: no copies"); eq(club.effects.noshadow, true, "vanilla: gadgets cast none")
  end)
end

function T.glue_not_drawn_and_player_gone()
  local world, ply = spikeWorld()
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    local body = M.sets[ply].body
    ply.drawn = false; hooks.PreRender(); hooks.PreRender(); hooks.PreRender()
    eq(body.nodraw, true, "look view / dead: no copy shadow (after PARK_FRAMES)"); eq(M.OwnShadowOff(ply), true, "and not his own either")
    world.players = {}; hooks.PreRender()
    eq(body.removed, true, "player gone: copies removed"); eq(M.sets[ply], nil)
  end)
end

function T.glue_other_models_get_gadget_copies_only()
  local world, ply, club = spikeWorld()
  ply.spike = false; ply.face = nil
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    eq(M.sets[ply].body, nil, "no body copy: their own shadow is right"); eq(world.handSrc, ply)
    eq(M.OwnShadowOff(ply), false)
  end)
end

function T.glue_debug_report()
  local world, ply = spikeWorld()
  ply.spikeRenderAng = ang(0, 90, 0)
  withStubs(world, function(M, hooks)
    hooks.PreRender()
    local d = M.Debug()
    eq(d.on, true); eq(d.mode, 1); eq(#d.players, 1)
    local p = d.players[1]
    eq(p.renderYaw, 90); eq(p.bodyYaw, 90); eq(p.ownShadowOff, false, "stub Sync does not toggle it")
    eq(p.proxies.body.yawVsBody, 0); eq(p.proxies.body.yawVsRender, 0); eq(p.proxies.body.nodraw, false)
    eq(p.proxies.g1.model, "models/spikegmod/club.mdl"); eq(p.weapon, "spike_club"); eq(p.weaponShadowOff, true)
  end)
end

-- helper/smooth (begin): the body copy takes the same blended yaw camera.lua draws Spike with (smooth_draw.lua)
function T.glue_body_copy_yaw_is_blended_between_ticks()
  local world, ply = spikeWorld()
  withStubs(world, function(M, hooks)
    local t = 10
    CurTime = function() return t end
    UnPredictedCurTime = CurTime
    SpikeGmod.Smooth = dofile("addon/spikegmod/lua/spikegmod/core/smooth.lua")
    SpikeGmod.Smooth.force = true
    SpikeGmod.SmoothDraw = dofile("addon/spikegmod/lua/spikegmod/smooth_draw.lua")
    hooks.PreRender()
    local body = M.sets[ply].body
    eq(body.ang.y, 90)
    t = t + 1 / 30; ply.face = 110; hooks.PreRender()
    eq(body.ang.y, 90, "the tick's new yaw: blend starts from what is drawn")
    t = t + 1 / 60; hooks.PreRender()
    if math.abs(body.ang.y - 100) > 1e-6 then error("half a tick later: " .. tostring(body.ang.y)) end
    t = t + 1 / 30; ply.face = 290; hooks.PreRender()
    if math.abs(body.ang.y - 290) > 1e-6 then error("an about-turn snaps: " .. tostring(body.ang.y)) end
    SpikeGmod.Smooth.force = nil
  end)
end
-- helper/smooth (end)


-- helper/gadgetfix: the spring's shadow copy is stretched in its bones (the RTT shadow pass reads only the bones; the
-- RenderMultiply matrix it had is applied only when the model is drawn: user "shadow follows the glove but not the
-- springs"). spike_shadow_spring 0 = the old matrix, switchable live.
function T.glue_punch_spring_copy_scaled_by_bone()
  local world, ply = spikeWorld()
  ply.wep = newEnt({class = "spike_punch", model = "models/spikegmod/punch.mdl"})
  withStubs(world, function(M, hooks)
    LocalToWorld = function(lp, la, op, oa) return vec(op.x + lp.x, op.y + lp.y, op.z + lp.z), oa end
    Matrix = function() return {Scale = function(m, v) m.s = v end} end
    SpikeGmod.Punch = dofile("addon/spikegmod/lua/spikegmod/core/punch.lua")
    SpikeGmod.SmoothDraw = {PunchE = function() return world.e end, BodyAngles = function(_, y, p) return p, y end}
    world.e = 2048
    hooks.PreRender()
    local set = M.sets[ply]
    local sp, gl = set.p2, set.p1
    assert(sp and gl, "glove + spring copies")
    eq(sp.model, "models/spikegmod/punch_spring.mdl"); eq(sp.nodraw, false); eq(sp.effects.noshadow, false)
    local d = SpikeGmod.Punch.drawLocal(2048, false)
    near(sp.bscale[0].x, d.springScale[1]); near(sp.bscale[0].y, d.springScale[2], "along: e / 4096 = 0.5")
    near(sp.bscale[0].y, 0.5); near(sp.bscale[0].z, d.springScale[3])
    eq(sp.matrix, nil, "no RenderMultiply on the shadow copy")
    eq(sp.calls.SetupBones, 1, "bones set up after the scale"); eq(sp.calls.MarkShadowAsDirty, 1)
    near(gl.scale, d.gloveScale)
    world.e = 4000; hooks.PreRender()
    near(sp.bscale[0].y, 4000 / 4096, "follows the extension every frame"); eq(sp.calls.MarkShadowAsDirty, 2)
    world.cv.spike_shadow_spring = 0; hooks.PreRender()
    assert(sp.matrix, "0: the old RenderMultiply"); near(sp.bscale[0].y, 1, "bone scale reset")
    world.cv.spike_shadow_spring = 1; hooks.PreRender()
    eq(sp.matrix, nil, "back to bone scale: matrix off"); near(sp.bscale[0].y, 4000 / 4096)
    local p = M.Debug().players[1]
    near(p.proxies.p2.springScale[2], 4000 / 4096, "debug reports the spring's bone scale")
  end)
end

-- [helper/shadowfix] flicker guard, height fade, recorder
function T.fade_rule_is_vanillas_size_ratio()
  local SC = dofile("addon/spikegmod/lua/spikegmod/core/shadow.lua")
  local h0 = SC.half(SC.SPIKE_HALF, 0)
  near(C.fade(h0, h0), 1); eq(C.alpha(1), 255)
  near(C.fade(SC.half(SC.SPIKE_HALF, 100), h0), (84 - 20) / 84, "100 u = 400 PSX: half 84 - 20")
  eq(C.fade(SC.half(SC.SPIKE_HALF, 420), h0), 0, "gone where vanilla's blob is gone (1680 PSX)")
  eq(C.fade(nil, h0), 0, "no ground in reach / water: none (vanilla)")
  eq(C.alpha(0.5), 128)
  local h = C.hideState("override", 100); eq(h.override, true); eq(h.transalpha, true); eq(h.a, 100)
  h = C.hideState("override", nil); eq(h.transalpha, false); eq(h.a, 255)
  eq(C.hideState("alpha").a, 0); eq(C.hideState("none").override, false)
  eq(C.shouldPark(1, true), false); eq(C.shouldPark(C.PARK_FRAMES, true), true); eq(C.shouldPark(1, false), true)
end

function T.summarize_finds_flag_flips()
  local rows = {
    {f = 1, copies = {["1:body"] = {exists = true, nd = false, ns = false, rm = 4, ov = true, a = 255}}, own = {[1] = true}},
    {f = 2, copies = {["1:body"] = {exists = true, nd = true, ns = false, rm = 4, ov = true, a = 200}}, own = {[1] = false}},
    {f = 3, copies = {["1:body"] = {exists = true, nd = false, ns = false, rm = 4, ov = true, a = 180}}, own = {[1] = true}},
  }
  local o = C.summarize(rows)
  eq(o.frames, 3); eq(o.nchanges, 4, "nodraw twice, own shadow twice")
  eq(o.changes[1].f, 2); eq(o.changes[1].field, "nd"); eq(#o.values["1:body.a"], 3)
end

local function fadeWorld(heightHalf)
  local world, ply, club = spikeWorld()
  local SC = dofile("addon/spikegmod/lua/spikegmod/core/shadow.lua")
  world.probeHalf = heightHalf
  return world, ply, club, SC
end
local function withFade(world, SC, fn)
  withStubs(world, function(M, hooks, made)
    SpikeGmod.Shadow.Core = SC
    SpikeGmod.Shadow.Probe = function(p, half) return world.probeHalf and {half = world.probeHalf} or nil end
    fn(M, hooks, made)
  end)
end
function T.glue_height_fade_sets_the_copies_alpha()
  local world, ply, club, SC = fadeWorld(nil)
  local h0 = SC.half(SC.SPIKE_HALF, 0)
  world.probeHalf = h0
  withFade(world, SC, function(M, hooks)
    hooks.PreRender()
    local set = M.sets[ply]
    eq(set.body.rmode, RENDERMODE_TRANSALPHA, "TRANSALPHA: its alpha sets the shadow's darkness (SetFalloffBias)")
    eq(set.body.color.a, 255, "on the ground: full"); eq(type(set.body.RenderOverride), "function", "still hidden")
    eq(set.g1.color.a, 255, "the gadget copy fades with him")
    world.probeHalf = SC.half(SC.SPIKE_HALF, 100); hooks.PreRender()
    eq(set.body.color.a, C.alpha(C.fade(world.probeHalf, h0))); eq(set.g1.color.a, set.body.color.a)
    world.probeHalf = nil; hooks.PreRender()
    eq(set.body.color.a, 0, "too high / over water: none (vanilla)"); eq(set.body.nodraw, false, "not parked: no churn")
    world.cv.spike_shadow_height = 0; hooks.PreRender()
    eq(set.body.rmode, RENDERMODE_NORMAL, "fade off: the plain copy"); eq(set.body.color.a, 255)
  end)
end
function T.glue_jumping_makes_no_churn_and_the_recorder_says_so()
  local world, ply, club, SC = fadeWorld(nil)
  local h0 = SC.half(SC.SPIKE_HALF, 0)
  withFade(world, SC, function(M, hooks, made)
    local t = 1
    CurTime = function() return t end
    world.probeHalf = h0
    hooks.PreRender()
    local n0 = #made
    M.RecordStart(3)
    for i = 1, 180 do                                    -- a 3 s jump arc at 60 fps, flags must not change
      t = 1 + i / 60
      local hgt = math.max(0, 60 * math.sin(math.pi * i / 90))
      world.probeHalf = SC.half(SC.SPIKE_HALF, hgt)
      ply.cycle = (i % 30) / 30
      hooks.PreRender()
    end
    local r = M.RecordResult()
    eq(#made, n0, "no copy created while jumping")
    eq(r.churn.created, 0); eq(r.churn.parked, 0); eq(r.churn.unparked, 0); eq(r.churn.removed, 0)
    eq(r.churn.ownToggle, 0); eq(r.nchanges, 0, "no flag flips")
    assert(r.frames >= 170, "recorded " .. r.frames)
    assert(#r.values["-1:body.a"] > 1, "alpha follows the height")
  end)
end

return T
