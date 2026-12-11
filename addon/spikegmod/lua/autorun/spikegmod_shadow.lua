-- Spike for Garry's Mod: Ape Escape's blob shadow for Spike, dead Spikes and Pipo Monkeys (core/shadow.lua,
-- spikegmod/shadow.lua, docs/shadow.md). Its own autorun file so the main loader stays untouched; it runs after
-- spikegmod_init.lua (autorun files load in name order). The texture is written by the builder (builder/shadowtex.py).
local CORE = "spikegmod/core/shadow.lua"
local GLUE = "spikegmod/shadow.lua"
local PCORE = "spikegmod/core/shadow_proxy.lua"   -- helper/rttshadow: GMod's shadow following the drawn Spike
local PROXY = "spikegmod/shadow_proxy.lua"
if SERVER then
  AddCSLuaFile(CORE)
  AddCSLuaFile(GLUE)
  AddCSLuaFile(PCORE)
  AddCSLuaFile(PROXY)
end
SpikeGmod = SpikeGmod or {}
SpikeGmod.ShadowCore = include(CORE)
SpikeGmod.Shadow = include(GLUE)
if CLIENT then
  SpikeGmod.ShadowProxyCore = include(PCORE)
  SpikeGmod.ShadowProxy = include(PROXY)
  SpikeGmod.ShadowDebug = function() return SpikeGmod.ShadowProxy.Debug() end
  -- helper/shadowfix: record the shadow casters for `sec` seconds, then read the summary (docs/shadow.md)
  SpikeGmod.ShadowRecord = function(sec) return SpikeGmod.ShadowProxy.RecordStart(sec) end
  SpikeGmod.ShadowRecordResult = function() return SpikeGmod.ShadowProxy.RecordResult() end
end
