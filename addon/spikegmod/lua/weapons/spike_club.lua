AddCSLuaFile()

SWEP.PrintName = "Stun Club"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Freezes players and stuns monkeys."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 1
-- No first-person view model: vanilla plays in third person (docs/camera_study.md). The path stays only so GMod
-- has a model to load; PreDrawViewModel below never lets it draw.
SWEP.ViewModel = "models/spikegmod/club.mdl"
SWEP.WorldModel = "models/spikegmod/club.mdl"
SWEP.UseHands = false
SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = "none"
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = false
SWEP.Secondary.Ammo = "none"

function SWEP:Initialize() self:SetHoldType("melee") end

-- Tell the player once if the build is missing (the model would be an error).
function SWEP:Deploy()
  if SERVER and not SpikeGmod.ContentOK and not self.SpikeWarned then
    self.SpikeWarned = true
    local owner = self:GetOwner()
    if IsValid(owner) then owner:ChatPrint(SpikeGmod.MissingMessage(SpikeGmod.ContentMissing or {})) end
  end
  return true
end

function SWEP:PreDrawViewModel() return true end

function SWEP:DrawWorldModel()
  SpikeGmod.GadgetDraw.WorldModel(self, "club")  -- held: drawn after the owner
end

function SWEP:PrimaryAttack()
  -- Spike uses the gadget with the right stick / mouse flick (spikegmod/input_sv.lua); the attack button only
  -- swings for other player models, or for everyone with spike_gesture 0.
  if SpikeGmod.UsesGestures(self:GetOwner()) then return end
  if not IsFirstTimePredicted() then return end
  local len = SpikeGmod.GadgetRules.chain_length("club")
  self:SetNextPrimaryFire(CurTime() + len)
  local owner = self:GetOwner()
  if IsValid(owner) and not SpikeGmod.IsSpike(owner) then owner:SetAnimation(PLAYER_ATTACK1) end
  if SERVER then SpikeGmod.Catch.StartSwing(owner, "club", self) end
end

function SWEP:SecondaryAttack() end

function SWEP:Holster()
  if SERVER then SpikeGmod.Catch.ClearSwing(self:GetOwner()) end
  return true
end

function SWEP:OnRemove()
  if SERVER then SpikeGmod.Catch.ClearSwing(self:GetOwner()) end
end
