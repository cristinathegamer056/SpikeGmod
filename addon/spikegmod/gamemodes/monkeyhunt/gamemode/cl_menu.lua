-- Monkey Hunt round menu (derma; NOT VANILLA, docs/MONKEYHUNT.md). The host edits and starts; everyone else sees the
-- same settings read-only (controls disabled) and can pick a team. The menu only SENDS requests (net mh_settings /
-- mh_cmd); the server checks the host rule and answers with a new state (cl_init.lua refreshes this window).
local R = MH.Round
local frame, lastKey, keyOf

local function send(cmd, arg)
  net.Start("mh_cmd")
  net.WriteString(cmd)
  net.WriteString(tostring(arg or ""))
  net.SendToServer()
end

local function presetIndex(t)
  for i, p in ipairs(R.TIME_PRESETS) do if p == t then return i end end
  if t == R.UNLIMITED then return #R.TIME_PRESETS + 1 end
  return #R.TIME_PRESETS + 2   -- custom
end

function MH.OpenMenu()
  local reopen = IsValid(frame)   -- [helper/uisounds] a rebuild plays no open sound
  if IsValid(frame) then frame:Remove() end
  local cl = MH.CL or {}
  lastKey = keyOf(cl)
  local lp = LocalPlayer()
  local host = IsValid(lp) and MH.IsHost(lp)
  local s = R.sanitize(cl.set)

  frame = vgui.Create("DFrame")
  frame:SetTitle("Monkey Hunt (Ape Escape) - round menu")
  frame:SetSize(460, 640)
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

  label(host and "You are the host: these settings are yours." or
    "Only the host can change these settings (read-only).", host and Color(150, 255, 150) or Color(255, 220, 120))

  -- round time
  label("Round time")
  local timeBox = scroll:Add("DComboBox")
  timeBox:Dock(TOP) timeBox:DockMargin(4, 0, 4, 0)
  for _, p in ipairs(R.TIME_PRESETS) do timeBox:AddChoice(string.format("%d min", p / 60), p) end
  timeBox:AddChoice("Unlimited (no timer)", R.UNLIMITED)
  timeBox:AddChoice("Custom", -1)
  local custom = scroll:Add("DNumSlider")
  custom:Dock(TOP) custom:DockMargin(4, 0, 4, 0)
  custom:SetText("Custom (minutes)")
  custom:SetMinMax(R.TIME_MIN / 60, R.TIME_MAX / 60)
  custom:SetDecimals(1)
  custom:SetValue(math.max(s.time, R.TIME_MIN) / 60)
  timeBox:ChooseOptionID(presetIndex(s.time))
  custom:SetVisible(presetIndex(s.time) > #R.TIME_PRESETS + 1)
  timeBox.OnSelect = function(_, _, _, v) custom:SetVisible(v == -1) scroll:InvalidateLayout() end

  -- monkey count
  local count = scroll:Add("DNumSlider")
  count:Dock(TOP) count:DockMargin(4, 6, 4, 0)
  count:SetText("Monkeys")
  count:SetMinMax(R.COUNT_MIN, R.COUNT_MAX)
  count:SetDecimals(0)
  count:SetValue(s.count)

  -- [helper/dispenser] cookie dispensers placed at random each round (mh_dispensers)
  local disp = scroll:Add("DNumSlider")
  disp:Dock(TOP) disp:DockMargin(4, 6, 4, 0)
  disp:SetText("Cookie dispensers (hit one: 3 cookies)")
  disp:SetMinMax(R.DISP_MIN, R.DISP_MAX)
  disp:SetDecimals(0)
  disp:SetValue(s.dispensers)

  -- [helper/aggression] monkey aggression (spike_monkey_aggression; 1 = as in Ape Escape)
  local cvAg = GetConVar("spike_monkey_aggression")
  local aggr = scroll:Add("DNumSlider")
  aggr:Dock(TOP) aggr:DockMargin(4, 6, 4, 0)
  aggr:SetText("Monkey aggression (0 never attack, 1 = Ape Escape, 3 = fierce)")
  aggr:SetMinMax(R.AGGR_MIN, R.AGGR_MAX)
  aggr:SetDecimals(1)
  aggr:SetValue(cvAg and cvAg:GetFloat() or 1)

  -- monkey types
  label("Monkey types")
  local random = scroll:Add("DCheckBoxLabel")
  random:Dock(TOP) random:DockMargin(8, 2, 4, 2)
  random:SetText("Random mix of every type")
  random:SetValue(s.random)
  local ticks = {}
  local ticked = {}
  for _, c in ipairs(s.types) do ticked[c] = true end
  for _, t in ipairs(R.TYPES) do
    local cb = scroll:Add("DCheckBoxLabel")
    cb:Dock(TOP) cb:DockMargin(24, 1, 4, 1)
    cb:SetText(t.name)
    cb:SetValue(ticked[t.cls] == true)
    ticks[t.cls] = cb
  end
  local function typesEnabled()
    for _, cb in pairs(ticks) do cb:SetEnabled(host and not random:GetChecked()) end
  end
  random.OnChange = function() typesEnabled() end

  -- scoring mode
  label("Scoring")
  local mode = scroll:Add("DComboBox")
  mode:Dock(TOP) mode:DockMargin(4, 0, 4, 0)
  for i, m in ipairs(R.MODES) do mode:AddChoice(R.MODE_NAMES[m], m, m == s.mode) end

  -- team pick (everyone, lobby, team mode)
  label("Team (team rounds): pick one, or Auto to be balanced at the start")
  local teamRow = scroll:Add("DPanel")
  teamRow:Dock(TOP) teamRow:DockMargin(4, 0, 4, 0) teamRow:SetTall(28) teamRow:SetPaintBackground(false)
  local mine = (cl.picks or {})[IsValid(lp) and MH.PlayerId(lp) or ""]
  for i, def in ipairs({{"Blue", R.TEAM_A}, {"Red", R.TEAM_B}, {"Auto", 0}}) do
    local b = vgui.Create("DButton", teamRow)
    b:Dock(LEFT) b:SetWide(130) b:DockMargin(0, 0, 6, 0)
    b:SetText(def[1] .. ((mine == def[2] or (def[2] == 0 and mine == nil)) and "  (yours)" or ""))
    b.DoClick = function() send("team", def[2]) end
    b:SetEnabled(cl.s == "lobby")
  end

  -- [helper/music] Music: every player picks his own (client side, never host-only; docs/music.md)
  label("Music (only you hear it)")
  if SpikeGmod and SpikeGmod.Music then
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
    label("This map has no navmesh. Rounds still work: monkeys are placed by traces around the spawn points and flee "
      .. "in straight lines. A navmesh spreads them over the whole map and lets them route around walls.",
      Color(255, 200, 120))
    if host then
      local gen = scroll:Add("DButton")
      gen:Dock(TOP) gen:DockMargin(4, 2, 4, 2) gen:SetTall(28)
      gen:SetText(cl.gen and "Generating navmesh..." or "Generate navmesh (slow, reloads the map)")
      gen:SetEnabled(not cl.gen and cl.s == "lobby")
      gen.DoClick = function()
        -- [helper/navconfirm] user: warn + confirm (GMod's generator can nearly freeze the game on big maps)
        Derma_Query(MH.Round.NAVGEN_CONFIRM, "Build navmesh", "Yes", function() send("navgen") end, "Cancel")
      end
    end
  end

  -- read-only for non-hosts
  for _, p in ipairs({timeBox, custom, count, random, mode, aggr, disp}) do p:SetEnabled(host) end
  typesEnabled()

  local function collect()
    local _, tv = timeBox:GetSelected()
    local secs = (tv == nil or tv == -1) and math.floor(custom:GetValue() * 60 + 0.5) or tv
    local types = {}
    for cls, cb in pairs(ticks) do if cb:GetChecked() then types[#types + 1] = cls end end
    local _, mv = mode:GetSelected()
    return {time = secs, count = math.floor(count:GetValue() + 0.5), types = types, random = random:GetChecked(),
            mode = mv or s.mode, aggression = aggr:GetValue(),   -- [helper/aggression]
            dispensers = math.floor(disp:GetValue() + 0.5)}      -- [helper/dispenser]
  end
  local function sendSettings()
    net.Start("mh_settings")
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
    btn("Start round", function()
      sendSettings()
      timer.Simple(0.3, function() send("start") end)   -- after the settings (server rate limit 0.25 s)
      frame:Close()
    end, cl.s == "lobby" and not cl.gen)
    btn("End round now", function() send("abort") end, cl.s ~= "lobby")
  end
  -- [helper/uisounds] the vanilla menu sounds on every control (spikegmod/ui_sound.lua)
  if SpikeGmod and SpikeGmod.UISound then SpikeGmod.UISound.Attach(frame, not reopen) end
end

-- A new state while the window is open: rebuild it when something it shows changed. The host's window is not rebuilt
-- for other players' team picks or settings echoes (it would throw away his unsaved edits).
function keyOf(cl)
  local lp = LocalPlayer()
  local host = IsValid(lp) and MH.IsHost(lp)
  return util.TableToJSON({cl.s, cl.nav, cl.gen, (not host) and cl.set or 0, (not host) and cl.picks or 0})
end
function MH.MenuRefresh()
  if not IsValid(frame) then return end
  if keyOf(MH.CL or {}) == lastKey then return end
  local x, y = frame:GetPos()
  MH.OpenMenu()
  if IsValid(frame) then frame:SetPos(x, y) end
end
