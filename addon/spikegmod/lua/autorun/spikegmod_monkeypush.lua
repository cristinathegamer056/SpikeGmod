-- Spike for Garry's Mod: monkey bodies push players out sideways, nobody stands on a monkey (helper/monkeyhead;
-- core/monkey_push.lua rules, spikegmod/monkey_push.lua glue). Own autorun file, after spikegmod_init.lua.
local CORE, GLUE = "spikegmod/core/monkey_push.lua", "spikegmod/monkey_push.lua"
if SERVER then AddCSLuaFile(CORE); AddCSLuaFile(GLUE) end
SpikeGmod = SpikeGmod or {}
SpikeGmod.MonkeyPush = include(CORE)
SpikeGmod.MonkeyPushGlue = include(GLUE)
