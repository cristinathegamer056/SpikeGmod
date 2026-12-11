-- Client: GMod's own shadow for Spike that follows what is DRAWN (body yaw, current animation frame) and shows the
-- held gadget. Why and how: core/shadow_proxy.lua (Source SDK 2013 shadow manager notes) and docs/shadow.md.
--
-- Per player, client-side "shadow copies" (ClientsideModel): one of Spike's body, one per solid gadget part. Every
-- frame (PreRender, before the engine draws the shadow textures) they take the player's position, the body yaw
-- camera.lua draws him with, his sequence / cycle / skin / bodygroups / scale, and the gadget parts the same places
-- the draw code puts them. They are hidden on screen (spike_shadow_proxy_mode) but cast GMod's RTT shadow; the
-- player's own shadow and our gadget SWEPs' (bone-merged at the hull centre) are switched off.
-- ConVars (client, saved): spike_shadow_proxy 1/0, spike_shadow_proxy_mode 1..5 (live).
local Core = (SpikeGmod and SpikeGmod.ShadowProxyCore) or include("spikegmod/core/shadow_proxy.lua")
local M = {Core = Core}

if CreateClientConVar then
  CreateClientConVar(Core.CVAR, "1", true, false,
    "Spike's GMod shadow follows his drawn body and held gadget (1) or is GMod's plain one (0).")
  CreateClientConVar(Core.SPRING_CVAR, "1", false, false,            -- helper/gadgetfix (live, not saved)
    "Magic Punch spring shadow copy: 1 stretched by bone scale (shadow follows), 0 RenderMultiply (old).")
  CreateClientConVar(Core.HEIGHT_CVAR, "1", true, false,            -- helper/shadowfix
    "Spike's GMod shadow fades with his height above the ground like Ape Escape's (1) or only by the engine's rule (0).")
  CreateClientConVar(Core.DEBUG_CVAR, "0", false, false,             -- helper/shadowfix (live, not saved)
    "Record Spike's shadow casters every frame and print flag changes to the console (1).")
  CreateClientConVar(Core.CVAR_MODE, tostring(Core.DEFAULT_MODE), true, false,
    "Shadow copy method: 1 empty RenderOverride, 2 alpha 0, 3 visible (debug), 4 player's own + render angles, "
    .. "5 gadgets parented to the body copy.")
end

local function cvInt(name, def)
  local cv = GetConVar and GetConVar(name)
  if not cv then return def end
  return cv:GetInt()
end
function M.On() return cvInt(Core.CVAR, 1) ~= 0 end
function M.ModeN() local _, n = Core.mode(cvInt(Core.CVAR_MODE, Core.DEFAULT_MODE)) return n end
local function vanillaOn() local S = SpikeGmod and SpikeGmod.Shadow return S and S.On() or false end
local function isSpike(ply) return SpikeGmod and SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply) or false end
local function drawn(ply)
  local S = SpikeGmod and SpikeGmod.Shadow
  if S and S.Drawn then return S.Drawn(ply, LocalPlayer()) end
  return not ply:IsDormant() and ply:Alive()
end

-- Plan for one player this frame (Core.plan).
function M.Plan(ply)
  return Core.plan({proxyOn = M.On(), vanillaOn = vanillaOn(), isSpike = isSpike(ply), drawn = drawn(ply),
                    mode = M.ModeN()})
end

-- spikegmod/shadow.lua asks: must this entity's own GMod shadow be off for the copy?
function M.OwnShadowOff(ent)
  if not (ent.IsPlayer and ent:IsPlayer()) then return false end
  return M.Plan(ent).ownShadow == false
end

-- ------------------------------------------------------------------------------------------------ copies
M.sets = {}                                   -- [player] = {body = ent, g1 = ent, ...}
local function noop() end
local hidden = Color and Color(255, 255, 255, 0)
local shown = Color and Color(255, 255, 255, 255)

-- M.stats: churn counters since load (helper/shadowfix; the recorder reports them)
M.stats = {created = 0, removed = 0, parked = 0, unparked = 0, remodel = 0, hide = 0, ownToggle = 0, reparent = 0}
local function stat(k) M.stats[k] = (M.stats[k] or 0) + 1 end

-- alpha: helper/shadowfix height fade (nil = none). The empty RenderOverride still hides the copy on screen; the
-- TRANSALPHA alpha sets its shadow's darkness (Core.hideState notes).
function M.ApplyHide(p, how, alpha)
  local h = Core.hideState(how, alpha)
  local key = how .. ":" .. (h.transalpha and h.a or "n")
  if p.spikeHide == how and p.spikeHideKey == key then return end
  if p.spikeHide ~= how then stat("hide") end
  p.spikeHide, p.spikeHideKey = how, key
  p.RenderOverride = h.override and noop or nil   -- nothing on screen; the shadow pass never calls Lua (core notes)
  if h.transalpha then
    p:SetRenderMode(RENDERMODE_TRANSALPHA)
    p:SetColor(h.a == 0 and hidden or Color(255, 255, 255, h.a))
  else
    p:SetRenderMode(RENDERMODE_NORMAL); p:SetColor(shown)
  end
end

-- The copy in `slot`, created / re-modelled / shown as needed. nil if the model is missing.
function M.Get(set, slot, model, how, alpha)
  local p = set[slot]
  if not IsValid(p) then
    if file and file.Exists and not file.Exists(model, "GAME") then return nil end
    p = ClientsideModel(model, RENDERGROUP_OPAQUE)
    if not IsValid(p) then return nil end
    p.spikeShadowProxy = true
    p.spikeModel = model
    set[slot] = p
    stat("created")
  elseif p.spikeModel ~= model then
    p:SetModel(model)
    p.spikeModel = model
    p.spikeState = nil
    stat("remodel")
  end
  p.spikeUnused = 0                        -- helper/shadowfix: park hysteresis
  if p.spikeParked ~= false then
    if p.spikeParked then stat("unparked") end
    p.spikeParked = false
    p:SetNoDraw(false)                     -- EF_NODRAW would remove the shadow too (ShadowCastType)
    p:DrawShadow(true)
    if p.CreateShadow then p:CreateShadow() end
  end
  M.ApplyHide(p, how, alpha)
  return p
end

-- Not needed this frame: nodraw = no shadow (kept for reuse).
function M.Park(p)
  if not IsValid(p) or p.spikeParked then return end
  p.spikeParked = true
  p:SetNoDraw(true)
  stat("parked")
end

function M.Free(set)
  for _, p in pairs(set) do if IsValid(p) then p:Remove(); stat("removed") end end
end

-- [helper/shadowfix] The height fade for a Spike player this frame (Core.fade: vanilla's size ratio as opacity), as a
-- colour alpha, or nil (off, or not a Spike: other models keep their own engine shadow).
function M.HeightAlpha(ply, spike)
  if not spike or cvInt(Core.HEIGHT_CVAR, 1) == 0 then return nil end
  local S = SpikeGmod and SpikeGmod.Shadow
  local SC = S and S.Core
  if not (S and S.Probe and SC) then return nil end
  local r = S.Probe(ply, SC.SPIKE_HALF)
  return Core.alpha(Core.fade(r and r.half, SC.half(SC.SPIKE_HALF, 0)))
end

local function bodyState(ply)
  local bg = {}
  local n = ply.GetNumBodyGroups and ply:GetNumBodyGroups() or 0
  for i = 0, n - 1 do bg[i] = ply:GetBodygroup(i) end
  return {model = ply:GetModel(), seq = ply:GetSequence(), cycle = ply:GetCycle(), skin = ply:GetSkin(),
          scale = ply:GetModelScale(), bodygroups = bg}
end

-- The body copy takes the drawn Spike: position, body angles, animation frame. Bones are set up at once (the gadget
-- parts read the hand from them) and the shadow is marked dirty (static RTT shadows are only redrawn when dirty).
function M.FollowBody(p, ply, ang)
  local src = bodyState(ply)
  local dst = p.spikeState or {}
  for _, k in ipairs(Core.diff(src, dst)) do
    if k == "model" then p:SetModel(src.model); p.spikeModel = src.model
    elseif k == "seq" then p:SetSequence(src.seq)
    elseif k == "cycle" then p:SetCycle(src.cycle)
    elseif k == "skin" then p:SetSkin(src.skin)
    elseif k == "scale" then p:SetModelScale(src.scale, 0)
    elseif k == "bodygroups" then for i, v in pairs(src.bodygroups) do p:SetBodygroup(i, v) end end
  end
  p.spikeState = src
  p:SetPlaybackRate(0)
  p:SetPos(ply:GetPos())
  p:SetAngles(ang)
  p:InvalidateBoneCache()
  p:SetupBones()
  p:MarkShadowAsDirty()
end

-- The yaw (and swim pitch) Spike is drawn with this frame (camera.lua PrePlayerDraw).
function M.BodyAngles(ply)
  local mv = SpikeGmod and SpikeGmod.Movement
  local st = mv and mv.State and mv.State(ply)
  local last = ply.spikeRenderAng
  -- helper/smooth (begin): the same yaw source and blend camera.lua draws him with (DrawYawSource + SmoothDraw)
  local cv, SD = SpikeGmod and SpikeGmod.CameraView, SpikeGmod and SpikeGmod.SmoothDraw
  local face, tickDriven = st and st.face, st ~= nil
  if cv and cv.DrawYawSource then
    local y
    y, tickDriven = cv.DrawYawSource(ply)
    face = y or face
  end
  local p, y, r = Core.bodyAngles(face, st and st.pitch, last and last.y, ply:EyeAngles().y)
  if SD and face then p, y = SD.BodyAngles(ply, y, p, tickDriven) end
  -- helper/smooth (end)
  return Angle(p, y, r)
end

-- ------------------------------------------------------------------------------------------------ gadget places
local function frame30() return math.floor(CurTime() * 30) end   -- the 30 Hz counter the radar / hoop draws use

local function radarLocal(rows, t)
  local m = Matrix()
  m:SetUnpacked(rows[1][1], rows[1][2], rows[1][3], t[1],
                rows[2][1], rows[2][2], rows[2][3], t[2],
                rows[3][1], rows[3][2], rows[3][3], t[3],
                0, 0, 0, 1)
  return m
end

-- World pos / angles of one part, with `src` the entity whose bones are the drawn pose (body copy or the player).
-- Same maths as the draw code (gadget_draw.lua DrawWorld, weapons/spike_hoop.lua, spike_radar.lua, spike_flyer.lua).
function M.Place(part, ply, src, spike)
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  if part.at == "hand" then
    if not D then return nil end
    return D.HandFrame(src, spike)
  elseif part.at == "club_blade" then                          -- helper/clubglow: the blade, grown in its BONES
    if not D then return nil end                               -- (the shadow pass reads bones only, see springScale)
    local hpos, hang = D.HandFrame(src, spike)
    if not hpos then return nil end
    local pos, ang, sv = D.BladePlace(hpos, hang, D.ClubScale(ply))
    return pos, ang, function(p) p:ManipulateBoneScale(0, Vector(sv[1], sv[2], sv[3])) end
  elseif part.at == "hips" then
    local b = src:LookupBone(spike and "spike_b00" or "ValveBiped.Bip01_Pelvis")
    local m = b and src:GetBoneMatrix(b)
    if not m then return nil end
    local SD = SpikeGmod.SmoothDraw                            -- helper/smooth: the drawn (blended) offset
    local pos = m:GetTranslation() + (SD and SD.HoopOffset(ply)
      or Vector(ply:GetNWFloat("SpikeHoopOX", 0), ply:GetNWFloat("SpikeHoopOY", 0), 0))
    if spike then return pos, m:GetAngles() end
    return pos, Angle(0, ply:EyeAngles().y, 0)
  -- helper/punch (begin): glove / spring at bone 0 (core/punch.lua drawLocal, as weapons/spike_punch.lua); the third
  -- value sets the part's scale on the copy
  elseif part.at == "punch_glove" or part.at == "punch_spring" then
    local Pn = SpikeGmod and SpikeGmod.Punch
    local b = src:LookupBone(spike and "spike_b00" or "ValveBiped.Bip01_Pelvis")
    local m = b and src:GetBoneMatrix(b)
    if not (Pn and m) then return nil end
    local pos, ang = m:GetTranslation(), m:GetAngles()
    if not spike then ang = Angle(0, ply:GetNWFloat("SpikeFacing", ply:EyeAngles().y) + 90, 0) end
    local mv = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
    local SD = SpikeGmod.SmoothDraw                            -- helper/smooth: the drawn (blended) e
    local d = Pn.drawLocal(SD and SD.PunchE(ply) or ply:GetNWInt("SpikePunchE", 0), mv and mv.class == 8)
    local l = part.at == "punch_glove" and d.glove or d.spring
    local wpos = LocalToWorld(Vector(l[1], l[2], l[3]), Angle(0, 0, 0), pos, ang)
    return wpos, ang, function(p)
      if part.at == "punch_glove" then p:SetModelScale(d.gloveScale, 0) return end
      -- helper/gadgetfix (begin): the spring copy is stretched in its BONES (the shadow pass reads only the bones;
      -- RenderMultiply is not seen there: core/shadow_proxy.lua springScale)
      local how, s = Core.springScale(d.springScale, cvInt(Core.SPRING_CVAR, 1))
      if how == "bone" then
        if p.spikeSpringMatrix then p:DisableMatrix("RenderMultiply"); p.spikeSpringMatrix = nil end
        p:ManipulateBoneScale(0, Vector(s[1], s[2], s[3]))
        p.spikeSpringScale = s
      else
        if p.spikeSpringScale then p:ManipulateBoneScale(0, Vector(1, 1, 1)); p.spikeSpringScale = nil end
        local sm = Matrix()
        sm:Scale(Vector(s[1], s[2], s[3]))
        p:EnableMatrix("RenderMultiply", sm)
        p.spikeSpringMatrix = true
      end
      -- helper/gadgetfix (end)
    end
  -- helper/punch (end)
  else                                                         -- radar screens / head on the hand matrix
    local R = SpikeGmod and SpikeGmod.Radar
    local b = src:LookupBone((D and D.SPIKE_HAND) or "spike_b14")
    local bm = b and src:GetBoneMatrix(b)
    if not (R and bm) then return nil end
    local hm = Matrix()
    hm:SetTranslation(bm:GetTranslation())
    hm:SetAngles(bm:GetAngles())
    if part.at == "tip" then
      local tl = R.psx_vec(R.TIP[1], R.TIP[2], R.TIP[3])
      local tip = LocalToWorld(Vector(tl[1], tl[2], tl[3]), Angle(0, 0, 0), hm:GetTranslation(), hm:GetAngles())
      local SD = SpikeGmod.SmoothDraw                          -- helper/smooth: the drawn (blended) yaw
      return tip, Angle(0, R.head_yaw(SD and SD.RadarYaw(ply) or ply:GetNWFloat("SpikeRadarYaw", 0)), 0)
    end
    local i = part.at == "screen1" and 1 or 2
    local SD = SpikeGmod.SmoothDraw                            -- helper/smooth: the drawn (blended) spin
    local on = ply:GetNWBool("SpikeRadarOn", false)
    local rows, t = R.screen_local(i, SD and SD.RadarScreenAngle(on) or R.screen_angle(frame30(), on))
    local w = hm * radarLocal(rows, t)
    return w:GetTranslation(), w:GetAngles()
  end
end

local function coreAnim(ply)
  local mv = SpikeGmod and SpikeGmod.Movement
  local st = mv and mv.State and mv.State(ply)
  return st and st.anim or nil
end

function M.GadgetParts(ply, wep, spike)
  local kind = IsValid(wep) and Core.KIND[wep:GetClass()]
  if not kind then return {} end
  local st = {wepModel = wep:GetModel()}
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  st.clubSplit = kind == "club" and D ~= nil and D.ClubSplit ~= nil and D.ClubSplit()   -- helper/clubglow
  if kind == "hoop" then
    local H = SpikeGmod and SpikeGmod.Hoop
    st.hoopOn = ply:GetNWBool("SpikeHoopOn", false)
    st.hoopHidden = H and H.HIDE and H.HIDE[coreAnim(ply) or ""] or false
  elseif kind == "radar" then
    local R = SpikeGmod and SpikeGmod.Radar
    st.radarDrawn = spike and R ~= nil and R.drawn(ply:GetMoveType() == MOVETYPE_LADDER and "ladder" or "walk")
  elseif kind == "punch" then                                  -- helper/punch
    local Pn = SpikeGmod and SpikeGmod.Punch
    st.punchHidden = Pn and Pn.HIDE and Pn.HIDE[coreAnim(ply) or ""] or false
  end
  return Core.parts(kind, st)
end

-- Our gadget SWEPs: their own engine shadow (bone-merged at the hull centre) off while we take over.
function M.SyncWeapon(wep)
  if not IsValid(wep) then return end
  local want = Core.weaponShadow(wep:GetClass(), M.On(), vanillaOn())
  if want == nil then return end
  if wep.spikeWepShadow == nil and want then return end        -- never touched: leave it
  local actual = not wep:IsEffectActive(EF_NOSHADOW)
  if wep.spikeWepShadow ~= want or actual ~= want then
    wep.spikeWepShadow = want
    wep:DrawShadow(want)
  end
end

-- ------------------------------------------------------------------------------------------------ per frame
function M.UpdatePlayer(ply, mode)
  local set = M.sets[ply]
  if not set then set = {}; M.sets[ply] = set end
  local used = {}
  local spike = isSpike(ply)
  local plan = Core.plan({proxyOn = M.On(), vanillaOn = vanillaOn(), isSpike = spike, drawn = drawn(ply),
                          mode = M.ModeN()})
  local wep = ply:GetActiveWeapon()
  M.SyncWeapon(wep)
  local S = SpikeGmod and SpikeGmod.Shadow
  local ownBefore = ply.IsEffectActive and ply:IsEffectActive(EF_NOSHADOW)
  if S and S.Sync then S.Sync(ply) end                        -- his own shadow (off while the copy casts it)
  if ply.IsEffectActive and ply:IsEffectActive(EF_NOSHADOW) ~= ownBefore then stat("ownToggle") end
  local alpha = (plan.body or plan.gadgets) and mode.hide == "override" and M.HeightAlpha(ply, spike) or nil
  ply.spikeShadowAlpha = alpha
  local src = ply
  if plan.body then
    local body = M.Get(set, "body", ply:GetModel(), mode.hide, alpha)
    if body then
      if IsValid(body:GetParent()) then body:SetParent(nil) end
      M.FollowBody(body, ply, M.BodyAngles(ply))
      used.body = true
      src = body
    end
  elseif spike and plan.gadgets and not mode.body then          -- mode 4: the player's own shadow, angles set early
    ply:SetRenderAngles(M.BodyAngles(ply))
    ply:InvalidateBoneCache()
    ply:SetupBones()
    ply:MarkShadowAsDirty()
  end
  if plan.gadgets then
    local parent = mode.parent and used.body and set.body or nil
    for _, part in ipairs(M.GadgetParts(ply, wep, spike)) do
      local pos, ang, post = M.Place(part, ply, src, spike)   -- post: helper/punch (scale of the copy)
      local p = pos and M.Get(set, part.slot, part.model, mode.hide, alpha)
      if p then
        if parent then
          if p:GetParent() ~= parent then p:SetParent(parent); stat("reparent") end
          local lp, la = WorldToLocal(pos, ang, parent:GetPos(), parent:GetAngles())
          p:SetLocalPos(lp); p:SetLocalAngles(la)
        else
          if IsValid(p:GetParent()) then p:SetParent(nil) end
          p:SetPos(pos); p:SetAngles(ang)
        end
        if post then post(p) end
        p:InvalidateBoneCache()
        p:SetupBones()
        p:MarkShadowAsDirty()
        used[part.slot] = true
      end
    end
  end
  -- helper/shadowfix: a copy unused for a frame or two (a flag flipping) keeps its shadow; settings park at once
  local settled = M.On() and not vanillaOn() and (mode.body or not spike)
  for slot, p in pairs(set) do
    if not used[slot] and IsValid(p) and not p.spikeParked then
      p.spikeUnused = (p.spikeUnused or 0) + 1
      if Core.shouldPark(p.spikeUnused, settled and not (slot == "body" and not mode.body)) then M.Park(p) end
    end
  end
  return used
end

function M.Update()
  local mode = Core.mode(cvInt(Core.CVAR_MODE, Core.DEFAULT_MODE))
  M.frames = (M.frames or 0) + 1
  local seen = {}
  for _, ply in ipairs(player.GetAll()) do
    seen[ply] = true
    M.UpdatePlayer(ply, mode)
  end
  for ply, set in pairs(M.sets) do                             -- players gone: their copies go too
    if not seen[ply] or not IsValid(ply) then M.Free(set); M.sets[ply] = nil end
  end
  M.RecordFrame()
end

-- ------------------------------------------------------------------------------------------------ recorder
-- [helper/shadowfix] Per-frame record of every shadow caster we control: for live flicker hunting.
--   SpikeGmod.ShadowRecord(seconds) (client) starts one; SpikeGmod.ShadowRecordResult() returns the summary:
--   frames, churn counters (copies created / removed / parked / unparked / re-modelled / hide changes / the players'
--   own EF_NOSHADOW toggles / re-parents), every flag change (frame, copy, field, from, to), distinct values per
--   copy flag, the alpha (height fade) values seen, r_shadows / r_shadowmaxrendered and how many entities near the
--   view may cast an RTT shadow (the engine redraws at most r_shadowmaxrendered = 32 shadow textures a frame; the
--   rest fall back to the blobby LOD shadow that frame: clientshadowmgr.cpp ComputeShadowTextures).
--   spike_shadow_debug 1: records all the time (last REC_MAX frames) and prints each flag change.
M.REC_MAX = 1200
local rec = {rows = {}, untilT = nil, stats0 = nil}
local function snapStats() local t = {} for k, v in pairs(M.stats) do t[k] = v end return t end
function M.RecordStart(seconds)
  rec.rows, rec.untilT, rec.stats0, rec.t0 = {}, (UnPredictedCurTime or CurTime)() + (seconds or 5), snapStats(),
    (UnPredictedCurTime or CurTime)()
  return true
end
local function copyRow(p, slot)
  if not IsValid(p) then return {exists = false} end
  return {exists = true, nd = p:GetNoDraw(), ns = p:IsEffectActive(EF_NOSHADOW), a = p:GetColor().a,
          rm = p:GetRenderMode(), ov = p.RenderOverride ~= nil, slot = slot}
end
local lastPrint = {}
function M.RecordFrame()
  local now = (UnPredictedCurTime or CurTime)()
  local dbg = cvInt(Core.DEBUG_CVAR, 0) ~= 0
  if not dbg and not (rec.untilT and now <= rec.untilT) then return end
  local row = {f = FrameNumber and FrameNumber() or M.frames, t = now, copies = {}, own = {}}
  for ply, set in pairs(M.sets) do
    if IsValid(ply) then
      local id = ply:EntIndex()
      row.own[id] = ply:IsEffectActive(EF_NOSHADOW)
      for slot, p in pairs(set) do row.copies[id .. ":" .. slot] = copyRow(p, slot) end
    end
  end
  rec.rows[#rec.rows + 1] = row
  if #rec.rows > M.REC_MAX then table.remove(rec.rows, 1) end
  if dbg then
    for key, c in pairs(row.copies) do
      local sig = tostring(c.exists) .. tostring(c.nd) .. tostring(c.ns) .. tostring(c.rm) .. tostring(c.ov)
      if lastPrint[key] and lastPrint[key] ~= sig then
        print(string.format("[spike shadow] frame %s %s: nodraw %s noshadow %s rendermode %s override %s alpha %s",
          tostring(row.f), key, tostring(c.nd), tostring(c.ns), tostring(c.rm), tostring(c.ov), tostring(c.a)))
      end
      lastPrint[key] = sig
    end
  end
end
local function castersNearView()
  local n, eye = 0, EyePos and EyePos()
  if not (eye and ents and ents.GetAll) then return nil end
  for _, e in ipairs(ents.GetAll()) do
    if IsValid(e) and not e:GetNoDraw() and not e:IsEffectActive(EF_NOSHADOW) and e:GetModel()
       and e:GetPos():Distance(eye) < 2000 and not e:IsWeapon() then
      local m = e:GetModel()
      if m and m:sub(-4) == ".mdl" then n = n + 1 end
    end
  end
  return n
end
function M.RecordResult()
  local out = Core.summarize(rec.rows)
  local d = {}
  local s0 = rec.stats0 or {}
  for k, v in pairs(M.stats) do d[k] = v - (s0[k] or 0) end
  out.churn = d
  out.seconds = rec.rows[1] and (rec.rows[#rec.rows].t - rec.rows[1].t) or 0
  local rs, rm = GetConVar("r_shadows"), GetConVar("r_shadowmaxrendered")
  out.r_shadows = rs and rs:GetInt() or nil
  out.r_shadowmaxrendered = rm and rm:GetInt() or nil
  out.castersNearView = castersNearView()
  out.mode, out.height = M.ModeN(), cvInt(Core.HEIGHT_CVAR, 1)
  local alphas = {}
  for ply in pairs(M.sets) do if IsValid(ply) then alphas[ply:Nick()] = ply.spikeShadowAlpha end end
  out.alphaNow = alphas
  return out
end

-- ------------------------------------------------------------------------------------------------ self-check
-- SpikeGmod.ShadowDebug() (client; test bridge `lua` op, realm cl): every copy, its angles vs the yaw Spike is drawn
-- with, the shadow flags. GMod's Lua cannot read the engine's ShadowType: nodraw / noshadow / render mode are what
-- decide it (C_BaseAnimating::ShadowCastType, C_BaseEntity::ShouldDraw).
local function r2(x) return math.floor((x or 0) * 100 + 0.5) / 100 end
local function v3(v) return v and {r2(v.x or v.p), r2(v.y), r2(v.z or v.r)} or nil end
function M.Debug()
  local mode, n = Core.mode(cvInt(Core.CVAR_MODE, Core.DEFAULT_MODE))
  local rs = GetConVar("r_shadows")
  local out = {on = M.On(), mode = n, modeName = mode.name, vanilla = vanillaOn(),
               r_shadows = rs and rs:GetInt() or nil, frame = FrameNumber and FrameNumber() or nil, players = {}}
  for _, ply in ipairs(player.GetAll()) do
    local set = M.sets[ply] or {}
    local ra = ply.spikeRenderAng
    local want = M.BodyAngles(ply)
    local wep = ply:GetActiveWeapon()
    local rec = {id = ply:EntIndex(), nick = ply:Nick(), spike = isSpike(ply), drawn = drawn(ply),
                 plan = M.Plan(ply), ownShadowOff = ply:IsEffectActive(EF_NOSHADOW), eyeYaw = ply:EyeAngles().y,
                 renderYaw = ra and ra.y or nil, bodyYaw = want.y, seq = ply:GetSequence(), cycle = ply:GetCycle(),
                 weapon = IsValid(wep) and wep:GetClass() or nil,
                 weaponShadowOff = IsValid(wep) and wep:IsEffectActive(EF_NOSHADOW) or nil, proxies = {}}
    for slot, p in pairs(set) do
      if IsValid(p) then
        local a = p:GetAngles()
        rec.proxies[slot] = {id = p:EntIndex(), model = p:GetModel(), pos = v3(p:GetPos()), ang = v3(a),
                             yawVsBody = Core.yawDiff(a.y, want.y),
                             yawVsRender = ra and Core.yawDiff(a.y, ra.y) or nil,
                             nodraw = p:GetNoDraw(), noshadow = p:IsEffectActive(EF_NOSHADOW),
                             hide = p.spikeHide, renderMode = p:GetRenderMode(), alpha = p:GetColor().a,
                             override = p.RenderOverride ~= nil, parent = IsValid(p:GetParent()) and slot ~= "body",
                             seq = p:GetSequence(), cycle = p:GetCycle(),
                             springScale = p.spikeSpringScale, springMatrix = p.spikeSpringMatrix,   -- helper/gadgetfix
                             modelScale = p.GetModelScale and p:GetModelScale() or nil}
      end
    end
    out.players[#out.players + 1] = rec
  end
  return out
end

if hook and hook.Add and CLIENT then
  -- PreRender: after the client animation and interpolation (OnRenderStart), before CViewRender::RenderView, whose
  -- CClientShadowMgr::PreRender / ComputeShadowTextures project and draw the shadows (GUESS on GMod's hook order).
  hook.Add("PreRender", "spikegmod_shadow_proxy", function() M.Update() end)
  hook.Add("EntityRemoved", "spikegmod_shadow_proxy", function(ent)
    local set = M.sets[ent]
    if set then M.Free(set); M.sets[ent] = nil end
  end)
end

return M
