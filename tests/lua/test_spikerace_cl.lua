-- [helper/race] Spike Race client glue (gamemodes/spikerace/gamemode/cl_init.lua) on stubs: the Jake race theme by
-- default through the music player's interface (SpikeGmod.Music.PlayDefault / ClearDefault; a no-op without it) and the
-- shared countdown sounds (spikegmod/gm/countdown_cl.lua).
local GM_DIR = "addon/spikegmod/gamemodes/spikerace/gamemode/"
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function loadClient(music)
  local env = setmetatable({}, {__index = _G})
  local nets, hooks, calls, played = {}, {}, {}, {}
  local function run(path)
    local chunk = assert(loadfile(path))
    setfenv(chunk, env)
    return chunk()
  end
  env.include = function(f)
    if f:find("^spikegmod/") then return run("addon/spikegmod/lua/" .. f) end
    if f:find("^cl_") then return nil end                -- hud / menu / world: drawing only
    return run(GM_DIR .. f)
  end
  env.DeriveGamemode = function() end
  env.GM = {}
  env.SERVER, env.CLIENT = false, true
  env.FCVAR_ARCHIVE, env.FCVAR_REPLICATED, env.FCVAR_NOTIFY = 1, 2, 4
  env.CreateConVar = function() end
  env.IsValid = function(e) return e ~= nil end
  env.baseclass = {Get = function() return {} end}
  env.net = {Receive = function(n, f) nets[n] = f end, ReadUInt = function() return 0 end,
             ReadData = function() return "" end}
  env.util = {Decompress = function() return "x" end, JSONToTable = function() return env.NEXT end}
  env.concommand = {Add = function() end}
  env.hook = {Add = function(_, id, fn) hooks[id] = fn end}
  env.timer = {Simple = function() end}
  env.CurTime = function() return env.NOW or 0 end
  env.RealTime = function() return 0 end
  env.SpikeGmod = {SoundEvents = {Play = function(n) played[#played + 1] = n end}}
  if music then
    env.SpikeGmod.Music = {PlayDefault = function(k) calls[#calls + 1] = "play:" .. k end,
                           ClearDefault = function() calls[#calls + 1] = "clear" end}
  end
  run(GM_DIR .. "cl_init.lua")
  env.state = function(t) env.NEXT = t nets.sr_state() end
  return env, hooks, calls, played
end

function T.jake_race_theme_by_default_during_the_race()
  local env, _, calls = loadClient(true)
  env.state({s = "lobby"})
  eq(#calls, 0)
  env.state({s = "countdown", n = 1, te = 3})
  eq(calls[1], "play:jake_race")
  env.state({s = "racing", n = 1})
  eq(#calls, 1, "once per race")
  env.state({s = "results", n = 1})
  eq(calls[2], "clear")
  env.state({s = "lobby"})
  eq(#calls, 2)
end

function T.no_music_player_is_a_no_op()
  local env = loadClient(false)
  env.state({s = "countdown", n = 1, te = 3})
  eq(env.SR.Music("play"), false)
end

function T.countdown_sounds_from_the_shared_glue()
  local env, hooks, _, played = loadClient(false)
  env.state({s = "countdown", n = 1, te = 3})
  for i = 0, 90 do env.NOW = i / 30 hooks.spikerace_countdown_sounds() end
  eq(#played, 4)
  eq(played[1], "countdown_beep"); eq(played[4], "countdown_start")
  env.state({s = "racing", n = 1, te = -1})
  env.NOW = 3.5
  hooks.spikerace_countdown_sounds()
  eq(#played, 4, "nothing more")
end
function T.menu_has_the_music_section_for_everyone()
  local src = assert(io.open(GM_DIR .. "cl_menu.lua")):read("*a")
  assert(src:find("SpikeGmod.Music.BuildPanel%(scroll"), "music panel in the F1 menu")
  local a = src:find("SpikeGmod.Music.BuildPanel", 1, true)
  local hostOnly = src:find("if host then", 1, true)
  assert(a and hostOnly and a < hostOnly, "built before the host-only buttons (everyone gets it)")
end
return T
