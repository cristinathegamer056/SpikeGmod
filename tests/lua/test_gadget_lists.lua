-- helper/gadgetfix: every gadget a Spike player is given (player.lua START_GADGETS) must be in the lists whose purpose
-- covers all gadgets. The Magic Punch was missing from the client's right-stick list (input.lua GADGET), so the stick
-- never reached it (user, 2026-12-10). Read from the source text: input.lua is client glue that needs a full stub.
local T = {}
local L = "addon/spikegmod/lua/spikegmod/"

local function read(p)
  local f = assert(io.open(p, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end

-- The classes named in the Lua table that starts at `head` (up to its closing brace).
local function tableClasses(src, head)
  local i = assert(src:find(head, 1, true), "table not found: " .. head)
  local depth, j = 0, src:find("{", i, true)
  local k = j
  repeat
    local c = src:sub(k, k)
    if c == "{" then depth = depth + 1 elseif c == "}" then depth = depth - 1 end
    k = k + 1
  until depth == 0 or k > #src
  local body = src:sub(j, k - 1):gsub("%-%-[^\n]*", "")   -- comments may name other classes
  local out = {}
  for cls in body:gmatch("(spike_[%w_]+)") do out[cls] = true end
  return out, body
end

local function startGadgets()
  local set, body = tableClasses(read(L .. "player.lua"), "SpikeGmod.START_GADGETS =")
  local list = {}
  for cls in body:gmatch('"(spike_[%w_]+)"') do list[#list + 1] = cls end
  assert(#list >= 8, "START_GADGETS parsed: " .. #list)
  return list
end

function T.every_start_gadget_gets_the_right_stick()
  local stick = tableClasses(read(L .. "input.lua"), "local GADGET = {")
  for _, cls in ipairs(startGadgets()) do
    assert(stick[cls], cls .. " is a start gadget but not in input.lua GADGET (no right stick)")
  end
end

function T.every_start_gadget_has_a_server_kind()
  local sv = tableClasses(read(L .. "input_sv.lua"), "local GADGET = {")
  for _, cls in ipairs(startGadgets()) do assert(sv[cls], cls .. " not in input_sv.lua GADGET") end
end

function T.every_start_gadget_has_shadow_copies_and_its_swep_shadow_off()
  local C = dofile(L .. "core/shadow_proxy.lua")
  for _, cls in ipairs(startGadgets()) do
    assert(C.KIND[cls], cls .. " has no shadow copy kind")
    assert(C.GADGET_CLASSES[cls], cls .. " keeps its SWEP shadow")
  end
end

function T.every_start_gadget_is_a_menu_cell()
  local C = dofile(L .. "core/controls.lua")
  local cells = {}
  for _, cls in pairs(C.MENU_GADGETS) do cells[cls] = true end
  for _, cls in ipairs(startGadgets()) do assert(cells[cls], cls .. " not on the gadget menu") end
end

return T
