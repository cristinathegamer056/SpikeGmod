-- Spike for Garry's Mod: gadgets also hurt GMod NPCs / NextBots and push props (helper/npcdmg, docs/npc_damage.md).
-- Server only. Its own autorun file so the main loader stays untouched; it runs after spikegmod_init.lua (autorun
-- files load in name order). catch.lua, input_sv.lua and the pellet call SpikeGmod.NpcDamage when it exists.
if not SERVER then return end
SpikeGmod = SpikeGmod or {}
SpikeGmod.NpcDamageCore = include("spikegmod/core/npc_damage.lua")
include("spikegmod/npc_damage.lua")
