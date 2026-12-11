-- [helper/mhsound] Monkey Hunt's 3-2-1 = vanilla Time Attack start countdown. The logic moved to the addon's shared
-- gamemode folder (lua/spikegmod/gm/countdown.lua, [helper/race]) so Spike Race uses the same code. This file keeps the
-- old path working. In GMod include() finds lua/spikegmod/...; the offline tests (LUA_PATH = addon lua dir) use require.
local P = "spikegmod/gm/countdown.lua"
if include then return include(P) end
return require("spikegmod.gm.countdown")
