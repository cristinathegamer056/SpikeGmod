AddCSLuaFile()

-- Ape Escape's Sky Flyer (gadget index 6; docs/flyer.md). Spike: rotate the right stick (or circle the mouse with the
-- hold key) to spin the propeller; spin it fast enough and he takes off, keeps rising for a moment, then glides down
-- slowly while you keep spinning (steer with the left stick); stop spinning and he falls. Spinning in a jump starts a
-- flight too. Rules: core/movement.lua (flyer block); the stick's conds: spikegmod/input_sv.lua; sounds / model choice:
-- core/flyer.lua. Models: entry 8 block 0 items 6 (still) and 18 (spinning blur), in the hand frame
-- (builder/gadgetmodels.py FLYER).
SWEP.PrintName = "Sky Flyer"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Rotate the right stick (or circle the mouse with the hold key) for an uplifting experience!"
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 7          -- vanilla menu order: ..., hoop 4, punch 5, flyer 6 (gadgets study: index 6)
SWEP.ViewModel = "models/spikegmod/flyer.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/flyer.mdl"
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
function SWEP:DrawWorldModel() SpikeGmod.GadgetDraw.WorldModel(self, "flyer") end   -- dropped only; held: below
function SWEP:PrimaryAttack() end      -- the flyer has no attack button (vanilla: the right stick only)
function SWEP:SecondaryAttack() end

if SERVER then return end

-- ================================================================================================ client
local F = function() return SpikeGmod.Flyer end
local function holding(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_flyer"
end
local function coreAnim(ply)
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st and st.anim or nil
end

-- ------------------------------------------------------------------------------------------------ the propeller
-- EXE 0x8009B2F0: item 6 (still) or, in anims 131 / 132, item 18 (blur), with the hand matrix as is (GadgetDraw
-- HandFrame: no offset for Spike; stock models: the GUESS hand offsets).
local MODELS = {flyer = "models/spikegmod/flyer.mdl", flyer_blur = "models/spikegmod/flyer_blur.mdl"}
hook.Add("PostPlayerDraw", "spikegmod_flyer_draw", function(ply)
  if not holding(ply) or not F() then return end
  if SpikeGmod.GadgetDraw and SpikeGmod.GadgetDraw.HideGadget and SpikeGmod.GadgetDraw.HideGadget(ply) then return end   -- [helper/sounds2] Water Net in water
  local D = SpikeGmod.GadgetDraw
  local pos, ang = D.HandFrame(ply, SpikeGmod.IsSpike(ply))
  if not pos then return end
  local path = MODELS[F().model(coreAnim(ply))]
  if not file.Exists(path, "GAME") then path = MODELS.flyer end
  local p = D.Prop(path)
  if not p then return end
  D.Later(function()                              -- additive blades / blur disc: translucent pass (gadget_draw M.Later)
    p:SetPos(pos); p:SetAngles(ang); p:SetupBones(); p:DrawModel()
  end)
end)

-- ------------------------------------------------------------------------------------------------ sounds
-- Loops 29 (spin) and 30 (flying), 2-D for their owner (vanilla 0x800878E0); other players' flyers: the same 3-D fade
-- as their other Spike sounds (CHOICE, as the radar and hoop). Stepped once per 30 Hz logic tick (core/flyer.lua audio).
local snd = setmetatable({}, {__mode = "k"})
-- [helper/sounds2] loops through SoundEvents.LoopStart (the PlayFile backend every heard sound uses); was CreateSound,
-- never heard in game (user 2026-12-10: Sky Flyer silent). Owner: 2-D; others: the 3-D fade (SoundEvents mixes).
local function E() return SpikeGmod.SoundEvents end

local cvSound
local function apply(ply, st, out)
  for _, k in ipairs(out.stop) do if st[k] then st[k]:Stop(); st[k] = nil end end
  for _, k in ipairs(out.start) do
    local h = IsValid(ply) and E() and E().LoopStart and E().LoopStart(k, {ent = ply, self2d = ply == LocalPlayer()})
    if h then st[k] = h end
  end
end

local lastTick = -1
hook.Add("Think", "spikegmod_flyer_sounds", function()
  if not F() then return end
  local tick = math.floor(CurTime() * 30)
  if tick == lastTick then return end
  lastTick = tick
  if cvSound == nil and GetConVar then cvSound = GetConVar("spike_sound") or false end
  local mute = cvSound and not cvSound:GetBool()
  for _, ply in ipairs(player.GetAll()) do
    local on = holding(ply) and ply:Alive() and not mute
      and not (SpikeGmod.WaterNet and SpikeGmod.WaterNet.Swimming(ply))   -- [helper/sounds2] no gadget tick in water
    local st = snd[ply]
    if on then
      if not st then st = {audio = {}}; snd[ply] = st end
      apply(ply, st, F().audio(st.audio, coreAnim(ply)))
      for _, k in ipairs({F().SOUND_SPIN, F().SOUND_FLY}) do
        if st[k] then st[k]:Update() end
      end
    elseif st then
      apply(ply, st, F().audioStop(st.audio))
      snd[ply] = nil
    end
  end
end)
