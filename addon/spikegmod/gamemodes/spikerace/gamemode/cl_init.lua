-- Spike Race client (docs/RACE.md): receives the server's state and draws it. Decides nothing.
include("shared.lua")
SR.CD = include("spikegmod/gm/countdown_cl.lua").new(SR.Count)
include("cl_hud.lua")
include("cl_menu.lua")
include("cl_world.lua")

SR.CL = SR.CL or {s = "lobby", set = SR.Race.DEFAULTS, rs = SR.Race.DEFAULTS, names = {}, nav = true, msg = ""}
SR.Live = SR.Live or {n = 0, o = {}}

local function readJSON()
  local n = net.ReadUInt(32)
  local js = util.Decompress(net.ReadData(n) or "")
  local t = js and util.JSONToTable(js)
  return type(t) == "table" and t or nil
end

-- Music (user 2026-12-10): the race plays the Jake race theme unless the player picked a track (or Off) on purpose.
-- The music player (helper/music: spikegmod/music.lua) decides what "on purpose" means; this only asks it.
-- Interface (docs/music.md): SpikeGmod.Music.PlayDefault(key) plays only while the player made no explicit choice
-- (spike_music_chosen 0; any pick, Off included, wins); SpikeGmod.Music.ClearDefault() goes back to his setting.
-- Track key "jake_race" = DAT 27's song (EXE 0x8005C898, both Jake races). A no-op without the music player.
SR.MUSIC_TRACK = "jake_race"
function SR.Music(action)
  local Mu = SpikeGmod and SpikeGmod.Music
  if action == "play" and Mu and Mu.PlayDefault then Mu.PlayDefault(SR.MUSIC_TRACK) return true end
  if action == "stop" and Mu and Mu.ClearDefault then Mu.ClearDefault() return true end
  return false
end

local lastState
net.Receive("sr_state", function()
  local t = readJSON()
  if not t then return end
  SR.CL = t
  if t.s ~= lastState then
    if t.s == "racing" then SR.RacingSince = RealTime() end
    SR.Music(SR.Race.music_action(lastState, t.s))
    lastState = t.s
  end
  if SR.MenuRefresh then SR.MenuRefresh() end
end)

-- Live positions: o = list of {id, gates passed, distance to the next gate (-1 = none), finish time (-1), out (1/0)}
net.Receive("sr_live", function()
  local t = readJSON()
  if t then SR.Live = t end
end)

-- A ring boost for us: the sound and the screen effect (cl_world.lua).
net.Receive("sr_boost", function()
  local i = net.ReadUInt(8)
  SR.BoostAt = CurTime()
  if SR.OnBoost then SR.OnBoost(i) end
end)

-- The 3-2-1 (vanilla Time Attack start countdown, shared spikegmod/gm/countdown_cl.lua).
hook.Add("Think", "spikerace_countdown_sounds", function()
  local cl = SR.CL
  SR.CD:sounds(cl.s, tostring(cl.n) .. ":" .. tostring(cl.te), cl.te, CurTime(), "racing")
end)

net.Receive("sr_menu", function() SR.OpenMenu() end)
concommand.Add("sr_menu", function() SR.OpenMenu() end, nil, "Spike Race: open the race menu.")

-- The host sees the race menu once when he arrives in the lobby.
hook.Add("InitPostEntity", "spikerace_menu_first", function()
  timer.Simple(3, function()
    local lp = LocalPlayer()
    if IsValid(lp) and SR.IsHost(lp) and SR.CL.s == "lobby" then SR.OpenMenu() end
  end)
end)

-- The addon's sandbox monkey row is about monkeys: not shown in a race.
local BaseClass = baseclass.Get("gamemode_sandbox")
function GM:Initialize()
  if BaseClass.Initialize then BaseClass.Initialize(self) end
  timer.Simple(0, function() hook.Remove("HUDPaint", "spikegmod_hud") end)
end
