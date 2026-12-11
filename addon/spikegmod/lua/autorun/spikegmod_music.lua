-- Spike for Garry's Mod: the music player (core/music.lua + client glue spikegmod/music.lua; docs/music.md). Its own
-- autorun file so the main loader stays untouched; it runs in every gamemode (Sandbox, Monkey Hunt). The track list
-- (music_data.lua) and the OGG files are written by the builder (builder/music.py) from the player's own disc:
-- absent without a build. The server only sends the files; every player picks and hears his own music.
local CORE = "spikegmod/core/music.lua"
local GLUE = "spikegmod/music.lua"
local DATA = "spikegmod/music_data.lua"
if SERVER then
  AddCSLuaFile(CORE)
  AddCSLuaFile(GLUE)
  if file.Exists(DATA, "LUA") then AddCSLuaFile(DATA) end
  return
end
SpikeGmod = SpikeGmod or {}
SpikeGmod.MusicCore = include(CORE)
SpikeGmod.MusicData = file.Exists(DATA, "LUA") and include(DATA) or nil
SpikeGmod.Music = include(GLUE)
