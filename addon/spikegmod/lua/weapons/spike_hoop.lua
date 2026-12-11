AddCSLuaFile()

-- Ape Escape's Super Hoop (gadget index 4; docs/hoop.md). Spike: spin the right stick (or circle the mouse with the
-- hold key) to charge it; once charged it turns into a spinning ring (a shield that knocks monkeys back) for about
-- 3.6 s, and running with it is twice as fast. Hold the stick one way for the hoop poses. Rules: core/hoop.lua; the
-- tick: spikegmod/input_sv.lua; the run and the poses: core/movement.lua (hoop block).
-- Models: entry 8 block 0 items 4 (hoop) and 12 (charged ring), both on bone 0 (builder/gadgetmodels.py HOOP).
SWEP.PrintName = "Super Hoop"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Spin the right stick (or circle the mouse with the hold key) round and round: shield and a faster run."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 5          -- vanilla menu order: club, net, radar, slingback, hoop (gadgets study: indices 0..4)
SWEP.ViewModel = "models/spikegmod/hoop.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/hoop.mdl"
SWEP.UseHands = false
SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = "none"
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = false
SWEP.Secondary.Ammo = "none"

function SWEP:Initialize() self:SetHoldType("normal") end   -- other player models only (GUESS hold type)

function SWEP:Deploy()
  if SERVER and not SpikeGmod.ContentOK and not self.SpikeWarned then
    self.SpikeWarned = true
    local owner = self:GetOwner()
    if IsValid(owner) then owner:ChatPrint(SpikeGmod.MissingMessage(SpikeGmod.ContentMissing or {})) end
  end
  return true
end

function SWEP:PreDrawViewModel() return true end
function SWEP:DrawWorldModel() SpikeGmod.GadgetDraw.WorldModel(self, "hoop") end   -- dropped only; held: below
function SWEP:PrimaryAttack() end      -- the hoop has no attack button (vanilla: the right stick only)
function SWEP:SecondaryAttack() end

if SERVER then return end

-- ================================================================================================ client
local H = function() return SpikeGmod.Hoop end
local function frame() return math.floor(CurTime() * 30) end   -- the 30 Hz logic counter (input_sv.lua uses it too)
local function holding(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_hoop"
end

-- ------------------------------------------------------------------------------------------------ the hoop / ring
-- EXE 0x80098DD0. Both items carry matrix index 1 = Spike's bone 0 (spike_b00, the hips). Charging: item 4 at bone 0
-- moved by the state's offset (ox, 0, oz) in WORLD axes (stick direction x strength / 2 PSX). Charged: item 12 at
-- bone 0 turned about the bone's own up axis by 250 x tick and scaled by 1 + c / 1024. Other player models: their
-- pelvis bone with the player's yaw only (GUESS; no vanilla data).
local MODELS = {hoop = "models/spikegmod/hoop.mdl", ring = "models/spikegmod/hoop_ring.mdl"}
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
  return m:GetTranslation(), Angle(0, ply:EyeAngles().y, 0)
end

local function coreAnim(ply)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st and st.anim or nil
end

hook.Add("PostPlayerDraw", "spikegmod_hoop_draw", function(ply)
  if not holding(ply) or not H() then return end
  if SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.HideGadget and SpikeGmod.GadgetDraw.HideGadget(ply) then return end   -- [helper/sounds2] Water Net in water
  if H().HIDE[coreAnim(ply) or ""] then return end          -- 0x8007CD0C(0) in the crawl hide anims 49-51
  local pos, ang = boneFrame(ply)
  if not pos then return end
  if ply:GetNWBool("SpikeHoopOn", false) then
    local p = prop("ring")
    if not p then return end
    local a = Angle(ang.p, ang.y, ang.r)
    -- helper/smooth (begin): spin at the fractional 30 Hz counter, charge blended between ticks (smooth_draw.lua)
    local SD = SpikeGmod.SmoothDraw
    a:RotateAroundAxis(ang:Up(), SD and SD.RingYaw() or H().ringYaw(frame()))
    local scale = H().ringScale(SD and SD.HoopC(ply) or ply:GetNWInt("SpikeHoopC", 0))
    -- helper/smooth (end)
    SpikeGmod.GadgetDraw.Later(function()           -- additive ring: translucent pass (gadget_draw.lua M.Later)
      p:SetModelScale(scale, 0)
      p:SetPos(pos); p:SetAngles(a); p:SetupBones(); p:DrawModel()
    end)
  else
    local p = prop("hoop")
    if not p then return end
    local SD = SpikeGmod.SmoothDraw                 -- helper/smooth: the offset blended between ticks
    p:SetPos(pos + (SD and SD.HoopOffset(ply) or Vector(ply:GetNWFloat("SpikeHoopOX", 0), ply:GetNWFloat("SpikeHoopOY", 0), 0)))
    p:SetAngles(ang); p:SetupBones(); p:DrawModel()
  end
end)

-- ------------------------------------------------------------------------------------------------ sounds
-- Loops 44 (charged, volume 0x200 + 8 c) and 45 (hoop run) as 2-D sounds of their owner (vanilla 0x800878E0, 2-D).
-- Other players' hoops: the same 3-D fade as their other Spike sounds (CHOICE, as the radar). Sound 39 (the dash) is
-- sent by the server (input_sv.lua HoopDash).
local snd = setmetatable({}, {__mode = "k"})
-- [helper/sounds2] loops through SoundEvents.LoopStart (the PlayFile backend every heard sound uses); was CreateSound,
-- never heard in game (user 2026-12-10: Super Hoop silent). Owner: 2-D; others: the 3-D fade (SoundEvents mixes).
local function E() return SpikeGmod.SoundEvents end

local cvSound
local function hoopSounds(ply)
  local st = snd[ply]
  if not st then st = {audio = {}}; snd[ply] = st end
  local on = IsValid(ply) and holding(ply) and ply:GetNWBool("SpikeHoopOn", false)
    and not (SpikeGmod.WaterNet and SpikeGmod.WaterNet.Swimming(ply))   -- [helper/sounds2] no gadget tick in water
  if cvSound == nil and GetConVar then cvSound = GetConVar("spike_sound") or false end
  if cvSound and not cvSound:GetBool() then on = false end
  local a = H().audio(st.audio, on, coreAnim(ply) == "hoop_run")
  for _, k in ipairs(a.stop) do if st[k] then st[k]:Stop(); st[k] = nil end end
  for _, k in ipairs(a.start) do
    local h = E() and E().LoopStart and E().LoopStart(k, {ent = ply, self2d = ply == LocalPlayer()})
    if h then st[k] = h end
  end
  local c = IsValid(ply) and ply:GetNWInt("SpikeHoopC", 0) or 0
  for _, k in ipairs({"hoop_charged", "hoop_run"}) do
    if st[k] then st[k]:Update(k == "hoop_charged" and H().volume(c) or 1) end
  end
end

hook.Add("Think", "spikegmod_hoop_sounds", function()
  if not H() then return end
  for _, ply in ipairs(player.GetAll()) do
    if snd[ply] or (holding(ply) and ply:GetNWBool("SpikeHoopOn", false)) then hoopSounds(ply) end
  end
end)
