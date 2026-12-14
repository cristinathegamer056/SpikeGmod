-- [helper/spawnfx] Spike's level-entry warp, vanilla (pure Lua: no GMod calls; tests/lua/test_spawn_fx.lua).
-- Static disassembly of research/captures/gadget_net_ram.bin (SCUS-94423 in RAM). Evidence: research/NOTES.md
-- "Level-entry warp". Tags: EXE / GAME DATA / GUESS / CHOICE.
--
-- What vanilla does when a stage starts (EXE):
-- * Level init 0x8005D24C (after the stage objects load, 0x80031B60) calls the game event 0x8007B374(12) (case 12,
--   0x8007B83C): game mode 12, counter G+0x100 (0x800EC2E0) = 30, Spike's y -= 0x200 (512 PSX up: he is held in the
--   air), SetAnim(0x24) = anim 36 (the fall), +0x8C = 0. No voice, no camera call, no other sound.
-- * The level controller 0x80095030 (state 0) takes 1 from the counter per tick; at 0 its state 3 calls event 0
--   (mode 0 = normal play: the fall goes on, he lands). So control is locked 30 ticks (1.0 s).
-- * Mode 12, each tick (0x80061058 -> 0x80068ADC): 0x800689F0 draws Spike ONLY while the counter t < 8, scaled
--   (1 - t/8, 1 + t/2, 1 - t/8) (x, y = height, z; 0x800305B0) with a local offset (0, 32 t, 0) (GUESS: not ported);
--   and while t < 30 the effect 0x8006C92C(t) (centre 0x800B4D88 = Spike's pos with y - 128, set every frame by the
--   particle system 0x80069C4C):
--     every tick: the bolt centre 0x800BAD60 = pos + ((r >> 8) - 128) / 4 (x, z), y - ((r >> 11) + 96);
--     t = 29: sounds 8 + 9 (PlaySe, 2-D);
--     t = 17..29: 2 bolts (0x80070B70(0x800BAD60, 0, 0x101, ((r >> 4) & 0xFF0) + 0x400)); t % 4 == 0: list 0x112;
--     t = 20: 3 tilted rings 0x800B1A8C (delays 0, 2, 4; random direction (r >> 4) & 0xFF0 per axis);
--     t = 18: sphere (r 230 -> 0) + flat glow ring 0x800B1C28 (frame from Spike's rotation vector G+0x60);
--     t = 10: sphere (r 60 -> 240) + ring 0x800B1A38 (delay 4) + sound 12;
--     t =  6: 40 x particle 0x29 + sound 11;
--     t =  1: sound 10.
-- * Mode 13 (event 13, 0x80068B1C -> 0x8006CC28) is the same warp run backwards (counter counting up): the exit.
-- The port runs it on every spawn of a Spike-type player (NOT VANILLA: vanilla only at a stage start). PSX units
-- around the effect centre (x, y DOWN, z), as core/catch_fx.lua.
local F = (SpikeGmod and SpikeGmod.CatchFx) or require("spikegmod/core/catch_fx")
local M = {}

M.TICKS = 30                 -- EXE 0x8007B860: counter 30; 0x80095088 -1 per tick; 0 -> event 0 (control back)
M.SHOW = 8                   -- EXE 0x80068A14: Spike drawn only while the counter < 8
M.LIFT = 512                 -- EXE 0x8007B868: y -= 0x200 (PSX up) for the whole warp; he falls after it
M.CENTRE_UP = 128            -- EXE 0x80069C54: the effect centre 0x800B4D88 = Spike's pos, y - 0x80
M.ANIM = "fall"              -- EXE 0x8007B86C: SetAnim(0x24), anim 36 (core/movement.lua state "fall")
-- Sounds by counter value (EXE 0x8006CA14.. PlaySe, 2-D): builder/soundexport.py names.
M.SOUNDS = {[29] = {"spawn_8", "spawn_9"}, [10] = {"spawn_12"}, [6] = {"spawn_11"}, [1] = {"spawn_10"}}
-- The counter at tick k (0-based ticks since the event): the first effect tick sees 29 (GUESS: whether the
-- controller's -1 or the mode's draw runs first in a frame; it moves everything by one tick at most).
function M.counter(k) return M.TICKS - 1 - k end

-- Control is held for ticks 0 .. 29 (EXE: mode 12 until the counter reaches 0).
function M.holding(k) return k ~= nil and k >= 0 and k < M.TICKS end

-- How Spike is drawn at tick k: nil = normally; {hidden = true}; or {sxz, sy} (EXE 0x80068A40: x / z 0x1000 - t << 9,
-- y 0x1000 + t << 11, / 4096).
function M.draw(k)
  if not M.holding(k) then return nil end
  local t = M.counter(k)
  if t >= M.SHOW then return {hidden = true} end
  if t <= 0 then return nil end
  return {sxz = (4096 - t * 512) / 4096, sy = (4096 + t * 2048) / 4096}
end
-- [s12] The warp-in stretch drawn between ticks (CHOICE, user: the 30 Hz steps looked jerky): k = tick, frac = 0..1
-- into it. One tick behind: from tick k - 1's stretch (counter t + 1) to tick k's (t). The first shown tick (t = 7,
-- the one after hidden) is drawn as is; t = 0 blends from t = 1 toward normal. Hidden / normal ticks as M.draw.
function M.drawSmooth(k, frac)
  local d = M.draw(k)
  if not M.holding(k) then return nil end
  if d and d.hidden then return d end
  local t = M.counter(k)
  local tf = math.min(M.SHOW - 1, t + 1 - math.max(0, math.min(1, frac or 1)))
  if t >= M.SHOW - 1 then tf = t end
  if tf <= 0 then return nil end
  return {sxz = (4096 - tf * 512) / 4096, sy = (4096 + tf * 2048) / 4096}
end
-- [s12] The exit stretch drawn between ticks (CHOICE, user: the 30 Hz steps looked jerky): t = this tick's counter,
-- frac = 0..1 into it; blends from tick t - 1's stretch to tick t's (one tick behind, as spike_smooth elsewhere).
-- The stretch is linear in t, so this is exitDraw's formula at t - 1 + frac. Hidden from t = SHOW, as vanilla.
function M.exitDrawSmooth(t, frac)
  if t == nil or t <= 0 then return nil end
  if t >= M.SHOW then return {hidden = true} end
  local tf = t - 1 + math.max(0, math.min(1, frac or 1))
  return {sxz = (4096 - tf * 512) / 4096, sy = (4096 + tf * 2048) / 4096}
end

local function trunc4(x) if x < 0 then return -math.floor(-x / 4) end return math.floor(x / 4) end

-- One call of 0x8006C92C with counter t (1..29).
local function effectTick(st, t)
  -- the bolt centre 0x800BAD60, relative to the effect centre (pos - 128 y): (dx, 32 - (r >> 11), dz)
  local x = trunc4(math.floor(F.rnd(st) / 256) - 128)
  local y = M.CENTRE_UP - (math.floor(F.rnd(st) / 2048) + 96)
  local z = trunc4(math.floor(F.rnd(st) / 256) - 128)
  st.boltCentre = {x, y, z}
  if t >= 17 and t <= 29 then
    for _ = 1, 2 do F.addBolt(st, math.floor(F.rnd(st) / 256) * 16 + 0x400) end
    if t % 4 == 0 then F.addList(st, 0x112) end
  end
  if t == 20 then
    for i = 0, 2 do
      local v = {}
      for a = 1, 3 do v[a] = math.floor(F.rnd(st) / 256) * 16 end
      F.addRings(st, "burst_tilt", 1, i * 2, v)
    end
  end
  if t == 18 then
    F.addSphere(st, -230)
    -- frame from Spike's rotation vector (0, yaw, 0): the ring lies level. {0, 1, 0} for every yaw (GUESS: yaw 0
    -- gives 0x8001484C a zero vector; the disc has no spin, so only its texture's start angle could differ)
    F.addRings(st, "glow_disc", 1, 0, {0, 1, 0})
  end
  if t == 10 then
    F.addSphere(st, 240)
    F.addRings(st, "burst_grow", 1, 4, nil)
  end
  if t == 6 then
    for _ = 1, 40 do F.addParticle(st, 0x29) end
  end
end

-- A new warp effect (seed = the server's 16-bit seed). Step it with M.step (F.step), one call per 30 Hz tick.
function M.new(seed)
  local st = F.new(seed)
  st.ticks = M.TICKS
  st.onTick = function(s, k)
    local t = M.counter(k)
    if t >= 1 and t <= M.TICKS - 1 then effectTick(s, t) end
  end
  return st
end
M.step, M.done, M.blend = F.step, F.done, F.blend

-- Sounds to start at tick k (names), or nil.
function M.soundsAt(k) return M.SOUNDS[M.counter(k)] end

-- ---------------------------------------------------------------- the exit warp (game mode 13) [helper/victory-warp]
-- Vanilla's warp-out, the end of a stage clear (core/victory.lua): game event 13 (0x8007BC50) = mode 13, counter
-- Spike+0x100 = 0. Mode 13 each tick (0x80061068 -> 0x80068B1C): velocity 0, draw 0x800689F0 with the counter t
-- (Spike drawn only while t < 8, scaled (1 - t/8, 1 + t/2, 1 - t/8): the spawn's stretch, now growing), then while
-- t < 16 the effect 0x8006CC28(t), then t + 1. The counter only counts up: he stays hidden (the level then ends).
-- MEASURED (research copy, slot 9, 2026-12-13): the counter reads 1 on the tick after the event (t = 0 ran there).
--   t = 0, 4:  list 0x112 (t < 8 and t % 4 == 0)
--   t = 1:     4 tilted rings 0x800B1A8C (count 1, delays 0, 2, 4, 6; random direction (r >> 4) & 0xFF0 per axis),
--              sphere(+224: 56 -> 224), ring 0x800B1A38 (count 2, delay 4), the flat glow 0x800B1C28 (count 1, frame
--              from Spike's rotation vector G+0x60) and sound 12
--   t = 7:     40 x particle 0x29, ring 0x800B1990 (count 1, delay 0) and sound 10
-- No bolts and no sounds 8 / 9 / 11 here (those are the spawn's).
M.EXIT_FX = 16               -- EXE 0x80068B48: the effect runs while the counter < 0x10
M.EXIT_SOUNDS = {[1] = {"spawn_12"}, [7] = {"spawn_10"}}   -- EXE 0x8006CD6C / 0x8006CDB4 (PlaySe 12 / 10, 2-D)

-- How Spike is drawn at exit counter t: nil = normally (t <= 0), {sxz, sy} stretched, {hidden = true} from t = 8 on.
function M.exitDraw(t)
  if t == nil or t <= 0 then return nil end
  if t >= M.SHOW then return {hidden = true} end
  return {sxz = (4096 - t * 512) / 4096, sy = (4096 + t * 2048) / 4096}
end

local function exitTick(st, t)
  if t < 8 and t % 4 == 0 then F.addList(st, 0x112) end
  if t == 1 then
    for i = 0, 3 do
      local v = {}
      for a = 1, 3 do v[a] = math.floor(F.rnd(st) / 256) * 16 end
      F.addRings(st, "burst_tilt", 1, i * 2, v)
    end
    F.addSphere(st, 224)
    F.addRings(st, "burst_grow", 2, 4, nil)
    F.addRings(st, "glow_disc", 1, 0, {0, 1, 0})   -- level, as the spawn's (GUESS: same frame note there)
  end
  if t == 7 then
    for _ = 1, 40 do F.addParticle(st, 0x29) end
    F.addRings(st, "column_b", 1, 0, nil)
  end
end

-- The exit effect; its tick k is the counter t (k = 0 = the first mode-13 tick). Step it with M.step.
function M.newExit(seed)
  local st = F.new(seed)
  st.ticks = M.EXIT_FX
  st.onTick = function(s, k) if k >= 0 and k < M.EXIT_FX then exitTick(s, k) end end
  return st
end
function M.exitSoundsAt(t) return M.EXIT_SOUNDS[t] end

M.SCALE = F.SCALE
return M
