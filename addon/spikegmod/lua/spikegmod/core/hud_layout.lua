-- Vanilla monkey-row HUD: layout and show/hide timing. Pure logic (no GMod API), tested in tests/lua/test_hud_layout.lua.
-- Source: Ape Escape (US, SCUS-94423) EXE, read from a RAM dump (research/captures/fossil_field_ram1.bin); see docs/HUD.md.
--   0x8009529C  monkey-row state machine (state 0x800F4DBA, timer 0x800F4DB8), draws only if the level has monkeys
--   0x8005F2E0  monkey-row drawer, called with x = 0x136 (310), y = 0xC0 (192) + slide offset
--   0x80095244  "show": a0 = 0 -> slide in (state 0), a0 = 1 -> visible at once (state 2, hold timer 0)
-- PS1 frame: 384 x 240 (display mode 384; the framebuffer in the VRAM captures is 384 wide), shown on a 4:3 picture,
-- so one PS1 pixel is 320/384 as wide as it is tall. 1 tick = 1/30 s (logic counter 0x800EC350).
local M = {}

M.FRAME_W, M.FRAME_H = 384, 240        -- EXE/MEASURED (VRAM capture)
M.PIXEL_ASPECT = 320 / 384             -- 4:3 picture / 384 x 240
M.ROW_X, M.ROW_Y = 310, 192            -- EXE: 0x80095420 jal 0x8005F2E0 (a0 = 0x136, a1 = 0xC0 + offset)
M.ICON = 32                            -- EXE: SPRT w = h = 0x20
M.ROW_SPAN, M.STEP_MAX = 200, 32       -- EXE: step = 200 / n (integer div), capped at 0x20; icons go LEFT from ROW_X
M.SLIDE, M.SLIDE_STEP, M.HOLD = 40, 2, 40  -- EXE: 0x28 below, -2 per tick in/out, hold 0x28 ticks
M.TICK = 1 / 30                        -- research/NOTES.md (camera): 1 tick = 1/30 s
M.ANIM_PERIOD, M.ANIM_SPLIT = 10, 6    -- EXE: tick % 10 < 6 -> frame v 0x60 (index 2), else v 0x40 (index 1)
M.MAX_ICONS = 20                       -- GUESS: sandbox cap (a vanilla level has a fixed small count)
M.AMMO_LIFT = 0.12                     -- GUESS: fraction of the screen height to lift the row over GMod's ammo panel

-- States (vanilla numbering): 0 start, 1 slide in, 2 hold, 3 slide out, 4 hidden.
function M.new_slider() return {state = 4, timer = 0, acc = 0, offset = nil} end

-- 0x80095244: immediate = false -> start the slide in (also restarts a visible row); true -> visible now.
function M.show(s, immediate)
  if immediate then s.timer, s.state = 0, 2 else s.timer, s.state = M.SLIDE, 0 end
end

-- One logic tick of 0x8009529C. Returns the slide offset in PS1 pixels (0 = in place), or nil when hidden.
function M.tick(s)
  local st = s.state
  if st == 0 then
    s.timer, s.state = M.SLIDE, 1
    return M.SLIDE
  elseif st == 1 then
    s.timer = s.timer - M.SLIDE_STEP
    if s.timer >= 0 then return s.timer end
    s.state, s.timer = 2, M.HOLD
    return 0
  elseif st == 2 then
    s.timer = s.timer - 1
    if s.timer < 0 then s.state, s.timer = 3, M.SLIDE end
    return 0
  elseif st == 3 then
    s.timer = s.timer - M.SLIDE_STEP
    if s.timer < 0 then s.state = 4 end
    local off = M.SLIDE - s.timer
    if off < 0 then off = 0 end
    return off
  end
  return nil
end

-- Advance by dt seconds at the vanilla 30 Hz tick; keeps the last tick's offset in s.offset (nil = hidden).
function M.run(s, dt)
  s.acc = s.acc + math.max(0, math.min(dt or 0, 1))
  while s.acc >= M.TICK do
    s.acc = s.acc - M.TICK
    s.offset = M.tick(s)
  end
  return s.offset
end

function M.anim_frame(tick)
  return (tick % M.ANIM_PERIOD) < M.ANIM_SPLIT and 2 or 1
end

function M.step(n)
  if n <= 0 then return 0 end
  return math.min(math.floor(M.ROW_SPAN / n), M.STEP_MAX)
end

-- How many icons and how many of them "caught" (glass dome) for the sandbox: vanilla shows one icon per monkey of the
-- level goal; here one per monkey caught by this player plus one per free monkey on the map (GUESS mapping), capped.
function M.counts(caught, free)
  caught, free = math.max(0, caught or 0), math.max(0, free or 0)
  local f = math.min(free, M.MAX_ICONS)
  local c = math.min(caught, M.MAX_ICONS - f)
  return c + f, c
end

-- Screen frame for the PS1 picture. anchor "edge" (default): the row keeps its vanilla distance from the RIGHT
-- screen edge (what the recomp's widescreen HUD does); "43": the row stays inside a centred 4:3 picture.
-- Height scale = the 4:3 picture height (screens narrower than 4:3 letterbox it), times user_scale (1 = vanilla).
function M.frame(scrw, scrh, anchor, user_scale)
  local h43 = math.min(scrh, scrw * 3 / 4)
  local sy = h43 / M.FRAME_H * (user_scale or 1)
  local sx = sy * M.PIXEL_ASPECT
  local top = (scrh - h43) / 2
  local right
  if anchor == "43" then right = (scrw + h43 * 4 / 3) / 2 else right = scrw end
  local bottom = top + h43
  return {sx = sx, sy = sy, right = right, bottom = bottom}
end

-- Rectangles for the icons (screen pixels, whole numbers). Index 1 = the rightmost (vanilla icon 0).
-- offset = slide offset in PS1 pixels. lift = extra pixels up (GMod ammo panel). Positions are measured from the
-- picture's right/bottom edge so a bigger user_scale grows the row toward the centre, like the vanilla corner.
function M.monkey_row(n, caught, scrw, scrh, offset, opts)
  opts = opts or {}
  local fr = M.frame(scrw, scrh, opts.anchor, opts.scale)
  local step = M.step(n)
  local out = {}
  local y_psx = M.ROW_Y + (offset or 0)
  local y = math.floor(fr.bottom - (M.FRAME_H - y_psx) * fr.sy - (opts.lift or 0) + 0.5)
  local w, h = math.floor(M.ICON * fr.sx + 0.5), math.floor(M.ICON * fr.sy + 0.5)
  for i = 0, n - 1 do
    local x_psx = M.ROW_X - i * step
    local x = math.floor(fr.right - (M.FRAME_W - x_psx) * fr.sx + 0.5)
    out[#out + 1] = {x = x, y = y, w = w, h = h, caught = i < caught}
  end
  return out
end

-- Texture coordinates in the 64x64 atlas written by builder/hudtex.py (row 0 caught, row 1 free; column = frame).
function M.uv(caught, frame)
  local u0 = (frame == 2) and 0.5 or 0
  local v0 = caught and 0 or 0.5
  return u0, v0, u0 + 0.5, v0 + 0.5
end

-- ============================================================================ cookies, lives, energy chips (helper/health)
-- EXE (docs/health_study.md): cookie drawer 0x8005E4A8 (HUD flags +0x20 bit 0x10, drawn every tick in play, no slide),
-- lives drawer 0x80095690 (bit 8), chip counter 0x8005FD80 (bit 1). Positions are PS1 pixels of the 384 x 240 picture.
M.COOKIE = 32                                        -- EXE: SPRT 0x20 x 0x20, u 0xE0 v 0x60, CLUT 0x367F, tpage 0x0F
M.COOKIE_POS = {{18, 54}, {26, 43}, {36, 33}, {48, 26}, {61, 22}}   -- EXE table 0x800B01E0 (s8 x, y), cookie 0 first
M.FLAME = {x = 24, y = 38, w = 71, h = 63}           -- EXE 0x8005E580: SPRT 71 x 63, u 0x80 v 0x40, CLUT 0x7A2B, tpage 0x1A
M.SHIRT = {x = 20, y = 192, w = 32, h = 32}          -- EXE 0x8005F5FC (a1 = 0xC0 + offset): u 0xC0 v 0x60, CLUT 0x3AFF
M.LIVES_X, M.LIVES_NUM_X, M.LIVES_Y = 52, 76, 200    -- EXE 0x800957D0 ("x" glyph), 0x80095864 (number), y 0xC8
M.DIGIT = 24                                         -- EXE 0x8005F770: SPRT 0x18 x 0x18, tpage 0x1D, CLUT 0x7C37
M.LIFE_GAIN = 52                                     -- EXE 0x80095644: +0x10 = 0x34 when a life is gained
M.CHIP_X = {166, 186}                                -- EXE 0x8005FEB4 / 0x8005FED4: tens, ones
M.CHIP_HOLD_Y, M.CHIP_DIGIT_DY = 30, 8               -- EXE 0x8005FE84 (0x1E), digits drawn at y + 8
M.CHIP_Y_TABLE = {[0] = -20, -10, 0, 5, 10, 15, 20, 25, 30, 25, 23, 25, 30, 26, 30, 26, 30}  -- EXE 0x800B0200 (s8)
M.CHIP_END, M.CHIP_OUT = 91, 81                      -- EXE 0x8005FE48 (0x5B: done), 0x8005FE50 (0x51: slide up 4/tick)
M.CHIP_PENDING_TICKS = 3                             -- EXE 0x8005FDD0: one pending chip counted every 3 ticks

-- Left/top of the picture and its scale. anchor "edge": the screen's left/top edges (the cookies keep their vanilla
-- distance from the top-left corner); "43": a centred 4:3 picture. cx = the picture's centre (chip counter).
function M.frame_tl(scrw, scrh, anchor, user_scale)
  local h43 = math.min(scrh, scrw * 3 / 4)
  local sy = h43 / M.FRAME_H * (user_scale or 1)
  local sx = sy * M.PIXEL_ASPECT
  local top = (scrh - h43) / 2
  local left = (anchor == "43") and (scrw - h43 * 4 / 3) / 2 or 0
  return {sx = sx, sy = sy, left = left, top = top, bottom = top + h43, cx = scrw / 2}
end

local function rect(x, y, w, h)
  return {x = math.floor(x + 0.5), y = math.floor(y + 0.5), w = math.floor(w + 0.5), h = math.floor(h + 0.5)}
end

-- Cookie stack: the flame plate first, then cookies 0 .. hp-1 (EXE draw order: the plate is linked last into the
-- ordering table, so it is drawn first; later cookies on top).
function M.cookies(hp, scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame_tl(scrw, scrh, opts.anchor, opts.scale)
  local function at(px, py, w, h, what)
    local r = rect(fr.left + px * fr.sx, fr.top + py * fr.sy, w * fr.sx, h * fr.sy)
    r.what = what
    return r
  end
  local out = {at(M.FLAME.x, M.FLAME.y, M.FLAME.w, M.FLAME.h, "flame")}
  for i = 1, math.max(0, math.min(hp or 0, #M.COOKIE_POS)) do
    local p = M.COOKIE_POS[i]
    out[#out + 1] = at(p[1], p[2], M.COOKIE, M.COOKIE, "cookie")
  end
  return out
end

-- Glyph index in the digit sheet (EXE 0x8005F770): d = -1 -> 10 ("x"), else (d + 9) % 10 (the sheet starts at "1").
function M.glyph(d)
  if d == -1 then return 10 end
  return (d + 9) % 10
end

-- Decimal digits without leading zeros (EXE 0x8005F87C, from 1000 down; one digit per 24 px).
function M.digits(n)
  n = math.max(0, math.floor(n))
  local out, div = {}, 1000
  while div >= 1 do
    if n >= div or div == 1 then out[#out + 1] = math.floor(n / div) % 10; n = n % div end
    div = math.floor(div / 10)
  end
  return out
end

-- Lives: life-gain counter (0x80095690): one step per tick; returns value to draw (or nil = not drawn this tick)
-- and the y jitter in PS1 px. lives = G+0x13C (vanilla shows lives - 1).
function M.lives_tick(g, lives)
  if g.gain and g.gain ~= 0 then
    g.gain = g.gain - 1
    local c = g.gain
    if c < 9 then return lives - 1, -1 + 2 * (c % 2) end        -- new number, 1-px jitter (y 199 / 201)
    if c < 26 then
      if math.floor(c / 2) % 2 == 1 then return lives - 2, 0 end  -- old number, 2 on / 2 off
      return nil, 0
    end
    return lives - 2, 0                                         -- old number
  end
  return lives - 1, 0
end

-- Lives row rectangles for slide offset off (PS1 px), the value to show (nil = number hidden) and jitter.
-- Anchored to the left and bottom edges.
function M.lives_row(value, jitter, off, scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame_tl(scrw, scrh, opts.anchor, opts.scale)
  local function at(px, py, w, h)
    return rect(fr.left + px * fr.sx, fr.bottom - (M.FRAME_H - py) * fr.sy, w * fr.sx, h * fr.sy)
  end
  local out = {}
  local s = at(M.SHIRT.x, M.SHIRT.y + off, M.SHIRT.w, M.SHIRT.h); s.what = "shirt"; out[#out + 1] = s
  local x = at(M.LIVES_X, M.LIVES_Y + off, M.DIGIT, M.DIGIT); x.what = "digit"; x.glyph = M.glyph(-1); out[#out + 1] = x
  if value then
    for k, d in ipairs(M.digits(value)) do
      local r = at(M.LIVES_NUM_X + (k - 1) * M.DIGIT, M.LIVES_Y + off + jitter, M.DIGIT, M.DIGIT)
      r.what = "digit"; r.glyph = M.glyph(d); out[#out + 1] = r
    end
  end
  return out
end

-- Energy chip counter (0x8005FD80 + show 0x800958C0). State: timer (91 = hidden), pending, sub (3-tick counter).
-- on = HUD flag bit 1 (the drawer runs only while it is set; it clears it when the counter is done).
function M.new_chips() return {timer = M.CHIP_END, pending = 0, sub = 0, on = false} end

-- A pickup of n chips (EXE 0x80078B54: HUD +2 = n, +3 = 3, then 0x800958C0(0)).
function M.chips_show(s, n)
  if n then s.pending, s.sub = n, M.CHIP_PENDING_TICKS end
  s.on = true
  if s.timer < 14 then return end              -- still sliding in: keep going
  if s.timer < 80 then s.timer = 8 else s.timer = 0 end
end

-- One tick. chips = the counter after the pickup (G+0x168). Returns nil when hidden, else
-- {tens, ones, y_tens, y_ones, sound = true when a further pending chip is counted (sound 122)}.
function M.chips_tick(s, chips)
  if not s.on then return nil end
  local sound = false
  if s.pending > 0 then
    s.sub = s.sub - 1
    if s.sub <= 0 then
      s.sub = M.CHIP_PENDING_TICKS
      s.pending = s.pending - 1
      if s.pending ~= 0 then sound = true end
    end
  end
  local t = s.timer
  if t >= M.CHIP_END then s.on = false return nil end   -- 0x80095924 clears the flag
  local v = (chips - s.pending + 100) % 100
  local yt, yo
  if t >= M.CHIP_OUT then yt = M.CHIP_HOLD_Y - (t - 80) * 4; yo = yt
  elseif t >= 15 then yt, yo = M.CHIP_HOLD_Y, M.CHIP_HOLD_Y
  else yt, yo = M.CHIP_Y_TABLE[t + 2], M.CHIP_Y_TABLE[t] end
  s.timer = t + 1
  return {tens = math.floor(v / 10), ones = v % 10, y_tens = yt, y_ones = yo, sound = sound}
end

-- Chip digits as rectangles, anchored to the top edge and the horizontal centre of the screen.
function M.chips_rects(c, scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame_tl(scrw, scrh, opts.anchor, opts.scale)
  local function at(px, py)
    return rect(fr.cx + (px - M.FRAME_W / 2) * fr.sx, fr.top + py * fr.sy, M.DIGIT * fr.sx, M.DIGIT * fr.sy)
  end
  local a = at(M.CHIP_X[1], c.y_tens + M.CHIP_DIGIT_DY); a.what = "digit"; a.glyph = M.glyph(c.tens)
  local b = at(M.CHIP_X[2], c.y_ones + M.CHIP_DIGIT_DY); b.what = "digit"; b.glyph = M.glyph(c.ones)
  return {a, b}
end

-- Health atlas written by builder/hudtex.py (256 x 128): pixel rectangles {x, y, w, h}.
M.HEALTH_ATLAS_W, M.HEALTH_ATLAS_H = 256, 128
M.HEALTH_ATLAS = {flame = {0, 0, 71, 63}, cookie = {72, 0, 32, 32}, shirt = {72, 32, 32, 32}, digits = {104, 0, 72, 96}}

-- UVs of an atlas piece; for "digit", glyph g in a 3-wide grid of 24 px cells (EXE: u = (g % 3) * 24, v = (g / 3) * 24).
function M.health_uv(what, glyph)
  local W, H = M.HEALTH_ATLAS_W, M.HEALTH_ATLAS_H
  local r
  if what == "digit" then
    local d = M.HEALTH_ATLAS.digits
    r = {d[1] + (glyph % 3) * M.DIGIT, d[2] + math.floor(glyph / 3) * M.DIGIT, M.DIGIT, M.DIGIT}
  else
    r = M.HEALTH_ATLAS[what]
  end
  return r[1] / W, r[2] / H, (r[1] + r[3]) / W, (r[2] + r[4]) / H
end

-- ============================================================================ slingback ammo panel (helper/ammohud)
-- EXE (docs/slingback.md "Ammo panel"): drawer 0x800813D8, called every tick from 0x800816F4 only while the held gadget
-- (Spike +0xF2) is 3 = the slingback; number drawer 0x800819E8; slide x = 0x800F51B8 (+0x98), flag +0x9C.
-- Picking the slingback from another gadget (0x8007AC64 -> 0x8007ADB4): +0x9C = 1, x = 400, ammo type = 0 (normal).
-- Per tick the panel is drawn at x, then x = x - 10, or 300 once x < 310: it slides in from the right in 10 ticks
-- (400, 390, ..., 310, 300, 300, ...). The slide-out branch (+0x9C <= 0) is never reached: the only writer of -1
-- (0x8008160C) runs inside the drawer, which runs only with the slingback held; putting it away just stops the drawing.
-- Rows k = 0 normal, 1 explosive, 2 homing at y = 90 + 12 k: icon 16 x 16 at x + 21; count at (x + 37, y + 3): normal
-- = infinity glyph 16 x 11, others two digits 8 x 11 (leading zero kept), 8 px apart; the selected row gets a 48 x 16
-- bar at x + 14 drawn twice (semi mode 0 layer, then a subtract layer). Everything is one ordering-table slot, so the
-- PS1 draws it in REVERSE order of adding: rows 2, 1, 0; per row the bar (subtract, then semi), the count, the icon.
M.SLING_X_IN, M.SLING_X_START, M.SLING_X_STEP = 300, 400, 10   -- EXE 0x800815B0..0x800815C4, 0x8007ADC4 (0x190)
M.SLING_X_SNAP = 310                                           -- EXE 0x800815B4: slti 0x136
M.SLING_Y0, M.SLING_DY = 90, 12                                -- EXE 0x800813E8 (s1 = 0x5A), 0x80081594 (+0xC)
M.SLING_ICON_DX, M.SLING_BAR_DX, M.SLING_NUM_DX = 21, 14, 37   -- EXE 0x80081478, 0x80081468, 0x800814C8 (+0x25)
M.SLING_NUM_DY, M.SLING_DIGIT_W, M.SLING_DIGIT_H = 3, 8, 11    -- EXE 0x800814E0, 0x80081ADC (w 8, h 0xB), 0x80081B30
M.SLING_ICON, M.SLING_BAR_W, M.SLING_BAR_H, M.SLING_INF_W = 16, 48, 16, 16   -- EXE 0x80081490, 0x80081418, 0x80081A28

function M.sling_new() return {x = nil, acc = 0} end

-- The slingback was picked from another gadget (0x8007ADB4).
function M.sling_select(s) s.x, s.acc, s.draw = M.SLING_X_START, 0, nil end

-- One tick of 0x80081598: returns the x drawn this tick, then moves it.
function M.sling_tick(s)
  local x = s.x
  if x == nil then return nil end
  if x < M.SLING_X_SNAP then s.x = M.SLING_X_IN else s.x = x - M.SLING_X_STEP end
  return x
end

-- Advance by dt seconds at 30 Hz; keeps the last drawn x in s.draw.
function M.sling_run(s, dt)
  s.acc = s.acc + math.max(0, math.min(dt or 0, 1))
  while s.acc >= M.TICK do
    s.acc = s.acc - M.TICK
    s.draw = M.sling_tick(s)
  end
  if s.draw == nil then s.draw = s.x end
  return s.draw
end

-- Rectangles of the panel in DRAW order. ammoType 0..2 (0x800F51C0), n1 / n2 = explosive / homing counts (0x800F51C1 /
-- C2, u8; drawn as tens and ones: shown capped to 0..99, CHOICE for counts the vanilla cap 9 never reaches), x = the
-- panel x in PS1 px. Anchored like the monkey row (right / bottom edges of the picture, M.frame).
-- Each rect: {x, y, w, h, what = "icon" | "digit" | "inf" | "hl_semi" | "hl_sub", glyph = icon index or digit,
-- blend = "sub" for the subtract layer}.
function M.sling_rects(ammoType, n1, n2, xp, scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame(scrw, scrh, opts.anchor, opts.scale)
  local function at(px, py, w, h, what, glyph)
    local r = rect(fr.right - (M.FRAME_W - px) * fr.sx, fr.bottom - (M.FRAME_H - py) * fr.sy, w * fr.sx, h * fr.sy)
    r.what, r.glyph = what, glyph
    return r
  end
  local added = {}
  local counts = {[1] = n1 or 0, [2] = n2 or 0}
  for k = 0, 2 do
    local y = M.SLING_Y0 + M.SLING_DY * k
    added[#added + 1] = at(xp + M.SLING_ICON_DX, y, M.SLING_ICON, M.SLING_ICON, "icon", k)
    local nx, ny = xp + M.SLING_NUM_DX, y + M.SLING_NUM_DY
    if k == 0 then
      added[#added + 1] = at(nx, ny, M.SLING_INF_W, M.SLING_DIGIT_H, "inf")
    else
      local n = math.max(0, math.min(99, math.floor(counts[k])))
      added[#added + 1] = at(nx, ny, M.SLING_DIGIT_W, M.SLING_DIGIT_H, "digit", math.floor(n / 10))
      added[#added + 1] = at(nx + M.SLING_DIGIT_W, ny, M.SLING_DIGIT_W, M.SLING_DIGIT_H, "digit", n % 10)
    end
    if k == ammoType then
      added[#added + 1] = at(xp + M.SLING_BAR_DX, y, M.SLING_BAR_W, M.SLING_BAR_H, "hl_semi")
      local b = at(xp + M.SLING_BAR_DX, y, M.SLING_BAR_W, M.SLING_BAR_H, "hl_sub"); b.blend = "sub"
      added[#added + 1] = b
    end
  end
  local out = {}
  for i = #added, 1, -1 do out[#out + 1] = added[i] end
  return out
end

-- Atlas written by builder/hudtex.py sling_atlas (128 x 64), pixel rectangles {x, y, w, h}.
M.SLING_ATLAS_W, M.SLING_ATLAS_H = 128, 64
M.SLING_ATLAS = {icon = {0, 0}, hl_semi = {0, 16, 48, 16}, hl_sub = {0, 32, 48, 16}, digits = {64, 0},
                 inf = {80, 22, 16, 11}}   -- digits sheet: d at (d % 4) * 8, (d // 4) * 11; infinity at u 0x10 v 0x96

function M.sling_uv(what, glyph)
  local A, r = M.SLING_ATLAS
  if what == "icon" then
    r = {A.icon[1] + glyph * M.SLING_ICON, A.icon[2], M.SLING_ICON, M.SLING_ICON}
  elseif what == "digit" then
    r = {A.digits[1] + (glyph % 4) * M.SLING_DIGIT_W, A.digits[2] + math.floor(glyph / 4) * M.SLING_DIGIT_H,
         M.SLING_DIGIT_W, M.SLING_DIGIT_H}
  else
    r = A[what]
  end
  local W, H = M.SLING_ATLAS_W, M.SLING_ATLAS_H
  return r[1] / W, r[2] / H, (r[1] + r[3]) / W, (r[2] + r[4]) / H
end

-- ============================================================================ gadget cross + air meter (helper/gadgethud)
-- The four face buttons with their gadgets, top right (docs/HUD.md "Gadget cross"). EXE (static disassembly of the RAM
-- dump research/captures/fossil_field_ram1.bin; the same drawer runs on the gadget menu page, docs/gadget_menu.md):
--   HUD dispatcher 0x8005E2F8: flag 0x20 of HUD +0x20 -> 0x80081664 every tick in play. The flag is set with 0x10 and 2
--   (= 0x32) at level start (0x80031CEC, 0x8009B9A8) and only cleared with every flag (0x8007B828, 0x8007BBDC,
--   0x8009B850: scene changes); no slide, no fade, no timer: the cross is always there in play.
--   0x80081664: Spike swimming (0x80068B7C: anim 70 / 71 / 73 / 74 / 76) -> the air meter 0x80081180 INSTEAD, return;
--   0x80066F50 == 0 (Spike mode G+0x150 in 1, 2, 3, 9, 11: level vehicles / scene events, none in the sandbox) -> nothing;
--   held gadget (Spike +0xF2) == 9 (none, set at level init 0x8007B310) -> nothing; held == 3 -> the slingback panel
--   0x800813D8 first (above); then per slot k = 0..3 (triangle, square, circle, cross; slots 0x800F51A8, centres
--   table 0x800B2234): the gadget icon if the slot is not empty (0xFF): SPRT 0x65 (raw, opaque) 32 x 32 at
--   (x - 16, y - 17), 3 px lower (y - 14) when it is the held gadget, tpage 0x1E, uv + CLUT from table 0x800B2254;
--   then the button symbol, always: SPRT 0x67 (semi mode 0) 32 x 32 at (x - 16, y - 16), tpage 0x1D,
--   u = (k % 2) 64 + 32 if the slot holds the held gadget, v = 0x40 + (k / 2) 32, CLUT 0x7877 + 0x40 k.
--   Then the halo if the held gadget is in a slot: 48 x 48 SPRT 0x67 tpage 0x1D mode 1 (add), uv 0x50C0, CLUT 0x363F,
--   at pos = ((pos + target) >> 1) per tick, target = (x - 24, y - 23) of the held slot, pos at 0x800F51B4 (shared
--   with the menu page), snapped to the target at level init (0x8008197C from 0x8007B33C).
--   All in one ordering-table slot: drawn in REVERSE order of adding (halo, button 3, icon 3, ..., button 0, icon 0).
M.CROSS = {[0] = {312, 40}, {286, 56}, {338, 56}, {312, 72}}   -- EXE table 0x800B2234 (s16 x, y)
M.HALO_DX, M.HALO_DY = 24, 23                                   -- EXE 0x800818B0 (-0x18), 0x800818B4 (-0x17)
M.ICON_DY, M.ICON_DY_HELD = 17, 14                              -- EXE 0x80081790 (-0x11), 0x80081794 (-0xE)
-- Air meter 0x80081180 (while swimming): the dial SPRT 0x67 64 x 64 at (280, 28), tpage 0x1A mode 1 (add), uv 0x00C0,
-- CLUT 0x766B; then one POLY_F4 (code 0x28, opaque) per 15 air (air = HUD +0x18 = 0x800F4DC8, 600 max): ring
-- segment between radius 12 and 28 around (312, 60), angle a .. a + 0x40 from a = -0x800 (left), the PS1 angle
-- turning down then right (x = 312 + r cos a >> 12, y = 60 - r sin a >> 12, rsin / rcos table 0x800A9DB0 =
-- round(4096 sin)). Colour by air: < 150 red 0xFF0000, < 300 yellow 0xFFFF00, else blue 0x3030FF (fp at 0x80081248).
-- The dial is added before the ring, so it is drawn on top of it.
M.DIAL = {x = 280, y = 28, w = 64, h = 64}                      -- EXE 0x800811D8 (0x118), 0x800811E0 (0x1C), 0x40
M.RING_CX, M.RING_CY, M.RING_R0, M.RING_R1 = 312, 60, 12, 28    -- EXE 0x800812E8 (0x138), 0x80081284 (0x3C), 3*4, 7*4
M.RING_A0, M.RING_DA, M.RING_STEP = -0x800, 0x40, 15            -- EXE 0x80081260, 0x8008128C, 0x80081390
M.AIR_RED, M.AIR_YELLOW = 150, 300                              -- EXE 0x80081240 (0x96), 0x80081250 (0x12C)
M.AIR_COLOURS = {red = {255, 0, 0}, yellow = {255, 255, 0}, blue = {48, 48, 255}}
-- Menu atlas (builder/hudtex.py MENU_POS): the cross shares the gadget menu's sprites; the dial is two layers
-- (opaque texels / additive STP texels) at dial / dial_add.
M.MENU_ATLAS_W, M.MENU_ATLAS_H = 512, 128
M.MENU_A = {icons = {0, 0}, buttons = {0, 32}, halo = {288, 32}, dial = {384, 0}, dial_add = {448, 0}}

-- Which element 0x80081664 draws this tick: "air", "cross" or nil. info: {swimming, mode_ok (0x80066F50: false in
-- the vanilla scene modes; the sandbox has none), held = class of the held gadget or nil (vanilla 9 = none)}.
function M.cross_mode(info)
  if info.swimming then return "air" end
  if info.mode_ok == false then return nil end
  if info.held == nil then return nil end
  return "cross"
end

-- Halo target for the held gadget (nil when it is in no slot: no halo, EXE 0x800818D0) and one 30 Hz ease step.
function M.halo_target(slots, held)
  for i = 0, 3 do
    if held ~= nil and slots[i] == held then return {M.CROSS[i][1] - M.HALO_DX, M.CROSS[i][2] - M.HALO_DY} end
  end
  return nil
end
function M.halo_step(pos, target)
  pos[1] = math.floor((pos[1] + target[1]) / 2)   -- sra 1 = floor for negative sums too
  pos[2] = math.floor((pos[2] + target[2]) / 2)
  return pos
end

-- The cross's sprites in DRAW order (PS1 pixels of the 384 x 240 picture). slots = {[0..3] = class}, held = class,
-- halo = {x, y} or nil, indexOf(class) = gadget index 0..9 (icon table) or nil. Items as gadget_menu.lua M.layout:
-- {kind = "add" | "normal", x, y, w, h, ax, ay (menu atlas), atlas = "menu", space = "cross", what, slot}.
function M.cross_items(slots, held, halo, indexOf)
  local out = {}
  local A = M.MENU_A
  if halo then
    out[#out + 1] = {kind = "add", x = halo[1], y = halo[2], w = 48, h = 48, ax = A.halo[1], ay = A.halo[2],
                     atlas = "menu", space = "cross", what = "halo"}
  end
  for i = 3, 0, -1 do
    local P = M.CROSS[i]
    local g = slots[i]
    local isHeld = g ~= nil and g == held
    out[#out + 1] = {kind = "normal", x = P[1] - 16, y = P[2] - 16, w = 32, h = 32,
                     ax = A.buttons[1] + 64 * i + (isHeld and 32 or 0), ay = A.buttons[2], atlas = "menu", space = "cross",
                     what = "button", slot = i}
    local k = g ~= nil and indexOf(g) or nil
    if k then
      out[#out + 1] = {kind = "normal", x = P[1] - 16, y = P[2] - (isHeld and M.ICON_DY_HELD or M.ICON_DY), w = 32,
                       h = 32, ax = A.icons[1] + 32 * k, ay = A.icons[2], atlas = "menu", space = "cross",
                       what = "slot_icon", slot = i}
    end
  end
  return out
end

-- PS1 rsin / rcos (EXE 0x8002FB50 / 0x8002FC20, table 0x800A9DB0 = round(4096 sin), 4096 = one turn).
local function rsin(a) local v = math.sin(a * math.pi / 2048) * 4096 return v >= 0 and math.floor(v + 0.5) or -math.floor(-v + 0.5) end
local function rcos(a) return rsin(a + 1024) end
M.rsin, M.rcos = rsin, rcos
local function sra12(v) return math.floor(v / 4096) end

function M.air_colour(air)
  if air < M.AIR_RED then return M.AIR_COLOURS.red end
  if air < M.AIR_YELLOW then return M.AIR_COLOURS.yellow end
  return M.AIR_COLOURS.blue
end

-- The air meter in DRAW order: ring quads first (each {what = "ring", poly = 4 {x, y} in screen-clockwise order,
-- colour}), then the dial's opaque and additive layers.
function M.air_items(air)
  air = math.max(0, math.floor(air or 0))
  local out, col = {}, M.air_colour(air)
  local a = M.RING_A0
  local function pt(r, s, c) return {M.RING_CX + sra12(c * r), M.RING_CY - sra12(s * r)} end
  local s0, c0 = rsin(a), rcos(a)
  local n = 0
  while n < air do                          -- do { ... } while ((n += 15) < air), skipped when air <= 0
    a = a + M.RING_DA
    local s1, c1 = rsin(a), rcos(a)
    -- vertices as the EXE writes them: outer old, inner old, outer new, inner new; as a polygon (y down, clockwise):
    -- outer old, inner old, inner new, outer new (the angle turns counter-clockwise on screen)
    out[#out + 1] = {what = "ring", colour = col,
                     poly = {pt(M.RING_R1, s0, c0), pt(M.RING_R0, s0, c0), pt(M.RING_R0, s1, c1), pt(M.RING_R1, s1, c1)}}
    s0, c0 = s1, c1
    n = n + M.RING_STEP
  end
  local D, A = M.DIAL, M.MENU_A
  out[#out + 1] = {kind = "normal", x = D.x, y = D.y, w = D.w, h = D.h, ax = A.dial[1], ay = A.dial[2], atlas = "menu",
                   space = "cross", what = "dial"}
  out[#out + 1] = {kind = "add", x = D.x, y = D.y, w = D.w, h = D.h, ax = A.dial_add[1], ay = A.dial_add[2],
                   atlas = "menu", space = "cross", what = "dial_add"}
  return out
end

-- Screen mapping of the cross (top-right corner): x keeps its vanilla distance from the right edge (anchor "edge", as
-- the monkey row and the slingback panel) or from the 4:3 picture's right edge ("43"); y from the picture's top. With
-- scale 1 this is gadget_menu.lua's "cross" space exactly. Both edges are rounded (pixel-crisp, no seams).
function M.cross_mapper(scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame(scrw, scrh, opts.anchor, opts.scale)
  local top = (scrh - math.min(scrh, scrw * 3 / 4)) / 2
  local function X(px) return fr.right - (M.FRAME_W - px) * fr.sx end
  local function Y(py) return top + py * fr.sy end
  local rectOf = function(it)
    local x0, y0 = math.floor(X(it.x) + 0.5), math.floor(Y(it.y) + 0.5)
    local x1, y1 = math.floor(X(it.x + it.w) + 0.5), math.floor(Y(it.y + it.h) + 0.5)
    return x0, y0, x1 - x0, y1 - y0
  end
  local pointOf = function(p) return X(p[1]), Y(p[2]) end
  return rectOf, pointOf
end

-- GMod's kill feed y (fraction of the screen) just below the drawn cross / air dial rects (user decision 2026-12-10;
-- CHOICE 8 px gap). Never moves it up; unchanged when nothing is drawn.
function M.killfeed_y(rects, scrh, y)
  local bottom
  for _, r in ipairs(rects or {}) do
    local b = r.y + r.h
    if not bottom or b > bottom then bottom = b end
  end
  if not bottom or not scrh or scrh <= 0 then return y end
  return math.max(y, (bottom + 8) / scrh)
end

-- ============================================================================ room for the gamemode HUDs (helper/racehud)
-- Screen rects the vanilla top-right elements can cover, so Spike Race / Monkey Hunt text never sits under them (bug
-- 2026-12-10: the race position "2nd / of 2 / Gates 0 / 4" was drawn under the gadget cross at 1280x720).
-- Cross: the union of every sprite 0x80081664 can draw (buttons, slot icons held or not, the halo at any slot: it eases
-- between slot targets, so it stays inside their union) and the air dial that replaces it while swimming. Fixed
-- (not the frame's held gadget) so a layout placed around it does not jump when the gadget changes.
function M.cross_bounds_psx()
  local x0, y0, x1, y1 = M.DIAL.x, M.DIAL.y, M.DIAL.x + M.DIAL.w, M.DIAL.y + M.DIAL.h
  local function add(ax, ay, bx, by)
    x0, y0, x1, y1 = math.min(x0, ax), math.min(y0, ay), math.max(x1, bx), math.max(y1, by)
  end
  for i = 0, 3 do
    local P = M.CROSS[i]
    add(P[1] - 16, P[2] - 16, P[1] + 16, P[2] + 16)                                   -- button
    add(P[1] - 16, P[2] - M.ICON_DY, P[1] + 16, P[2] - M.ICON_DY_HELD + 32)          -- icon, held or not
    add(P[1] - M.HALO_DX, P[2] - M.HALO_DY, P[1] - M.HALO_DX + 48, P[2] - M.HALO_DY + 48)   -- halo at this slot
  end
  return {x = x0, y = y0, w = x1 - x0, h = y1 - y0}
end

-- The cross / air dial bounds on screen (same mapping as the drawn sprites, cross_mapper).
function M.cross_bounds(scrw, scrh, opts)
  local rectOf = M.cross_mapper(scrw, scrh, opts)
  local x, y, w, h = rectOf(M.cross_bounds_psx())
  return {x = x, y = y, w = w, h = h}
end

-- The slingback panel's bounds on screen: in place (x = SLING_X_IN) up to the picture's right edge (it slides in
-- from there), rows 0..2 with their bar.
function M.sling_bounds(scrw, scrh, opts)
  opts = opts or {}
  local fr = M.frame(scrw, scrh, opts.anchor, opts.scale)
  local px0 = M.SLING_X_IN + math.min(M.SLING_BAR_DX, M.SLING_ICON_DX)
  local py0, py1 = M.SLING_Y0, M.SLING_Y0 + 2 * M.SLING_DY + math.max(M.SLING_BAR_H, M.SLING_ICON)
  return rect(fr.right - (M.FRAME_W - px0) * fr.sx, fr.bottom - (M.FRAME_H - py0) * fr.sy,
    (M.FRAME_W - px0) * fr.sx, (py1 - py0) * fr.sy)
end

function M.rects_overlap(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function hits(r, avoid)
  for _, a in ipairs(avoid or {}) do if M.rects_overlap(r, a) then return true end end
  return false
end

local function on_screen(r, scrw, scrh)
  return r.x >= 0 and r.y >= 0 and r.x + r.w <= scrw and r.y + r.h <= scrh
end

-- A right-aligned block of text lines in the top-right corner, kept clear of the avoid rects (CHOICE layout, NOT
-- VANILLA: the gamemodes are ours). sizes = {{w, h}, ...} top to bottom (measured text sizes); opts.right = margin
-- from the right edge (default 40), opts.top = wanted top y (default 4% of the height, the old spot), opts.gap = space
-- kept to the avoid rects (default 8, CHOICE). Tries, in order: the wanted spot; straight below every avoid rect in
-- its column; left of the avoid rects at the wanted top. Returns {x = right edge, y, w, h, lines = {{x, y}, ...}
-- (right edge, top of each line), fits = false when no try is clear (then the left-of try, kept on screen)}.
function M.corner_block(sizes, scrw, scrh, avoid, opts)
  opts = opts or {}
  local margin, gap = opts.right or 40, opts.gap or 8
  local top = opts.top or math.floor(scrh * 0.04 + 0.5)
  local bw, bh = 0, 0
  for _, s in ipairs(sizes) do bw = math.max(bw, s[1]); bh = bh + s[2] end
  local function at(right, y) return {x = right - bw, y = y, w = bw, h = bh} end
  local right = scrw - margin
  local below = top
  for _, a in ipairs(avoid or {}) do
    if a.x < right and right - bw < a.x + a.w then below = math.max(below, a.y + a.h + gap) end
  end
  local leftOf = right
  for _, a in ipairs(avoid or {}) do
    if a.y < top + bh and top < a.y + a.h then leftOf = math.min(leftOf, a.x - gap) end
  end
  local tries = {at(right, top), at(right, below), at(leftOf, top)}
  local pick, fits = nil, true
  for _, r in ipairs(tries) do
    if not hits(r, avoid) and on_screen(r, scrw, scrh) then pick = r break end
  end
  if not pick then
    fits = false
    pick = at(math.max(leftOf, bw), top)
  end
  local out = {x = pick.x + bw, y = pick.y, w = bw, h = bh, fits = fits, lines = {}}
  local y = pick.y
  for i, s in ipairs(sizes) do out.lines[i] = {out.x, y}; y = y + s[2] end
  return out
end

-- A block centred on cx (Monkey Hunt's top-centre round info), moved left just enough to clear the avoid rects (only
-- when it would overlap one). w, h = the block's size, y its top. Returns the centre x to draw at.
function M.centre_clear(cx, y, w, h, avoid, gap)
  gap = gap or 8
  local r = {x = cx - w / 2, y = y, w = w, h = h}
  local right = cx + w / 2
  for _, a in ipairs(avoid or {}) do
    if M.rects_overlap(r, a) then right = math.min(right, a.x - gap) end
  end
  if right == cx + w / 2 then return cx end
  return math.floor(math.max(w / 2, right - w / 2) + 0.5)
end

-- [helper/racelist] The cookie stack + flame plate at full health (top left), as one screen rect: the left-side
-- gamemode lists keep below it (bug 2026-12-11: Spike Race's positions list was drawn over the cookies).
function M.health_bounds(scrw, scrh, opts)
  local x0, y0, x1, y1
  for _, r in ipairs(M.cookies(#M.COOKIE_POS, scrw, scrh, opts)) do
    x0, y0 = math.min(x0 or r.x, r.x), math.min(y0 or r.y, r.y)
    x1, y1 = math.max(x1 or r.x + r.w, r.x + r.w), math.max(y1 or r.y + r.h, r.y + r.h)
  end
  return {x = x0, y = y0, w = x1 - x0, h = y1 - y0}
end

-- Top y for a block at x .. x + w, h high, wanted at y: moved straight down below every avoid rect it would overlap
-- (gap kept, default 8, CHOICE). Repeats until clear, so stacked rects are all passed.
function M.below_avoid(x, y, w, h, avoid, gap)
  gap = gap or 8
  local moved = true
  while moved do
    moved = false
    local r = {x = x, y = y, w = w, h = h}
    for _, a in ipairs(avoid or {}) do
      if M.rects_overlap(r, a) then y = a.y + a.h + gap; moved = true end
    end
  end
  return math.floor(y + 0.5)
end

-- Name tags over other players (NOT VANILLA: Ape Escape has one player; user, 2026-12-10). Alpha 0..255 by distance:
-- full up to NAMETAG_FULL units, fading to 0 at NAMETAG_FAR (CHOICE).
M.NAMETAG_FULL, M.NAMETAG_FAR = 600, 1500
function M.nametag_alpha(dist)
  if not dist or dist ~= dist or dist >= M.NAMETAG_FAR then return 0 end
  if dist <= M.NAMETAG_FULL then return 255 end
  return math.floor(255 * (M.NAMETAG_FAR - dist) / (M.NAMETAG_FAR - M.NAMETAG_FULL) + 0.5)
end

return M
