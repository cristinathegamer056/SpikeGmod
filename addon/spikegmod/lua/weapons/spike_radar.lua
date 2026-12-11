AddCSLuaFile()

-- Ape Escape's Monkey Radar (gadget index 2; docs/radar.md). Spike: push the right stick (or drag the mouse with the
-- hold key) to sweep the beam; the closer a monkey in the beam, the faster the beep and the brighter the beam. L2:
-- watch the monkey the radar found (camera.lua close-up). Rules: core/radar.lua; the tick: spikegmod/input_sv.lua.
-- Models: entry 8 block 0 items 2 (stick), 15 (head), 16 (screen), 17 (beam) (builder/gadgetmodels.py).
SWEP.PrintName = "Monkey Radar"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Push the right stick (or drag the mouse with the hold key) to sweep the beam. L2: watch the monkey it found."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 3          -- vanilla menu order: club, net, radar, slingback (gadgets study: indices 0..3)
SWEP.ViewModel = "models/spikegmod/radar.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/radar.mdl"
SWEP.UseHands = false
SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = "none"
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = false
SWEP.Secondary.Ammo = "none"

function SWEP:Initialize() self:SetHoldType("pistol") end   -- other player models only (GUESS hold type)

function SWEP:Deploy()
  if SERVER and not SpikeGmod.ContentOK and not self.SpikeWarned then
    self.SpikeWarned = true
    local owner = self:GetOwner()
    if IsValid(owner) then owner:ChatPrint(SpikeGmod.MissingMessage(SpikeGmod.ContentMissing or {})) end
  end
  return true
end

function SWEP:PreDrawViewModel() return true end
-- not drawn while climbing (EXE 0x8009A4E8: anims 56-60 = GMod ladders, core/radar.lua M.drawn)
local function climbing(ply) return IsValid(ply) and ply:GetMoveType() == MOVETYPE_LADDER end
function SWEP:DrawWorldModel()
  if climbing(self:GetOwner()) then return end
  SpikeGmod.GadgetDraw.WorldModel(self, "radar")
end
function SWEP:PrimaryAttack() end      -- the radar has no attack (vanilla: the right stick only)
function SWEP:SecondaryAttack() end

if SERVER then return end

-- ================================================================================================ client
local Rd = function() return SpikeGmod.Radar end
local function frame() return math.floor(CurTime() * 30) end   -- the 30 Hz logic counter the effects use
local function holding(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_radar" and SpikeGmod.IsSpike(ply)
end

-- ------------------------------------------------------------------------------------------------ 3-D parts
-- core/radar.lua M.SCREENS / M.TIP / head_yaw (EXE 0x8009A4E8 / 0x8009A574). The beam's texture moves each tick
-- (uv offset by the signal) and is tinted by it (texture modulation, 128 = 1.0: SetColorModulation(c / 128); GUESS
-- that Source's additive shader applies the > 1.0 values like the PS1, up to 2.0).
local MODELS = {screen = "models/spikegmod/radar_screen.mdl", head = "models/spikegmod/radar_head.mdl",
                beam = "models/spikegmod/radar_beam.mdl"}
local BEAM_MAT = "models/spikegmod/radar_beam_add"
local props = {}
local function prop(which)
  local p = props[which]
  if not IsValid(p) then
    if not file.Exists(MODELS[which], "GAME") then return nil end
    p = ClientsideModel(MODELS[which])
    if not IsValid(p) then return nil end
    p:SetNoDraw(true)
    props[which] = p
  end
  return p
end

local beamMat
local function beamUV(u, v)
  if beamMat == nil then beamMat = Material(BEAM_MAT); if beamMat:IsError() then beamMat = false end end
  if not beamMat then return end
  local m = Matrix()
  m:SetTranslation(Vector(u / 256, v / 256, 0))   -- GUESS on the sign (texture rows grow downward, as on the PS1)
  beamMat:SetMatrix("$basetexturetransform", m)
end

local function localMatrix(rows, t)
  local m = Matrix()
  m:SetUnpacked(rows[1][1], rows[1][2], rows[1][3], t[1],
                rows[2][1], rows[2][2], rows[2][3], t[2],
                rows[3][1], rows[3][2], rows[3][3], t[3],
                0, 0, 0, 1)
  return m
end

local function handMatrix(ply)
  local hand = SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.SPIKE_HAND or "spike_b14"
  local b = ply:LookupBone(hand)
  local bm = b and ply:GetBoneMatrix(b)
  if not bm then return nil end
  local m = Matrix()                       -- position and angles only, as gadget_draw.lua places the stick
  m:SetTranslation(bm:GetTranslation())
  m:SetAngles(bm:GetAngles())
  return m
end

local function drawAt(p, pos, ang)
  p:SetPos(pos); p:SetAngles(ang); p:SetupBones(); p:DrawModel()
end

local tips = setmetatable({}, {__mode = "k"})   -- stick tip in world space per player (the blink sprite's anchor)

hook.Add("PostPlayerDraw", "spikegmod_radar_parts", function(ply)
  if not holding(ply) or not Rd() then return end
  if SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.HideGadget and SpikeGmod.GadgetDraw.HideGadget(ply) then return end   -- [helper/sounds2] Water Net in water
  if not Rd().drawn(climbing(ply) and "ladder" or "walk") then        -- EXE 0x8009A4E8: anims 56-60
    tips[ply] = nil                                                     -- no stick tip: no blink sprite (GUESS)
    return
  end
  local hm = handMatrix(ply)
  if not hm then return end
  local R = Rd()
  local on = ply:GetNWBool("SpikeRadarOn", false)
  local n = ply:GetNWInt("SpikeRadarN", 0)
  local f = frame()
  local SD = SpikeGmod.SmoothDraw   -- helper/smooth: spin, head yaw and beam scroll blended between ticks
  -- screens: hand * [Ry(+-90) . Rx(a) | t]
  local sp = prop("screen")
  if sp then
    local a = SD and SD.RadarScreenAngle(on) or R.screen_angle(f, on)   -- helper/smooth
    for i = 1, 2 do
      local rows, t = R.screen_local(i, a)
      local w = hm * localMatrix(rows, t)
      drawAt(sp, w:GetTranslation(), w:GetAngles())
    end
  end
  -- head and beam at the stick tip, yaw only
  local tl = R.psx_vec(R.TIP[1], R.TIP[2], R.TIP[3])
  local tip = LocalToWorld(Vector(tl[1], tl[2], tl[3]), Angle(0, 0, 0), hm:GetTranslation(), hm:GetAngles())
  tips[ply] = tip
  local ang = Angle(0, R.head_yaw(SD and SD.RadarYaw(ply) or ply:GetNWFloat("SpikeRadarYaw", 0)), 0)   -- helper/smooth
  local hp = prop("head")
  if hp then drawAt(hp, tip, ang) end
  if on then
    local bp = prop("beam")
    if bp then
      local u, v = R.beam_uv(f, n)
      if SD then u, v = SD.BeamUV(n) end                  -- helper/smooth
      local r, g, b = R.beam_color(n)
      SpikeGmod.GadgetDraw.Later(function()         -- additive beam: translucent pass (gadget_draw M.Later)
        beamUV(u, v)
        render.SetColorModulation(r / 128, g / 128, b / 128)
        drawAt(bp, tip, ang)
        render.SetColorModulation(1, 1, 1)
      end)
    end
  end
end)

-- ------------------------------------------------------------------------------------------------ sounds
-- Sounds 37 / 38 (looped raw samples, cue point at the loop start: builder/soundexport.py) as 2-D sounds of their
-- owner (vanilla starts them with the 2-D wrapper 0x800878E0). Other players' radars: the same 3-D fade as their
-- other Spike sounds (CHOICE; spikegmod/sound_events.lua L.mix). Pitch 0x1000 + 80 n -> ChangePitch(100 * that).
local snd = setmetatable({}, {__mode = "k"})
local cvSound = GetConVar and GetConVar("spike_sound")
-- [helper/sounds2] loops through SoundEvents.LoopStart (the PlayFile backend every heard sound uses); was CreateSound,
-- never heard in game (user 2026-12-10: Radar silent). Owner: 2-D; others: the 3-D fade (SoundEvents mixes).
local function E() return SpikeGmod.SoundEvents end

local function stopAll(st)
  for _, k in ipairs({"radar_idle", "radar_signal"}) do if st[k] then st[k]:Stop(); st[k] = nil end end
  st.audio = {}
end

local function radarSounds(ply)
  local st = snd[ply]
  if not st then st = {audio = {}, last = -1}; snd[ply] = st end
  local on = holding(ply) and ply:GetNWBool("SpikeRadarOn", false)
    and not (SpikeGmod.WaterNet and SpikeGmod.WaterNet.Swimming(ply))   -- [helper/sounds2] no gadget tick in water
  if cvSound == nil and GetConVar then cvSound = GetConVar("spike_sound") end
  if cvSound and not cvSound:GetBool() then on = false end
  local f = frame()
  if f == st.last then
    for _, k in ipairs({"radar_idle", "radar_signal"}) do if st[k] then st[k]:Update() end end   -- re-mix per frame
    return
  end
  st.last = f
  local a = Rd().audio(st.audio, on, ply:GetNWInt("SpikeRadarN", 0))
  for _, k in ipairs(a.stop) do if st[k] then st[k]:Stop(); st[k] = nil end end
  if a.start then
    local h = E() and E().LoopStart and E().LoopStart(a.start, {ent = ply, self2d = ply == LocalPlayer()})
    if h then st[a.start] = h end
  end
  -- pitch 0x1000 + 80 n (EXE 0x80087C28) = playback rate (0x1000 + 80 n) / 0x1000
  if a.pitch and st.radar_signal then st.radar_signal:Update(nil, a.pitch) end
  for _, k in ipairs({"radar_idle", "radar_signal"}) do if st[k] then st[k]:Update() end end
end

hook.Add("Think", "spikegmod_radar_sounds", function()
  if not Rd() then return end
  for _, ply in ipairs(player.GetAll()) do
    if holding(ply) then radarSounds(ply)
    elseif snd[ply] then stopAll(snd[ply]); snd[ply] = nil end
  end
end)

-- ------------------------------------------------------------------------------------------------ 2-D sprites
-- builder/radar.py atlas, two layers (opaque texels / PSX semi-transparent texels). Coordinates: PSX screen pixels of
-- the 384 x 240 frame; the frame's height fills the screen (k = ScrH() / 240, as the slingback reticle), centred.
local matOp, matSemi
local function mats()
  if matOp == nil then
    matOp, matSemi = Material("spikegmod/hud/radar_icons"), Material("spikegmod/hud/radar_icons_semi")
    if matOp:IsError() or matSemi:IsError() then matOp, matSemi = false, false end
  end
  return matOp, matSemi
end

local BLEND = {
  [0] = nil,                                                         -- average: the semi layer at alpha 128
  [1] = {BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD},                       -- add
  [2] = {BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT},          -- subtract (screen - texel)
}

-- name = atlas entry, x / y / w / h in screen pixels, col = modulation (0-255 grey, 128 = 1.0), u0/v0 = texel offset.
local function sprite(name, x, y, w, h, col, su, sv, sw, sh)
  local op, semi = mats()
  if not op then return false end
  local R = Rd()
  local r = R.ATLAS[name]
  su, sv, sw, sh = su or 0, sv or 0, sw or r[3], sh or r[4]
  local u0, v0 = (r[1] + su) / R.ATLAS_W, (r[2] + sv) / R.ATLAS_H
  local u1, v1 = (r[1] + su + sw) / R.ATLAS_W, (r[2] + sv + sh) / R.ATLAS_H
  local c = math.min(255, (col or 128) * 2)
  surface.SetDrawColor(c, c, c, 255)
  surface.SetMaterial(op)
  surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)
  local mode = r[5]
  surface.SetMaterial(semi)
  if mode == 3 then
    surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)
  elseif mode == 0 then
    surface.SetDrawColor(c, c, c, 128)
    surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)
  else
    local b = BLEND[mode]
    render.OverrideBlend(true, b[1], b[2], b[3])
    surface.DrawTexturedRectUV(x, y, w, h, u0, v0, u1, v1)
    render.OverrideBlend(false)
  end
  return true
end

local function frameRect()
  local k = ScrH() / 240
  return (ScrW() - 384 * k) / 2, 0, k
end

-- Blinking monkey over Spike's head: at the stick tip's screen point + (-15, -34) PSX pixels (EXE 0x80099D70).
local function drawBlink(ply)
  if not ply:GetNWBool("SpikeRadarOn", false) then return end
  local R = Rd()
  local n = ply:GetNWInt("SpikeRadarN", 0)
  if not R.blink(frame(), n) then return end
  local tip = tips[ply]
  if not tip then return end
  local s = tip:ToScreen()
  if not s.visible then return end
  local _, _, k = frameRect()
  sprite("blink", s.x + R.BLINK.dx * k, s.y + R.BLINK.dy * k, R.BLINK.w * k, R.BLINK.h * k)
end

-- The L2 chip, bottom left (EXE 0x80046BC4), while the radar is held. CHOICE: x from the screen's left edge (the
-- chip is vanilla's leftmost HUD item); the chip of the other gadgets is not drawn by this file.
local function drawChip(ply)
  local R = Rd()
  local _, _, k = frameRect()
  local remembered = IsValid(ply:GetNWEntity("SpikeRadarTarget", NULL))
  local parts = R.chip(frame(), remembered)
  for i = #parts, 1, -1 do                    -- the ball first, under the icons
    local p = parts[i]
    local spr = R.CHIP_SPRITES[p.icon]
    sprite("chip" .. p.icon, p.x * k, p.y * k, spr.w * k, spr.h * k)
  end
end

-- The close-up's info panel (EXE 0x80060448), every tick of the close-up.
local fontMade
local function font(k)
  local name = "SpikeRadarText" .. math.floor(k * 4)
  if fontMade ~= name then
    surface.CreateFont(name, {font = "Verdana", size = math.floor(11 * k), weight = 700, antialias = false})  -- CHOICE
    fontMade = name
  end
  return name
end

local function drawPanel(mon)
  local R = Rd()
  local P = R.PANEL
  local x0, y0, k = frameRect()
  local f = frame()
  local function X(v) return x0 + v * k end
  local function Y(v) return y0 + v * k end
  -- boxes (8 x 8 tiles of the 24 x 24 frame sprite)
  for _, b in ipairs(P.boxes) do
    for _, t in ipairs(R.panel_tiles(b[1], b[2], b[3], b[4])) do
      sprite("tiles", X(t.x), Y(t.y), 8 * k, 8 * k, 128, t.u - 0x80, t.v - 0xA0, 8, 8)
    end
  end
  -- blinking camera icon
  sprite(R.cam_u(f) == 0 and "cam0" or "cam1", X(P.cam.x), Y(P.cam.y), P.cam.w * k, P.cam.h * k)
  -- texts: the monkey's record (builder/radar.py radar_data.lua; profile = its SpikeProfile)
  local data = SpikeGmod.RadarData and SpikeGmod.RadarData.profiles or {}
  local rec = data[mon:GetNWString("SpikeProfile", "")] or {}
  local fn = font(k)
  local st = R.stats(rec.stats)
  local function text(s, x, y, align)
    draw.SimpleText(s, fn, x, y, color_white, align or TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
  end
  text(R.LABELS.live, X(P.live[1]), Y(P.live[2]))
  text(rec.name or mon.PrintName or "", X(P.name[1]), Y(P.name[2]))
  text(R.LABELS.level .. " " .. (rec.stats and st.level or "?"), X(P.level[1]), Y(P.level[2]))
  for i = 1, 3 do text(R.LABELS.stats[i], X(P.labels_x), Y(P.labels_y[i])) end
  if rec.line then text(rec.line, X(192), Y(P.line_y), TEXT_ALIGN_CENTER) end
  -- stat pips
  for slot = 0, 2 do
    for _, p in ipairs(R.pips(slot, st[slot + 1])) do
      sprite("pip" .. (slot + 1), X(p.x), Y(p.y), P.pip.w * k, P.pip.h * k, p.lit and P.pip.lit or P.pip.dim)
    end
  end
end

hook.Add("HUDPaint", "spikegmod_radar_hud", function()
  if not Rd() then return end
  local lp = LocalPlayer()
  for _, ply in ipairs(player.GetAll()) do
    if holding(ply) then drawBlink(ply) end
  end
  if not holding(lp) then return end
  local cv = SpikeGmod.CameraView
  local mon = cv and cv.RadarTarget and cv.RadarTarget()
  if IsValid(mon) then drawPanel(mon)
  elseif not (SpikeGmod.HudHidden and SpikeGmod.HudHidden()) then   -- no chip on the gadget menu page (hud.lua)
    drawChip(lp)                                                    -- the chip is hidden in the close-up (0x8005E370)
  end
end)
