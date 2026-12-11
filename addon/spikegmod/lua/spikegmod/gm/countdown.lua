-- [helper/mhsound] The 3-2-1 countdown of the Spike gamemodes (Monkey Hunt, Spike Race [helper/race]): vanilla Ape
-- Escape's Time Attack start countdown, pure (no GMod globals). Each gamemode's client calls M.step every frame with
-- the networked countdown end (Monkey Hunt: cl_init.lua MH.CL.te; Spike Race: spikegmod/gm/countdown_cl.lua).
--
-- EXE (SCUS_944.23, RAM dump fossil_field_ram1.bin): level controller init 0x80094F48 sets counter 0x800B37E6 = 90
-- and, in Time Attack (0x80097678: G+0x120 == 0x13 or G+0x122 == 3), controller state 1 / 2. Every tick 0x800950E0:
--   counter == 0          -> PlaySe(7) (2-D, common bank) + sprite "START!" (0x80098330(1)), state 3 = play starts
--   counter % 30 == 0     -> PlaySe(6) + sprite counter / 30 + 1 (4 = "3", 3 = "2", 2 = "1")
--   counter -= 1
-- So: beep + "3" at 90 ticks before the start, beep + "2" at 60, beep + "1" at 30, the start sound + "START!" at 0.
-- No other sound is played by the Time Attack module (0x80094F48 .. 0x800986E0): no end / time-up jingle found.
local M = {}

M.TICK = 1 / 30
M.CUES = {{90, "countdown_beep"}, {60, "countdown_beep"}, {30, "countdown_beep"}, {0, "countdown_start"}}
M.LATE = 15   -- CHOICE: a cue first seen more than 15 ticks (0.5 s) late is dropped (a joiner mid-countdown)

-- Ticks left (vanilla counter value) for `left` seconds to the start.
function M.ticks(left) return math.ceil(left / M.TICK - 1e-6) end

-- st: the caller's table (one per client); key: identifies the countdown (round number + end time); left: seconds
-- to the start (may be <= 0). Returns the sound names due now, in order.
function M.step(st, key, left)
  if st.key ~= key then st.key, st.fired = key, {} end
  local c, out = M.ticks(left), {}
  for i, cue in ipairs(M.CUES) do
    if not st.fired[i] and c <= cue[1] then
      st.fired[i] = true
      if c > cue[1] - M.LATE then out[#out + 1] = cue[2] end
    end
  end
  return out
end

-- On-screen sprites (EXE 0x80098330 sets, 0x800983E8 draws every tick; GAME DATA disc entry 2, tpage 0x3B = page
-- (704, 256) 4-bit, additive, CLUT 0x7DAD): "1" "2" "3" at u 0 / 32 / 64, "START!" at u 96 (159 wide), v 96, 31 high.
-- Centred on the 384 x 240 frame. Per cue, age a = ticks since it fired:
--   a 0..14  (t = 15 - a): grey 128 - 8 t (fades in); extra size s = 250 >> a; quads of size (w + s >> k, h + s >> k)
--            for k = 0, 1, .. while the next s >> k is not 0 (up to 4: a zoom trail), at least one
--   a 15..22 (t = 8 .. 1): one quad, grey 8 t + 64, width 2 (255 - (255 >> (a - 15))) + 256, height (t >> 1) + 1
--            (the sprite flattens into a widening line and fades)
--   a >= 23: gone.
M.ATLAS_V = 96
M.SPRITES = {[3] = {u = 64, w = 31}, [2] = {u = 32, w = 31}, [1] = {u = 0, w = 31}, [0] = {u = 96, w = 159}}
M.H = 31
M.FRAME_W, M.FRAME_H = 384, 240

-- Quads for the cue showing `digit` (3, 2, 1, or 0 = START!) at age a ticks. Each quad: {w, h, grey, u, uw} in PSX
-- pixels (centred on the frame); u / uw = the sprite's texel rect (v is always ATLAS_V .. + H).
function M.quads(digit, a)
  local sp = M.SPRITES[digit]
  if not sp or a < 0 or a >= 23 then return {} end
  local out = {}
  if a <= 14 then
    local t = 15 - a
    local s = math.floor(250 / 2 ^ a)
    local grey = 128 - 8 * t
    for _ = 1, 4 do
      out[#out + 1] = {w = sp.w + s, h = M.H + s, grey = grey, u = sp.u, uw = sp.w}
      s = math.floor(s / 2)
      if s == 0 then break end
    end
  else
    local t = 8 - (a - 15)
    local s = math.floor(255 / 2 ^ (a - 15))
    out[1] = {w = 2 * (255 - s) + 256, h = math.floor(t / 2) + 1, grey = 8 * t + 64, u = sp.u, uw = sp.w}
  end
  return out
end

-- Which sprite shows `left` seconds before the start (left <= 0: after it), and its age in ticks. nil = none.
function M.sprite_at(left)
  local c = M.ticks(left)
  for _, cue in ipairs(M.CUES) do
    if c <= cue[1] then
      local nextAt = cue[1] - 30
      if c > nextAt or cue[1] == 0 then return cue[1] / 30, cue[1] - c end
    end
  end
  return nil
end

return M
