-- Magic Punch rules (core/punch.lua), the movement core's punch / hold bits (core/movement.lua, helper/punch) and the
-- hold sequences (core/anim_state.lua). docs/punch.md.
local P = dofile("addon/spikegmod/lua/spikegmod/core/punch.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

local function inp(t) t.allowed = t.allowed ~= false; t.from = t.from or "idle"; return t end
local FLICK = {flick = true, push = true, held = true, m = 125, look = 0}

function T.flick_from_idle_punches_and_the_glove_runs_out_like_the_trace()
  local p = P.new(0)
  local out = P.step(p, inp(FLICK))
  eq(p.anim, 128); eq(p.seq, "punch"); eq(p.lock, true); eq(p.target, 4000, "m 125 << 5 (MEASURED 4000)")
  eq(p.st, 1); eq(#out.bodies, 2)
  eq(p.e, 2512, "(1024 + 4000) / 2: MEASURED film_5_flick_up 2512")
  local es = {}
  for _ = 1, 5 do P.step(p, inp({held = true, m = 125, look = 0})); es[#es + 1] = p.e end
  -- MEASURED (film_5 / g5_flick_up): 3256, 3628, 3814, 3907, ~3953 (sampled every 1-2 ticks)
  eq(es[1], 3256); eq(es[2], 3628); eq(es[3], 3814); eq(es[4], 3907)
  local f, up = P.gloveOffset(3998, false)
  assert(math.abs(f - 483.7) < 0.1 and up == 115, "full reach 484 PSX ahead (MEASURED 484)")
  local r = P.gloveOffset(P.REST, false)
  eq(r, 171.5, "rest 171.5 PSX ahead (MEASURED ~170)")
end

function T.frame_13_brings_it_back_and_the_held_stick_adds_one_tick()
  local function run(holdAt13)
    local p = P.new(0)
    P.step(p, inp(FLICK))
    local n = 1
    while p.anim == 128 do
      local held = p.frame ~= 13 or holdAt13
      if p.frame > 13 then held = false end
      P.step(p, inp({held = held, m = held and 125 or 0, look = 0})); n = n + 1
    end
    return n, p
  end
  local n1, p1 = run(true)
  local n0 = run(false)
  eq(n0, 20, "19 frames, then the 130 row on the 20th tick")
  eq(n1, 21, "frame 13 repeated once while the stick is out (EXE 0x8007A670)")
  eq(p1.anim, 130)
end

function T.frame_13_target_is_m_shift_3_plus_rest()
  local p = P.new(0)
  P.step(p, inp(FLICK))
  for _ = 1, 12 do P.step(p, inp({held = true, m = 125, look = 0})) end
  eq(p.frame, 13)
  P.step(p, inp({held = false, m = 0}))
  eq(p.st, 0); eq(p.target, 1024, "stick released: (0 << 3) + 0x400 (MEASURED target 1024)")
  P.step(p, inp({held = false, m = 0}))
  -- e halves toward 1024: MEASURED 2511 -> 1395 -> 1116 -> 1047 over ~2-tick samples
  assert(p.e < 2600 and p.e > 1024)
end

function T.weak_stick_at_frame_0_does_not_punch()
  local p = P.new(0)
  P.step(p, inp({flick = true, push = true, held = true, m = 120, look = 0}))
  eq(p.anim, 128, "the row still plays the anim"); eq(p.st, 0); eq(p.target, P.REST)
end

function T.slow_push_from_idle_is_the_recover_pose_and_release_ends_it()
  local p = P.new(0)
  P.step(p, inp({flick = false, push = true, held = true, m = 127, look = 0}))
  eq(p.anim, 130); eq(p.seq, "punch_recover"); eq(p.target, 127 * 8 + 1024)
  local out = P.step(p, inp({held = true, m = 127, look = 0}))
  eq(#out.bodies, 0, "stick along the facing: dot >= 0xE10, no bodies")
  out = P.step(p, inp({held = true, m = 127, look = 90}))
  eq(p.facing, 30, "turn 6: 30 deg a tick toward the stick")
  eq(#out.bodies, 2, "stick 60 deg off: bodies (dot < 0xE10)")
  out = P.step(p, inp({held = false, m = 0}))
  eq(p.anim, nil); eq(out.ended, "idle"); eq(p.lock, false)
end

function T.slow_push_from_jog_does_nothing_flick_does()
  local p = P.new(0)
  P.step(p, inp({push = true, held = true, m = 127, look = 0, from = "jog"}))
  eq(p.anim, nil, "row 4 has cond 10 only")
  P.step(p, inp({flick = true, push = true, held = true, m = 127, look = 0, from = "jog"}))
  eq(p.anim, 128)
  local q = P.new(0)
  P.step(q, inp({flick = true, push = true, held = true, m = 127, look = 0, from = "walk"}))
  eq(q.anim, nil, "no row from walk (the hold family has none)")
  local d = P.new(0)
  P.step(d, inp({held = true, m = 127, look = 0, from = "djump"}))
  eq(d.anim, 128, "row 54:-8: a double jump punches with the stick out")
end

function T.action_15_snaps_the_facing()
  local p = P.new(0)
  P.step(p, inp({flick = true, push = true, held = true, m = 127, look = 135}))
  eq(p.facing, 135, "action 15: facing = the stick (m >= 65)")
end

function T.crouch_punch_out_14_ticks_back_13_then_crawl()
  local p = P.new(0)
  local out = P.step(p, inp({flick = true, push = true, held = true, m = 127, look = 0, from = "crawl"}))
  eq(p.anim, 129); eq(p.seq, "punch_crouch"); eq(p.target, 0x1000); eq(p.st, 1)
  eq(out.bodies[1].up, P.CROUCH_BONE0 - 32 + 16 + 64, "crouch glove 10 PSX up, bodies 64 higher")
  local outT = 1
  for _ = 1, 26 do
    P.step(p, inp({held = false, m = 0}))
    if p.st == 1 then outT = outT + 1 end
  end
  eq(outT, 14, "frames 19..32 out, 33.. back (EXE 0x8007A6B0)")
  eq(p.anim, 129)
  out = P.step(p, inp({held = false, m = 0}))
  eq(p.anim, nil); eq(out.ended, "crawl", "row 129:30 -> 17")
end

function T.contact_state_2_retracts_waits_for_release_and_leaves_130()
  local p = P.new(0)
  P.step(p, inp(FLICK))
  local c = P.contact(p)
  eq(c.sound, "punch_hit"); eq(c.rumble.value, 200); eq(c.rumble.ticks, 4)
  eq(p.st, 2)
  local out = P.step(p, inp({held = true, m = 127, look = 0}))
  eq(p.st, 2); eq(p.target, P.REST); eq(#out.bodies, 0)
  P.step(p, inp({held = false, m = 0}))
  eq(p.st, 0, "stick idle: state 0")
  -- second punch, contact held until 130: SetAnim(1)
  local q = P.new(0)
  P.step(q, inp(FLICK)); P.contact(q)
  local ended
  for _ = 1, 30 do local o = P.step(q, inp({held = true, m = 127, look = 0})); ended = ended or o.ended end
  eq(q.anim, nil); eq(ended, "idle", "state 2 in 130 -> anim 1")
end

function T.not_allowed_stops_and_hidden_set()
  local p = P.new(0)
  P.step(p, inp(FLICK))
  P.step(p, inp({allowed = false, held = true, m = 127}))
  eq(p.anim, nil); eq(p.lock, false)
  assert(P.HIDE.hide and P.HIDE.swim and not P.HIDE.idle)
end

function T.draw_local_in_the_model_frame()
  local d = P.drawLocal(0, false)                     -- 0 = rest (0x400)
  eq(d.spring[1], 0); eq(d.spring[2], -16); eq(d.spring[3], 4)          -- PSX (0, -16, -64) -> (0, -64, 16) x 0.25
  eq(d.glove[2], (-64 - 107.5) * 0.25); eq(d.gloveScale, 1)
  eq(d.springScale[1], 1); eq(d.springScale[2], 0.25); eq(d.springScale[3], 1)
  local c = P.drawLocal(4096, true)                   -- crouch posture: + (0, 32, -48)
  eq(c.spring[2], -28); eq(c.spring[3], -4); eq(c.glove[2], (-112 - 430) * 0.25); eq(c.gloveScale, 2)
end

function T.draw_numbers()
  eq(P.gloveScale(1024), 1); eq(P.gloveScale(2048), 1.5); eq(P.gloveScale(4000), 2)
  local along, across = P.springScale(1024)
  eq(along, 0.25); eq(across, 1)
  along, across = P.springScale(4096)
  eq(along, 1); eq(across, 1)
  local w = P.bodyWorld({fwd = 400, up = 100, r = 150}, 10, 20, 30, 90)
  assert(math.abs(w.x - 10) < 1e-9 and math.abs(w.y - 120) < 1e-9 and w.z == 55 and w.r == 37.5)
  assert(P.touches({x = 0, y = 0, z = 0, r = 37.5}, {x = 50, y = 0, z = 0, r = 13}))
  assert(not P.touches({x = 0, y = 0, z = 0, r = 37.5}, {x = 51, y = 0, z = 0, r = 13}))
  -- helper/hitshape: flat: the corner (50 across, 60 up against a 32-half body) touches
  assert(P.touches({x = 0, y = 0, z = 0, r = 37.5}, {x = 50, y = 0, z = 60, r = 13, halfH = 32}))
  assert(not P.touches({x = 0, y = 0, z = 0, r = 37.5}, {x = 50, y = 0, z = 70, r = 13, halfH = 32}))
end

-- ------------------------------------------------------------------ movement core (helper/punch blocks)
local function tick(s, t) t.stick = t.stick or {dx = 0, dy = 0, m = 0, class = 0}; t.grounded = t.grounded ~= false; Mv.tick(s, t) end

function T.hold_idle_has_no_walk_row()
  local walk = {dx = 1, dy = 0, m = 40, class = 2}
  local s = Mv.new(0)
  tick(s, {stick = walk, hold = true})
  eq(s.anim, "idle", "punch held: a walk-class stick keeps Spike standing (no row 1 -> 2)")
  tick(s, {stick = {dx = 1, dy = 0, m = 100, class = 4}, hold = true})
  eq(s.anim, "jog", "row 1:13 -> 4")
  local u = Mv.new(0)
  tick(u, {stick = walk})
  eq(u.anim, "walk")
end

function T.punch_crouch_state_then_crawl()
  local s = Mv.new(0)
  s.anim = "crawl"
  tick(s, {swing = true, swingSeq = "punch_crouch", swingFacing = 45, crouch = true})
  eq(s.anim, "punch_crouch"); eq(Mv.CLASS.punch_crouch, 8)
  tick(s, {swing = true, swingSeq = "punch_crouch", swingFacing = 60, crouch = true})
  eq(s.face, 60, "turn 6 = the machine's facing")
  tick(s, {crouch = true})
  eq(s.anim, "crawl", "row 129:30 -> 17")
  tick(s, {swing = true, swingSeq = "punch", swingFacing = 0})
  eq(s.anim, "swing")
end

-- ------------------------------------------------------------------ hold sequences (core/anim_state.lua)
function T.hold_sequences()
  local A = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")
  local function base(s) return s.ret or "idle", 1, true end
  local function pick(s) s.speed = s.speed or 0; s.waterLevel = 0; s.onGround = s.onGround ~= false; return A.pick(s, base) end
  eq(pick({hold = true, gait = "idle", ret = "idle"}), "hold_idle")
  eq(pick({hold = true, gait = "idle", ret = "fidget_scratch"}), "hold_idle", "no fidget while holding (CHOICE)")
  eq(pick({hold = true, gait = "jog", ret = "jog"}), "hold_jog")
  eq(pick({hold = true, gait = "run", ret = "run"}), "hold_run")
  eq(pick({hold = true, gait = "fall", ret = "jump", onGround = false}), "hold_fall")
  eq(pick({hold = true, gait = "jump", ret = "jump", onGround = false}), "hold_jump")
  eq(pick({hold = true, gait = "idle", ret = "idle", swingSeq = "punch"}), "idle", "a punch anim: base's answer")
  eq(pick({gait = "idle", ret = "idle"}), "idle", "not holding: unchanged")
  local _, _, loop = pick({hold = true, gait = "idle", ret = "idle"})
  eq(loop, true)
end

return T
