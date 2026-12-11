-- Spike's eyes: the vanilla blink and the dead look. Pure logic (no GMod API), tested in tests/lua/test_eyes.lua.
-- Source: Ape Escape (US, SCUS-94423), EXE = disassembly of research/captures/fossil_field_ram1.bin.
--
-- 0x80067AF0 runs once per logic tick (main loop 0x8005C238) and picks an eye frame n, or -1 = leave it:
--   flag byte 0x800F5AA0 set (0x8009B7A0; the HUD draw 0x8005E260 also skips when it is set)  -> 0 open
--   else HP (Spike +0xE8, 0x800EC2C8) <= 0                                                      -> 1 half-closed
--   else G+0x150 (0x800F44A0) == 10 and (*0x800B4D70)+0x86 == 7                                 -> 2 closed
--   else by the logic counter c (u32 0x800EC350, +1 per tick), c % 120:
--        0 -> 0 open, 114 -> 1 half, 116 -> 2 closed, 118 -> 1 half, any other value -> -1 (keep)
-- n >= 0 queues a VRAM copy (0x80067C08, SetDrawMove): texels u 64 + 64n -> u 0 of the face plates' page, so the
-- frame STAYS until another copy (that is the "keep"). The blink: half 2 ticks, closed 2, half 2, open at c % 120 = 0.
-- At load the plates show u 0, which holds the same texels as frame 0 (builder test checks it).
-- GMod: frame n = the plates' texture moved by U[n] (builder/apeexport.py EYES, proxy in lua/spikegmod/eyes.lua).
-- Not ported (no GMod counterpart found): the 0x800F5AA0 flag (no-HUD mode; GUESS: cutscene / demo), the
-- G+0x150 == 10 closed-eyes case (GUESS: a special level mode), and the overlay caller at 0x80137934.
local M = {}

M.TICK = 1 / 30           -- logic tick (0x800EC350 counts ticks)
M.PERIOD = 120            -- EXE 0x80067B70: c % 120 (multu 0x88888889, srl 6)
M.OPEN, M.HALF, M.CLOSED = 0, 1, 2
M.KEEP = -1
M.STEPS = {[0] = 0, [114] = 1, [116] = 2, [118] = 1}   -- EXE 0x80067B98..0x80067BE4
M.U = {[0] = 0.25, [1] = 0.5, [2] = 0.75}             -- (64 + 64n) / 256: VRAM x 0x3D0 + 16n, 4-bit page
M.START = M.OPEN          -- the texels at u 0 at load = frame 0
M.MAX_CATCHUP = 120       -- more ticks than this since the last update: one full period decides the frame

-- The frame 0x80067AF0 asks for on tick c (or KEEP). o: {hp = number|nil, hud_off = bool, special = bool}.
function M.pick(c, o)
  o = o or {}
  if o.hud_off then return M.OPEN end
  if o.hp ~= nil and o.hp <= 0 then return M.HALF end
  if o.special then return M.CLOSED end
  local n = M.STEPS[c % M.PERIOD]
  if n == nil then return M.KEEP end
  return n
end

-- Run the ticks from..to (inclusive) on frame `cur`; returns the frame after tick `to`.
function M.advance(cur, from, to, o)
  if to < from then return cur end
  if to - from >= M.MAX_CATCHUP then from = to - M.MAX_CATCHUP + 1 end
  for c = from, to do
    local n = M.pick(c, o)
    if n ~= M.KEEP then cur = n end
  end
  return cur
end

-- Per-entity state: {frame, tick}. update(st, c, o) brings it to tick c and returns the frame.
function M.new() return {frame = M.START, tick = nil} end

function M.update(st, c, o)
  if st.tick == nil then
    -- first sight: as if the ticks of the last period had run (the frame shown is then the same for every Spike)
    st.frame = M.advance(M.START, c - M.PERIOD + 1, c, o)
  elseif c > st.tick then
    st.frame = M.advance(st.frame, st.tick + 1, c, o)
  end
  st.tick = math.max(st.tick or c, c)
  return st.frame
end

function M.tick_at(t) return math.floor(t / M.TICK + 1e-6) end

function M.u_offset(frame) return M.U[frame] or M.U[M.OPEN] end

-- Monkey eyes (helper/monkeyeyes). The game draws them as a separate rigid model on the head (builder/apeexport.py
-- EYE_BUNDLE): item = byte table 0x800AEBF8[type >> 6] (EXE 0x8003A2CC..0x8003A308; type = record +0x00).
-- GMod: bodygroup "eyes" = that item. Items: 0 plain, 1 angry, 2 sleepy, 3 3-D glasses, 4 sunglasses.
-- Static: no blink or stunned eyes in vanilla (the table is read only there and at 0x8007C0F8).
M.MONKEY_EYES = {[0] = 1, [1] = 2, [2] = 0, [3] = 2, [4] = 3, [5] = 4, [6] = 0}   -- 0x800AEBF8: 01 02 00 02 03 04 00
M.MONKEY_EYE_BODYGROUP = "eyes"
function M.monkey_eye_model(mtype)
  return M.MONKEY_EYES[math.floor((mtype or 0x80) / 64) % 8] or 0
end

return M
