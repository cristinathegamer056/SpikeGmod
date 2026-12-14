-- The Stun Club spin's trail and sounds (pure logic, no GMod calls). Glue: spikegmod/gadget_draw.lua (trail, translucent
-- pass) and spikegmod/sound_events.lua (sounds). Tests: tests/lua/test_club_spin.lua. Docs: docs/clubspin.md.
--
-- VANILLA (EXE = static disassembly of research/captures/gadget_club_ram.bin; MEASURED = write traces + SPU key-ons in
-- the research copy, slot 9 Fossil Field, helper/clubspin 2026-12-14; GAME DATA = disc entry 8):
--   Club step 0x8009A800 (once a 30 Hz tick while the club is held): after the club draw 0x8009ABF4 has built the blade's
--   world matrix 0x800F5124 (hand matrix 0x800F4910 x [diag(1, s, 1) | (16, 74, -8)]), 0x80031230 (RotTrans) puts blade
--   vertex 8 (0, 208, 0) = the tip and vertex 9 (0, 1, 0) = the base in world space (0x800F5154 / 0x800F515C).
--   In club anims 138..141 (club:10 / 11 spin, club:12 / 13 spin ends) it then calls 0x8001F8B0 = PUSH, and on EVERY
--   tick (spinning or not) 0x8001F954 = DRAW. 0x8001F884 = RESET (on taking the club out, 0x8007AC64 case 0).
--   Ring 0x800B8AB0: word head, then 12 records of 20 bytes {tip svector, base svector, s32 life}.
--   PUSH: head = (head + 1) % 12; record[head] = {tip, base, life 255}.
--   DRAW: cur = head; while life(cur) > 0: prev = (cur + 11) % 12; if life(prev) <= 0 then (life(cur) < 0x40 -> 0)
--     stop; else one POLY_G4 (code 0x3A, draw mode 0xE1000220 = semi-transparency 1, additive B + F) with
--     v0 = cur tip, v1 = cur base, v2 = prev tip, v3 = prev base and colours (0, 0, B) (GPU word life << 16 = blue)
--     B = life, life - 16, life - 32, life - 48 (each 0 when not above 16 / 32 / 48); then life(cur) -= 32 (<= 0 -> 0);
--     cur = prev.
--   So a blue additive ribbon behind the blade, newest end bright at the tip, darker toward the base and with age;
--   each segment lives 8 ticks (255, 223, ..., 31). The oldest record of a chain is never aged (only cleared once it
--   is < 0x40), so the first record of a spin stays at 255 unseen until it is overwritten. All of that MEASURED
--   tick by tick (ring lives in docs/clubspin.md), and tip - base = 207 x s with s the blade scale of that tick.
--   The spin turns 30 deg a tick, so 12 records = one turn and the 7 lit quads cover ~210 deg.
--   Sounds: transition rows 128 / 129 / 134 / 136 / 137 -> 138 / 139 carry action 18 (GAME DATA club rows, table
--   0x800B03AC) = 0x80066744: 0x800F5164 = 5 and voice 2 (0x8006896C) = SE 132 (2-D): one grunt per spin start
--   (138 -> 138 loops and 138 -> 140 have action 0). The club step starts SE 0x3D = 61 looped (0x800878E0(0, 0x3D),
--   handle 0x800F5168) on the first tick in anims 138..141 and stops it (0x8008806C) on the first tick outside.
--   MEASURED: key-on of 61 (pitch 0x2E6, volume 0xE54) and 132 (pitch 0x4B8, volume 0x2200) on the frame after the
--   spin anim was set; one key-on of 61 for the whole spin, its key-off on the tick club:1 (129) starts.
local M = {}

M.RING = 12          -- EXE 0x8001F8B0: (head + 1) % 12 (the 0x2AAAAAAB multiply)
M.LIFE = 255         -- EXE 0x8001F944: life 0xFF on a push
M.DECAY = 32         -- EXE 0x8001FB1C: life - 0x20 after its quad is drawn
M.KEEP = 0x40        -- EXE 0x8001FA34: a chain's oldest record is cleared once its life is < 0x40
M.STEP = 16          -- EXE 0x8001FA7C..0x8001FACC: vertex colours life, -16, -32, -48
M.MAX_GAP = 12       -- CHOICE: a player not drawn for more than 12 ticks starts with an empty ring

-- Model sequences of club anims 138..141 (core/swing.lua SEQ club10 / 11 / 12 / 13).
M.SPIN_SEQS = {club_spin_cw = true, club_spin_ccw = true, club_spin_end_cw = true, club_spin_end_ccw = true}
M.SPIN_START = {club_spin_cw = true, club_spin_ccw = true}   -- 138 / 139: the rows with action 18
M.VOICE = "spike_voice_132"   -- EXE 0x80066744: 0x8006896C(2) -> table 0x800A5BA0 -> SE 0x84
M.HUM = "club_spin"           -- EXE 0x8009A9C8: SE 0x3D looped (builder/soundexport.py row club_spin)

-- ------------------------------------------------------------------------------------------------ sounds
function M.newSound() return {seq = nil} end
-- One look at the player's swing sequence (SpikeSwingSeq). -> voice (true = play the grunt now), hum (true = the
-- looped SE 61 should be playing). Port-only case: a spin that turns round (core/swing.lua: cw <-> ccw directly; no
-- such vanilla row) gives no new grunt (CHOICE).
function M.soundStep(s, seq)
  local voice = M.SPIN_START[seq] == true and not M.SPIN_START[s.seq or ""]
  s.seq = seq
  return voice, M.SPIN_SEQS[seq] == true
end

-- ------------------------------------------------------------------------------------------------ ring (EXE)
function M.newRing()
  local r = {head = 0, recs = {}}
  for i = 0, M.RING - 1 do r.recs[i] = {tip = {0, 0, 0}, base = {0, 0, 0}, life = 0} end
  return r
end

function M.reset(r)   -- EXE 0x8001F884
  r.head = 0
  for i = 0, M.RING - 1 do r.recs[i].life = 0 end
end

function M.push(r, tip, base)   -- EXE 0x8001F8B0
  r.head = (r.head + 1) % M.RING
  r.recs[r.head] = {tip = {tip[1], tip[2], tip[3]}, base = {base[1], base[2], base[3]}, life = M.LIFE}
end

function M.colours(life)
  local function c(k) local v = life - k * M.STEP return (k == 0 or life > k * M.STEP) and v or 0 end
  return {c(0), c(1), c(2), c(3)}
end

-- EXE 0x8001F954: the quads of one draw (and the ageing). Each quad: {slot = cur record, pts = {cur tip, cur base,
-- prev tip, prev base}, col = {B0, B1, B2, B3}} (blue 0..255, additive).
function M.drawTick(r)
  local out = {}
  local cur = r.head
  local guard = 0
  while r.recs[cur].life > 0 and guard < M.RING do
    guard = guard + 1
    local a = r.recs[cur]
    local prev = (cur + M.RING - 1) % M.RING
    local b = r.recs[prev]
    if b.life <= 0 then
      if a.life < M.KEEP then a.life = 0 end
      break
    end
    out[#out + 1] = {slot = cur, pts = {a.tip, a.base, b.tip, b.base}, col = M.colours(a.life)}
    a.life = a.life - M.DECAY
    if a.life <= 0 then a.life = 0 end
    cur = prev
  end
  return out
end

-- One vanilla tick: push when in anims 138..141, then draw.
function M.tick(r, spinning, tip, base)
  if spinning then M.push(r, tip, base) end
  return M.drawTick(r)
end

function M.copyRing(r)
  local c = {head = r.head, recs = {}}
  for i = 0, M.RING - 1 do local x = r.recs[i]; c.recs[i] = {tip = x.tip, base = x.base, life = x.life} end
  return c
end

-- ------------------------------------------------------------------------------------------------ client state
-- One per drawn player: st = {ring, k = last tick run, quads = that tick's draw, tip / base = last pushed sample}.
function M.newState() return {ring = M.newRing(), k = nil, quads = {}} end

local function lerp3(a, b, f) return {a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f} end

-- Run the ticks up to k (the 30 Hz counter at this frame). tip / base = the blade's world points as drawn now.
-- Several ticks in one frame (under 30 fps): the samples are spread on the line from the last one (CHOICE).
-- A gap of more than MAX_GAP ticks, time going back, or the first look: an empty ring (CHOICE; vanilla's ring is
-- reset when the club is taken out, the glue forgets the state when the club is not drawn).
function M.advance(st, k, spinning, tip, base)
  if st.k == nil or k < st.k or k - st.k > M.MAX_GAP then
    M.reset(st.ring); st.quads = {}; st.k = k - 1; st.tip, st.base = nil, nil
  end
  local n = k - st.k
  for j = 1, n do
    local f = j / n
    local t = st.tip and lerp3(st.tip, tip, f) or tip
    local b = st.base and lerp3(st.base, base, f) or base
    st.quads = M.tick(st.ring, spinning, t, b)
  end
  if n > 0 then st.tip, st.base = {tip[1], tip[2], tip[3]}, {base[1], base[2], base[3]} end
  st.k = k
  return st.quads
end

-- The quads to draw at a fraction `frac` of the tick. smooth false (spike_smooth 0): the tick's own draw, as vanilla.
-- smooth true (CHOICE, drawn between ticks): the next tick is run on a copy with the live blade pushed (when spinning);
-- quads kept by both blend their colours by frac, quads that end fade to 0, and the new quad from the last record to
-- the live blade is drawn with its next-tick colours (its far end follows the drawn blade, so the ribbon reaches it).
-- At frac -> 1 this is the next tick's vanilla draw.
function M.plan(st, frac, smooth, spinning, tip, base)
  if not smooth then return st.quads end
  local c = M.copyRing(st.ring)
  local newSlot
  if spinning then M.push(c, tip, base); newSlot = c.head end
  local nq = M.drawTick(c)
  local bySlot, used = {}, {}
  for _, q in ipairs(st.quads) do bySlot[q.slot] = q end
  local out = {}
  local function mix(a, b)
    local r = {}
    for i = 1, 4 do r[i] = a[i] + (b[i] - a[i]) * frac end
    return r
  end
  for _, q in ipairs(nq) do
    local old = bySlot[q.slot]
    if q.slot == newSlot then
      out[#out + 1] = {slot = q.slot, pts = q.pts, col = q.col, live = true}
    elseif old then
      used[q.slot] = true
      out[#out + 1] = {slot = q.slot, pts = old.pts, col = mix(old.col, q.col)}
    end
  end
  for _, q in ipairs(st.quads) do
    if not used[q.slot] and q.slot ~= newSlot then
      out[#out + 1] = {slot = q.slot, pts = q.pts, col = mix(q.col, {0, 0, 0, 0})}
    end
  end
  return out
end

-- Quads -> triangles as the GPU splits a POLY_G4: (v0, v1, v2) and (v1, v2, v3). Each vertex {pos, blue}.
function M.triangles(quads)
  local tris = {}
  for _, q in ipairs(quads) do
    if q.col[1] > 0 or q.col[2] > 0 or q.col[3] > 0 then
      local p, c = q.pts, q.col
      tris[#tris + 1] = {{p[1], c[1]}, {p[2], c[2]}, {p[3], c[3]}}
      tris[#tris + 1] = {{p[2], c[2]}, {p[3], c[3]}, {p[4], c[4]}}
    end
  end
  return tris
end

return M
