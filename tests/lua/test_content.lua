SpikeGmod = nil
dofile("addon/spikegmod/lua/spikegmod/shared.lua")

local T = {}
function T.test_has_content_false_when_missing()
  local ok, missing = SpikeGmod.HasContent(function(p) return p ~= "models/spikegmod/monkey.mdl" end)
  assert(ok == false)
  assert(#missing == 1 and missing[1] == "monkey")
end
function T.test_has_content_true()
  local ok, missing = SpikeGmod.HasContent(function() return true end)
  assert(ok == true and #missing == 0)
end
function T.test_missing_message_names_the_models()
  local m = SpikeGmod.MissingMessage({"spike", "club"})
  assert(m:find("spike, club", 1, true) and m:find("README", 1, true))
end
return T
