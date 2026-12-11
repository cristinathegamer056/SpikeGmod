-- Monkey Hunt (Ape Escape): a separate gamemode shipped inside the Spike addon. NOT VANILLA (user 2026-12-10; vanilla
-- has no such mode, its Time Attack is different: docs/MONKEYHUNT.md).
-- Derived from sandbox (CHOICE, docs/MONKEYHUNT.md "Why sandbox"): keeps the context menu's Player Model picker
-- (Spike / Jake), the Q menu (gadgets, slingback ammo) and the physgun in the lobby; the round blocks spawning,
-- noclip and tools on the hunt monkeys.
-- The Spike addon's own files (lua/autorun/spikegmod_init.lua: models, gadgets, monkeys, catch) load as in sandbox;
-- this gamemode only reads SpikeGmod.* at run time (never at file load), so load order does not matter.
DeriveGamemode("sandbox")

GM.Name = "Monkey Hunt (Ape Escape)"
GM.Author = "cristinathegamer056"
GM.Email = ""
GM.Website = ""
GM.TeamBased = false   -- teams only in the "teams" scoring mode (set per round)

MH = MH or {}
MH.Round = include("core/mh_round.lua")
MH.Place = include("core/mh_place.lua")
MH.Count = include("core/mh_count.lua")   -- [helper/mhsound] countdown sounds (vanilla Time Attack)
local R = MH.Round

-- Teams: used only in the "teams" scoring mode; other modes leave everyone unassigned.
function GM:CreateTeams()
  team.SetUp(R.TEAM_A, "Blue", Color(70, 130, 255), true)
  team.SetUp(R.TEAM_B, "Red", Color(255, 80, 70), true)
end
function MH.TeamName(t) return t == R.TEAM_A and "Blue" or t == R.TEAM_B and "Red" or "-" end
function MH.TeamColor(t)
  return t == R.TEAM_A and Color(70, 130, 255) or t == R.TEAM_B and Color(255, 80, 70) or Color(255, 255, 255)
end

-- Settings (user: server-side, archived, host only). FCVAR_REPLICATED: clients read them (the read-only view) and
-- can never set them ("Can't change replicated ConVar"); the host's menu writes them through the mh_settings net
-- message, checked on the server (gamemode/init.lua), like spike_monkey_speed's host-only rule.
local FL = {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}
CreateConVar("mh_time", tostring(R.DEFAULTS.time), FL, "Monkey Hunt: round time in seconds (30-3600, 0 = no time limit). Host only.")
CreateConVar("mh_count", tostring(R.DEFAULTS.count), FL, "Monkey Hunt: monkeys per round (1-100). Host only.")
CreateConVar("mh_types", R.format_types(R.DEFAULTS.types), FL,
  "Monkey Hunt: monkey classes when mh_random is 0, comma list (spike_monkey,spike_monkey_snow,...). Host only.")
CreateConVar("mh_random", R.DEFAULTS.random and "1" or "0", FL, "Monkey Hunt: 1 = a random mix of every monkey type. Host only.")
CreateConVar("mh_mode", R.DEFAULTS.mode, FL, "Monkey Hunt: ffa / teams / coop. Host only.")
CreateConVar("mh_dispensers", tostring(R.DEFAULTS.dispensers), FL,   -- [helper/dispenser]
  "Monkey Hunt: cookie dispensers placed at random each round (0-100, 0 = none). Host only.")

-- The settings as the ConVars hold them now (sanitized).
function MH.ConVarSettings()
  return R.sanitize({time = GetConVar("mh_time"):GetInt(), count = GetConVar("mh_count"):GetInt(),
                     types = GetConVar("mh_types"):GetString(), random = GetConVar("mh_random"):GetBool(),
                     mode = GetConVar("mh_mode"):GetString(), dispensers = GetConVar("mh_dispensers"):GetInt()})
end

-- Stable per-connection id for scores (bots included): "u<UserID>".
function MH.PlayerId(ply) return "u" .. ply:UserID() end

-- Host rule (shared so the client can grey out the menu; the server decides).
function MH.IsHost(ply)
  if not IsValid(ply) then return SERVER end   -- the server console
  return R.is_host({bot = ply:IsBot(), superadmin = ply:IsSuperAdmin(),
                    listen_host = ply.IsListenServerHost ~= nil and ply:IsListenServerHost()})
end

-- Is this entity a monkey of the running hunt? (server sets ent.MonkeyHunt = round number)
function MH.IsHuntMonkey(ent) return IsValid(ent) and ent.MonkeyHunt ~= nil end
