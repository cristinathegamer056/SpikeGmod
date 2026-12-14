-- [helper/capture] The capture (vanilla game mode 8, docs/capture.md), shared. The rules live in core/capture.lua.
-- When a Spike player's net catches a monkey:
--   * the catching player is frozen for 38 ticks (vanilla freezes Spike: mode 8 does not run his update). USER
--     DECISION (2026-12-14): nothing else pauses; every other player, monkey and timer plays on.
--     Frozen = no input, no movement (held where he is, his velocity kept for after), no gadget tick (paused, not
--     reset: the swing goes on where it was), his anim held on its frame (player.lua).
--   * the caught monkey's copy struggles in his net (effects/spikegmod_catch.lua) and the net hugs it
--     (gadget_draw.lua), drawn by every client.
--   * his own view (only his) circles him: the scripted capture camera (camera.lua), unless spike_capture_cam is 0.
-- Networked: NW float SpikeCaptureStart (CurTime() of the catch, 0 = none), NW int SpikeCaptureDir (0 = mode 2
-- "monkey_get_r", 1 = mode 3 "monkey_get_l"), NW bool SpikeCaptureWater (a Water Net catch: the copy stays where
-- the monkey was, CHOICE: the vanilla water placement is not ported).
local Core = SpikeGmod.CaptureCore or include("spikegmod/core/capture.lua")
local M = {Core = Core}

M.NW = "SpikeCaptureStart"
M.NW_DIR = "SpikeCaptureDir"
M.NW_WATER = "SpikeCaptureWater"
M.NW_HOLD = "SpikeCaptureHold"      -- [s12] NW bool: this capture leads into a victory (victory.lua's deferred Play)
M.HOLD_WAIT = 1                     -- [s12] s after the 38 ticks a marked capture waits for its victory (CHOICE)
M.EFFECT_FLAG_CATCHER = 2           -- effects/spikegmod_catch.lua: data:GetStart().x = the catcher's entity index

local function t0(ply) return IsValid(ply) and ply:GetNWFloat(M.NW, 0) or 0 end
M.Start0 = t0
function M.Tick(ply, now) return Core.tick(t0(ply), now or CurTime()) end
function M.Locked(ply, now) return IsValid(ply) and Core.locked(t0(ply), now or CurTime()) end
-- [s12] Frozen = Locked, or a capture marked for a victory after its 38 ticks: until the victory starts (at most
-- HOLD_WAIT s), then until its pose (victory tick ANIM_AT, from where the victory holds him). Vanilla: after the last
-- catch mode 8 runs on to the pose (docs/victory.md); user: Spike stood up in between. For the move, the input, the
-- anim's held frame and L1 / L2; Locked alone (38 ticks) keeps the net hug and the capture camera.
function M.Frozen(ply, now)
  now = now or CurTime()
  if M.Locked(ply, now) then return true end
  if not (IsValid(ply) and ply:GetNWBool(M.NW_HOLD, false)) then return false end
  local start = t0(ply)
  if start <= 0 then return false end
  local endT = start + Core.TICKS * Core.TICK
  local V = SpikeGmod.Victory
  local vs = V and V.Start0 and V.Start0(ply) or 0
  if vs >= endT - 0.25 then
    local k = V.Tick(ply, now)
    return k ~= nil and V.Core ~= nil and k < V.Core.ANIM_AT
  end
  return now < endT + M.HOLD_WAIT
end
function M.Dir(ply) return Core.dirOf(IsValid(ply) and ply:GetNWInt(M.NW_DIR, 0) or 0) end
function M.Water(ply) return IsValid(ply) and ply:GetNWBool(M.NW_WATER, false) end

-- movement.lua Move (both realms) while locked: held where he stands (each realm takes the spot and the velocity on
-- its first locked move), no input; the move is done here (Move returns true). The vanilla movement state is left as
-- it was (vanilla: Spike's update does not run), so he goes on as before after the 38 ticks.
local STRIP = 0
for _, b in ipairs({"IN_FORWARD", "IN_BACK", "IN_MOVELEFT", "IN_MOVERIGHT", "IN_JUMP", "IN_DUCK", "IN_ATTACK",
                    "IN_ATTACK2", "IN_RELOAD", "IN_SPEED", "IN_WALK", "IN_USE"}) do
  if _G[b] then STRIP = bit.bor(STRIP, _G[b]) end
end
function M.HoldMove(ply, mv)
  local start = t0(ply)
  if ply.SpikeCaptureBaseT0 ~= start then
    ply.SpikeCaptureBaseT0 = start
    ply.SpikeCaptureBase = mv:GetOrigin()
    ply.SpikeCaptureVel = mv:GetVelocity()
  end
  mv:SetOrigin(ply.SpikeCaptureBase)
  mv:SetVelocity(ply.SpikeCaptureVel or Vector(0, 0, 0))   -- kept for after (CHOICE: vanilla resumes as it was)
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(STRIP)))
  ply.SpikeMoveWant = nil
  return true
end

if SERVER then
  -- EXE 0x8004BC9C: the direction is bit 8 of the game's LCG (u16 0x800AE8F0, x = x * 5 + 1) on the catch tick. The
  -- LCG runs for everything else in vanilla too, so its value there is as good as random: one server-wide LCG here,
  -- seeded at random (GUESS-equivalent).
  M.lcg = math.random(0, 65535)
  function M.NextDir()
    M.lcg = (M.lcg * 5 + 1) % 65536
    return math.floor(M.lcg / 256) % 2
  end

  -- Start the capture for ply. Returns true if it started (false: not a Spike player, dead, or a capture already
  -- running: a second monkey in the same swing gets the effect at its spot only, CHOICE).
  function M.Start(ply, water)
    if not (IsValid(ply) and ply:IsPlayer() and ply:Alive()) then return false end
    if not (SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply)) then return false end
    if M.Locked(ply) then return false end
    local now = CurTime()
    ply:SetNWInt(M.NW_DIR, M.NextDir())
    ply:SetNWBool(M.NW_WATER, water == true)
    ply:SetNWBool(M.NW_HOLD, false)
    ply:SetNWFloat(M.NW, now)
    -- the swing's own clock (SpikeSwingStart, read by the client's anim pick) skips the frozen ticks
    if ply:GetNWString("SpikeSwingKind", "") ~= "" then
      ply:SetNWFloat("SpikeSwingStart", ply:GetNWFloat("SpikeSwingStart", now) + Core.TICKS * Core.TICK)
    end
    return true
  end

  function M.Clear(ply)
    if IsValid(ply) and ply:GetNWFloat(M.NW, 0) ~= 0 then ply:SetNWFloat(M.NW, 0) end
  end
  hook.Add("PlayerSpawn", "spikegmod_capture", function(ply) M.Clear(ply) end)
  hook.Add("PlayerDeath", "spikegmod_capture", function(ply) M.Clear(ply) end)
end

return M
