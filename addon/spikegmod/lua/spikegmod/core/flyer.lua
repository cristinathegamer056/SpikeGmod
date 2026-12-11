-- Ape Escape's Sky Flyer (gadget index 6), pure Lua (no GMod API): what the gadget's own per-tick code does.
-- docs/flyer.md has the study. The flight itself (take-off, lift, glide, fall, landing, steering) is Spike's anims,
-- transition rows and actions: core/movement.lua (flyer block), run by the Move hook.
-- Source: static disassembly of the RAM captures (build/archive/controlsstudy-scratch/all.asm, SCUS-94423): the flyer's
-- per-tick / draw fn 0x8009B1C0 (switch 0x80063CC4, table 0x800A5B28), its state block 0x800F5120 (shared by all
-- gadgets: +8 sound state, +4 / +6 sound handles).
-- Tags: EXE / GAME DATA / MEASURED / GUESS / CHOICE.
local M = {}

-- Anim index of each core state (set e8_7, GAME DATA).
M.ANIM = {fly_spin = 128, fly_spin_walk = 129, fly_spin_run = 130, fly_takeoff = 131, fly = 132, fly_land = 133}

local function idx(anim)
  if type(anim) == "number" then return anim end
  return M.ANIM[anim or ""] or 0
end
local function spinning(a) return a >= 0x80 and a < 0x83 end    -- 128-130 (slti 0x80 / 0x83, EXE 0x8009B20C..)
local function flying(a) return a >= 0x83 and a < 0x85 end      -- 131-132 (slti 0x83 / 0x85, EXE 0x8009B24C..)
M.spinning, M.flying = spinning, flying

-- ------------------------------------------------------------------ sounds (EXE 0x8009B1C0..0x8009B2EC)
-- State +8: 0 = none; 1 = loop 29 playing (spin anims 128-130); 2 = loop 30 playing (take-off / flying 131-132).
-- State 0: anim 128-130 -> PlaySe2D(29) (wrapper 0x800878E0), state 1 when the handle is valid; anim 131-132 ->
-- PlaySe2D(30), state 2. State 1: anim leaves 128-130 -> StopSe(29) (0x8008806C), state 0. State 2: anim leaves
-- 131-132 -> StopSe(30), state 0. So a change 130 -> 131 stops 29 on one tick and starts 30 on the next; 133 (land)
-- is silent. Call once per 30 Hz tick with the core state (or anim index). st = {} per player.
M.SOUND_SPIN, M.SOUND_FLY = "flyer_spin", "flyer_fly"   -- builder/soundexport.py ids 29 / 30
function M.audio(st, anim)
  local a = idx(anim)
  local out = {start = {}, stop = {}}
  local s = st.s or 0
  if s == 0 then
    if spinning(a) then st.s = 1; out.start[1] = M.SOUND_SPIN
    elseif flying(a) then st.s = 2; out.start[1] = M.SOUND_FLY end
  elseif s == 1 then
    if not spinning(a) then st.s = 0; out.stop[1] = M.SOUND_SPIN end
  elseif s == 2 then
    if not flying(a) then st.s = 0; out.stop[1] = M.SOUND_FLY end
  end
  return out
end
-- The flyer is put away or Spike is gone: stop whatever loops (CHOICE: vanilla's gadget change is not traced here).
function M.audioStop(st)
  local out = {start = {}, stop = {}}
  if st.s == 1 then out.stop[1] = M.SOUND_SPIN elseif st.s == 2 then out.stop[1] = M.SOUND_FLY end
  st.s = 0
  return out
end

-- ------------------------------------------------------------------ draw (EXE 0x8009B2F0..0x8009B36C)
-- Descriptor 0x800EC0C0 (block 0 item 6: stick and two semi-transparent green blades) in every anim but 131 / 132,
-- descriptor 0x800EC180 (item 18: the additive spinning-blur disc) in 131 / 132; both through 0x800161C0 with Spike's
-- matrix 0x800E9E40 = M[15] (bone 14, the hand) and no transform of their own: the model sits in the hand frame as
-- stored (gadget_draw.lua offsets zero). The blades' turning in 128-130 is Spike's own hand animation.
-- 131 / 132 also call 0x8006CEF0 every tick: effect 0x800698B8(0x30) at Spike + (rand -128..127, 256 up,
-- rand -128..127) and effect 4 there every 4th tick (logic tick & 3 == 0): particle kinds not decoded, NOT ported.
function M.model(anim)
  if flying(idx(anim)) then return "flyer_blur" end
  return "flyer"
end
M.EFFECT_KINDS = {0x30, 4}   -- not ported (see above)

return M
