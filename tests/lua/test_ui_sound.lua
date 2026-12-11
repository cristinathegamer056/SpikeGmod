-- helper/uisounds: vanilla menu sounds on our Derma menus (spikegmod/ui_sound.lua)
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local played
local function load()
  played = {}
  _G.SpikeGmod = {SoundEvents = {Play = function(name, o) assert(o and o.self2d, "2-D"); played[#played + 1] = name end}}
  return dofile("addon/spikegmod/lua/spikegmod/ui_sound.lua")
end
local function panel(cls, parent, fields)
  local p = fields or {}
  p.ClassName, p.kids, p.parent = cls, {}, parent
  p.GetChildren = function(s) return s.kids end
  p.GetParent = function(s) return s.parent end
  if parent then parent.kids[#parent.kids + 1] = p end
  return p
end

function T.vanilla_names_are_exported_sounds()
  local UI = load()
  eq(UI.SOUND.move, "ui_move"); eq(UI.SOUND.select, "ui_select"); eq(UI.SOUND.back, "ui_close"); eq(UI.SOUND.open, "ui_menu")
  -- every name is a row of builder/soundexport.py (spikegmod's own files: no need for the override addon)
  local f = io.open("builder/soundexport.py", "r"); local src = f:read("*a"); f:close()
  for _, n in pairs(UI.SOUND) do assert(src:find("('" .. n .. "'", 1, true), n .. " missing in soundexport.SOUNDS") end
end

function T.attach_wraps_controls_and_keeps_their_actions()
  local UI = load()
  local frame = panel("DFrame", nil)
  local clicked, closed, picked, checked = 0, 0, nil, nil
  frame.OnClose = function() closed = closed + 1 end
  frame.btnClose = panel("DButton", frame, {DoClick = function() end})
  local scroll = panel("DScrollPanel", frame)
  local b = panel("DButton", scroll, {DoClick = function() clicked = clicked + 1 end})
  local combo = panel("DComboBox", scroll, {OnSelect = function(_, i) picked = i end})
  local cb = panel("DCheckBox", scroll, {OnChange = function(_, v) checked = v end})
  UI.Attach(frame, true)
  eq(played[1], "ui_menu", "opening plays the menu-open sound")
  b:OnCursorEntered(); eq(played[#played], "ui_move", "hover = cursor move")
  b:DoClick(); eq(played[#played], "ui_select"); eq(clicked, 1, "the button still works")
  combo:OnSelect(2); eq(played[#played], "ui_select"); eq(picked, 2)
  cb:OnChange(true); eq(played[#played], "ui_select"); eq(checked, true)
  local n = #played
  frame.btnClose:DoClick(); eq(#played, n, "the title-bar close button itself is silent")
  frame:OnClose(); eq(played[#played], "ui_close", "closing = back"); eq(closed, 1)
  -- attaching again (a rebuild) does not double the sounds
  UI.Attach(frame, false); n = #played; b:DoClick(); eq(#played, n + 1)
end

function T.no_sound_system_no_error()
  local UI = load(); _G.SpikeGmod = {}
  UI.Play("select"); UI.Attach(nil)
end
return T
