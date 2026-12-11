-- Pad vibration at the vanilla moments (both realms). Pure logic and the vanilla table: core/rumble.lua.
-- The pad side is the optional spikepad binary module (docs/input.md): without it (or with another input source in
-- use) nothing vibrates and nothing errors. Loaded by autorun/spikegmod_rumble.lua, after spikegmod_init.lua.
--
-- Server: detects the events it owns and sends them to the player concerned (net "spikegmod_rumble"):
--   hurt / fall_damage  any damage a Spike player takes (PostEntityTakeDamage; DMG_FALL -> fall_damage)
--   club_contact        a monkey stunned by a club: sent to the nearest Spike player swinging the club (GUESS pick)
-- Client: detects landings of the local Spike player itself (same rule as the landing sound) and drives the motors.
local R = include("spikegmod/core/rumble.lua")
local M = {Core = R}
M.NET = "spikegmod_rumble"
M.IDS = {"hurt", "fall_damage", "hazard", "land", "club_contact", "sling_fire", "radar_signal",
         "hoop_charge",   -- net ids (index); helper/hoop appended
         "flyer_takeoff", "flyer_lift", "flyer_glide",   -- helper/flyer appended (4-bit id: 15 at most)
         "punch_hit",     -- helper/punch appended (id 12)
         "waternet_shot"} -- [helper/sounds2] appended (id 13)
M.CLUB_CONTACT_RANGE = 200   -- GUESS: GMod units from the stunned monkey to the swinging player

local function isSpike(ply)
  return SpikeGmod ~= nil and SpikeGmod.IsSpike ~= nil and SpikeGmod.IsSpike(ply)
end

if SERVER then
  util.AddNetworkString(M.NET)
  local idOf = {}
  for i, n in ipairs(M.IDS) do idOf[n] = i end

  -- value: the strength of a variable event (radar_signal), 0 = the table's value.
  function M.Send(ply, name, value)
    if not IsValid(ply) or not idOf[name] then return end
    net.Start(M.NET)
    net.WriteUInt(idOf[name], 4)
    net.WriteUInt(math.max(0, math.min(255, math.floor(value or 0))), 8)
    net.Send(ply)
  end

  hook.Add("PostEntityTakeDamage", "spikegmod_rumble", function(ent, dmg, took)
    if not took or not IsValid(ent) or not ent:IsPlayer() or not isSpike(ent) then return end
    M.Send(ent, dmg:IsFallDamage() and "fall_damage" or "hurt")
  end)

  -- input_sv.lua fires it after a slingback shot left (vanilla: every shot of the spawner)
  hook.Add("SpikeSlingFired", "spikegmod_rumble", function(ply)
    if IsValid(ply) and isSpike(ply) then M.Send(ply, "sling_fire") end
  end)

  -- input_sv.lua fires it on every radar tick that re-pitches the signal sound (vanilla SetRumble(1, 40 + 4 n, 2))
  hook.Add("SpikeRadarSignal", "spikegmod_rumble", function(ply, value)
    if IsValid(ply) and isSpike(ply) then M.Send(ply, "radar_signal", value) end
  end)

  -- helper/hoop: input_sv.lua fires it on every charged hoop tick (vanilla SetRumble(1, min(256 c / 320, 120), 2))
  hook.Add("SpikeHoopCharge", "spikegmod_rumble", function(ply, value)
    if IsValid(ply) and isSpike(ply) then M.Send(ply, "hoop_charge", value) end
  end)

  -- helper/flyer: movement.lua fires it with the last SetRumble of the Sky Flyer's actions 6 / 7 in a command
  hook.Add("SpikeFlyerRumble", "spikegmod_rumble", function(ply, name)
    if IsValid(ply) and isSpike(ply) and R.EVENTS[name] then M.Send(ply, name) end
  end)

  -- helper/punch: input_sv.lua fires it when the glove body touched a hit object (vanilla SetRumble(1, 200, 4))
  hook.Add("SpikePunchHit", "spikegmod_rumble", function(ply)
    if IsValid(ply) and isSpike(ply) then M.Send(ply, "punch_hit") end
  end)

  -- [helper/sounds2] spikegmod/waternet.lua fires it when the Water Net leaves (vanilla SetRumble(1, 255, 6))
  hook.Add("SpikeWaterNetShot", "spikegmod_rumble", function(ply)
    if IsValid(ply) and isSpike(ply) then M.Send(ply, "waternet_shot") end
  end)

  hook.Add("SpikeMonkeyStunned", "spikegmod_rumble", function(mon)
    if not IsValid(mon) then return end
    local best, bestD = nil, M.CLUB_CONTACT_RANGE * M.CLUB_CONTACT_RANGE
    for _, ply in ipairs(player.GetAll()) do
      if ply:Alive() and isSpike(ply) and ply:GetNWString("SpikeSwingKind", "") == "club" then
        local d = ply:GetPos():DistToSqr(mon:GetPos())
        if d <= bestD then best, bestD = ply, d end
      end
    end
    if best then M.Send(best, "club_contact") end
  end)
  return M
end

-- ============================================================================================ client
local cv = CreateClientConVar("spike_rumble", "1", true, false,
  "Pad vibration at the vanilla moments (needs the spikepad module and a DualSense / DualShock 4). 0 = off.")
M.LAND_MIN_AIR = 0.1   -- GUESS, the landing sound's rule (spikegmod/sound_events.lua LAND_MIN_AIR)

local st = R.new()
local sentL, sentR, sentSrc = 0, 0, nil
local land = {onGround = true, airSince = nil}

function M.Fire(name, value)
  if not cv:GetBool() then return false end
  return R.fire(st, name, RealTime(), value)
end

-- The spikepad source, only while it is the input source in use (a pad lying idle while the mouse plays stays still).
local function moduleSource()
  local I, Src = SpikeGmod and SpikeGmod.Input, SpikeGmod and SpikeGmod.InputSrc
  local reg = I and I.Sources
  if not reg or not Src or reg.current ~= "module" then return nil end
  local s = Src.get(reg, "module")
  return s and s.rumble and s or nil
end

net.Receive(M.NET, function()
  local name = M.IDS[net.ReadUInt(4)]
  local value = net.ReadUInt(8)
  if name then M.Fire(name, value > 0 and value or nil) end
end)

local function landThink(ply, now)
  local onGround = ply:OnGround()
  if not onGround and land.onGround then land.airSince = now end
  if onGround and not land.onGround and land.airSince and now - land.airSince >= M.LAND_MIN_AIR
     and ply:GetMoveType() ~= MOVETYPE_NOCLIP and ply:WaterLevel() < 2 then
    M.Fire("land")
  end
  land.onGround = onGround
end

hook.Add("Think", "spikegmod_rumble", function()
  local now = RealTime()
  local ply = LocalPlayer()
  if IsValid(ply) and ply:Alive() and isSpike(ply) then landThink(ply, now) else land.onGround, land.airSince = true, nil end
  local src = cv:GetBool() and moduleSource() or nil
  if src ~= sentSrc then
    -- the source switched (or rumble was turned off): stop the pad that was rumbling
    if sentSrc and (sentL > 0 or sentR > 0) then sentSrc.rumble(0, 0, 0) end
    sentL, sentR, sentSrc = 0, 0, src
  end
  if not src then return end
  local l, r, secs = R.output(st, now)
  if l == sentL and r == sentR then return end
  src.rumble(l, r, (l > 0 or r > 0) and secs or 0)
  sentL, sentR = l, r
end)

function M.Debug() return {left = sentL, right = sentR, source = sentSrc and sentSrc.name or nil} end

return M
