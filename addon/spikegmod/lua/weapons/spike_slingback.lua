AddCSLuaFile()

-- Ape Escape's Slingback Shooter (gadget index 3; docs/slingback.md). Spike: pull the right stick (any way; toward
-- you aims away from the camera) and let it go to fire; the pull, aim and shot are core/swing.lua stepSling run by
-- spikegmod/input_sv.lua; the pellet is entities/spike_slingback_shot.lua. Model: entry 8 block 0 item 3 (builder).
SWEP.PrintName = "Slingback Shooter"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Pull the right stick (or drag the mouse toward you with the hold key) and let go to fire. R: ammo type."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 4          -- vanilla menu order: club, net, radar, slingback (gadgets study: indices 0..3)
SWEP.ViewModel = "models/spikegmod/slingback.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/slingback.mdl"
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
  -- vanilla: picking the slingback resets the ammo type to normal (EXE 0x8007ADB4; input_sv.lua IN.SlingSelect)
  if SERVER and SpikeGmod.InputSV and SpikeGmod.InputSV.SlingSelect then SpikeGmod.InputSV.SlingSelect(self:GetOwner()) end
  return true
end

function SWEP:PreDrawViewModel() return true end

function SWEP:DrawWorldModel()
  SpikeGmod.GadgetDraw.WorldModel(self, "slingback")
end

-- Spike shoots with the gesture (input_sv.lua); the attack button only for other models or spike_gesture 0.
SWEP.BUTTON_GAP = (4 + 1 + 6 + 1 + 10) / 30   -- the vanilla pull-to-recovery length (GAME DATA anims 128-132)
function SWEP:PrimaryAttack()
  if SpikeGmod.UsesGestures(self:GetOwner()) then return end
  if not IsFirstTimePredicted() then return end
  self:SetNextPrimaryFire(CurTime() + self.BUTTON_GAP)
  local owner = self:GetOwner()
  if IsValid(owner) and not SpikeGmod.IsSpike(owner) then owner:SetAnimation(PLAYER_ATTACK1) end
  if SERVER and SpikeGmod.InputSV then SpikeGmod.InputSV.SlingFireButton(owner) end
end

function SWEP:SecondaryAttack() end

function SWEP:Holster()
  if SERVER then SpikeGmod.Catch.ClearSwing(self:GetOwner()) end
  return true
end

function SWEP:OnRemove()
  if SERVER and IsValid(self:GetOwner()) then SpikeGmod.Catch.ClearSwing(self:GetOwner()) end
end

if SERVER then return end

-- ------------------------------------------------------------------------------------------------ the band (client)
-- EXE 0x8009AD60 (draw fn): after drawing the Y (item 3, hand matrix as is) it transforms the Y's vertices 1 and 5
-- (the prong tips) with the hand matrix (0x800F4910) and draws a 3-point gouraud LINE tip B -> centre -> tip A
-- (GPU 0x58, colours 0x667788 / 0xCCBBBB / 0x667788 = RGB (136, 119, 102) / (187, 187, 204)). The centre:
--   anims 129, 130, 131, 133, 134 (pulling): Spike's vertex 325 (bone 15, the left hand, local (28, -9, 4)) through
--     bone 15's matrix (0x800F4930);
--   otherwise: eased each tick to the tips' midpoint 32 PSX lower: c = (c + target) / 2 (0x8009AFE4..).
-- Not drawn in the L2 first-person view (0x800E6916 == 1). Coordinates: PSX (x, y, z) -> bone frame (x, z, -y) x 0.25.
local U = 0.25
local function psx(x, y, z) return Vector(x * U, z * U, -y * U) end
local TIP_A = psx(21, 58, 33)        -- item 3 vertex 1 (GAME DATA, entry 8 +0x4E7C)
local TIP_B = psx(21, 61, -42)       -- item 3 vertex 5
local LEFT = psx(28, -9, 4)          -- Spike vertex 325 on bone 15 (GAME DATA, entry 8 +0x2CF0)
local SAG = 32 * U                    -- EXE 0x8009B014: + 0x40 before the halving
local COL_TIP, COL_MID = Color(136, 119, 102), Color(187, 187, 204)
local PULL = {sling_pull = true, sling_stretch = true, sling_aim = true, sling_crouch_pull = true,
              sling_crouch_aim = true}
local SEGS = 4                        -- the gouraud ramp as 4 flat segments per half (GMod lines are one colour)

local band = setmetatable({}, {__mode = "k"})

local function boneWorld(ply, name, p)
  local b = ply:LookupBone(name)
  local m = b and ply:GetBoneMatrix(b)
  if not m then return nil end
  return LocalToWorld(p, Angle(0, 0, 0), m:GetTranslation(), m:GetAngles())
end

local function lerpC(a, b, t)
  return Color(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
end

local function drawHalf(a, b, ca, cb)
  for i = 0, SEGS - 1 do
    local t0, t1 = i / SEGS, (i + 1) / SEGS
    render.DrawLine(a + (b - a) * t0, a + (b - a) * t1, lerpC(ca, cb, (t0 + t1) / 2), true)
  end
end

hook.Add("PostPlayerDraw", "spikegmod_sling_band", function(ply)
  local w = ply:GetActiveWeapon()
  if not IsValid(w) or w:GetClass() ~= "spike_slingback" or not SpikeGmod.IsSpike(ply) then return end
  if SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.HideGadget and SpikeGmod.GadgetDraw.HideGadget(ply) then return end   -- [helper/sounds2] Water Net in water
  local hand = SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.SPIKE_HAND or "spike_b14"
  local ta, tb = boneWorld(ply, hand, TIP_A), boneWorld(ply, hand, TIP_B)
  if not ta then return end
  local st = band[ply]
  if not st then st = {c = nil, acc = 0, last = CurTime()}; band[ply] = st end
  local now = CurTime()
  local seqName = ply:GetNWString("SpikeSwingSeq", "")
  if PULL[seqName] then
    st.c = boneWorld(ply, "spike_b15", LEFT) or st.c
    st.last = now
    st.prevC = st.c                                   -- helper/smooth: the hand is already drawn every frame
  else
    local target = (ta + tb) / 2 - Vector(0, 0, SAG)
    if not st.c then st.c = target end
    local n = math.min(math.floor((now - st.last) * 30), 30)
    for i = 1, n do
      if i == n then st.prevC = st.c end              -- helper/smooth: the value one tick before the last
      st.c = (st.c + target) / 2
    end
    if n > 0 then st.last = st.last + n / 30 end
  end
  if not st.c then return end
  -- helper/smooth (begin): the eased centre (one step a tick) drawn as a blend of its last two tick values; at each
  -- tick time it is the vanilla value of the tick before (one tick behind), never past the newest one.
  local c = st.c
  local Sm = SpikeGmod.Smooth
  if Sm and Sm.on() and st.prevC and not PULL[seqName] then
    c = LerpVector(Sm.clamp01((now - st.last) * 30), st.prevC, st.c)
  end
  -- helper/smooth (end)
  drawHalf(tb, c, COL_TIP, COL_MID)
  drawHalf(c, ta, COL_MID, COL_TIP)
end)

-- ------------------------------------------------------------------------------------------------ L2 reticle
-- EXE 0x8004AF78 (called from the camera tick while control +0x46 = 1, the slingback's L2 targeting): a reticle at
-- the screen centre (192, 120 of the 384 x 240 frame), two semi-transparent textured quads (GPU 0x2F, texels
-- (0x40, 0)-(0x6F, 0x30) of tpage 0x1B), half size 24 px; while Spike is in anim 130-132 or 134 (stretch, aim, fire,
-- crouch aim) the half size pulses 12 -> 27 -> 12 with a 32-step counter (0x800B8CB0, +1 per call). The texture is
-- not exported (HUD sheet): drawn as a ring with a cross (GUESS look, sizes are the EXE's).
local PULSE = {sling_stretch = true, sling_aim = true, sling_fire = true, sling_crouch_aim = true}
local function reticleHalf(seqName, count)
  if not PULSE[seqName] then return 24 end
  local c = count % 32
  if c < 16 then return c + 12 end
  return 31 - c + 12
end
SWEP.ReticleHalf = reticleHalf   -- tests

hook.Add("HUDPaint", "spikegmod_sling_reticle", function()
  local ply = LocalPlayer()
  local cam = SpikeGmod.CameraView
  if not IsValid(ply) or not cam or not cam.Targeting or not cam.Targeting() then return end
  local w = ply:GetActiveWeapon()
  if not IsValid(w) or w:GetClass() ~= "spike_slingback" then return end
  local k = ScrH() / 240                                 -- PSX pixels -> screen (the 240-line frame fills the height)
  local seqName = ply:GetNWString("SpikeSwingSeq", "")
  local h = reticleHalf(seqName, math.floor(CurTime() * 30))
  -- helper/smooth: the pulse (one step a tick) at the fractional counter
  local Sm = SpikeGmod.Smooth
  if Sm then h = Sm.tickLerp(function(n) return reticleHalf(seqName, n) end, CurTime()) end
  h = h * k
  local cx, cy = ScrW() / 2, ScrH() / 2
  surface.SetDrawColor(255, 255, 255, 160)
  surface.DrawCircle(cx, cy, h * 0.8, 255, 255, 255, 160)
  surface.DrawLine(cx - h, cy, cx - h * 0.4, cy); surface.DrawLine(cx + h * 0.4, cy, cx + h, cy)
  surface.DrawLine(cx, cy - h, cx, cy - h * 0.4); surface.DrawLine(cx, cy + h * 0.4, cx, cy + h)
end)
