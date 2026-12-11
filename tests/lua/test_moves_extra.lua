-- Ground pound, crouch stand-up, crawl hide (core/movement.lua; helper/react, controls TODO). EXE rows / ranges of
-- the main set (disc entry 8), motion 9 (0x80061FE8), action 4 (0x80065DEC), cond 11 (0x80065214), landing action 12
-- in anim 69 (0x80066784). docs/moves_study.md "Ground pound".
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function still() return {dx = 0, dy = 0, m = 0, class = 0} end
local function stick(yaw, m)
  local r = math.rad(yaw or 0)
  return {dx = math.cos(r), dy = math.sin(r), m = m or 125, class = 8}
end

local T = {}

-- a jump from standing, then L3 held with the stick centred at the given tick of the air time
local function jumpThenPound(atTick)
  local s = Mv.new(0)
  s.jumpPending = true
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "jump_start")
  for _ = 1, atTick do Mv.tick(s, {grounded = false, stick = still(), jumpHeld = true}) end
  return s
end

function T.pound_hangs_9_ticks_then_drops_at_40()
  local s = jumpThenPound(6)
  eq(s.anim, "jump")
  Mv.tick(s, {grounded = false, stick = still(), l3 = true})
  eq(s.anim, "pound_start", "cond 11: L3 held, no stick")
  eq(s.vx, 0); eq(s.vy, 0, "motion 9 zeroes the velocity (gravity too)")
  local n = 1
  while s.anim ~= "pound_fall" and n < 50 do
    Mv.tick(s, {grounded = false, stick = still()})
    if s.anim ~= "pound_fall" then eq(s.vy, 0, "hangs") end
    n = n + 1
  end
  eq(n, 10, "21 (4 f) + 22 (5 f) = 9 ticks hanging, the drop starts on the 10th")
  eq(s.vy, Mv.JUMP4 * 128, "action 4: vy = JUMP4 << 7 = 40/tick down")
end

function T.pound_needs_the_stick_centred_and_l3()
  local s = jumpThenPound(6)
  Mv.tick(s, {grounded = false, stick = stick(0), l3 = true})
  eq(s.anim, "jump", "stick out: no pound")
  Mv.tick(s, {grounded = false, stick = still(), l3 = false})
  eq(s.anim, "jump")
  -- from jump_start (row 8 cond 11 comes before its end row)
  local j = Mv.new(0)
  j.jumpPending = true
  Mv.tick(j, {grounded = true, stick = still()})
  Mv.tick(j, {grounded = false, stick = still(), l3 = true})
  eq(j.anim, "pound_start", "from jump_start")
  -- double jump (54) too, not the double-jump start (53) or a ledge fall (36)
  for _, a in ipairs({"djump", "djump_start", "fall"}) do
    local d = Mv.new(0); d.anim = a; d.vy = -10 * 4096
    Mv.tick(d, {grounded = false, stick = still(), l3 = true})
    eq(d.anim == "pound_start", a == "djump", a)
  end
end

function T.pound_lands_in_69_then_idle()
  local s = Mv.new(0); s.anim = "pound_fall"; s.vy = 40 * 4096
  Mv.tick(s, {grounded = false, stick = stick(90, 125)})
  assert(s.vx ~= 0 or s.vz ~= 0, "motion 7: air control during the drop")
  Mv.tick(s, {grounded = true, stick = still()})
  eq(s.anim, "pound_land")
  local k = 0
  while s.anim == "pound_land" and k < 100 do Mv.tick(s, {grounded = true, stick = stick(0)}); k = k + 1 end
  eq(k, 21, "69: 21 frames, no control"); eq(s.anim, "idle")
  -- a long drop (fall counter >= 6): anim 24 (54 frames) instead of 75
  local h = Mv.new(0); h.anim = "pound_fall"; h.vy = Mv.VMAX_Y; h.fallCap = 6
  Mv.tick(h, {grounded = true, stick = still()})
  eq(h.anim, "pound_hurt")
  k = 0
  while h.anim == "pound_hurt" and k < 100 do Mv.tick(h, {grounded = true, stick = still()}); k = k + 1 end
  eq(k, 54)
end

function T.crouch_up_slides_to_a_stop()
  local s = Mv.new(0); s.anim = "crawl"; s.vx = 8 * 4096
  s.jumpPending = true
  Mv.tick(s, {grounded = true, stick = stick(0, 40), crouch = true})
  eq(s.anim, "crouch_up")
  for _ = 1, 3 do Mv.tick(s, {grounded = true, stick = stick(0, 125)}) end
  eq(s.vx, 0, "motion 6: target 0 (4/tick), the stick does nothing")
end

function T.r3_while_crouched_hides()
  local s = Mv.new(0); s.anim = "crawl"
  Mv.tick(s, {grounded = true, stick = still(), crouch = true, r3 = true, swing = true})
  eq(s.anim, "swing", "right stick busy (a swing): no hide")
  s = Mv.new(0); s.anim = "crawl"
  Mv.tick(s, {grounded = true, stick = still(), crouch = true, r3 = true})
  eq(s.anim, "hide_start", "cond 4: R3 held, right stick idle")
  local k = 1
  while s.anim == "hide_start" do Mv.tick(s, {grounded = true, stick = stick(0), r3 = true}); k = k + 1 end
  eq(k, 11, "49: 10 frames"); eq(s.anim, "hide")
  for _ = 1, 100 do Mv.tick(s, {grounded = true, stick = stick(0), r3 = true}) end
  eq(s.anim, "hide", "50 loops while R3 is held"); eq(s.vx, 0, "no motion")
  Mv.tick(s, {grounded = true, stick = still(), crouch = true})
  eq(s.anim, "hide_end", "R3 let go (cond -4)")
  k = 1
  while s.anim == "hide_end" do Mv.tick(s, {grounded = true, stick = still(), crouch = true}); k = k + 1 end
  eq(k, 11); eq(s.anim, "crawl", "51 -> 17")
end

function T.crawl_swing_state_returns_to_crawl()
  local s = Mv.new(0); s.anim = "crawl"
  Mv.tick(s, {grounded = true, stick = still(), crouch = true, swing = true, swingSeq = "crawl_swing"})
  eq(s.anim, "crawl_swing"); eq(Mv.CLASS.crawl_swing, 8)
  for _ = 1, 5 do Mv.tick(s, {grounded = true, stick = stick(0), swing = true, swingSeq = "crawl_swing"}) end
  eq(s.vx, 0, "motion 0")
  Mv.tick(s, {grounded = true, stick = still(), crouch = true})
  eq(s.anim, "crawl", "row 52 -> 19")
  local g = Mv.new(0)
  Mv.tick(g, {grounded = true, stick = still(), swing = true, swingSeq = "club_swing_1"})
  eq(g.anim, "swing", "a standing swing stays the gadget swing")
end

-- main anim 52 has turn type 1 (range flags 0x84000031): the left stick turns Spike at 0x71 / tick (EXE 0x80061854)
function T.crawl_swing_turns_with_the_left_stick()
  local s = Mv.new(0); s.anim = "crawl"
  Mv.tick(s, {grounded = true, stick = still(), crouch = true, swing = true, swingSeq = "crawl_swing"})
  eq(s.anim, "crawl_swing"); eq(s.face, 0, "no stick: no turn")
  local step = 0x71 * 360 / 4096
  Mv.tick(s, {grounded = true, stick = stick(90), swing = true, swingSeq = "crawl_swing"})
  eq(s.anim, "crawl_swing")
  assert(math.abs(s.face - step) < 1e-9, "one 0x71 step toward the stick, got " .. s.face)
  for _ = 1, 20 do Mv.tick(s, {grounded = true, stick = stick(90), swing = true, swingSeq = "crawl_swing"}) end
  assert(math.abs(s.face - 90) < 1e-9, "reaches the stick direction, got " .. s.face)
  eq(s.vx, 0, "motion 0: turning, no walking"); eq(s.vz, 0)
end

function T.classes_for_the_camera()
  eq(Mv.CLASS.pound_start, 11); eq(Mv.CLASS.pound_fall, 11); eq(Mv.CLASS.pound_land, 0)
  eq(Mv.CLASS.hide, 8); eq(Mv.CLASS.crouch_up, 0)
end

return T
