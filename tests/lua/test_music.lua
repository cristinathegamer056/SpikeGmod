-- core/music.lua (pure) and the client glue spikegmod/music.lua + the Monkey Hunt F1 menu's music section, on stubs.
local T = {}
local L = "addon/spikegmod/lua/"
local C = dofile(L .. "spikegmod/core/music.lua")

local TRACKS = {
  {id = 1, key = "fossil_field", name = "Fossil Field", group = "Levels", intro = "sound/spikegmod/music/ff_intro.ogg",
   loop = "sound/spikegmod/music/ff_loop.ogg", intro_len = 1.4, loop_len = 162.9, duration = 164.3, loops = true},
  {id = 2, key = "coral_cave", name = "Coral Cave", group = "Levels", loop = "sound/spikegmod/music/cc_loop.ogg",
   intro_len = 0, loop_len = 120, duration = 120, loops = true},
  {id = 3, key = "title", name = "Title", group = "Menus", intro = "sound/spikegmod/music/title.ogg",
   intro_len = 30, loop_len = 0, duration = 30, loops = false},
  {id = 4, key = "movie_opening", name = "Movie: Opening", group = "Movies", intro = "sound/spikegmod/music/op.ogg",
   intro_len = 100, loop_len = 0, duration = 100, loops = false},
}

local function seq_rng(list)   -- deterministic rng: returns the next listed value (clamped to 1..n)
  local i = 0
  return function(n) i = i + 1; local v = list[(i - 1) % #list + 1]; return math.max(1, math.min(n, v)) end
end

function T.parse_off_track_shuffle()
  assert(C.parse("0", TRACKS).mode == "off")
  assert(C.parse(nil, TRACKS).mode == "off")
  assert(C.parse("", TRACKS).mode == "off")
  assert(C.parse("99", TRACKS).mode == "off", "unknown id = off")
  local s = C.parse("2", TRACKS); assert(s.mode == "track" and s.index == 2)
  assert(C.parse("Shuffle", TRACKS).mode == "shuffle")
  assert(C.parse("shuffle", {}).mode == "off", "shuffle with no tracks = off")
  assert(C.parse("1", {}).mode == "off")
end

function T.default_is_off_and_volume_clamps()
  assert(C.OFF == "0")
  assert(C.clamp_volume("0.3") == 0.3)
  assert(C.clamp_volume(-1) == 0 and C.clamp_volume(5) == 1)
  assert(C.clamp_volume("junk") == C.DEFAULT_VOLUME)
  assert(C.clamp_volume(0 / 0) == C.DEFAULT_VOLUME)
end

function T.shuffle_no_repeat_until_all_played()
  math.randomseed(7)
  local st = {}
  for round = 1, 20 do
    local seen = {}
    for _ = 1, 7 do
      local i = C.next_shuffle(st, 7, math.random)
      assert(not seen[i], "repeat inside a round " .. round)
      seen[i] = true
    end
  end
end

function T.shuffle_new_round_never_starts_with_last()
  math.randomseed(3)
  for _ = 1, 200 do
    local st = {}
    local last
    for _ = 1, 5 do last = C.next_shuffle(st, 5, math.random) end
    local first = C.next_shuffle(st, 5, math.random)
    assert(first ~= last, "round boundary repeat")
  end
  local st = {}
  assert(C.next_shuffle(st, 1, math.random) == 1 and C.next_shuffle(st, 1, math.random) == 1, "one track repeats")
  assert(C.next_shuffle({}, 0, math.random) == nil)
end

function T.steps_intro_then_loop()
  local s = C.steps(TRACKS[1], false)
  assert(#s == 2 and s[1].file:find("ff_intro") and s[1].loop == false and s[2].file:find("ff_loop") and s[2].loop)
  local s2 = C.steps(TRACKS[1], true)
  assert(#s2 == 1 + C.SHUFFLE_PASSES and not s2[2].loop and not s2[3].loop, "shuffle plays the loop N times")
  local s3 = C.steps(TRACKS[2], false)
  assert(#s3 == 1 and s3[1].loop)
  local s4 = C.steps(TRACKS[3], false)
  assert(#s4 == 1 and s4[1].loop == false)
end

function T.player_state_machine()
  local p = {}
  local a = C.start(p, TRACKS, "1", math.random)
  assert(a.play:find("ff_intro") and a.loop == false)
  a = C.finished(p, TRACKS, math.random)
  assert(a.play:find("ff_loop") and a.loop == true, "intro -> looping loop file")
  a = C.start(p, TRACKS, "3", math.random)
  assert(a.play:find("title") and not a.loop)
  a = C.finished(p, TRACKS, math.random)
  assert(a.play:find("title"), "a one-shot track repeats when picked alone")
  a = C.start(p, TRACKS, "0", math.random)
  assert(a.stop and p.mode == "off")
  assert(C.finished(p, TRACKS, math.random) == nil, "off: nothing plays")
end

function T.player_shuffle_moves_on()
  local p = {}
  local rng = seq_rng({1, 1, 1, 1, 1, 1})
  local a = C.start(p, TRACKS, "shuffle", rng)
  local played = {[a.index] = true}
  local steps = 0
  while steps < 40 do
    a = C.finished(p, TRACKS, rng); steps = steps + 1
    assert(a and a.play and not a.loop, "shuffle never loops one file forever")
    played[a.index] = true
  end
  local n = 0
  for _ in pairs(played) do n = n + 1 end
  assert(n == #TRACKS, "all tracks reached in shuffle")
end

function T.track_label()
  assert(C.track_label(TRACKS[1]) == "Fossil Field  (2:44, loops)")
  assert(C.track_label(TRACKS[3]) == "Title  (0:30)")
end

-- ------------------------------------------------------------------ glue on GMod stubs
local function panelStub(log, cls)
  local p = {cls = cls, children = {}, lines = {}, enabled = true}
  return setmetatable(p, {__index = function(t, k)
    return function(self, ...)
      log[#log + 1] = {cls = cls, m = k, args = {...}, p = self}
      if k == "AddLine" then
        local line = {cols = {...}}
        self.lines[#self.lines + 1] = line
        return line
      elseif k == "AddColumn" then return panelStub(log, "col")
      elseif k == "GetLines" then return self.lines
      elseif k == "GetSelectedLine" then return self.selected
      elseif k == "GetLine" then return self.lines[...]
      elseif k == "SelectItem" then self.sel = ...
      elseif k == "SetEnabled" then self.enabled = ...
      end
      return self
    end
  end})
end

local function loadGlue(data, saved)
  local W = {cv = {spike_music = saved or "0", spike_music_volume = "0.5", spike_music_chosen = "0"}, played = {}, created = {}, log = {},
             callbacks = {}, hooks = {}, timers = {}, cmds = {}, ran = {}, tools = {}}
  SERVER, CLIENT = false, true
  GMOD_CHANNEL_STOPPED, GMOD_CHANNEL_PLAYING = 0, 1
  IsValid = function(x) return x ~= nil and (type(x) ~= "table" or x.IsValid == nil or x:IsValid()) end
  CreateClientConVar = function(name, def, save, user)
    W.created[name] = {def = def, save = save, user = user}
    if W.cv[name] == nil then W.cv[name] = def end
    return {GetString = function() return W.cv[name] end, GetFloat = function() return tonumber(W.cv[name]) end}
  end
  cvars = {AddChangeCallback = function(name, fn) W.callbacks[name] = fn end}
  hook = {Add = function(ev, id, fn) W.hooks[ev] = fn end}
  timer = {Create = function(id, d, r, fn) W.timers[id] = fn end}
  concommand = {Add = function(n, fn) W.cmds[n] = fn end}
  RunConsoleCommand = function(n, v) W.ran[#W.ran + 1] = {n, v}; W.cv[n] = v; if W.callbacks[n] then W.callbacks[n]() end end
  sound = {PlayFile = function(file, flags, cb)
    local ch = {file = file, state = 1, vol = nil, looping = nil, stopped = false}
    function ch:IsValid() return true end
    function ch:SetVolume(v) self.vol = v end
    function ch:EnableLooping(b) self.looping = b end
    function ch:Play() self.state = 1; self.paused = false end
    function ch:Stop() self.stopped = true; self.state = 0 end
    function ch:Pause() self.paused = true; self.state = 2 end   -- [helper/victory]
    function ch:GetState() return self.state end
    W.played[#W.played + 1] = {file = file, flags = flags, ch = ch}
    cb(ch)
  end}
  vgui = {Create = function(cls, parent) local p = panelStub(W.log, cls); W.log[#W.log + 1] = {new = cls, p = p}; return p end}
  spawnmenu = {AddToolMenuOption = function(tab, cat, id, name, a, b, fn) W.tools[#W.tools + 1] = {tab, cat, id, name, fn} end}
  SpikeGmod = {MusicCore = C, MusicData = data}
  local M = dofile(L .. "spikegmod/music.lua")
  return M, W
end

function T.glue_convars_saved_default_off()
  local M, W = loadGlue({tracks = TRACKS})
  assert(W.created.spike_music.def == "0" and W.created.spike_music.save == true, "spike_music saved, default off")
  assert(W.created.spike_music_volume.save == true)
  assert(W.created.spike_music.user == false, "client-only (not sent to the server)")
  W.hooks.InitPostEntity()
  assert(#W.played == 0, "off by default: nothing plays on join")
end

function T.glue_join_plays_saved_choice_and_loops()
  local M, W = loadGlue({tracks = TRACKS}, "1")
  W.hooks.InitPostEntity()
  assert(#W.played == 1 and W.played[1].file:find("ff_intro"), "saved track starts on join")
  local ch = W.played[1].ch
  assert(ch.vol == 0.5 and ch.looping == false)
  ch.state = GMOD_CHANNEL_STOPPED             -- intro ended
  W.timers.spikegmod_music()
  assert(#W.played == 2 and W.played[2].file:find("ff_loop") and W.played[2].ch.looping == true)
end

function T.glue_volume_and_off()
  local M, W = loadGlue({tracks = TRACKS}, "2")
  W.hooks.InitPostEntity()
  local ch = W.played[1].ch
  W.cv.spike_music_volume = "0.2"; W.callbacks.spike_music_volume()
  assert(ch.vol == 0.2, "volume slider changes the playing channel only")
  RunConsoleCommand("spike_music", "0")
  assert(ch.stopped, "off stops")
  W.timers.spikegmod_music()
  assert(#W.played == 1, "nothing new after off")
end

-- [helper/victory] the stage-clear jingle pauses the song, plays once, then the song goes on
function T.glue_jingle_pauses_and_resumes_the_song()
  local M, W = loadGlue({tracks = TRACKS}, "1")
  local t = 10
  RealTime = function() return t end
  W.hooks.InitPostEntity()
  local song = W.played[1].ch
  assert(M.Jingle("sound/spikegmod/victory/stage_clear.ogg", 6.88), "starts")
  assert(song.paused and not song.stopped, "the song pauses")
  local j = W.played[2].ch
  assert(W.played[2].file:find("stage_clear") and j.looping == false and j.vol == 0.5, "once, at the music volume")
  assert(not M.Jingle("sound/spikegmod/victory/stage_clear.ogg", 6.88), "a second one meanwhile is ignored")
  t = 15; W.timers.spikegmod_music()
  assert(song.paused and #W.played == 2, "still waiting")
  t = 17; W.timers.spikegmod_music()
  assert(not song.paused and song.state == 1 and j.stopped, "jingle over: the song goes on")
  RealTime = nil
end

-- [s12] user: your own victory stops your music (the jingle still plays); it starts again from the top when Spike comes
-- back (respawn / spike_victory's return), in sandbox and the gamemodes
function T.glue_victory_holds_the_music_and_restarts_it()
  local M, W = loadGlue({tracks = TRACKS}, "1")
  local t = 10
  RealTime = function() return t end
  W.hooks.InitPostEntity()
  local song = W.played[1].ch
  M.Hold()
  assert(song.stopped, "the song stops at the victory")
  assert(M.Jingle("sound/spikegmod/victory/stage_clear.ogg", 6.88), "the jingle still plays")
  t = 17; W.timers.spikegmod_music()
  assert(#W.played == 2, "jingle over: nothing resumes while held")
  M.Apply()
  assert(#W.played == 2, "a gamemode's (re)start meanwhile waits too")
  M.Release()
  assert(#W.played == 3, "back: the music starts again")
  assert(W.played[3].file:find("ff_intro"), "from the top (its intro): " .. W.played[3].file)
  M.Release(); assert(#W.played == 3, "release only once")
  RealTime = nil
end

function T.glue_no_data_is_silent()
  local M, W = loadGlue(nil, "1")
  W.hooks.InitPostEntity()
  assert(#W.played == 0)
  local panel = panelStub(W.log, "form")
  local added = {}
  M.BuildPanel(panel, function(p) added[#added + 1] = p end)
  assert(#added == 1 and added[1].cls == "DLabel", "only a 'not built' note")
end

function T.sandbox_panel_and_buttons()
  local M, W = loadGlue({tracks = TRACKS}, "0")
  W.hooks.PopulateToolMenu()
  assert(#W.tools == 2 and W.tools[1][1] == "Utilities" and W.tools[1][2] == "Spike" and W.tools[1][4] == "Music")
  -- [helper/capture] the Options page next to it: the capture camera checkbox (client convar)
  assert(W.tools[2][1] == "Utilities" and W.tools[2][2] == "Spike" and W.tools[2][4] == "Options")
  local opt = panelStub(W.log, "OptionsPanel")
  W.tools[2][5](opt)
  local box
  for _, e in ipairs(W.log) do if e.p == opt and e.m == "CheckBox" then box = e.args[2] end end
  assert(box == "spike_capture_cam", "capture camera checkbox bound to its ConVar")
  local form = panelStub(W.log, "ControlPanel")
  W.tools[1][5](form)
  local list, buttons, slider
  for _, e in ipairs(W.log) do
    if e.new == "DListView" then list = e.p end
    if e.new == "DNumSlider" then slider = e.p end
  end
  buttons = {}
  for _, e in ipairs(W.log) do if e.cls == "DButton" and e.m == "SetText" then buttons[e.args[1]] = e.p end end
  assert(list and #list.lines == #TRACKS, "every track listed")
  assert(buttons.Play and buttons.Shuffle and buttons["Stop / Off"], "Play / Shuffle / Stop buttons")
  local conv
  for _, e in ipairs(W.log) do if e.p == slider and e.m == "SetConVar" then conv = e.args[1] end end
  assert(conv == "spike_music_volume", "volume slider bound to its ConVar")
  local function last()
    for i = #W.ran, 1, -1 do if W.ran[i][1] == "spike_music" then return W.ran[i][2] end end
  end
  list.selected = 3
  buttons.Play.DoClick()
  assert(last() == "3" and W.played[#W.played].file:find("title"))
  buttons.Shuffle.DoClick()
  assert(last() == "shuffle")
  buttons["Stop / Off"].DoClick()
  assert(last() == "0")
  list.DoDoubleClick(list, 2, list.lines[2])
  assert(last() == "2")
end

function T.gamemode_default_until_explicit_choice()
  local M, W = loadGlue({tracks = TRACKS}, "0")
  W.hooks.InitPostEntity()
  assert(#W.played == 0)
  assert(M.PlayDefault("coral_cave") == true, "no choice yet: the default plays")
  assert(W.played[#W.played].file:find("cc_loop"))
  M.ClearDefault()
  assert(W.played[#W.played].ch.stopped, "cleared: back to Off")
  assert(M.PlayDefault(2) == true)
  RunConsoleCommand("spike_music", "0")          -- the player picks Off: explicit, wins
  assert(W.cv.spike_music_chosen == "1")
  assert(W.played[#W.played].ch.stopped)
  local n = #W.played
  assert(M.PlayDefault(2) == false and #W.played == n, "explicit Off beats the gamemode default")
  local M2, W2 = loadGlue({tracks = TRACKS}, "3")
  W2.cv.spike_music_chosen = "1"
  M2.PlayDefault(2); W2.hooks.InitPostEntity()
  assert(W2.played[#W2.played].file:find("title"), "a saved explicit choice wins on join")
end

-- The Monkey Hunt F1 menu builds the music section for every player (not in the host-only disabled list).
function T.monkeyhunt_menu_has_music_for_everyone()
  local src = assert(io.open("addon/spikegmod/gamemodes/monkeyhunt/gamemode/cl_menu.lua")):read("*a")
  local a = src:find("SpikeGmod.Music.BuildPanel", 1, true)
  assert(a, "F1 menu builds the music section")
  local dis = src:match("for _, p in ipairs%(({[^}]*})%) do p:SetEnabled%(host%) end")
  assert(dis and not dis:find("music"), "music is not host-only")
  assert(src:find('label%("Music'), "labelled Music")
end

return T
