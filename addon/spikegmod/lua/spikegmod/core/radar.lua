-- Monkey Radar (gadget index 2), pure Lua (no GMod API). Glue: spikegmod/input_sv.lua (server tick, signal, rumble
-- hook), weapons/spike_radar.lua (draws, sounds, HUD), spikegmod/camera.lua (the L2 close-up). Docs: docs/radar.md.
-- Every value is the EXE's (SCUS-94423, disassembly build/archive/controlsstudy-scratch/all.asm) unless tagged GUESS
-- or CHOICE. Units: PSX world units (4 per GMod unit), angles 4096 per turn where marked, else GMod degrees.
local M = {}
local floor, sqrt = math.floor, math.sqrt

M.TICK = 1 / 30
M.UNIT = 4                 -- PSX units per GMod unit (builder/apeexport.py scale 0.25)

-- ------------------------------------------------------------------ beam direction
-- EXE 0x80099D70 (per-tick fn): Turn(target, beamDir 0x800F5124, 0x155) = 0x80066C90: rotate about Y by the rate when
-- dot < cos(rate), else copy the target. Target: the right stick's world vector (+0x19C) while the beam is on, Spike's
-- facing (+0x60) when it is off. MEASURED film_2_right.json: (0, 4096) -> (2046, 3548) -> (4094, 6), 30 deg steps,
-- Spike himself does not turn (gadgets_study said he does: wrong).
M.TURN = 0x155                                   -- 4096 per turn
M.TURN_DEG = M.TURN * 360 / 4096                 -- 29.97 deg per tick

local function norm(d) d = d % 360 if d > 180 then d = d - 360 end return d end
M.norm = norm

-- cur, target: yaws in degrees. Returns the new yaw (-180, 180].
function M.turn(cur, target)
  if cur == nil then return norm(target) end
  local diff = norm(target - cur)
  if math.abs(diff) <= M.TURN_DEG then return norm(target) end
  return norm(cur + (diff > 0 and M.TURN_DEG or -M.TURN_DEG))
end

-- ------------------------------------------------------------------ when the radar works / is drawn
-- EXE 0x8007CA48 (beam allowed): HP > 0, game mode not 5 / 6 / 0xB, Spike's main anim not 14 / 15, 27-33, 47 / 48,
-- 66 / 67. Movement core states for those anims (core/movement.lua REACT): 27 hurt_2, 28 hurt, 29 knock, 30 knock_air,
-- 31 knock_land, 32 knock_lie, 33 knock_getup, 47 trip, 48 trip_end. Not ported (no such state in GMod): 14 / 15
-- (ledge hang / climb up), 66 / 67 (wall stop), the game modes.
M.REFUSE_STATES = {hurt_2 = true, hurt = true, knock = true, knock_air = true, knock_land = true, knock_lie = true,
                   knock_getup = true, trip = true, trip_end = true}
-- alive: Spike's HP > 0; anim: the movement core's state name (nil = core off: only HP counts).
function M.allowed(alive, anim)
  return alive == true and not (anim ~= nil and M.REFUSE_STATES[anim])
end

-- EXE 0x8009A4E8: in main anims 56-60 (climb_grab, climb_idle, climb, climb_down_start, climb_down: the climb mode,
-- GMod's ladders, core/anim_state.lua M.ladder) the radar is not drawn (stick, screens, head, beam); the tick still
-- runs (0x8007CA48 does not refuse them). moveType: "ladder" / anything else.
function M.drawn(moveType) return moveType ~= "ladder" end

-- ------------------------------------------------------------------ the signal (EXE 0x8009A1A4, every tick)
-- For each loaded monkey not in state +0x7A in {0, 2, 3} (= free monkeys here):
--   v = monkey - spike + facing / 32 (sra 5: the reference point is 128 units BEHIND Spike; gadgets_study: "ahead",
--       wrong), y = 0; n = normalise(v); d = |v|; dot = (n . beamDir) >> 12; in the cone when dot >= 0xDDC (30 deg).
--   w = 4096 / (trunc(d / 4) + 1) + 2                         d <= 512
--   w = ((dot - 3547) << 12) / (trunc(549 * d / 4) + 1) + 2   d > 512   (gadgets_study: 277, wrong)
-- n = sum of w, at most 32. The monkey with the largest w is remembered (+0x18 / +0x1C).
-- Not ported: with no loaded monkey in the cone, vanilla scans the level's monkey groups that are not loaded and sets
-- n = 1 when one lies in the cone (EXE, list G+0x8238). In GMod every monkey is a loaded entity.
M.CONE = 0xDDC
M.NEAR = 512
M.FAR_K = 549
M.FAR_DOT = 3547
M.BACK_SHIFT = 5
M.CAP = 32

local function rcos(deg) return floor(4096 * math.cos(math.rad(deg)) + 0.5) end
local function rsin(deg) return floor(4096 * math.sin(math.rad(deg)) + 0.5) end
local function trunc(a, b) local q = a / b if q >= 0 then return floor(q) end return -floor(-q) end
M.trunc = trunc

-- Weight of one monkey: dx, dz = v in PSX units (after the facing term), b = beam unit vector (4096). nil = outside.
function M.weight(dx, dz, bx, bz)
  local d = floor(sqrt(dx * dx + dz * dz))
  if d == 0 then return nil end
  local nx, nz = trunc(dx * 4096, d), trunc(dz * 4096, d)
  local dot = floor((nx * bx + nz * bz) / 4096)
  if dot < M.CONE then return nil end
  if d <= M.NEAR then return trunc(4096, trunc(d, 4) + 1) + 2 end
  return trunc((dot - M.FAR_DOT) * 4096, trunc(M.FAR_K * d, 4) + 1) + 2
end

-- spike {x, y} GMod world, facingYaw / beamYaw degrees, monkeys = list of {x, y} GMod world.
-- Returns n (0..32) and the index of the strongest monkey (nil when none is in the cone).
function M.signal(spike, facingYaw, beamYaw, monkeys)
  local sx, sz = floor(spike.x * M.UNIT + 0.5), floor(spike.y * M.UNIT + 0.5)
  local fx, fz = rcos(facingYaw), rsin(facingYaw)
  local bx, bz = rcos(beamYaw), rsin(beamYaw)
  local bfx, bfz = floor(fx / 2 ^ M.BACK_SHIFT), floor(fz / 2 ^ M.BACK_SHIFT)
  local n, best, bestW = 0, nil, nil
  for i, m in ipairs(monkeys) do
    local mx, mz = floor(m.x * M.UNIT + 0.5), floor(m.y * M.UNIT + 0.5)
    local w = M.weight(mx - sx + bfx, mz - sz + bfz, bx, bz)
    if w then
      n = n + w
      if not bestW or w > bestW then best, bestW = i, w end
    end
  end
  if n > M.CAP then n = M.CAP end
  return n, best
end

-- ------------------------------------------------------------------ looks driven by the signal (EXE 0x80099D70)
-- Beam (item 17) colour, the PSX texture modulation (128 = 1.0): n > 0: t0 = 8n + 32 (255 from n = 21) as
-- (t0, t0/2, t0/2); n = 0: 0x202020.
function M.beam_color(n)
  if n <= 0 then return 0x20, 0x20, 0x20 end
  local t0 = n >= 21 and 255 or 8 * n + 32
  return t0, floor(t0 / 2), floor(t0 / 2)
end

-- Beam texture offset in texels: v scrolls 1 per tick (frame & 31, the strip repeats every 32 texels: GAME DATA);
-- n = 0 uses the other 32-texel tile (u + 32).
function M.beam_uv(frame, n)
  return n > 0 and 0 or 32, frame % 32
end

-- Blinking monkey sprite over Spike's head: when frame % (40 - n) < 10 (n > 0 only).
function M.blink(frame, n)
  return n > 0 and frame % (40 - n) < 10
end
M.BLINK = {w = 32, h = 32, dx = -15, dy = -34}   -- PSX screen pixels from the stick tip's screen point (item 2 v40)

-- Screens (item 16) spin: Rx(frame << 7) while the beam is on (one turn per 32 ticks), 0 when off. 4096 per turn.
function M.screen_angle(frame, active)
  return active and (frame * 128) % 4096 or 0
end

-- Sound 38's pitch 0x80087C28(38, handle, 0x1000 + 80 n): playback rate factor.
function M.pitch(n) return (0x1000 + 80 * n) / 0x1000 end

-- Rumble SetRumble(1 = large motor, 40 + 4 n, 2 ticks) on each tick sound 38 was already playing.
M.RUMBLE_TICKS = 2
function M.rumble_value(n) return 40 + 4 * n end

-- Sounds 37 (no signal) / 38 (signal) as the tick sees them. st = {idle = bool, signal = bool} (playing).
-- Returns what to do this tick: {start = name|nil, stop = {names}, pitch = factor|nil, rumble = value|nil}.
--   on, n > 0: stop 37; 38 not playing -> start it (no pitch, no rumble that tick) else pitch + rumble.
--   on, n = 0: stop 38; start 37 if it is not playing.   off: stop both.
function M.audio(st, on, n)
  local out = {stop = {}}
  if on and n > 0 then
    if st.idle then st.idle = false; out.stop[#out.stop + 1] = "radar_idle" end
    if not st.signal then st.signal = true; out.start = "radar_signal"
    else out.pitch = M.pitch(n); out.rumble = M.rumble_value(n) end
  elseif on then
    if st.signal then st.signal = false; out.stop[#out.stop + 1] = "radar_signal" end
    if not st.idle then st.idle = true; out.start = "radar_idle" end
  else
    if st.idle then st.idle = false; out.stop[#out.stop + 1] = "radar_idle" end
    if st.signal then st.signal = false; out.stop[#out.stop + 1] = "radar_signal" end
  end
  return out
end

-- ------------------------------------------------------------------ the radar per tick (server state)
-- st = M.new(facingYaw). inp = {on = beam allowed and right stick held, stickYaw = world yaw of the stick,
-- facing = Spike's facing yaw, spike = {x, y}, monkeys = list of {x, y, ent}}. Sets st.n, st.yaw, st.on, st.target.
function M.new(facing) return {yaw = facing or 0, n = 0, on = false, target = nil, frame = 0} end

function M.step(st, inp)
  st.frame = st.frame + 1
  st.on = inp.on == true
  if st.on then
    st.yaw = M.turn(st.yaw, inp.stickYaw or st.yaw)
    local n, best = M.signal(inp.spike, inp.facing or 0, st.yaw, inp.monkeys or {})
    st.n = n
    if best then st.target = inp.monkeys[best].ent or best end
  else
    st.yaw = M.turn(st.yaw, inp.facing or st.yaw)   -- back toward Spike's facing
    st.n = 0
  end
  return st
end

-- End of the EXE tick: the remembered monkey is forgotten once it is no longer valid (caught: +0x7A == 4 and bit 18
-- of +0x248, 0x8009A17C). valid(target) -> bool.
function M.forget(st, valid)
  if st.target ~= nil and not valid(st.target) then st.target = nil end
end

-- ------------------------------------------------------------------ the in-hand draw (EXE 0x8009A4E8 / 0x8009A574)
-- Hidden in Spike anims 56-60 (climbing): 0x8007CD0C(0). Item 2 (stick) with the hand matrix (bone 14) as is.
-- Item 16 (screen) twice: hand * [Ry(+-0x400) . Rx(a) | t], t = (4, 128, 4) / (4, 128, -64).
-- Head (item 15) and beam (item 17): world [R(beam) | stick tip], tip = hand * item 2 vertex 40 = (2, 205, -25);
-- R is yaw only, the model's -Z (PSX) along the beam, up = world up.
M.SCREENS = {{yaw = 0x400, t = {4, 128, 4}}, {yaw = -0x400, t = {4, 128, -64}}}
M.TIP = {2, 205, -25}
M.HIDE_ANIMS = {56, 57, 58, 59, 60}

-- PSX hand frame -> GMod bone frame: (x, y, z) -> (x, z, -y) (builder/apeexport.py C), scale 0.25 on positions.
local C = {{1, 0, 0}, {0, 0, 1}, {0, -1, 0}}
local function mul(a, b)
  local r = {}
  for i = 1, 3 do
    r[i] = {}
    for j = 1, 3 do r[i][j] = a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j] end
  end
  return r
end
local function tr(a) return {{a[1][1], a[2][1], a[3][1]}, {a[1][2], a[2][2], a[3][2]}, {a[1][3], a[2][3], a[3][3]}} end
M.mul = mul

function M.psx_vec(x, y, z) return {x * 0.25, z * 0.25, -y * 0.25} end

-- PSX rotations (4096 per turn): RotMatrixX 0x80030A30, RotMatrixY 0x80030890 (each m = R . m).
function M.rx(a)
  local c, s = math.cos(a * 2 * math.pi / 4096), math.sin(a * 2 * math.pi / 4096)
  return {{1, 0, 0}, {0, c, -s}, {0, s, c}}
end
function M.ry(a)
  local c, s = math.cos(a * 2 * math.pi / 4096), math.sin(a * 2 * math.pi / 4096)
  return {{c, 0, s}, {0, 1, 0}, {-s, 0, c}}
end

-- Screen i (1, 2) at screen angle a: rotation (3x3, rows) and translation in the GMod hand bone frame.
function M.screen_local(i, a)
  local s = M.SCREENS[i]
  local R = mul(M.ry(s.yaw), M.rx(a))
  return mul(mul(C, R), tr(C)), M.psx_vec(s.t[1], s.t[2], s.t[3])
end

-- Head / beam world yaw (GMod degrees) for a beam yaw: the model's GMod-local -Y is its PSX -Z (C maps (0, 0, -1)
-- to (0, -1, 0)), so the model's yaw is the beam's + 90.
function M.head_yaw(beamYaw) return norm(beamYaw + 90) end

-- ------------------------------------------------------------------ the L2 close-up (camera rig type 3, 0x8004875C)
-- L2 with the radar held (0x800468EC: gadget 2 held and the game in normal play) and a remembered monkey
-- (0x80047E8C) -> on: sound 4, darkening flash, the follow camera (core/camera.lua) runs on the monkey; L2 again ->
-- off: flash, sound 5. No remembered monkey: nothing (no sound). Silent exit when the radar is put away or the monkey
-- is gone. Spike: no stick input while on (0x80060A30 keeps buttons & 0x2F0 only); the beam reads the raw pad, so the
-- radar keeps working.
-- Flash 0x80046978(3, 200, -60): a full-screen subtractive (PSX mode 2) grey rectangle, value 200, 140, 80.
M.FLASH = {ticks = 3, value = 200, step = -60}
function M.flash_value(t)   -- t = ticks since the switch (0-based); nil when over
  if t < 0 or t >= M.FLASH.ticks then return nil end
  return M.FLASH.value + M.FLASH.step * t
end

-- The subject the follow camera tracks (0x80047EE0): the monkey's position with focus y - 128 (PSX y down: 32 GMod
-- units up), face = minus the monkey's facing (so "behind" is in front of the monkey), its velocity.
-- P = PSX position {x, y, z}; fx, fz = the monkey's facing (4096 = unit); vel = PSX per tick.
function M.closeup_input(P, fx, fz, vel)
  return {pos = {x = P.x, y = P.y - 128, z = P.z}, face = {x = -fx, z = -fz}, vel = vel or {x = 0, y = 0, z = 0}}
end

-- 0x8004923C in the close-up: the left stick acts as the D-pad when its magnitude (+0x180) >= 101. lx, ly = the raw
-- signed pad axes (+0xA2 / +0xA3; ly > 0 = pulled toward the player on the PS1 pad: GUESS on the sign convention,
-- the same inversion as the measured look mode). Returns right, left, up, down.
M.STICK_DPAD = 101
function M.closeup_dpad(mag, lx, ly)
  if mag < M.STICK_DPAD then return false, false, false, false end
  return lx > 0, lx < 0, ly > 0, ly < 0
end

-- ------------------------------------------------------------------ HUD: the L2 chip (0x80046BC4)
-- Sprites (table 0x800AF0E0 + 8 i: u, v, w, h, CLUT, tpage): 0 ball, 1 grey L2, 2 green L2, 3 red X, 4 Spike's head,
-- 5 binoculars (look), 6 monkey (radar), 7 slingback. Radar held: the mode icon is 6; the L2 icon is green (2) on
-- ticks with frame & 4 while a monkey is remembered, else grey (1). Positions (PSX screen pixels, y base 0xB8):
M.CHIP_SPRITES = {
  [0] = {u = 216, v = 144, w = 24, h = 22, clut = 0x7CDD, tpage = 0x37},
  [1] = {u = 24, v = 176, w = 22, h = 16, clut = 0x7C5D, tpage = 0x17},
  [2] = {u = 24, v = 176, w = 22, h = 16, clut = 0x7C9D, tpage = 0x17},
  [3] = {u = 120, v = 152, w = 16, h = 16, clut = 0x7E1D, tpage = 0x17},
  [4] = {u = 96, v = 128, w = 18, h = 16, clut = 0x7E1D, tpage = 0x17},
  [5] = {u = 176, v = 128, w = 18, h = 16, clut = 0x7C5D, tpage = 0x17},
  [6] = {u = 136, v = 128, w = 16, h = 16, clut = 0x7E1D, tpage = 0x17},
  [7] = {u = 152, v = 128, w = 17, h = 16, clut = 0x7E5D, tpage = 0x17},
}
M.CHIP_Y = 0xB8
function M.chip(frame, remembered)
  local y = M.CHIP_Y
  return {
    {icon = (remembered and frame % 8 >= 4) and 2 or 1, x = 0x18, y = y},
    {icon = 4, x = 0x19, y = y + 0x10},
    {icon = 6, x = 0x2D, y = y + 0x12},
    {icon = 0, x = 0x18 - 2, y = y + 0xE},
  }
end

-- ------------------------------------------------------------------ the close-up info panel (0x80060448)
-- Positions in PSX screen pixels (384 x 240). Texts via 0x80082288(str, x, y, 2); the font is not exported (CHOICE:
-- a GMod font). Monkey record (table *(0x800B4CF0), stride 0x88, index = monkey +0x7C): name +0x5E, line +0x6A,
-- stats +0x1C (decimal digits: level, speed, attack, alert).
M.PANEL = {
  boxes = {{0x1C, 0x14, 0x50, 0x18}, {0x1C, 0x2C, 0xB0, 0x28}, {0xDC, 0x1C, 0x80, 0x38}, {0x1C, 0xC4, 0x140, 0x18}},
  live = {0x38, 0x18}, name = {0x20, 0x30}, level = {0x3C, 0x40}, line_y = 0xC8, labels_x = 0xE0,
  labels_y = {0x20, 0x30, 0x40},
  cam = {x = 0x20, y = 0x10, w = 24, h = 24, v = 0xA8, clut = 0x75EB, tpage = 0x3A},
  pip = {x = 0x128, dx = 8, y = 0x20, dy = 16, w = 8, h = 16, u = 0x98, v = 0xA0, n = 5,
         clut = {0x796B, 0x792B, 0x79AB}, lit = 0x80, dim = 0x10},
  tile = {u = 0x80, v = 0xA0, clut = 0x77AB, tpage = 0x1A},
}
M.LABELS = {live = "LIVE", level = "Monkey Level", stats = {"Speed", "Attack", "Alert"}}   -- the EXE's words

function M.stats(v)
  v = v or 0
  return {level = floor(v / 1000) % 10, floor(v / 100) % 10, floor(v / 10) % 10, v % 10}
end

-- Blinking camera icon: u 0 on ticks with frame & 0x10, else u 0x18.
function M.cam_u(frame) return (floor(frame / 16) % 2 == 1) and 0 or 0x18 end

-- Pips of stat slot (0-2) with value d: list of {x, y, lit}.
function M.pips(slot, d)
  local p, out = M.PANEL.pip, {}
  for i = 0, p.n - 1 do out[#out + 1] = {x = p.x + p.dx * i, y = p.y + p.dy * slot, lit = i < d} end
  return out
end

-- Panel box (0x80060334): 8 x 8 tiles; u 0x80 first column, 0x90 last, 0x88 between; v 0xA0 / 0xB0 / 0xA8 likewise.
function M.panel_tiles(x, y, w, h)
  local out = {}
  for ty = 0, h - 1, 8 do
    local v = ty == 0 and 0xA0 or (ty + 8 < h and 0xA8 or 0xB0)
    for tx = 0, w - 1, 8 do
      local u = tx == 0 and 0x80 or (tx + 8 < w and 0x88 or 0x90)
      out[#out + 1] = {x = x + tx, y = y + ty, u = u, v = v}
    end
  end
  return out
end

-- ------------------------------------------------------------------ sprite atlas (builder/radar.py writes it)
-- One atlas, two layers: radar_icons (opaque texels) and radar_icons_semi (the PSX semi-transparent texels, drawn
-- with the sprite's blend: mode 0 average, 1 add, 2 subtract, 3 = an opaque primitive: STP texels opaque too). name -> {x, y, w, h, mode}. Must match
-- builder/radar.py ATLAS (builder/tests/test_radar.py checks).
M.ATLAS_W, M.ATLAS_H = 256, 64
M.ATLAS = {
  blink = {0, 0, 32, 32, 1},
  cam0 = {32, 0, 24, 24, 1}, cam1 = {56, 0, 24, 24, 1},
  tiles = {80, 0, 24, 24, 2},
  pip1 = {104, 0, 8, 16, 3}, pip2 = {112, 0, 8, 16, 3}, pip3 = {120, 0, 8, 16, 3},
  chip0 = {128, 0, 24, 22, 1}, chip1 = {152, 0, 22, 16, 0}, chip2 = {176, 0, 22, 16, 0}, chip3 = {200, 0, 16, 16, 0},
  chip4 = {216, 0, 18, 16, 0}, chip5 = {128, 24, 18, 16, 0}, chip6 = {152, 24, 16, 16, 0}, chip7 = {176, 24, 17, 16, 0},
}

return M
