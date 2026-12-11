-- Spike Race (Ape Escape): a separate gamemode shipped inside the Spike addon (user 2026-12-10, docs/RACE.md).
-- Modelled on vanilla Ape Escape's race against Jake; the random course on any map, many racers and the menu are
-- NOT VANILLA. Derived from sandbox like Monkey Hunt (CHOICE): the Player Model picker (Spike / Jake), the Q menu and
-- building in the lobby; a race blocks spawning, noclip, tools and non-race weapons.
-- The Spike addon's own files (lua/autorun/spikegmod_init.lua) load as in sandbox; this gamemode only reads
-- SpikeGmod.* at run time. Shared code with Monkey Hunt: lua/spikegmod/gm/ (countdown, placement, spots).
DeriveGamemode("sandbox")

GM.Name = "Spike Race (Ape Escape)"
GM.Author = "cristinathegamer056"
GM.Email = ""
GM.Website = ""
GM.TeamBased = false

SR = SR or {}
SR.Race = include("core/sr_race.lua")
SR.Course = include("core/sr_course.lua")
SR.Arrow = include("core/sr_arrow.lua")         -- the 3D arrow to the next gate (cl_world.lua draws it)
SR.Boost = include("spikegmod/gm/boost.lua")       -- the vanilla speed-ring boost (shared, movement reads it)
SR.Count = include("spikegmod/gm/countdown.lua")   -- the vanilla 3-2-1 (shared with Monkey Hunt)
local R = SR.Race

-- Settings (server-side, archived, host only; replicated so everyone's menu shows them read-only). The host's menu
-- writes them through the sr_settings net message, checked on the server (init.lua).
local FL = {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}
local D = R.DEFAULTS
CreateConVar("sr_checkpoints", tostring(D.checkpoints), FL, "Spike Race: checkpoints before the finish (1-20). Host only.")
CreateConVar("sr_length", tostring(D.length), FL, "Spike Race: course length in units along the path (1500-40000). Host only.")
CreateConVar("sr_rings", D.rings and "1" or "0", FL, "Spike Race: 1 = speed rings on the course. Host only.")
CreateConVar("sr_ring_count", tostring(D.ring_count), FL, "Spike Race: speed rings per race (0-60). Host only.")
CreateConVar("sr_gadgets", D.gadgets, FL, "Spike Race: gadget rule all / move / none. Host only.")

function SR.ConVarSettings()
  return R.sanitize({checkpoints = GetConVar("sr_checkpoints"):GetInt(), length = GetConVar("sr_length"):GetInt(),
                     rings = GetConVar("sr_rings"):GetBool(), ring_count = GetConVar("sr_ring_count"):GetInt(),
                     gadgets = GetConVar("sr_gadgets"):GetString()})
end

-- Stable per-connection id (bots included): "u<UserID>".
function SR.PlayerId(ply) return "u" .. ply:UserID() end

-- Host rule (shared so the client can grey out the menu; the server decides).
function SR.IsHost(ply)
  if not IsValid(ply) then return SERVER end   -- the server console
  return R.is_host({bot = ply:IsBot(), superadmin = ply:IsSuperAdmin(),
                    listen_host = ply.IsListenServerHost ~= nil and ply:IsListenServerHost()})
end

-- Gate / ring sizes (GMod units), shared by the server's tests and the client's drawing.
SR.GATE_R = 128      -- CHOICE: checkpoint radius (a wide ring standing on the ground, run through anywhere inside)
SR.GATE_H = 256      -- CHOICE: checkpoint height (a jump through it still counts)
