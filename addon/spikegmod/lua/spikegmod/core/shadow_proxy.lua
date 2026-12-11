-- GMod's own (render-to-texture) shadow that follows the DRAWN Spike and his held gadget (pure logic, no GMod calls).
-- Glue: spikegmod/shadow_proxy.lua. Study: docs/shadow.md "GMod shadow that follows Spike".
--
-- Why a proxy (Source SDK 2013, src/game/client/clientshadowmgr.cpp, c_baseentity.cpp, c_baseanimating.cpp):
--   - The RTT shadow is projected with the caster's GetRenderAngles() (BuildRenderToTextureShadow) and its texture is
--     drawn by CClientShadowMgr::DrawShadowHierarchy -> modelrender->DrawModelShadowSetup / DrawModelShadow, which
--     call the caster's SetupBones directly. No Lua draw (RenderOverride, ENT:Draw, PrePlayerDraw) runs for it, and
--     the shadow textures are drawn (ComputeShadowTextures) BEFORE the main view's PrePlayerDraw, where camera.lua
--     sets Spike's body yaw. So the player's shadow shows the eye-yaw pose, not the drawn one.
--   - A separate client-side copy whose OWN angles are the body yaw casts the right shadow. Shadow casting needs only
--     ShadowCastType() ~= SHADOWS_NONE: not EF_NODRAW, not EF_NOSHADOW (C_BaseAnimating::ShadowCastType). Hiding the
--     copy with SetNoDraw would kill its shadow; an empty RenderOverride hides it on screen but the shadow pass never
--     calls Lua, so the shadow stays (mode 1). kRenderNone also kills it (C_BaseEntity::ShouldDraw).
--   - Studio models never receive RTT shadows (C_BaseEntity::ShouldReceiveProjectedTextures returns false for
--     mod_studio), so the hidden copy does not darken Spike himself.
--   - A model without pose parameters, bone controllers or IK gets SHADOWS_RENDER_TO_TEXTURE (not _DYNAMIC): its
--     texture is redrawn only when marked dirty. Spike's model has none of the three, so the copy is marked dirty
--     every frame (Entity:MarkShadowAsDirty).
--   - A carried weapon is a move child of its owner: its world model is drawn INTO the owner's shadow
--     (ShouldUseParentShadow / DrawShadowHierarchy), placed by the engine's bone merge (our gadget models have no
--     bone to merge, so they sit at the hull centre: gadget_draw.lua). When the owner casts none, the weapon casts its
--     own one there. Our gadget SWEPs' shadows are therefore switched off whenever we draw the gadget shadow
--     ourselves (or the vanilla blob is on: vanilla gadgets cast no shadow, docs/shadow.md).
--   - Why not EF_BONEMERGE onto the player: bone merge needs SetParent, which makes the copy a shadow child of the
--     player (it would render into the player's shadow, built with the player's angles, or nowhere), and the player's
--     bones in the shadow pass are the eye-yaw ones. Copying the animation instead is exact for Spike's model: one
--     sequence + cycle, no gesture layers, no pose parameters, no flexes in the silhouette (grep: nothing in the addon
--     adds layers or pose parameters to Spike players).
local M = {}

M.CVAR = "spike_shadow_proxy"          -- 1 = the follow-the-drawn-Spike shadow (default), 0 = GMod's plain one
M.CVAR_MODE = "spike_shadow_proxy_mode"

-- Modes (spike_shadow_proxy_mode), switchable live. All GUESS until seen in game (no engine run offline).
--   hide: how the copy is hidden on screen. "override" = empty RenderOverride; "alpha" = RENDERMODE_TRANSALPHA with
--         alpha 0; "none" = drawn (debug: see the copies on top of Spike).
--   body: true = a body copy casts Spike's shadow (his own is off); false = the player's own shadow is kept and his
--         render angles are set before the frame (mode 4: an experiment; the engine may reset them).
--   parent: gadget copies are move children of the body copy, so they render into ITS shadow texture (one shadow,
--         no darker overlap where gadget and body shadows cross).
M.MODES = {
  [1] = {hide = "override", body = true,  parent = false, name = "copy, empty RenderOverride"},
  [2] = {hide = "alpha",    body = true,  parent = false, name = "copy, TRANSALPHA alpha 0"},
  [3] = {hide = "none",     body = true,  parent = false, name = "copy, VISIBLE (debug)"},
  [4] = {hide = "override", body = false, parent = false, name = "player's own shadow, render angles before frame"},
  [5] = {hide = "override", body = true,  parent = true,  name = "copy, gadgets parented to the body copy"},
}
M.DEFAULT_MODE = 1

function M.mode(n)
  n = math.floor(tonumber(n) or M.DEFAULT_MODE)
  local m = M.MODES[n]
  if not m then n = M.DEFAULT_MODE; m = M.MODES[n] end
  return m, n
end

-- Spike's drawn body angles (pitch, yaw, roll in degrees), as camera.lua PrePlayerDraw sets them:
--   face: the movement core's facing yaw (movement.lua State().face; nil when spike_move is off),
--   pitch4096: the swim pitch (4096 = 360 deg) or nil, last: the yaw camera.lua applied last frame (or nil),
--   eye: the eye yaw. The movement facing is read fresh (no lag, no side effects); without it the last applied yaw
--   (one frame old: camera.lua's spike_move 0 facing is smoothed per call, so it must not be called twice a frame).
function M.bodyAngles(face, pitch4096, last, eye)
  local yaw = face or last or eye or 0
  local pitch = pitch4096 and pitch4096 * 360 / 4096 or 0
  return pitch, yaw, 0
end

-- Who gets what this frame.
--   s = {proxyOn, vanillaOn, isSpike, drawn, mode} -> {body = bool, gadgets = bool, ownShadow = bool|nil}
--   ownShadow: false = the player's own GMod shadow must be off, nil = leave it to the vanilla rule (shadow.lua).
function M.plan(s)
  local m = M.mode(s.mode)
  local active = s.proxyOn and not s.vanillaOn
  local out = {body = false, gadgets = false, ownShadow = nil}
  if not active then return out end
  out.gadgets = s.drawn == true
  if s.isSpike and m.body then
    out.body = s.drawn == true
    out.ownShadow = false          -- the copy casts it (also while not drawn: then nobody casts one, as the engine)
  end
  return out
end

-- Our held-gadget SWEPs: their engine shadow (bone-merged at the hull centre) is off while we take over.
M.GADGET_CLASSES = {spike_club = true, spike_net = true, spike_slingback = true, spike_radar = true,
                    spike_hoop = true, spike_flyer = true}
M.GADGET_CLASSES.spike_rccar = true   -- helper/rccar: the remote (the car is an entity with its own RTT shadow)
-- helper/gadgetfix: the Magic Punch was missing here, so its SWEP kept its own engine shadow: punch.mdl (the menu pose,
-- glove + spring) bone-merged at the hull centre with the player's EYE angles, cast next to the copies' correct one
-- (the player's own shadow is off, so the weapon casts its own: ShouldUseParentShadow). User 2026-12-10: "the punch's
-- shadow is wrong". Every M.KIND class must be here (tests/lua/test_shadow_proxy.lua checks it).
M.GADGET_CLASSES.spike_punch = true
function M.weaponShadow(class, proxyOn, vanillaOn)
  if not M.GADGET_CLASSES[class] then return nil end     -- not ours: untouched
  return not (proxyOn or vanillaOn)
end

-- Shadow parts of a held gadget (what the draw code draws, solid parts only):
--   kind: GadgetDraw kind or "hoop" / "flyer"; st = {wepModel, hoopOn, hoopHidden, radarOn}
--   -> list of {slot, model, at} with at = "hand" (gadget_draw HandFrame), "hips" (the hoop at bone 0 + its sway
--      offset), "screen1"/"screen2"/"tip" (radar parts on the hand matrix).
-- CHOICE: the see-through additive parts cast none (charged hoop ring, radar beam, the flyer's blur disc: the still
-- propeller is used instead), the slingback's band (sprite beams) casts none.
M.CLUB_HANDLE, M.CLUB_BLADE = "models/spikegmod/club_handle.mdl", "models/spikegmod/club_blade.mdl"   -- helper/clubglow
M.FLYER_MODEL = "models/spikegmod/flyer.mdl"
M.HOOP_MODEL = "models/spikegmod/hoop.mdl"
M.RADAR_SCREEN = "models/spikegmod/radar_screen.mdl"
M.RADAR_HEAD = "models/spikegmod/radar_head.mdl"
function M.parts(kind, st)
  st = st or {}
  -- [helper/clubglow] the held club = handle + growing blade (gadget_draw.lua); own slots c1 / c2 (the blade copy
  -- carries a bone scale that a re-used g1 / g2 would keep). The glow band is a mesh: no copy, no shadow.
  if kind == "club" and st.clubSplit then
    return {{slot = "c1", model = M.CLUB_HANDLE, at = "hand"}, {slot = "c2", model = M.CLUB_BLADE, at = "club_blade"}}
  end
  if kind == "club" or kind == "net" or kind == "slingback" or kind == "rccar" then   -- helper/rccar: the remote
    return st.wepModel and {{slot = "g1", model = st.wepModel, at = "hand"}} or {}
  elseif kind == "radar" then
    local out = {}
    if st.wepModel then out[#out + 1] = {slot = "g1", model = st.wepModel, at = "hand"} end
    if st.radarDrawn ~= false then
      out[#out + 1] = {slot = "g2", model = M.RADAR_SCREEN, at = "screen1"}
      out[#out + 1] = {slot = "g3", model = M.RADAR_SCREEN, at = "screen2"}
      out[#out + 1] = {slot = "g4", model = M.RADAR_HEAD, at = "tip"}
    end
    return out
  elseif kind == "flyer" then
    return {{slot = "g1", model = M.FLYER_MODEL, at = "hand"}}
  elseif kind == "hoop" then
    if st.hoopOn or st.hoopHidden then return {} end
    return {{slot = "g1", model = M.HOOP_MODEL, at = "hips"}}
  -- helper/punch (begin): glove + spring on bone 0 (weapons/spike_punch.lua; hidden as core/punch.lua HIDE)
  elseif kind == "punch" then
    if st.punchHidden then return {} end
    -- helper/gadgetfix: own slots (p1 / p2), not g1 / g2: the copies carry a model scale (glove) and a RenderMultiply
    -- matrix (spring) that a re-used g1 / g2 copy kept after switching to another gadget (SetModel resets neither).
    return {{slot = "p1", model = M.PUNCH_GLOVE, at = "punch_glove"}, {slot = "p2", model = M.PUNCH_SPRING, at = "punch_spring"}}
  -- helper/punch (end)
  end
  return {}
end

M.KIND = {spike_club = "club", spike_net = "net", spike_slingback = "slingback", spike_radar = "radar",
          spike_hoop = "hoop", spike_flyer = "flyer"}
M.KIND.spike_punch = "punch"                                         -- helper/punch
M.PUNCH_GLOVE, M.PUNCH_SPRING = "models/spikegmod/punch_glove.mdl", "models/spikegmod/punch_spring.mdl"   -- helper/punch
M.KIND.spike_rccar = "rccar"          -- helper/rccar

-- helper/gadgetfix: how the spring's shadow copy is stretched. User 2026-12-10 (after b84b3dd): "the shadow follows the
-- glove but not the springs". The copy was stretched with EnableMatrix("RenderMultiply"), which GMod applies when the
-- model is DRAWN, not in its bone setup; the RTT shadow texture is drawn from the bones (DrawModelShadow, core notes
-- above), so the spring's shadow stayed the unscaled item: a 128 u strip (512 PSX) at any extension. Bone
-- manipulations ARE part of the bone setup (GMod applies them in BuildTransformations; GUESS until seen in game), so
-- the copy is scaled with ManipulateBoneScale on its one bone. That bone ('static_prop') is identity in the compiled
-- model (builder/gadgetmodels.py STATIC_TURN note, measured on club.mdl / net.mdl), so the bone axes are the model axes
-- core/punch.lua drawLocal's springScale is given in. ConVar spike_shadow_spring (client, live): 1 = bone scale
-- (default), 0 = RenderMultiply (the old way, for comparison).
M.SPRING_CVAR = "spike_shadow_spring"
-- -> how ("bone" / "matrix") and the scale vector {x, y, z} for the copy, from drawLocal's springScale.
function M.springScale(springScale, cvar)
  local s = springScale or {1, 1, 1}
  return (cvar == 0) and "matrix" or "bone", {s[1], s[2], s[3]}
end

-- What a body copy must copy from the player each frame: returns the list of changed fields
-- src/dst = {model, seq, cycle, skin, scale, bodygroups = {[i] = v}}. The cycle is always written (it moves every
-- frame); the rest only when it differs (SetModel resets the sequence, so a model change also re-sends the sequence).
function M.diff(src, dst)
  local ch = {}
  if src.model ~= dst.model then ch[#ch + 1] = "model" end
  if src.seq ~= dst.seq or src.model ~= dst.model then ch[#ch + 1] = "seq" end
  ch[#ch + 1] = "cycle"
  if src.skin ~= dst.skin then ch[#ch + 1] = "skin" end
  if src.scale ~= dst.scale then ch[#ch + 1] = "scale" end
  local sb, db = src.bodygroups or {}, dst.bodygroups or {}
  for i, v in pairs(sb) do
    if db[i] ~= v then ch[#ch + 1] = "bodygroups"; break end
  end
  return ch
end

-- Yaw difference in degrees, -180..180 (for the debug report: proxy yaw vs the yaw Spike is drawn with).
function M.yawDiff(a, b)
  local d = ((a or 0) - (b or 0)) % 360
  if d > 180 then d = d - 360 end
  return d
end

-- [helper/shadowfix] Height fade. GMod's RTT shadow fades only by the engine's own rule: from the caster's bounding
-- sphere down to the map's shadow distance (env shadow_control, default 50 u), the darkness falls by 240/255 and then
-- the shadow is cut (clientshadowmgr.cpp BuildOrthoShadow: falloffStart, maxHeight = distance + falloffStart,
-- MAX_FALLOFF_AMOUNT 240). Lua can set neither the per-entity cast distance (C_BaseEntity::m_flShadowCastDistance:
-- no Lua setter on the GMod wiki Entity page) nor the global one. But the shadow's darkness follows the caster's
-- render alpha: C_BaseEntity::ComputeFxBlend -> g_pClientShadowMgr->SetFalloffBias(handle, 255 - blend), and blend =
-- the colour alpha when the render mode is not kRenderNormal (c_baseentity.cpp). So the hidden copy is drawn
-- RENDERMODE_TRANSALPHA (still hidden by the empty RenderOverride) with alpha = this fade.
-- Vanilla (docs/shadow.md, EXE 0x8001F62C..0x8001F668): the blob SHRINKS, half = 84 - height(PSX) / 20, gone at
-- 1680 PSX (420 u); its darkness never changes. The body-shaped shadow keeps its shape (user's choice), so the
-- vanilla size ratio becomes its opacity: fade = half(height) / half(0) (CHOICE), 0 where vanilla draws none (no
-- ground within reach, over water, ground above the feet). The engine's own falloff still applies on top.
M.HEIGHT_CVAR = "spike_shadow_height"   -- 1 = vanilla height fade (default), 0 = the engine's falloff only
M.DEBUG_CVAR = "spike_shadow_debug"     -- 1 = record every frame + print flag changes (client console)
function M.fade(half, half0)
  if not half or not half0 or half0 <= 0 then return 0 end
  return math.max(0, math.min(1, half / half0))
end
function M.alpha(fade) return math.floor(math.max(0, math.min(1, fade or 1)) * 255 + 0.5) end

-- How a copy is hidden this frame: {override = empty RenderOverride, transalpha = bool, a = colour alpha}.
-- alpha nil = no height fade (RENDERMODE_NORMAL, full shadow).
function M.hideState(how, alpha)
  if how == "override" then
    if alpha == nil then return {override = true, transalpha = false, a = 255} end
    return {override = true, transalpha = true, a = alpha}
  elseif how == "alpha" then
    return {override = false, transalpha = true, a = 0}
  end
  return {override = false, transalpha = false, a = 255}
end

-- [helper/shadowfix] Flicker guard: a copy not needed this frame is parked (EF_NODRAW: its shadow is destroyed, and
-- re-created when it comes back) only after PARK_FRAMES frames in a row unused, so a flag that flips for a frame or
-- two (drawn, a gadget part's hidden anims) does not destroy and re-create the shadow. Settings changes (ConVars,
-- modes) park at once.
M.PARK_FRAMES = 3   -- CHOICE (3 frames = 50 ms at 60 fps)
function M.shouldPark(unusedFrames, settled)
  if not settled then return true end
  return unusedFrames >= M.PARK_FRAMES
end

-- Recorder summary (pure): rows = {{f = frame, copies = {[key] = {nd, ns, a, rm, ov}}, own = {[id] = bool}}}.
-- Returns {frames, changes = {{f, key, field, from, to}}, values = {[key.field] = {distinct values}}}.
function M.summarize(rows, maxChanges)
  maxChanges = maxChanges or 60
  local out = {frames = #rows, changes = {}, nchanges = 0, values = {}}
  local last = {}
  local function seen(k, v)
    local t = out.values[k]
    if not t then t = {}; out.values[k] = t end
    for _, x in ipairs(t) do if x == v then return end end
    if #t < 16 then t[#t + 1] = v end
  end
  local function track(f, key, field, v)
    local k = key .. "." .. field
    seen(k, v)
    if last[k] ~= nil and last[k] ~= v then
      out.nchanges = out.nchanges + 1
      if #out.changes < maxChanges then out.changes[#out.changes + 1] = {f = f, key = key, field = field, from = last[k], to = v} end
    end
    last[k] = v
  end
  for _, r in ipairs(rows) do
    for key, c in pairs(r.copies or {}) do
      for _, field in ipairs({"nd", "ns", "rm", "ov", "exists"}) do
        if c[field] ~= nil then track(r.f, key, field, c[field]) end
      end
      if c.a ~= nil then seen(key .. ".a", c.a) end
    end
    for id, v in pairs(r.own or {}) do track(r.f, "player" .. id, "ownNoShadow", v) end
  end
  return out
end

return M
