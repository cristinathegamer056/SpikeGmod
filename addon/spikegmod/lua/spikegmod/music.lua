-- Music player glue (CLIENT only; docs/music.md). Logic: core/music.lua. Track list: music_data.lua, written by the
-- builder from the player's own disc (absent without a build: the panels then say so and nothing plays).
-- Each player hears only his own choice: sound.PlayFile on this client, its own volume (not the game volume).
local C = SpikeGmod.MusicCore
local M = {}
M.data = SpikeGmod.MusicData
M.tracks = (M.data and M.data.tracks) or {}
M.p = {}
M.chan = nil
M.token = 0

local cvMusic = CreateClientConVar("spike_music", C.OFF, true, false,
  "Spike music: 0 = off, a track id (spike_music_list), or shuffle")
local cvVol = CreateClientConVar("spike_music_volume", tostring(C.DEFAULT_VOLUME), true, false,
  "Spike music volume 0..1 (separate from the game volume)", 0, 1)

-- [conductor] gamemode defaults: set to 1 the first time the player picks anything himself (Off included); from
-- then on a gamemode's PlayDefault never overrides his choice.
local cvChosen = CreateClientConVar("spike_music_chosen", "0", true, false,
  "1 = you picked your music yourself (gamemode defaults are ignored)")
M.default = nil

local function rng(n) return math.random(n) end
function M.Volume() return C.clamp_volume(cvVol:GetString()) end

function M.Stop()
  M.token = M.token + 1
  if M.chan and IsValid(M.chan) then M.chan:Stop() end
  M.chan = nil
end

-- [s12] user: your own victory stops your music; it starts again from the top when Spike comes back (victory.lua).
-- While held nothing plays (a gamemode's start, a shuffle step, the end of a jingle); the jingle itself still plays.
M.held = false
function M.Hold()
  if M.held then return end
  M.held = true
  M.Stop()
end
function M.Release()
  if not M.held then return end
  M.held = false
  M.Apply()
end

local function play(act)
  M.Stop()
  if M.held then return end
  if not act or not act.play then return end
  local token = M.token
  sound.PlayFile(act.play, "noblock", function(ch, errId, errName)
    if token ~= M.token then if IsValid(ch) then ch:Stop() end return end   -- superseded meanwhile
    if not IsValid(ch) then
      print("[Spike] music: could not play " .. act.play .. " (" .. tostring(errName or errId) .. ")")
      return
    end
    M.chan = ch
    ch:SetVolume(M.Volume())
    ch:EnableLooping(act.loop == true)
    if M.jingle then ch:Pause() else ch:Play() end   -- [helper/victory] a jingle plays: wait for its end
  end)
end

-- [helper/victory] One-shot jingles (the stage-clear fanfare, spikegmod/victory.lua; an XA clip, not a sequenced song):
-- the player's song pauses, the jingle plays once at his music volume, then the song goes on where it stopped.
-- A call while one plays is ignored (several winners at once: one jingle). CHOICE: it plays even with the music Off
-- (the fanfare belongs to the victory); the victory's own ConVar spike_victory_jingle 0 turns it off.
local function clock() return RealTime and RealTime() or 0 end
M.jingle = nil   -- {till = clock time its sound ends, ch = channel}
function M.JinglePlaying(now)
  return M.jingle ~= nil and (now or clock()) < M.jingle.till
end
function M.JingleEnd()
  local j = M.jingle
  M.jingle = nil
  if j and j.ch and IsValid(j.ch) then j.ch:Stop() end
  if M.chan and IsValid(M.chan) then M.chan:Play() end   -- resume the player's song
end
function M.Jingle(path, len, now)
  now = now or clock()
  if M.JinglePlaying(now) then return false end
  local j = {till = now + (tonumber(len) or 0)}
  M.jingle = j
  if M.chan and IsValid(M.chan) then M.chan:Pause() end
  sound.PlayFile(path, "noblock", function(ch, errId, errName)
    if M.jingle ~= j then if IsValid(ch) then ch:Stop() end return end   -- superseded / ended meanwhile
    if not IsValid(ch) then
      print("[Spike] music: could not play the jingle " .. tostring(path) .. " (" .. tostring(errName or errId) .. ")")
      M.JingleEnd()
      return
    end
    j.ch = ch
    ch:SetVolume(M.Volume())
    ch:EnableLooping(false)
    ch:Play()
  end)
  return true
end

function M.Chosen() return cvChosen:GetString() == "1" end

-- (Re)start from the spike_music value, or from the gamemode's default while the player has not chosen.
function M.Apply()
  if not M.Chosen() and M.default then
    play(C.start(M.p, M.tracks, tostring(M.default), rng))
  else
    play(C.start(M.p, M.tracks, cvMusic:GetString(), rng))
  end
end

-- For gamemodes (e.g. a race mode playing "Jake Race"): play trackId unless the player made an explicit choice.
-- trackId = the numeric id or the key from music_data.lua. Returns true if it plays.
function M.PlayDefault(trackId)
  for _, t in ipairs(M.tracks) do
    if t.id == trackId or t.key == trackId then M.default = t.id end
  end
  if M.Chosen() or not M.default then return false end
  M.Apply()
  return true
end

function M.ClearDefault()
  local had = M.default
  M.default = nil
  if had and not M.Chosen() then M.Apply() end   -- back to the player's setting (Off by default)
end

-- Polled: a non-looping file that stopped -> the next file (intro -> loop, shuffle -> next song).
function M.Think()
  if M.held and not M.jingle then return end
  if M.jingle then                                      -- [helper/victory] the song waits for the jingle
    if not M.JinglePlaying() then M.JingleEnd() end
    return
  end
  local ch = M.chan
  if not ch or not IsValid(ch) then return end
  if ch:GetState() == GMOD_CHANNEL_STOPPED then
    M.chan = nil
    play(C.finished(M.p, M.tracks, rng))
  end
end

function M.Current()
  if M.p.mode == nil or M.p.mode == "off" or not M.p.index then return nil end
  return M.tracks[M.p.index]
end

cvars.AddChangeCallback("spike_music", function()
  if not M.Chosen() then RunConsoleCommand("spike_music_chosen", "1") end
  M.Apply()
end, "spikegmod_music")
cvars.AddChangeCallback("spike_music_chosen", function() M.Apply() end, "spikegmod_music")
cvars.AddChangeCallback("spike_music_volume", function()
  if M.chan and IsValid(M.chan) then M.chan:SetVolume(M.Volume()) end
  if M.jingle and M.jingle.ch and IsValid(M.jingle.ch) then M.jingle.ch:SetVolume(M.Volume()) end
end, "spikegmod_music")
hook.Add("InitPostEntity", "spikegmod_music", function() M.Apply() end)   -- join: the saved choice
timer.Create("spikegmod_music", 0.25, 0, function() M.Think() end)

concommand.Add("spike_music_list", function()
  if #M.tracks == 0 then print("[Spike] music: not built (run the builder with your disc)") return end
  for _, t in ipairs(M.tracks) do print(string.format("%3d  %-14s %s", t.id, t.group or "", C.track_label(t))) end
end, nil, "List the Spike music tracks (ids for spike_music).")

-- The music controls, for the Sandbox spawn menu (Utilities > Spike > Music) and the Monkey Hunt F1 menu.
-- parent: a panel; add(panel) places a child (DForm:AddItem, or Dock TOP in a scroll panel). Everyone can use it.
function M.BuildPanel(parent, add)
  local function place(p) add(p) return p end
  local function label(txt)
    local l = vgui.Create("DLabel", parent)
    l:SetText(txt) l:SetWrap(true) l:SetAutoStretchVertical(true)
    return place(l)
  end
  if #M.tracks == 0 then
    label("No music in this build. Run the Spike builder with your Ape Escape disc to add the game's music.")
    return
  end
  label("Ape Escape music, only for you. Pick a song, Shuffle, or Off.")
  local list = vgui.Create("DListView", parent)
  list:SetMultiSelect(false)
  list:AddColumn("Song")
  list:AddColumn("Where"):SetFixedWidth(60)
  list:SetTall(220)
  for _, t in ipairs(M.tracks) do
    local line = list:AddLine(C.track_label(t), t.group or "")
    line.trackId = t.id
  end
  place(list)
  local cur = M.Current()
  if cur then
    for _, line in pairs(list:GetLines()) do if line.trackId == cur.id then list:SelectItem(line) end end
  end
  list.DoDoubleClick = function(_, _, line) RunConsoleCommand("spike_music", tostring(line.trackId)) end

  local row = vgui.Create("DPanel", parent)
  row:SetTall(26) row:SetPaintBackground(false)
  local function btn(txt, fn)
    local b = vgui.Create("DButton", row)
    b:Dock(LEFT) b:SetWide(70) b:DockMargin(0, 0, 4, 0)
    b:SetText(txt) b.DoClick = fn
    return b
  end
  btn("Play", function()
    local sel = list:GetSelectedLine()
    local line = sel and list:GetLine(sel)
    if line then RunConsoleCommand("spike_music", tostring(line.trackId))
    elseif #M.tracks > 0 then RunConsoleCommand("spike_music", tostring(M.tracks[1].id)) end
  end)
  btn("Shuffle", function() RunConsoleCommand("spike_music", C.SHUFFLE) end)
  btn("Stop / Off", function() RunConsoleCommand("spike_music", C.OFF) end)
  place(row)

  local vol = vgui.Create("DNumSlider", parent)
  vol:SetText("Music volume")
  vol:SetMinMax(0, 1)
  vol:SetDecimals(2)
  vol:SetConVar("spike_music_volume")
  place(vol)
  return list
end

hook.Add("PopulateToolMenu", "spikegmod_music", function()
  spawnmenu.AddToolMenuOption("Utilities", "Spike", "spikegmod_music", "Music", "", "", function(panel)
    panel:ClearControls()
    M.BuildPanel(panel, function(p) panel:AddItem(p) end)
    if SpikeGmod.UISound then SpikeGmod.UISound.Attach(panel) end   -- [helper/uisounds] vanilla menu sounds
  end)
  -- [helper/capture] Spike's view options (client convars: each player his own)
  spawnmenu.AddToolMenuOption("Utilities", "Spike", "spikegmod_options", "Options", "", "", function(panel)
    panel:ClearControls()
    panel:CheckBox("Capture + victory cameras (Ape Escape's scripted views when you catch a monkey or win; only your view)",
      "spike_capture_cam")
  end)
end)

return M
