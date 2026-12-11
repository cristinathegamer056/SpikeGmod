-- Music player logic (pure Lua, no GMod API; docs/music.md). The glue is spikegmod/music.lua (client only).
--
-- NOT VANILLA as a feature: Ape Escape plays one song per level or menu. Here each player picks what HE hears
-- (client side only): one track, shuffle, or off, with his own volume. The songs are the game's own, rendered by the
-- builder from the player's disc (builder/music.py) into an intro file and a loop file per song.
--
-- Settings (client ConVars, saved): spike_music = "0" (off, the default), a track id ("1".."N") or "shuffle";
-- spike_music_volume = 0..1.
local M = {}

M.OFF, M.SHUFFLE = "0", "shuffle"
M.DEFAULT_VOLUME = 0.5     -- CHOICE: half volume until the player moves the slider
M.SHUFFLE_PASSES = 2       -- CHOICE: in shuffle, a looping song plays its loop this many times, then the next song

-- spike_music value -> {mode = "off"} | {mode = "track", index = i} | {mode = "shuffle"}. Unknown ids are off.
function M.parse(v, tracks)
  v = string.lower(tostring(v or ""))
  if v == M.SHUFFLE then
    if tracks and #tracks > 0 then return {mode = "shuffle"} end
    return {mode = "off"}
  end
  local n = tonumber(v)
  if n and tracks then
    for i, t in ipairs(tracks) do if t.id == n then return {mode = "track", index = i} end end
  end
  return {mode = "off"}
end

function M.clamp_volume(v)
  v = tonumber(v)
  if v == nil or v ~= v then return M.DEFAULT_VOLUME end
  if v < 0 then return 0 end
  if v > 1 then return 1 end
  return v
end

-- Shuffle without repeats: every track plays once per round, in random order; a new round never starts with the
-- track that just ended (when there is more than one). rng(n) -> 1..n (math.random in GMod).
function M.new_bag(n, rng, last)
  local bag = {}
  for i = 1, n do bag[i] = i end
  for i = n, 2, -1 do
    local j = rng(i)
    bag[i], bag[j] = bag[j], bag[i]
  end
  if n > 1 and bag[#bag] == last then        -- bag is used from the end: move 'last' away from the first pick
    local j = rng(n - 1)
    bag[#bag], bag[j] = bag[j], bag[#bag]
  end
  return bag
end

function M.next_shuffle(st, n, rng)
  if n <= 0 then return nil end
  if not st.bag or #st.bag == 0 or st.n ~= n then st.bag = M.new_bag(n, rng, st.last); st.n = n end
  local i = table.remove(st.bag)
  st.last = i
  return i
end

-- The files of one track in play order: {file, loop = true when it repeats}. A track with no loop (a one-shot song
-- or a movie) repeats as a whole when chosen on its own (CHOICE).
function M.steps(t, shuffle)
  local s = {}
  if t.intro then s[#s + 1] = {file = t.intro, loop = false} end
  if t.loop then
    if shuffle then
      for _ = 1, M.SHUFFLE_PASSES do s[#s + 1] = {file = t.loop, loop = false} end
    else
      s[#s + 1] = {file = t.loop, loop = true}
    end
  end
  return s
end

-- Player state machine. p = {mode, index, step, steps, shuffle = {bag...}}. Returns the action for the glue:
-- {play = file, loop = bool} or {stop = true} or nil (nothing to do).
function M.start(p, tracks, value, rng)
  local sel = M.parse(value, tracks)
  p.mode = sel.mode; p.shuffle = p.shuffle or {}
  if sel.mode == "off" then p.index = nil; p.steps = nil; return {stop = true} end
  if sel.mode == "shuffle" then p.index = M.next_shuffle(p.shuffle, #tracks, rng) else p.index = sel.index end
  p.steps = M.steps(tracks[p.index], sel.mode == "shuffle"); p.step = 1
  if #p.steps == 0 then p.mode = "off"; return {stop = true} end
  return {play = p.steps[1].file, loop = p.steps[1].loop, index = p.index}
end

-- The current file ended (a looping file never ends). -> next action.
function M.finished(p, tracks, rng)
  if p.mode == "off" or not p.steps then return nil end
  if p.step < #p.steps then
    p.step = p.step + 1
    local s = p.steps[p.step]
    return {play = s.file, loop = s.loop, index = p.index}
  end
  if p.mode == "shuffle" then
    p.index = M.next_shuffle(p.shuffle, #tracks, rng)
    p.steps = M.steps(tracks[p.index], true); p.step = 1
    return {play = p.steps[1].file, loop = p.steps[1].loop, index = p.index}
  end
  p.step = 1                                   -- one track: start it again
  return {play = p.steps[1].file, loop = p.steps[1].loop, index = p.index}
end

function M.track_label(t)
  local secs = math.floor((t.duration or 0) + 0.5)
  return string.format("%s  (%d:%02d%s)", t.name, math.floor(secs / 60), secs % 60, t.loops and ", loops" or "")
end

return M
