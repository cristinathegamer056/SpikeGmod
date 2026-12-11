AddCSLuaFile()

-- Ape Escape's RC Car (gadget index 7; docs/rccar.md). Spike holds the remote; press the gadget's button again (its
-- slot key / face button) or R3 (keyboard: reload) to put the car down in front of him; the right stick (or the mouse
-- with the hold key) drives it while he holds the remote, the left stick still moves Spike. A fast car stuns monkeys
-- (and hurts GMod NPCs, pushes props); an enemy attack blows it up; water and pits take it away. Put the remote away
-- and the car parks where it is. Rules: core/rccar.lua; the car: entities/spike_rccar_car.lua; the stick and the put
-- down: spikegmod/input_sv.lua. Models: entry 8 block 0 items 7 (the remote, hand frame) and 11 (the car)
-- (builder/gadgetmodels.py RCCAR).
SWEP.PrintName = "RC Car"
SWEP.Author = "Spike for GMod"
SWEP.Instructions = "Press its button again (or reload) to put the car down; drive it with the right stick (or the mouse with the hold key)."
SWEP.Category = "Ape Escape"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 1
SWEP.SlotPos = 8          -- vanilla menu order: ..., punch 5, flyer 6, RC car 7 (gadgets study: index 7)
SWEP.ViewModel = "models/spikegmod/rccar.mdl"   -- never drawn (third person, as the club)
SWEP.WorldModel = "models/spikegmod/rccar.mdl"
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
-- the remote in the hand: spikegmod/gadget_draw.lua (GADGETS spike_rccar, item 7 with the hand matrix as is,
-- EXE 0x80099C44); dropped: where it lies
function SWEP:DrawWorldModel() SpikeGmod.GadgetDraw.WorldModel(self, "rccar") end
function SWEP:PrimaryAttack() end      -- vanilla: no attack button (the gadget button again puts the car down)
function SWEP:SecondaryAttack() end

if SERVER then return end

-- ================================================================================================ client: camera
-- The RC car camera (EXE 0x8004A978 / 0x8004AA58; core/rccar.lua camRate / camFace): spikegmod/camera.lua calls
-- SpikeGmod.RCCarCam(ply, inp, rig) every follow tick (not in look mode) and SpikeGmod.RCCarCamL1() on L1.
local cam = {flag = true}
function SpikeGmod.RCCarCamL1() cam.flag = false end          -- EXE 0x8004871C: L1 clears +0x81

local function holding(ply)
  local w = IsValid(ply) and ply:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_rccar"
end

-- User decision 2026-12-10: in vanilla the camera does not keep turning toward the car while Spike walks away, so
-- the car camera (helper/rccar's reading of 0x8004AA58) is off unless spike_rccar_cam 1 (client, for comparison).
local cvCam = CLIENT and CreateClientConVar("spike_rccar_cam", "0", true, false,
  "RC Car camera turning toward the car (helper/rccar's EXE reading): 0 = off (default, user: not vanilla), 1 = on.")
function SpikeGmod.RCCarCam(ply, inp, rig)
  local RC, Cam = SpikeGmod.RCCar, SpikeGmod.Camera
  if not RC or not Cam or not rig then return end
  if cvCam and not cvCam:GetBool() then return end
  if rig ~= cam.rig then cam.rig = rig; cam.flag = true end   -- the rig's init sets +0x81 (EXE 0x8004943C)
  local car = ply:GetNWEntity("SpikeRCCar")
  if not IsValid(car) then cam.car = nil return end
  if car ~= cam.car then cam.car = car; cam.flag = true end   -- a new car sets it (EXE 0x8004AA24)
  if not holding(ply) then return end
  local m = SpikeGmod.Input and SpikeGmod.Input.RightM and SpikeGmod.Input.RightM() or 0
  local cp = car:GetPos()
  local C, P = Cam.toPsx(cp.x, cp.y, cp.z), inp.pos
  local dx, dz = C.x - P.x, C.z - P.z
  -- the car's lead point (car + 4 v) in front of the camera: RotTransPers' depth (view z / 4)
  local v = car.GetPsxVel and car:GetPsxVel() or Vector()
  local lx, ly, lz = C.x + 4 * v.x, C.y + 4 * v.z, C.z + 4 * v.y
  local e, t = rig.eye, rig.tgt
  local fx, fy, fz = t.x - e.x, t.y - e.y, t.z - e.z
  local fl = math.sqrt(fx * fx + fy * fy + fz * fz)
  local depth = 1
  if fl > 0 then depth = ((lx - e.x) * fx + (ly - e.y) * fy + (lz - e.z) * fz) / fl / 4 end
  local a, set = RC.camRate(math.sqrt(dx * dx + dz * dz), depth, m)
  if set then cam.flag = true end
  inp.rcA = a
  if cam.flag then
    local f = RC.camFace(C, P)
    if f then inp.face = {x = f.x, z = f.z} end
  end
end

-- Read-only view for tests (test bridge, realm cl).
function SpikeGmod.RCCarCamDebug() return {flag = cam.flag, car = IsValid(cam.car) and cam.car:EntIndex() or nil} end
