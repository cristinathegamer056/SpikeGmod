-- Ape Escape menu sounds in our own Derma menus (helper/uisounds; client). The vanilla sounds come from spikegmod's own
-- sound files (builder/soundexport.py rows ui_move / ui_select / ui_close / ui_menu), so they play with or without the
-- separate spikegmod_uisounds addon (which replaces GMod's own UI sounds, docs/ui_sounds.md).
-- Vanilla (EXE, PlaySe 0x800877F8, 2-D): 0 cursor move (0x80080374 / 0x80080A78), 3 select (0x8007FE38..), 1 back /
-- close (0x8007FFC4 / 0x80080E44), 2 menu open (0x8005C364). Which Derma event gets which sound: CHOICE (as GMod's own
-- menu: hover = move, click = select, closing the window = back).
local UI = {}
UI.SOUND = {move = "ui_move", select = "ui_select", back = "ui_close", open = "ui_menu"}

function UI.Play(kind)
  local name = UI.SOUND[kind]
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  if name and SE and SE.Play then SE.Play(name, {self2d = true}) end
end

local function wrap(p, field, kind)
  local old = p[field]
  p[field] = function(...)
    UI.Play(kind)
    if old then return old(...) end
  end
end

-- the DFrame's own title-bar buttons: the close button closes the frame (its OnClose plays "back")
local function isFrameButton(p)
  local par = p.GetParent and p:GetParent()
  return par and (par.btnClose == p or par.btnMaxim == p or par.btnMinim == p)
end

-- Give every control under `root` (a DFrame or any panel) the vanilla sounds once. open: play the menu-open sound.
function UI.Attach(root, open)
  if not root then return end
  local function visit(p)
    if p.spikeUiSound then return end
    p.spikeUiSound = true
    local cls = p.ClassName or ""
    if cls == "DFrame" then
      wrap(p, "OnClose", "back")
    elseif (cls == "DButton" or cls == "DImageButton") and not isFrameButton(p) then
      wrap(p, "DoClick", "select"); wrap(p, "OnCursorEntered", "move")
    elseif cls == "DComboBox" then
      wrap(p, "OnSelect", "select"); wrap(p, "OnCursorEntered", "move")
    elseif cls == "DCheckBox" then
      wrap(p, "OnChange", "select")
    elseif cls == "DListView" then
      wrap(p, "OnRowSelected", "move")
    end
    for _, c in ipairs(p.GetChildren and p:GetChildren() or {}) do visit(c) end
  end
  visit(root)
  if open then UI.Play("open") end
end

return UI
