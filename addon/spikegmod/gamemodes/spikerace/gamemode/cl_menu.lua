-- Spike Race menu (derma, F1 / !race; the same style as Monkey Hunt's round menu). The host edits and starts;
-- everyone else sees the same settings read-only. The menu only SENDS requests (net sr_settings / sr_cmd); the server
-- checks the host rule and answers with a new state (cl_init.lua refreshes this window).
local R = SR.Race
local frame, lastKey, keyOf

local function send(cmd)
  net.Start("sr_cmd")
  net.WriteString(cmd)
  net.SendToServer()
end

function SR.OpenMenu()
  local reopen = IsValid(frame)   -- [helper/uisounds] a rebuild plays no open sound
  if IsValid(frame) then frame:Remove() end
  local cl = SR.CL or {}
  lastKey = keyOf(cl)
  local lp = LocalPlayer()
  local host = IsValid(lp) and SR.IsHost(lp)
  local s = R.sanitize(cl.set)

  frame = vgui.Create("DFrame")
  frame:SetTitle("Spike Race (Ape Escape) - race menu")
  frame:SetSize(460, 600)
  frame:Center()
  frame:MakePopup()

  local scroll = vgui.Create("DScrollPanel", frame)
  scroll:Dock(FILL)
  local function label(txt, col)
    local l = scroll:Add("DLabel")
    l:SetText(txt)
    l:SetWrap(true)
    l:SetAutoStretchVertical(true)
    if col then l:SetTextColor(col) end
    l:Dock(TOP)
    l:DockMargin(4, 6, 4, 2)
    return l
  end
  local function slider(txt, lo, hi, v)
    local sl = scroll:Add("DNumSlider")
    sl:Dock(TOP) sl:DockMargin(4, 6, 4, 0)
    sl:SetText(txt) sl:SetMinMax(lo, hi) sl:SetDecimals(0) sl:SetValue(v)
    return sl
  end

  label(host and "You are the host: these settings are yours." or
    "Only the host can change these settings (read-only).", host and Color(150, 255, 150) or Color(255, 220, 120))
  label("Every race gets a new random course on this map: a start line, the checkpoints (pass them in order) and the "
    .. "finish. First to the finish wins.")

  local cps = slider("Checkpoints (before the finish)", R.CP_MIN, R.CP_MAX, s.checkpoints)

  label("Course length (along the path)")
  local lenBox = scroll:Add("DComboBox")
  lenBox:Dock(TOP) lenBox:DockMargin(4, 0, 4, 0)
  local preset
  for i, p in ipairs(R.LEN_PRESETS) do
    lenBox:AddChoice(string.format("%s (%d units)", p[1], p[2]), p[2])
    if p[2] == s.length then preset = i end
  end
  lenBox:AddChoice("Custom", -1)
  local lenCustom = slider("Custom length (units)", R.LEN_MIN, R.LEN_MAX, s.length)
  lenBox:ChooseOptionID(preset or (#R.LEN_PRESETS + 1))
  lenCustom:SetVisible(preset == nil)
  lenBox.OnSelect = function(_, _, _, v) lenCustom:SetVisible(v == -1) scroll:InvalidateLayout() end

  local rings = scroll:Add("DCheckBoxLabel")
  rings:Dock(TOP) rings:DockMargin(8, 8, 4, 2)
  rings:SetText("Speed rings (Ape Escape's dash zones: run through one for a 1 s dash)")
  rings:SetValue(s.rings)
  local ringCount = slider("Speed rings per race", R.RINGS_MIN, R.RINGS_MAX, s.ring_count)

  label("Gadgets during the race")
  local gad = scroll:Add("DComboBox")
  gad:Dock(TOP) gad:DockMargin(4, 0, 4, 0)
  for _, g in ipairs(R.GADGET_RULES) do gad:AddChoice(R.GADGET_NAMES[g], g, g == s.gadgets) end

  label(string.format("When the first racer finishes, the others have %d s to finish; then they are DNF. No monkeys "
    .. "in a race.", R.FINISH_GRACE))

  if type(cl.best) == "table" then
    label(string.format("Record for these settings on this map: %s by %s", R.clock(cl.best.time),
      tostring(cl.best.name)), Color(255, 210, 60))
  end
  if type(cl.sbest) == "table" then
    label(string.format("Session best: %s by %s", R.clock(cl.sbest.time), tostring(cl.sbest.name)))
  end
  -- [helper/music] Music: every player picks his own (client side, never host-only; docs/music.md). With no pick of
  -- his own the race plays the Jake race theme (cl_init.lua SR.Music).
  label("Music (only you hear it). Until you pick something yourself, races play the Jake race theme.")
  if SpikeGmod and SpikeGmod.Music and SpikeGmod.Music.BuildPanel then
    SpikeGmod.Music.BuildPanel(scroll, function(p)
      scroll:AddItem(p) p:Dock(TOP) p:DockMargin(4, 2, 4, 2)
    end)
  else
    label("The Spike music player is not loaded.")
  end

  -- [helper/capture] your own view only (client convar spike_capture_cam, default on = Ape Escape; [helper/victorycam]: also the victory cameras)
  local capCam = scroll:Add("DCheckBoxLabel")
  capCam:Dock(TOP) capCam:DockMargin(8, 8, 4, 2)
  capCam:SetText("Capture + victory cameras (Ape Escape's scripted views when you catch a monkey or win; only your view)")
  capCam:SetConVar("spike_capture_cam")

  -- navmesh notice
  if cl.nav == false then
    label("This map has no navmesh. Races still work: the course follows traced paths around the spawn points and "
      .. "positions use straight distances. A navmesh gives longer courses over the whole map and path distances.",
      Color(255, 200, 120))
    if host then
      local gen = scroll:Add("DButton")
      gen:Dock(TOP) gen:DockMargin(4, 2, 4, 2) gen:SetTall(28)
      gen:SetText(cl.gen and "Generating navmesh..." or "Generate navmesh (slow, reloads the map)")
      gen:SetEnabled(not cl.gen and cl.s == "lobby")
      gen.DoClick = function()
        -- [helper/navconfirm] warn + confirm (GMod's generator can nearly freeze the game on big maps)
        Derma_Query(R.NAVGEN_CONFIRM, "Build navmesh", "Yes", function() send("navgen") end, "Cancel")
      end
    end
  end

  for _, p in ipairs({cps, lenBox, lenCustom, rings, ringCount, gad}) do p:SetEnabled(host) end

  local function collect()
    local _, lv = lenBox:GetSelected()
    local len = (lv == nil or lv == -1) and math.floor(lenCustom:GetValue() + 0.5) or lv
    local _, gv = gad:GetSelected()
    return {checkpoints = math.floor(cps:GetValue() + 0.5), length = len, rings = rings:GetChecked(),
            ring_count = math.floor(ringCount:GetValue() + 0.5), gadgets = gv or s.gadgets}
  end
  local function sendSettings()
    net.Start("sr_settings")
    net.WriteString(util.TableToJSON(collect()))
    net.SendToServer()
  end

  if host then
    local bar = vgui.Create("DPanel", frame)
    bar:Dock(BOTTOM) bar:SetTall(34) bar:SetPaintBackground(false)
    local function btn(txt, fn, enabled)
      local b = vgui.Create("DButton", bar)
      b:Dock(LEFT) b:SetWide(140) b:DockMargin(0, 4, 6, 0)
      b:SetText(txt) b.DoClick = fn b:SetEnabled(enabled)
      return b
    end
    btn("Save settings", sendSettings, true)
    btn("Start race", function()
      sendSettings()
      timer.Simple(0.3, function() send("start") end)   -- after the settings (server rate limit 0.25 s)
      frame:Close()
    end, cl.s == "lobby" and not cl.gen and not cl.building)
    btn("End race now", function() send("abort") end, cl.s ~= "lobby" or cl.building == true)
  end
  -- [helper/uisounds] the vanilla menu sounds on every control (spikegmod/ui_sound.lua)
  if SpikeGmod and SpikeGmod.UISound then SpikeGmod.UISound.Attach(frame, not reopen) end
end

-- A new state while the window is open: rebuild it when something it shows changed (not for the host's own settings
-- echo: that would throw away unsaved edits).
function keyOf(cl)
  local lp = LocalPlayer()
  local host = IsValid(lp) and SR.IsHost(lp)
  return util.TableToJSON({cl.s, cl.nav, cl.gen, cl.building, (not host) and cl.set or 0})
end
function SR.MenuRefresh()
  if not IsValid(frame) then return end
  if keyOf(SR.CL or {}) == lastKey then return end
  local x, y = frame:GetPos()
  SR.OpenMenu()
  if IsValid(frame) then frame:SetPos(x, y) end
end
