-- Client: where the club and net are drawn: in the owner's hand (third person). There is no first-person view
-- model: vanilla plays in third person (docs/camera_study.md; the SWEPs never draw one).
-- The models are Ape Escape's own gadget models (builder/gadgetmodels.py). Their origin and axes ARE Spike's hand
-- bone (spike_b14) frame, as the game draws them: the club handle and the net handle with that bone's matrix, the
-- club blade and the net bag at fixed offsets from it (measured 2026-12-09 in the research copy, research/NOTES.md
-- "Gadget models: DECODED"). The head of each gadget (blade, bag) points along the model's -Z.
-- The box stand-ins (builder/gadgets.py, used only if the decode fails) are built the same way: grip at the origin,
-- head along -Z.
--
-- Third person is drawn with a separate client-side copy of the model, NOT the weapon entity itself. A held weapon
-- is bone-merged to its owner (EF_BONEMERGE + EF_BONEMERGE_FASTCULL): with no bone of its own to merge (ours has
-- only "static_prop") the engine places it at the owner's WorldSpaceCenter() with the owner's angles, and its bones
-- are set up from that, so SetRenderOrigin/SetRenderAngles + DrawModel did not move it. Seen in game 2026-12-09
-- (build/tb_run3/19_club_3p): the club stood upright at the middle of Spike's 50-unit hull (z ~25), not at his
-- raised right hand, so its -Z head hung down between his legs; the net's 64-unit bag went into the ground.
-- The copy is placed from GetBoneMatrix (this frame's bones; GetBonePosition can lag a tick) and SetupBones() is
-- called before drawing it, as in the wiki's WEAPON:DrawWorldModel example. The model and bone frames themselves
-- were right: builder/tests/test_gadgetmodels.py checks offline that the compiled hand bone carries the head up and
-- forward at the idle frame, the direction measured in the game.
local M = {}

-- Box of each gadget in its own frame (GMod units, hand frame, head along -Z): min and max corners. MEASURED on the
-- exported models. Reference data (no first-person placement uses it any more) (builder/gadgetmodels.py; builder/tests/test_gadgetmodels.py checks these against the export).
M.SIZE = {
  club = {min = {-1.5, -7.0, -44.5}, max = {8.8, 3.2, 10.5}},
  net  = {min = {-28.2, -19.2, -63.8}, max = {6.2, 15.8, 10.2}},
  slingback = {min = {3.25, -10.5, -15.5}, max = {5.25, 8.25, 6.75}},
  radar = {min = {-0.5, -17.25, -51.25}, max = {6.5, -0.75, 5.0}},    -- the stick (item 2); weapons/spike_radar.lua
  club_handle = {min = {-1.5, -7.0, -17.25}, max = {8.75, 3.25, 10.5}},   -- helper/clubglow: held club, handle
  club_blade = {min = {-1.5, -1.5, -52.0}, max = {1.5, 1.5, -0.25}},       -- blade unscaled, own frame (origin BLADE_ORIGIN)
}

-- Third person: offsets from the hand bone (bone-local forward, right, up) and angles.
-- spike: MEASURED. The game draws the gadget with the hand bone's own matrix, so no offset and no turn
--        (switch 0x80063CC4 -> club 0x8009ABF4, net 0x80098FEC; both use Spike's matrix 15 = bone 14).
-- stock: GUESS, for other player models (ValveBiped right hand); pitch 90 puts the model's -Z head along the bone.
--        Placed the same way as for Spike (bone matrix, client-side copy), so the guess itself is unchanged.
-- The Slingback Shooter is the same: rigid item 3 drawn with Spike's matrix 15 as is (EXE 0x8009AE3C, draw fn
-- 0x8009AD60; docs/slingback.md), so it shares these offsets. Its band is drawn by weapons/spike_slingback.lua.
-- The Monkey Radar's stick too (item 2 with matrix 15, EXE 0x8009A574); its screens, head and beam: spike_radar.lua.
M.HAND = {
  spike = {forward = 0, right = 0, up = 0, pitch = 0, yaw = 0, roll = 0},    -- measured (research/NOTES.md)
  stock = {forward = 2, right = 0, up = 0, pitch = 90, yaw = 0, roll = 0},   -- GUESS
}

-- spike_bNN names come from builder/apeexport.py nodes(). Bone 14 is the hand the game attaches every held
-- gadget to (Spike's matrix 15, research/NOTES.md); builder test_compile checks it is on Spike's right side.
M.SPIKE_HAND = "spike_b14"
M.STOCK_HAND = "ValveBiped.Bip01_R_Hand"

function M.HandBoneName(isSpike) return isSpike and M.SPIKE_HAND or M.STOCK_HAND end
function M.HandOffsets(isSpike) return isSpike and M.HAND.spike or M.HAND.stock end

-- World position and angles of the gadget's frame in owner's hand, or nil when the bone or its matrix is missing.
function M.HandFrame(owner, isSpike)
  local bone = owner:LookupBone(M.HandBoneName(isSpike))
  if not bone then return nil end
  local m = owner:GetBoneMatrix(bone)
  if not m then return nil end
  local bpos, bang = m:GetTranslation(), m:GetAngles()
  local h = M.HandOffsets(isSpike)
  bpos = bpos + bang:Forward() * h.forward + bang:Right() * h.right + bang:Up() * h.up
  if h.pitch ~= 0 then bang:RotateAroundAxis(bang:Right(), h.pitch) end
  if h.yaw ~= 0 then bang:RotateAroundAxis(bang:Up(), h.yaw) end
  if h.roll ~= 0 then bang:RotateAroundAxis(bang:Forward(), h.roll) end
  return bpos, bang
end

-- One hidden client-side copy per model path, only ever drawn by DrawWorld.
M.props = {}
function M.Prop(model)
  local p = M.props[model]
  if not IsValid(p) then
    p = ClientsideModel(model)
    if not IsValid(p) then return nil end
    p:SetNoDraw(true)
    M.props[model] = p
  end
  return p
end

-- See-through gadget parts (PSX semi-transparent faces exported $additive: the net's mesh, the flyer's blades, the
-- hoop's ring, the radar's beam) must be drawn in the translucent pass, after every opaque model: drawn in the
-- opaque pass (PostPlayerDraw) they write no depth, so any model drawn later, even one BEHIND them, painted over
-- them (user, 2026-12-10: "models go through the net as if they are in front of it"). The placement is worked out
-- in PostPlayerDraw (the owner's bones are current there) and the draw itself is queued for
-- PostDrawTranslucentRenderables. Each queued draw must set every bit of state it needs (pos, angles, scale...).
M.queue = {}
function M.Later(fn) M.queue[#M.queue + 1] = fn end
-- [s12] Each queued draw starts at render blend 1 and colour modulation 1: the engine's translucent pass leaves the
-- last translucent entity's values set (Source SDK 2013 viewrender.cpp DrawTranslucentRenderable: SetBlend from its
-- alpha, SetColorModulation, no reset). In the air Spike's hidden shadow copies are TRANSALPHA with the height-fade
-- alpha (shadow_proxy.lua), so the held net's solid handle + rim were drawn at that blend and vanished during the
-- double jump while its additive mesh (blend ignored) stayed (user, 2026-12-14). The pass's own values come back after.
function M.RunQueue(depth, sky)
  if depth or sky then return 0 end
  local q = M.queue
  M.queue = {}
  local R = render
  local full = R and R.GetBlend and R.SetBlend and R.GetColorModulation and R.SetColorModulation
  local b0, r0, g0, c0
  if full then b0 = R.GetBlend(); r0, g0, c0 = R.GetColorModulation() end
  for i = 1, #q do
    if full then R.SetBlend(1); R.SetColorModulation(1, 1, 1) end
    q[i]()
  end
  if full then R.SetBlend(b0); R.SetColorModulation(r0, g0, c0) end
  return #q
end
M.TRANSLUCENT = {net = true}   -- held gadgets drawn whole in the translucent pass (their mesh is see-through)

-- [helper/clubglow] The Stun Club's glow band (vanilla, EXE 0x8002020C; core/club_glow.lua). Drawn in the translucent
-- pass from the club prop's own placement (pos, ang), so it follows the drawn club exactly. A mesh, not a model: it
-- casts no shadow (the shadow copies, shadow_proxy.lua, only carry club.mdl).
M.Glow = SpikeGmod and SpikeGmod.ClubGlow   -- loaded by autorun/spikegmod_init.lua before this file
if CreateClientConVar and M.Glow then
  CreateClientConVar(M.Glow.CVAR, tostring(M.Glow.DEFAULT), true, false,
    "Stun Club glow: 0 off, 1 vanilla (default), 2-3 stronger (not vanilla).", 0, M.Glow.MAX)
end
function M.GlowLevel()
  local cv = GetConVar and GetConVar(M.Glow.CVAR)
  return M.Glow.level(cv and cv:GetFloat() or M.Glow.DEFAULT)
end
local glowMat
-- toWorld(p) -> {x, y, z}; eye {x, y, z}; scale = blade scale; opt = core build options (the menu's units).
function M.DrawGlowWith(toWorld, eye, swinging, scale, opt)
  local G = M.Glow
  local lv = G and M.GlowLevel() or 0
  if lv <= 0 then return false end
  local plan = G.plan(lv, math.floor(CurTime() * 30), swinging, toWorld, eye, scale, opt)
  if not plan then return false end
  glowMat = glowMat or CreateMaterial("spikegmod_club_glow", "UnlitGeneric", {
    ["$basetexture"] = "color/white", ["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$additive"] = 1, ["$nocull"] = 1,
  })
  local c = plan.colour
  render.SetMaterial(glowMat)
  mesh.Begin(MATERIAL_TRIANGLES, #plan.tris)
  for _, t in ipairs(plan.tris) do
    for i = 1, 3 do
      local v, lit = t[i][1], t[i][2]
      mesh.Position(Vector(v[1], v[2], v[3]))
      mesh.TexCoord(0, 0.5, 0.5)
      mesh.Color(c[1] * lit, c[2] * lit, c[3] * lit, 255)
      mesh.AdvanceVertex()
    end
  end
  mesh.End()
  return true
end
function M.DrawGlow(pos, ang, owner, scale)
  local swinging = IsValid(owner) and owner:GetNWString("SpikeSwingKind", "") == "club"
  local e = EyePos()
  return M.DrawGlowWith(function(p)
    local w = LocalToWorld(Vector(p[1], p[2], p[3]), angle_zero, pos, ang)
    return {w.x, w.y, w.z}
  end, {e.x, e.y, e.z}, swinging, scale)
end

-- [helper/clubglow] The held club's blade grows during a swing / spin (core/swing.lua bladeStep, EXE 0x8009A800):
-- the club is drawn as club_handle.mdl (hand frame) + club_blade.mdl (its own frame) at BLADE_ORIGIN in the hand
-- frame, scaled along the model's Z (PSX y) by s. BLADE_ORIGIN = C . (16, 74, -8) x 0.25 (builder/gadgetmodels.py
-- BLADE_T). Old builds without the two models draw club.mdl (rest blade) as before.
M.CLUB_HANDLE = "models/spikegmod/club_handle.mdl"
M.CLUB_BLADE = "models/spikegmod/club_blade.mdl"
M.BLADE_ORIGIN = {4, -2, -18.5}
local splitOk
function M.ClubSplit()
  if splitOk == nil and file and file.Exists then
    splitOk = file.Exists(M.CLUB_HANDLE, "GAME") and file.Exists(M.CLUB_BLADE, "GAME")
  end
  return splitOk == true
end
-- The drawn blade scale of a player's club: the server's L (SpikeBlade, once a tick), blended between ticks.
function M.ClubScale(ply)
  local SD = SpikeGmod and SpikeGmod.SmoothDraw
  if SD and SD.ClubBlade then return SD.ClubBlade(ply) end
  local W = SpikeGmod and SpikeGmod.Swing
  local L = IsValid(ply) and ply:GetNWFloat("SpikeBlade", 0) or 0
  return W and W.bladeScale(L) or 0.5
end
-- Blade placement from the club frame: world pos, angles and the model scale vector (x, y, z) for s.
function M.BladePlace(pos, ang, s)
  local o = M.BLADE_ORIGIN
  return LocalToWorld(Vector(o[1], o[2], o[3]), angle_zero, pos, ang), ang, {1, 1, s}
end
local function scaleMatrix(p, v)
  local m = Matrix()
  m:Scale(Vector(v[1], v[2], v[3]))
  p:EnableMatrix("RenderMultiply", m)
end

-- [helper/netsway] The held Time Net sways like vanilla (core/net_sway.lua, EXE 0x80098FEC, docs/netsway.md): the bag
-- and the tip turn by the hand's motion each 30 Hz tick (s = clamped (prev - P) << 6 of the hand point (0, 192, 0),
-- plus a 0x400 droop). Drawn as net_sway.mdl (3 bones: net_handle / net_bag / net_tip, rest pose = net.mdl): every
-- bone matrix is set in the prop's BuildBonePositions callback from the drawn hand frame. Each client works it out
-- from the hand it draws: nothing is networked. Between ticks the drawn s blends from the last tick's to this
-- tick's (CHOICE; spike_smooth 0 = the tick value). Old builds without net_sway.mdl draw net.mdl (no sway) as before.
M.NET_SWAY_MODEL = "models/spikegmod/net_sway.mdl"
M.NET_BONES = {"net_handle", "net_bag", "net_tip"}
M.netState = setmetatable({}, {__mode = "k"})       -- per player: core/net_sway.lua tick state
local netOk
function M.NetSwayOk()
  if netOk == nil and file and file.Exists then netOk = file.Exists(M.NET_SWAY_MODEL, "GAME") end
  return netOk == true and SpikeGmod ~= nil and SpikeGmod.NetSway ~= nil
end
function M.NetState(ply)
  local st = M.netState[ply]
  if not st then st = {}; M.netState[ply] = st end
  return st
end
-- The 30 Hz counter and the fraction of the tick, at the time the frame is drawn.
function M.NetClock()
  local Sm = SpikeGmod and SpikeGmod.Smooth
  local t = (Sm and Sm.now and Sm.now()) or CurTime()
  local x = t * 30
  local k = math.floor(x)
  return k, x - k
end
-- Bone frames (rows {{xx, yx, zx, px}, ...}, core NetSway.bones) for the owner's net at the hand frame pos / ang.
function M.NetBones(owner, pos, ang)
  local NS = SpikeGmod.NetSway
  local F, R, U = ang:Forward(), ang:Right(), ang:Up()
  local P, Fv, Lv, Uv = {pos.x, pos.y, pos.z}, {F.x, F.y, F.z}, {-R.x, -R.y, -R.z}, {U.x, U.y, U.z}
  local k, frac = M.NetClock()
  local s0, s1 = NS.tick(M.NetState(owner), k, NS.fromGmod(P, Fv, Lv, Uv))
  local Sm = SpikeGmod.Smooth
  local s = NS.blend(s0, s1, frac, not (Sm and Sm.on) or Sm.on())
  return {NS.bones(P, Fv, Lv, Uv, s)}
end
local function toMatrix(r)
  return Matrix({{r[1][1], r[1][2], r[1][3], r[1][4]}, {r[2][1], r[2][2], r[2][3], r[2][4]},
                 {r[3][1], r[3][2], r[3][3], r[3][4]}, {0, 0, 0, 1}})
end
function M.NetProp()
  local p = M.Prop(M.NET_SWAY_MODEL)
  if not p then return nil end
  if not p.spikeNetIds then
    p.spikeNetIds = {}
    for i, n in ipairs(M.NET_BONES) do p.spikeNetIds[i] = p:LookupBone(n) end
    p:AddCallback("BuildBonePositions", function(ent)
      local B = ent.spikeNetBones
      if not B then return end
      for i = 1, 3 do
        local id = ent.spikeNetIds[i]
        if id and B[i] then ent:SetBoneMatrix(id, B[i]) end
      end
    end)
  end
  return p
end
function M.DrawNet(owner, pos, ang)
  local p = M.NetProp()
  if not p then return false end
  local rows = M.NetBones(owner, pos, ang)
  local mats = {toMatrix(rows[1]), toMatrix(rows[2]), toMatrix(rows[3])}
  M.Later(function()        -- see-through mesh: translucent pass (M.TRANSLUCENT)
    p:SetPos(pos); p:SetAngles(ang)
    p.spikeNetBones = mats
    if p.InvalidateBoneCache then p:InvalidateBoneCache() end   -- one shared copy draws every player's net
    p:SetupBones(); p:DrawModel()
    p.spikeNetBones = nil
  end)
  return true
end

-- [helper/clubspin] The club spin's trail (vanilla EXE 0x8001F8B0 / 0x8001F954, core/club_spin.lua, docs/clubspin.md):
-- a blue additive ribbon of the blade's tip -> base line, one record a 30 Hz tick while the club anim is 138..141 (the
-- spin and the spin ends; SpikeSwingSeq), aged every tick. Each client works it out for every player it draws, from
-- the blade it draws (the glow's tip / base line at the drawn blade scale, in world space): nothing is networked, so
-- every player's trail is seen by all. Between ticks (spike_smooth 1) core ClubSpin.plan blends it; 0 = the tick's
-- own draw. Drawn in the translucent pass (M.Later). A mesh: no shadow.
M.trailState = setmetatable({}, {__mode = "k"})
M.TRAIL_MAT = "spikegmod_club_trail"
local trailMat
function M.TrailPoints(pos, ang, s)
  local G = M.Glow or (SpikeGmod and SpikeGmod.ClubGlow)
  local tip, base = G.line(s)
  local a = LocalToWorld(Vector(tip[1], tip[2], tip[3]), angle_zero, pos, ang)
  local b = LocalToWorld(Vector(base[1], base[2], base[3]), angle_zero, pos, ang)
  return {a.x, a.y, a.z}, {b.x, b.y, b.z}
end
function M.TrailForget(ply) M.trailState[ply] = nil end
-- Works out this frame's trail of owner's club (pos / ang = the club frame as drawn, s = the drawn blade scale) and
-- queues its draw. Returns the number of triangles queued.
function M.DrawTrail(owner, pos, ang, s)
  local CS = SpikeGmod and SpikeGmod.ClubSpin
  if not (CS and IsValid(owner)) then return 0 end
  local st = M.trailState[owner]
  if not st then st = CS.newState(); M.trailState[owner] = st end
  local k, frac = M.NetClock()
  local spinning = CS.SPIN_SEQS[owner:GetNWString("SpikeSwingSeq", "")] == true
  local tip, base = M.TrailPoints(pos, ang, s or 0.5)
  CS.advance(st, k, spinning, tip, base)
  local Sm = SpikeGmod.Smooth
  local smooth = not (Sm and Sm.on) or Sm.on()
  local tris = CS.triangles(CS.plan(st, frac, smooth, spinning, tip, base))
  if #tris == 0 then return 0 end
  M.Later(function()
    trailMat = trailMat or CreateMaterial(M.TRAIL_MAT, "UnlitGeneric", {
      ["$basetexture"] = "color/white", ["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$additive"] = 1, ["$nocull"] = 1,
    })
    render.SetMaterial(trailMat)
    mesh.Begin(MATERIAL_TRIANGLES, #tris)
    for _, t in ipairs(tris) do
      for i = 1, 3 do
        local v, blue = t[i][1], t[i][2]
        mesh.Position(Vector(v[1], v[2], v[3]))
        mesh.TexCoord(0, 0.5, 0.5)
        mesh.Color(0, 0, math.floor(blue + 0.5), 255)   -- EXE: GPU colour word life << 16 = (0, 0, B)
        mesh.AdvanceVertex()
      end
    end
    mesh.End()
  end)
  return #tris
end

-- [helper/capture] The net during a capture (EXE 0x8007BD38, core/capture.lua PINS): the rigid menu net in the hand
-- (no sway) and, while the countdown C >= 9, six of its vertices on the struggling copy's bones (hands and head), so
-- the bag hugs the monkey. net_capture.mdl: bone net_handle = the hand frame, net_pin1..6 = one pinned vertex each.
-- Below C = 9 (the squash) the plain rigid net. Old builds without net_capture.mdl keep the swaying net.
M.NET_CAPTURE_MODEL = "models/spikegmod/net_capture.mdl"
local capOk
function M.CaptureNetOk()
  if capOk == nil and file and file.Exists then capOk = file.Exists(M.NET_CAPTURE_MODEL, "GAME") end
  return capOk == true and SpikeGmod ~= nil and SpikeGmod.CaptureCore ~= nil
end
-- The capture copy's bone n (vanilla monkey bone n; names end in _bNN), or nil.
local function copyBone(c, n)
  local nm = c.GetBoneName and c:GetBoneName(n)
  if nm and string.sub(nm, -4) == string.format("_b%02d", n) then return n end
  return nil
end
function M.CaptureNetProp()
  local p = M.Prop(M.NET_CAPTURE_MODEL)
  if not p then return nil end
  if not p.spikeCapIds then
    p.spikeCapIds = {p:LookupBone("net_handle")}
    for i = 1, 6 do p.spikeCapIds[i + 1] = p:LookupBone("net_pin" .. i) end
    p:AddCallback("BuildBonePositions", function(ent)
      local B = ent.spikeCapBones
      if not B then return end
      for i = 2, 7 do
        local id = ent.spikeCapIds[i]
        if id and B[i] then ent:SetBoneMatrix(id, B[i]) end
      end
    end)
  end
  return p
end
function M.DrawCaptureNet(owner, pos, ang)
  local CA, CC = SpikeGmod.Capture, SpikeGmod.CaptureCore
  if not (CA and CA.Locked(owner) and not CA.Water(owner) and M.CaptureNetOk()) then return false end
  local cap = SpikeGmod.CaptureCopies and SpikeGmod.CaptureCopies[owner]
  local p = M.CaptureNetProp()
  if not p then return false end
  local mats = {}                     -- [1] = net_handle: left to the idle pose (= the rest pose at pos / ang)
  local k = cap and math.floor((CurTime() - cap.born) * 30) or nil
  local c = cap and cap.copy
  if IsValid(c) and k and CC.pinsOn(k) then
    c:SetupBones()
    for i, pin in ipairs(CC.PINS) do
      local b = copyBone(c, pin.bone)
      local bm = b and c:GetBoneMatrix(b)
      if bm then
        local o = CC.toGmodOffset(pin.off)
        local m = Matrix(); m:SetAngles(ang)
        m:SetTranslation(bm:GetTranslation() + bm:GetForward() * o[1] - bm:GetRight() * o[2] + bm:GetUp() * o[3])
        mats[i + 1] = m
      end
    end
  end
  -- an unpinned pin bone is not set: it keeps the idle pose (its rest spot in the hand frame)
  M.Later(function()
    p:SetPos(pos); p:SetAngles(ang)
    p.spikeCapBones = mats
    if p.InvalidateBoneCache then p:InvalidateBoneCache() end
    p:SetupBones(); p:DrawModel()
    p.spikeCapBones = nil
  end)
  return true
end

function M.DrawWorld(wep, kind)
  local owner = wep:GetOwner()
  if not IsValid(owner) then wep:DrawModel() return end   -- dropped: the weapon entity lies where it is
  local pos, ang = M.HandFrame(owner, SpikeGmod.IsSpike(owner))
  if kind == "club" and pos and M.ClubSplit() then          -- [helper/clubglow] handle + growing blade
    local h, b = M.Prop(M.CLUB_HANDLE), M.Prop(M.CLUB_BLADE)
    if h and b then
      local s = M.ClubScale(owner)
      h:SetPos(pos); h:SetAngles(ang); h:SetupBones(); h:DrawModel()
      local bpos, bang, sv = M.BladePlace(pos, ang, s)
      b:SetPos(bpos); b:SetAngles(bang); scaleMatrix(b, sv); b:SetupBones(); b:DrawModel()
      M.Later(function() M.DrawGlow(pos, ang, owner, s) end)
      M.DrawTrail(owner, pos, ang, s)   -- [helper/clubspin]
      return
    end
  end
  if kind == "net" and pos and M.DrawCaptureNet(owner, pos, ang) then return end   -- [helper/capture]
  if kind == "net" and pos and M.NetSwayOk() and M.DrawNet(owner, pos, ang) then return end   -- [helper/netsway]
  local prop = pos and M.Prop(wep:GetModel())
  if not prop then wep:DrawModel() return end
  local function draw()
    prop:SetPos(pos)
    prop:SetAngles(ang)
    prop:SetupBones()
    prop:DrawModel()
  end
  if M.TRANSLUCENT[kind] then M.Later(draw) else draw() end
  if kind == "club" then M.Later(function() M.DrawGlow(pos, ang, owner) end) end   -- [helper/clubglow]
  if kind == "club" and pos then M.DrawTrail(owner, pos, ang) end   -- [helper/clubspin] rest blade, as drawn
end

-- Held gadgets are drawn right AFTER their owner (PostPlayerDraw), not from the weapon's DrawWorldModel. Spike's body
-- yaw (he faces where he runs) is applied in PrePlayerDraw (spikegmod/camera.lua); a weapon drawn before its owner
-- read hand bones set up with the old angles, so the gadget trailed his hand while he turned (user, 2026-12-09).
M.GADGETS = {spike_club = "club", spike_net = "net", spike_slingback = "slingback", spike_radar = "radar"}
M.GADGETS.spike_rccar = "rccar"   -- helper/rccar: the remote, item 7 with the hand matrix as is (EXE 0x80099C44)

-- SWEP:DrawWorldModel: a held gadget waits for its owner's PostPlayerDraw; a dropped one draws where it lies.
function M.WorldModel(wep, kind)
  if IsValid(wep:GetOwner()) then return end
  wep:DrawModel()
end

-- [helper/sounds2] While Spike swims, vanilla draws the Water Net (entry 8 block 0 item 8, descriptor 0x800EC0E0) with
-- his hand matrix M[15] as is, and NOT the held gadget (0x80063BAC skips the gadget step; docs/waternet.md). The held
-- gadget is back as soon as he leaves the water. Every gadget's own draw hook checks M.HideGadget(ply).
M.WATERNET_MODEL = "models/spikegmod/waternet.mdl"
-- [helper/spawnfx] No gadget during the level-entry warp (CHOICE: vanilla draws Spike alone in mode 12, EXE
-- 0x800689F0; the gadget's bones would not follow his stretch).
local function warping(ply)
  local SF = SpikeGmod.SpawnFx
  return SF ~= nil and SF.Holding ~= nil and SF.Holding(ply) == true
end
function M.HideGadget(ply)
  if warping(ply) then return true end
  local VI = SpikeGmod.Victory                    -- [helper/victory-warp] the exit warp (mode 13) and after: Spike alone
  if VI and VI.Warping and VI.Warping(ply) then return true end
  return SpikeGmod.WaterNetSwimming ~= nil and SpikeGmod.WaterNetSwimming(ply) == true
end
function M.DrawWaterNet(ply)
  local pos, ang = M.HandFrame(ply, true)
  local prop = pos and file.Exists(M.WATERNET_MODEL, "GAME") and M.Prop(M.WATERNET_MODEL)
  if not prop then return false end
  prop:SetPos(pos); prop:SetAngles(ang); prop:SetupBones(); prop:DrawModel()
  return true
end

-- [helper/netsway] Every frame a player is drawn without the swaying net in hand (another gadget, the Water Net, the
-- warps): a switch back keeps the net's stale previous point, as vanilla (one clamped jerk on the equip tick).
function M.NetSeen(ply)
  local NS = SpikeGmod and SpikeGmod.NetSway
  if NS then NS.seenHolding(M.NetState(ply), (M.NetClock())) end
end
function M.DrawHeld(ply)
  local wep0 = ply:GetActiveWeapon()
  if not (IsValid(wep0) and M.GADGETS[wep0:GetClass()] == "net") or M.HideGadget(ply) then M.NetSeen(ply) end
  -- [helper/clubspin] no club drawn: its trail starts over next time (vanilla resets the ring on taking the club out,
  -- EXE 0x8007AC64 -> 0x8001F884)
  if not (IsValid(wep0) and M.GADGETS[wep0:GetClass()] == "club") or M.HideGadget(ply) then M.TrailForget(ply) end
  if warping(ply) then return end
  -- [s11] the exit warp-out draws nothing in his hand (EXE 0x800689F0, Spike alone); HideGadget is true there too, so
  -- without this the swim branch below drew the Water Net (user report 2026-12-14).
  local VI = SpikeGmod.Victory
  if VI and VI.Warping and VI.Warping(ply) then return end
  if M.HideGadget(ply) then M.DrawWaterNet(ply) return end
  local wep = ply:GetActiveWeapon()
  if not IsValid(wep) then return end
  local kind = M.GADGETS[wep:GetClass()]
  if kind then M.DrawWorld(wep, kind) end
end

if hook and hook.Add then
  hook.Add("PostPlayerDraw", "spikegmod_gadget_draw", function(ply) M.DrawHeld(ply) end)
  hook.Add("PostDrawTranslucentRenderables", "spikegmod_gadget_draw_late", function(depth, sky) M.RunQueue(depth, sky) end)
end

return M
