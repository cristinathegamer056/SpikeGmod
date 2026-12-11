-- Shared (server + client) definitions for Spike for Garry's Mod.
SpikeGmod = SpikeGmod or {}

SpikeGmod.MODELS = {
  spike       = "models/spikegmod/spike.mdl",
  monkey      = "models/spikegmod/monkey.mdl",
  monkey_snow = "models/spikegmod/monkey_snow.mdl",
  monkey_suit = "models/spikegmod/monkey_suit.mdl",
  club        = "models/spikegmod/club.mdl",
  net         = "models/spikegmod/net.mdl",
  slingback   = "models/spikegmod/slingback.mdl",
  radar       = "models/spikegmod/radar.mdl",
  hoop        = "models/spikegmod/hoop.mdl",        -- helper/hoop
  flyer       = "models/spikegmod/flyer.mdl",       -- helper/flyer
  punch       = "models/spikegmod/punch.mdl",       -- helper/punch
  jake        = "models/spikegmod/jake.mdl",        -- helper/jake (optional content: NOT in ORDER below)
}

-- Playable characters (helper/jake, docs/jake.md; user 2026-12-10). Jake is NOT VANILLA (not playable in the
-- original): same controls, physics, camera, gadgets, sounds (Spike's voice, user) and shadows as Spike. His model is
-- Spike's rig + 2 hair bones with Spike's bone names and sequence names, so everything that asks "is a Spike-type
-- character" (SpikeGmod.IsSpike) treats both alike. model path (lower case) -> character key.
SpikeGmod.CHARACTERS = {
  [SpikeGmod.MODELS.spike] = "spike",
  [SpikeGmod.MODELS.jake] = "jake",
}
-- Player-model names in the GMod model picker, in this order (key, display name).
SpikeGmod.CHARACTER_NAMES = {{"spike", "Spike (Ape Escape)"}, {"jake", "Jake (Ape Escape)"}}
-- "spike" / "jake" for one of our player models, else nil (any path string).
function SpikeGmod.CharacterOfModel(path)
  return SpikeGmod.CHARACTERS[string.lower(path or "")]
end

-- Fixed order so `missing` is deterministic.
local ORDER = {"spike", "monkey", "monkey_snow", "monkey_suit", "club", "net", "slingback", "radar", "hoop", "flyer", "punch"}

-- isValidModel: function(path) -> bool (GMod: util.IsValidModel). Returns ok, missing-keys.
function SpikeGmod.HasContent(isValidModel)
  local missing = {}
  for _, key in ipairs(ORDER) do
    if not isValidModel(SpikeGmod.MODELS[key]) then missing[#missing + 1] = key end
  end
  return #missing == 0, missing
end

-- Plain chat text for a player when the build is missing.
function SpikeGmod.MissingMessage(missing)
  return "Spike for GMod: the models are not installed (missing: " .. table.concat(missing, ", ")
    .. "). Build the add-on from your own Ape Escape disc first; see the README."
end

function SpikeGmod.Log(msg)
  print("spikegmod: " .. tostring(msg))
end

-- PvP toggle for the club and net (created in shared so both realms see it).
if CreateConVar then CreateConVar("spike_pvp", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}, "Let the Stun Club and Monkey Net affect other players (1) or only monkeys (0).") end
-- Vanilla gadget controls for Spike players (right-stick gestures / mouse flick, docs/input.md). 0 = the old
-- attack-button swing for everyone (the fallback non-Spike players always use).
if CreateConVar then CreateConVar("spike_gesture", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}, "Spike uses his gadgets the Ape Escape way: right stick or mouse flick (1), or the attack button (0).") end
function SpikeGmod.GestureOn()
  local c = GetConVar and GetConVar("spike_gesture")
  return c == nil or c:GetBool()
end
-- Does this player swing through the gesture system (not the attack button)?
function SpikeGmod.UsesGestures(ply) return SpikeGmod.GestureOn() and SpikeGmod.IsSpike(ply) end
-- Burst fleeing (monkeys run, stop to look back, run again). On by default (user, s2); 0 = steady flee.
if CreateConVar then CreateConVar("spike_monkey_burst", "0", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}, "Pipo Monkeys flee as in Ape Escape (0, default, vanilla) or in bursts that stop to look back (1, NOT vanilla, GUESS timings).") end
