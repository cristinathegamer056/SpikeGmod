local L = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua")
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

-- Rightmost icon (vanilla x 310, y 192, 32x32 in the 384x240 picture) at several screens, scale 1, anchor "edge".
local CASES = {
  -- w, h, x0, y, iw, ih  (x0 = left of the rightmost icon)
  {1280, 720, 1095, 576, 80, 96},
  {1920, 1080, 1643, 864, 120, 144},
  {2560, 1440, 2190, 1152, 160, 192},
  {1024, 768, 827, 614, 85, 102},
  {2560, 1080, 2283, 864, 120, 144},    -- 21:9: same distance from the right edge as 16:9
  {1280, 1024, 1033, 800, 107, 128},    -- 5:4: 4:3 picture letterboxed (960 high, 32 px bars)
}

function T.rightmost_icon_at_resolutions()
  for _, c in ipairs(CASES) do
    local r = L.monkey_row(3, 0, c[1], c[2], 0)
    local tag = c[1] .. "x" .. c[2]
    eq(r[1].x, c[3], tag .. " x"); eq(r[1].y, c[4], tag .. " y")
    eq(r[1].w, c[5], tag .. " w"); eq(r[1].h, c[6], tag .. " h")
    assert(r[1].x + r[1].w <= c[1], tag .. " on screen")
    assert(r[1].y + r[1].h <= c[2], tag .. " on screen")
  end
end

function T.row_goes_left_with_vanilla_step()
  local r = L.monkey_row(4, 1, 1920, 1080, 0)
  eq(#r, 4)
  -- step 32 PS1 px = 120 screen px at 1080p (32 * 4.5 * 320/384)
  eq(r[1].x - r[2].x, 120); eq(r[2].x - r[3].x, 120); eq(r[3].x - r[4].x, 120)
  assert(r[1].caught and not r[2].caught and not r[4].caught, "icon 0 (rightmost) is the caught one")
end

function T.step_is_vanilla()
  eq(L.step(0), 0); eq(L.step(1), 32); eq(L.step(4), 32); eq(L.step(6), 32)
  eq(L.step(7), 28); eq(L.step(10), 20); eq(L.step(20), 10)
end

function T.anchor_43_on_wide_screens()
  local r = L.monkey_row(1, 0, 2560, 1080, 0, {anchor = "43"})
  eq(r[1].x, 1723)   -- 4:3 picture is 1440 wide, centred: right edge at 2000
  local a = L.monkey_row(1, 0, 1024, 768, 0, {anchor = "43"})
  local b = L.monkey_row(1, 0, 1024, 768, 0)
  eq(a[1].x, b[1].x, "4:3 screen: both anchors agree")
end

function T.user_scale_and_lift()
  local r = L.monkey_row(1, 0, 1920, 1080, 0, {scale = 0.5})
  eq(r[1].w, 60); eq(r[1].h, 72)
  eq(r[1].y, 1080 - 108, "keeps the vanilla bottom margin, scaled")
  local l = L.monkey_row(1, 0, 1920, 1080, 0, {lift = 100})
  eq(l[1].y, 864 - 100)
end

function T.slide_offset_moves_down()
  local r0 = L.monkey_row(1, 0, 1920, 1080, 0)
  local r40 = L.monkey_row(1, 0, 1920, 1080, 40)
  eq(r40[1].y - r0[1].y, 180)   -- 40 PS1 px * 4.5
end

local function seq(s, n)
  local out = {}
  for i = 1, n do out[i] = L.tick(s) end
  return out
end

function T.show_hide_timing_vanilla()
  local s = L.new_slider()
  eq(L.tick(s), nil, "hidden before show")
  L.show(s, false)
  local o = seq(s, 86)
  eq(o[1], 40)
  for i = 1, 20 do eq(o[1 + i], 40 - 2 * i, "slide in " .. i) end
  for i = 22, 63 do eq(o[i], 0, "hold " .. i) end           -- 1 + 41 ticks in place
  for i = 1, 20 do eq(o[63 + i], 2 * i, "slide out " .. i) end
  eq(o[84], 42); eq(o[85], nil); eq(o[86], nil)
  -- 84 visible ticks = 2.8 s at 30 Hz
end

function T.show_immediate_then_out()
  local s = L.new_slider()
  L.show(s, true)
  local o = seq(s, 23)
  eq(o[1], 0); eq(o[2], 2); eq(o[21], 40); eq(o[22], 42); eq(o[23], nil)
end

function T.show_again_restarts_slide_in()
  local s = L.new_slider()
  L.show(s, false); seq(s, 30)
  L.show(s, false)
  eq(L.tick(s), 40)
end

function T.run_uses_30hz_ticks()
  local s = L.new_slider()
  L.show(s, false)
  eq(L.run(s, 0.01), nil, "no tick yet")
  eq(L.run(s, 0.03), 40)                  -- 0.04 s: one tick
  eq(L.run(s, 10 / 30), 20)               -- ten more ticks
  eq(L.run(s, 5), 0, "dt clamped to 1 s = 30 ticks: holding")
  L.run(s, 1); eq(L.run(s, 1), nil, "84 ticks (2.8 s) after show: hidden")
end

function T.counts_cap()
  local n, c = L.counts(3, 2); eq(n, 5); eq(c, 3)
  n, c = L.counts(0, 0); eq(n, 0); eq(c, 0)
  n, c = L.counts(30, 4); eq(n, 20); eq(c, 16)   -- free monkeys always shown
  n, c = L.counts(2, 50); eq(n, 20); eq(c, 0)
end

function T.anim_frames_and_uv()
  for t = 0, 5 do eq(L.anim_frame(t), 2) end
  for t = 6, 9 do eq(L.anim_frame(t), 1) end
  eq(L.anim_frame(10), 2)
  local u0, v0, u1, v1 = L.uv(true, 1); eq(u0, 0); eq(v0, 0); eq(u1, 0.5); eq(v1, 0.5)
  u0, v0 = L.uv(false, 2); eq(u0, 0.5); eq(v0, 0.5)
end

-- ---------------------------------------------------------------- cookies, lives, chips (helper/health)
function T.cookie_stack_at_1080p()
  local r = L.cookies(5, 1920, 1080)
  eq(#r, 6); eq(r[1].what, "flame")
  -- flame (24, 38) 71 x 63 PS1 px; one PS1 px = 3.75 x 4.5 screen px at 1080p
  eq(r[1].x, 90); eq(r[1].y, 171); eq(r[1].w, 266); eq(r[1].h, 284)
  -- cookie 0 at (18, 54), cookie 4 at (61, 22) (EXE table 0x800B01E0), 32 x 32
  eq(r[2].what, "cookie"); eq(r[2].x, 68); eq(r[2].y, 243); eq(r[2].w, 120); eq(r[2].h, 144)
  eq(r[6].x, 229); eq(r[6].y, 99)
  eq(#L.cookies(2, 1920, 1080), 3, "flame + 2 cookies")
  eq(#L.cookies(0, 1920, 1080), 1, "dead: the flame plate alone")
  eq(#L.cookies(9, 1920, 1080), 6, "never more than 5")
end

function T.cookies_anchor_left_on_wide_and_43()
  local a = L.cookies(1, 2560, 1080)
  eq(a[2].x, 68, "21:9 edge anchor: same distance from the left edge as 16:9")
  local b = L.cookies(1, 2560, 1080, {anchor = "43"})
  eq(b[2].x, 560 + 68, "inside a centred 4:3 picture (1440 wide, left edge 560)")
  local c = L.cookies(1, 1280, 1024)   -- 5:4: 4:3 picture letterboxed 32 px from the top
  eq(c[2].y, 32 + 216)
end

function T.glyphs_and_digits()
  eq(L.glyph(1), 0); eq(L.glyph(9), 8); eq(L.glyph(0), 9); eq(L.glyph(-1), 10)
  local function s(t) return table.concat(t, ",") end
  eq(s(L.digits(0)), "0"); eq(s(L.digits(4)), "4"); eq(s(L.digits(10)), "1,0"); eq(s(L.digits(99)), "9,9")
  local u0, v0, u1, v1 = L.health_uv("digit", 10)       -- "x": column 1, row 3 of the sheet at (104, 0)
  eq(u0, (104 + 24) / 256); eq(v0, 72 / 128); eq(u1, (104 + 48) / 256); eq(v1, 96 / 128)
  u0, v0, u1, v1 = L.health_uv("cookie")
  eq(u0, 72 / 256); eq(v0, 0); eq(u1, 104 / 256); eq(v1, 32 / 128)
end

function T.lives_row_layout()
  local r = L.lives_row(4, 0, 0, 1920, 1080)
  eq(#r, 3)
  eq(r[1].what, "shirt"); eq(r[1].x, 75); eq(r[1].y, 864); eq(r[1].w, 120); eq(r[1].h, 144)
  eq(r[2].glyph, 10); eq(r[2].x, 195); eq(r[2].y, 900); eq(r[2].w, 90)
  eq(r[3].glyph, L.glyph(4)); eq(r[3].x, 285)
  local two = L.lives_row(12, 0, 0, 1920, 1080)
  eq(#two, 4); eq(two[4].x - two[3].x, 90, "24 PS1 px per digit")
  local hidden = L.lives_row(nil, 0, 40, 1920, 1080)
  eq(#hidden, 2, "number blinked off"); eq(hidden[1].y, 864 + 180, "slid 40 PS1 px down")
end

function T.lives_gain_blink_sequence()
  -- EXE 0x80095690: counter 52; >= 26 old number, 9..25 old number 2 on / 2 off, < 9 new number with jitter
  local g = {gain = L.LIFE_GAIN}
  local seq = {}
  for _ = 1, 52 do
    local v, j = L.lives_tick(g, 6)
    seq[#seq + 1] = (v or "-") .. (j ~= 0 and ("j" .. j) or "")
  end
  eq(seq[1], "4", "c 51: the old number (lives - 2)")
  eq(seq[26], "4", "c 26 still steady"); eq(seq[27], "-", "c 25: off (bit 1 clear)"); eq(seq[28], "-", "c 24")
  eq(seq[29], "4", "c 23: on"); eq(seq[30], "4", "c 22"); eq(seq[31], "-", "c 21"); eq(seq[32], "-")
  eq(seq[44], "5j-1", "c 8: the new number, y 199"); eq(seq[45], "5j1", "c 7: y 201")
  eq(seq[52], "5j-1", "c 0")
  local v, j = L.lives_tick(g, 6)
  eq(v, 5); eq(j, 0, "counter done: plain new number")
end

function T.chip_counter_sequence()
  local s = L.new_chips()
  eq(L.chips_tick(s, 5), nil, "hidden until a pickup")
  L.chips_show(s, 5)                       -- a big chip: 0 -> 5
  local frames, sounds = {}, 0
  for _ = 1, 120 do
    local c = L.chips_tick(s, 5)
    if c then frames[#frames + 1] = c; if c.sound then sounds = sounds + 1 end end
  end
  eq(#frames, 91, "ticks 0..90 visible (EXE 0x5B)")
  eq(sounds, 4, "4 more clicks after Pickup's own 122")
  eq(frames[1].tens * 10 + frames[1].ones, 0); eq(frames[1].y_tens, 0); eq(frames[1].y_ones, -20)
  eq(frames[3].tens * 10 + frames[3].ones, 1, "one pending chip counted every 3 ticks")
  eq(frames[15].tens * 10 + frames[15].ones, 5)
  eq(frames[20].y_tens, 30); eq(frames[20].y_ones, 30)
  eq(frames[82].y_tens, 26, "t 81: slides up 4 px per tick from 30")
  eq(frames[91].y_tens, -10)
  local r = L.chips_rects(frames[20], 1920, 1080)
  eq(r[1].x, 863); eq(r[1].y, 171); eq(r[2].x, 938); eq(r[1].glyph, L.glyph(0)); eq(r[2].glyph, L.glyph(5))
end

function T.chip_pickup_while_shown()
  local s = L.new_chips()
  L.chips_show(s, 1)
  for _ = 1, 40 do L.chips_tick(s, 1) end
  L.chips_show(s, 1)
  eq(s.timer, 8, "EXE 0x800958C0: a pickup during the hold restarts near the end of the slide in")
  for _ = 1, 4 do L.chips_tick(s, 2) end
  L.chips_show(s, 1); eq(s.timer, 12, "still sliding in: unchanged")
end

function T.nametag_fades_with_distance()
  local L = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua")
  assert(L.nametag_alpha(0) == 255 and L.nametag_alpha(L.NAMETAG_FULL) == 255)
  local mid = L.nametag_alpha((L.NAMETAG_FULL + L.NAMETAG_FAR) / 2)
  assert(mid > 100 and mid < 155, tostring(mid))
  assert(L.nametag_alpha(L.NAMETAG_FAR) == 0 and L.nametag_alpha(1e9) == 0 and L.nametag_alpha(0 / 0) == 0)
end

return T
