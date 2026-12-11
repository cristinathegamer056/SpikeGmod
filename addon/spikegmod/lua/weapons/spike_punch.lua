AddCSLuaFile()

-- Ape Escape's Magic Punch (gadget index 5; docs/punch.md). Spike: flick the right stick (or flick the mouse with the
-- hold key) and a boxing glove shoots out on a spring the way he faces; it long-stuns monkeys and knocks props.
-- Crouched it punches low. Push slowly from standing and he holds the glove out (the recover pose) while the stick stays
-- out. Rules: core/punch.lua; the tick: spikegmod/input_sv.lua (Magic Punch block); the hold poses:
-- core/anim_state.lua, core/movement.lua (helper/punch blocks).
-- Models: entry 8 block 0 items 10 (glove) and 5 (spring), both on bone 0 (builder/gadgetmodels.py PUNCH); punch.mdl
-- = the gadget menu's pose (dropped / menu model).
SWEP.PrintName = "Magic Punch"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Flick the right stick (or flick the mouse with the hold key): the glove shoots out. Crouched: a low punch."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 6          -- vanilla menu order: club, net, radar, slingback, hoop, punch (gadgets study: index 5)
SWEP.ViewModel = "models/spikegmod/punch.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/punch.mdl"
SWEP.UseHands = false
SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = "none"
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = false
SWEP.Secondary.Ammo = "none"

function SWEP:Initialize() self:SetHoldType("fist") end   -- other player models only (GUESS hold type)

function SWEP:Deploy()
  if SERVER and not SpikeGmod.ContentOK and not self.SpikeWarned then
    self.SpikeWarned = true
    local owner = self:GetOwner()
    if IsValid(owner) then owner:ChatPrint(SpikeGmod.MissingMessage(SpikeGmod.ContentMissing or {})) end
  end
  return true
end

function SWEP:PreDrawViewModel() return true end
function SWEP:DrawWorldModel() SpikeGmod.GadgetDraw.WorldModel(self, "punch") end   -- dropped only; held: below
function SWEP:PrimaryAttack() end      -- the punch has no attack button (vanilla: the right stick only)
function SWEP:SecondaryAttack() end

if SERVER then return end

-- ================================================================================================ client
local P = function() return SpikeGmod.Punch end
local function holding(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_punch"
end

-- EXE 0x8007CAE0 (core/punch.lua "the draw"): both items carry Spike's bone 0 matrix (spike_b00). Offsets are worked
-- out in the bone's PSX frame and turned into the model frame the builder writes (builder/apeexport.py C:
-- (x, y, z) -> (x, z, -y), x 0.25). Other player models: their pelvis bone, turned so the model's -Y (the PSX -z,
-- the glove's way) points along the player's facing (GUESS; no vanilla data).
local MODELS = {glove = "models/spikegmod/punch_glove.mdl", spring = "models/spikegmod/punch_spring.mdl"}
local SPIKE_BONE, STOCK_BONE = "spike_b00", "ValveBiped.Bip01_Pelvis"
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

local function boneFrame(ply)
  local spike = SpikeGmod.IsSpike(ply)
  local b = ply:LookupBone(spike and SPIKE_BONE or STOCK_BONE)
  local m = b and ply:GetBoneMatrix(b)
  if not m then return nil end
  if spike then return m:GetTranslation(), m:GetAngles() end
  return m:GetTranslation(), Angle(0, ply:GetNWFloat("SpikeFacing", ply:EyeAngles().y) + 90, 0)
end

local function coreState(ply)
  return SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
end

hook.Add("PostPlayerDraw", "spikegmod_punch_draw", function(ply)
  if not holding(ply) or not P() then return end
  if SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.HideGadget and SpikeGmod.GadgetDraw.HideGadget(ply) then return end   -- [helper/sounds2] Water Net in water
  local st = coreState(ply)
  if st and P().HIDE[st.anim or ""] then return end          -- 0x8007CD0C(0): ledge, crawl hide, water
  local pos, ang = boneFrame(ply)
  if not pos then return end
  -- posture +0x70 & 0xF0 = 0x80 (crouch class 8): the crouch base offset
  -- helper/smooth: e blended between ticks (spikegmod/smooth_draw.lua PunchE; the shadow copy uses the same)
  local SD = SpikeGmod.SmoothDraw
  local d = P().drawLocal(SD and SD.PunchE(ply) or ply:GetNWInt("SpikePunchE", 0), st and st.class == 8)
  local s = prop("spring")
  if s then
    local mat = Matrix()
    mat:Scale(Vector(d.springScale[1], d.springScale[2], d.springScale[3]))
    s:EnableMatrix("RenderMultiply", mat)
    s:SetPos(LocalToWorld(Vector(d.spring[1], d.spring[2], d.spring[3]), Angle(0, 0, 0), pos, ang)); s:SetAngles(ang)
    s:SetupBones(); s:DrawModel()
  end
  local g = prop("glove")
  if g then
    g:SetModelScale(d.gloveScale, 0)
    g:SetPos(LocalToWorld(Vector(d.glove[1], d.glove[2], d.glove[3]), Angle(0, 0, 0), pos, ang)); g:SetAngles(ang)
    g:SetupBones(); g:DrawModel()
  end
end)
