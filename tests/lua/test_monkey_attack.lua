local A = dofile("addon/spikegmod/lua/spikegmod/core/monkey_attack.lua")
local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")

local function eq(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e) if math.abs(a - b) > (e or 1e-6) then error("expected " .. b .. " got " .. a, 2) end end
local function fixed(v) return function() return v end end
local function seq(list)
  local i = 0
  return function() i = i + 1; return list[(i - 1) % #list + 1] end
end
local function count(ev, kind)
  local n = 0
  for _, e in ipairs(ev) do if e.kind == kind then n = n + 1 end end
  return n
end
local ORIGIN = {x = 0, y = 0, z = 0}

local T = {}

-- ---------------------------------------------------------------- vanilla numbers
function T.group_table_vanilla()
  -- EXE table 0x800AEBB4: repeat kinds and pickers
  eq(A.GROUPS[0].rep, 3); eq(A.GROUPS[7].rep, 3); eq(A.GROUPS[1].rep, 1); eq(A.GROUPS[5].rep, 1)
  for _, g in ipairs{0, 1, 4, 5, 7} do eq(A.GROUPS[g].pick, "A") end
  for _, g in ipairs{2, 6} do eq(A.GROUPS[g].pick, "B") end
  eq(A.GROUPS[3], nil)
  eq(A.GROUPS[1].cooldown, 90); eq(A.GROUPS[0].every, 4); eq(A.GROUPS[5].every, 5); eq(A.GROUPS[1].every, 5)
  eq(A.GROUPS[4].atFrame, 10); eq(A.GROUPS[4].loop, 20); eq(A.GROUPS[7].loop, 8)
  eq(A.TRIES, 12)
end
function T.shot_numbers_vanilla()
  near(A.SHOT_SPEED.bullet, 32); near(A.SHOT_SPEED.bullet2, 28.75)   -- 128 / 115 PSX per tick
  eq(A.SHOTS.bullet.life, 56); near(A.SHOTS.bullet.radius, 16)
  near(A.SHOTS.missile.radius, 10); near(A.SHOTS.rock.radius, 8); near(A.SHOTS.banana.radius, 20)
  eq(A.SHOTS.banana.life, 90); eq(A.SHOTS.missile.life, 91)
  near(A.PULSE_RADIUS, 50); near(A.PUSH.speed, 6)
end
function T.spike_body_game_data()
  -- body pool entry 0 (kind 1, Spike): r 64, h 256 at his feet; tested at its centre 128 PSX up, sphere sum of radii
  near(A.SPIKE_R, 16); near(A.SPIKE_MID, 32); near(A.SPIKE_HEIGHT, 64)
  local b = A.new_shot("bullet", {x = 31.9, y = 0, z = 32}, {x = 0, y = 0, z = 0})
  eq(A.hits(b, {x = 0, y = 0, z = 0}), true)                 -- 16 + 16 = 32 u from the centre
  b.pos.x = 32.1; eq(A.hits(b, {x = 0, y = 0, z = 0}), false)
  local m = A.new_shot("missile", {x = 0, y = 0, z = 32 - 16}, {x = 0, y = 0, z = 0})
  eq(A.hits(m, {x = 0, y = 0, z = 0}), true)                 -- model shots: body 64 PSX above the shot
end
function T.damage_maps_to_strength_1()
  -- core/health.lua: any hit = Damage(1), >= 100 = Damage(5); sound_logic HIT_STRENGTH_DMG {20, 40}
  assert(A.DAMAGE > 0 and A.DAMAGE < 20)
end
function T.profiles_game_data()
  local g = B.PROFILES.gunner.groups
  eq(g[0][2], 13); eq(g[0][3], 400); eq(g[0][4], 3500); eq(g[1][1], 4); eq(g[7][2], 99); eq(g[7][4], 450)
  eq(B.PROFILES.bomber.groups[1][1], 6); eq(B.PROFILES.bomber.type, 0x100)
  eq(B.PROFILES.brawler.groups[0][1], 3); eq(B.PROFILES.brawler.type, 0x140)
  eq(B.PROFILES.pistol.groups[5][4], 4000); eq(B.PROFILES.thrower.groups[4][3], 600)
  eq(B.PROFILES.fossil_0.groups[2][2], 10); eq(B.PROFILES.fossil_1.groups[7][2], 1)
  eq(B.PROFILES.fossil_2.groups[7], nil); eq(B.PROFILES.fossil_3.groups, nil)
end
function T.held_items()
  local h = A.held_items(B.PROFILES.gunner.groups)
  eq(#h, 2); eq(h[1], "monkey_gun"); eq(h[2], "monkey_pack")
  eq(#A.held_items(B.PROFILES.fossil_0.groups), 0)
  eq(A.held_items(B.PROFILES.pistol.groups)[1], "monkey_blaster")
end

-- ---------------------------------------------------------------- pickers
function T.try_action_range_and_chance()
  local st = {groups = {[0] = {1, 13, 400, 3500}}}
  eq(A.try_action(st, 0, 399, fixed(0)), false)
  eq(A.try_action(st, 0, 3501, fixed(0)), false)
  eq(A.try_action(st, 0, 1000, fixed(0.12)), true)     -- rand % 100 = 12 < 13
  eq(A.try_action(st, 0, 1000, fixed(0.13)), false)
  eq(A.try_action(st, 1, 1000, fixed(0)), false)       -- group off
end
function T.g1_cooldown()
  local st = {groups = {[1] = {4, 99, 0, 2000}}}
  eq(A.try_action(st, 1, 100, fixed(0)), true)
  A.start(st, 1, 4)
  eq(st.cooldown, 90)
  eq(A.try_action(st, 1, 100, fixed(0)), false)
end
function T.angry_chance()
  local g = {[2] = {1, 10, 0, 2000}, [7] = {1, 1, 0, 600}}
  eq(A.chance(g, 7, true), 100); eq(A.chance(g, 2, true), 2); eq(A.chance(g, 7, false), 1)
end
function T.pick_respects_invulnerable_and_flags()
  local st = {groups = {[7] = {1, 99, 0, 600}, [2] = {1, 99, 0, 2000}}}
  -- rand & 7 = 7 then chance roll 0
  eq(A.pick(st, "A", 100, seq{7 / 8, 0}, true), nil)
  eq(A.pick(st, "A", 100, seq{7 / 8, 0}, false), 7)
  eq(A.pick(st, "B", 100, seq{7 / 8, 0}, false), nil)  -- g7 is not a picker-B group; 12 tries of g7 fail
  eq(A.pick(st, "B", 100, seq{2 / 8, 0}, false), 2)
end

-- ---------------------------------------------------------------- attack ticks
local SP = {x = 1000 * 0.25, y = 0, z = 0}
function T.gun_fires_every_4_ticks_3_shots()
  local st = {}
  local groups = {[0] = {1, 13, 400, 3500}}
  A.start(st, 0, 1)
  eq(st.atk.left, 3)
  local shots, ticks, over = 0, 0, false
  while not over and ticks < 100 do
    local ev; ev, over = A.tick(st, groups, ORIGIN, SP, 1000)
    shots = shots + count(ev, "shot"); ticks = ticks + 1
  end
  eq(shots, 3); eq(ticks, 12)
end
function T.gun_shot_speed_and_origin()
  local o, v = A.gun_shot(5, 0, ORIGIN, {x = 1000, y = 0, z = 0})
  near(math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2), 28.75, 1e-6)
  assert(o.z > 20 and o.z < 30)                    -- ~100 PSX up
  assert(o.x > 40)                                  -- 3 x 64 PSX ahead
end
function T.missile_volley()
  local st = {}
  local groups = {[1] = {6, 99, 0, 3500}}
  A.start(st, 1, 6)
  local shots, ticks, over = 0, 0, false
  while not over and ticks < 200 do
    local ev; ev, over = A.tick(st, groups, ORIGIN, SP, 1000)
    shots = shots + count(ev, "shot"); ticks = ticks + 1
  end
  eq(shots, 6)
end
function T.throw_at_frame_10()
  local st = {}
  local groups = {[4] = {3, 20, 600, 3000}}
  A.start(st, 4, 3)
  local at = {}
  local over, t = false, 0
  while not over and t < 200 do
    local ev; ev, over = A.tick(st, groups, ORIGIN, SP, 1000)
    t = t + 1
    if count(ev, "shot") > 0 then at[#at + 1] = t end
  end
  eq(#at, 3); eq(at[1], 10); eq(at[2], 30); eq(at[3], 50); eq(t, 60)
end
function T.tantrum_pulses()
  local st = {}
  local groups = {[7] = {1, 99, 0, 600}}
  A.start(st, 7, 1)
  local bumps, hits, over, t = 0, 0, false, 0
  while not over and t < 100 do
    local ev; ev, over = A.tick(st, groups, ORIGIN, SP, 100)
    for _, e in ipairs(ev) do if e.kind == "pulse" then if e.hit then hits = hits + 1 else bumps = bumps + 1 end end end
    t = t + 1
  end
  -- 3 anims of 8 frames, 2 bumps each, the blast one tick after the third anim (MEASURED, helper/monkeyhit: 25 ticks)
  eq(bumps, 6); eq(hits, 1); eq(t, 25)
end
function T.out_of_range_gives_up()
  local st = {}
  local groups = {[0] = {1, 13, 400, 3500}}
  A.start(st, 0, 1)
  local over, t = false, 0
  while not over do local _; _, over = A.tick(st, groups, ORIGIN, SP, 5000); t = t + 1 end
  eq(t, A.MAX_IDLE_TICKS)
end

-- ---------------------------------------------------------------- projectiles
function T.bullet_hits_spike()
  local s = A.new_shot("bullet", {x = 0, y = 0, z = A.SPIKE_MID}, {x = 30, y = 0, z = 0})
  local got
  for _ = 1, 20 do
    for _, e in ipairs(A.shot_tick(s, {x = 200, y = 0, z = 0})) do got = got or e end
    if s.dead then break end
  end
  eq(got, "hit")
end
function T.bullet_lifetime()
  local s = A.new_shot("bullet", ORIGIN, {x = 32, y = 0, z = 0})
  local t = 0
  while not s.dead do A.shot_tick(s, nil); t = t + 1 end
  eq(t, 56)
end
function T.missile_homes_then_falls()
  local s = A.new_shot("missile", {x = 0, y = 0, z = 50}, {x = 0, y = 0, z = 10})
  local spike = {x = 300, y = 0, z = 0}
  local hit, boom = false, false
  for _ = 1, 91 do
    for _, e in ipairs(A.shot_tick(s, spike, nil, function() return 0 end)) do
      if e == "hit" then hit = true end
      if e == "boom" then boom = true end
    end
    assert(math.abs(s.vel.x) <= A.MISSILE.maxH + 1e-9)
    if s.dead then break end
  end
  assert(boom, "missile must explode"); assert(s.pos.x > 150, "missile must travel toward Spike")
end
function T.rock_lob_lands_near_spike()
  local o, v = A.rock_throw({x = 0, y = 0, z = 0}, {x = 250, y = 0, z = 0})
  near(v.z, 12)                                      -- 48 PSX per tick up
  local s = A.new_shot("rock", o, v)
  local first
  for _ = 1, 200 do
    for _, e in ipairs(A.shot_tick(s, nil, nil, function() return 0 end)) do
      if e == "dust" and not first then first = s.pos.x end
    end
    if s.dead then break end
  end
  assert(first and first > 150 and first < 350, "rock lands near Spike: " .. tostring(first))
end
function T.banana_trips()
  local o, v = A.banana_drop(ORIGIN)
  local s = A.new_shot("banana", o, v)
  s.rand = fixed(0.5)
  local trip
  for _ = 1, 60 do
    for _, e in ipairs(A.shot_tick(s, {x = 10, y = 0, z = 0}, nil, function() return 0 end)) do
      if e == "trip" then trip = true end
    end
  end
  assert(trip)
end
function T.push_is_up_and_away()
  local v = A.push_velocity(ORIGIN, {x = 10, y = 0, z = 0})
  assert(v.x > 0 and v.z > 0); near(math.sqrt(v.x ^ 2 + v.z ^ 2), 6)
end

-- ---------------------------------------------------------------- brain
local function lcg(seed)
  local s = seed
  return function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
end
function T.brain_without_fight_never_attacks()
  local b = B.new(lcg(3), {profile = "bomber"})
  local see = {nearestDist = 200, mon = ORIGIN, spike = SP}
  for _ = 1, 600 do local _, m = B.step(b, 0.1, see); assert(m ~= "attack") end
  eq(#B.take_events(b), 0)
end
function T.bomber_attacks_while_fleeing()
  local b = B.new(lcg(5), {profile = "bomber", fight = true})
  local see = {nearestDist = 200, mon = ORIGIN, spike = SP}
  local attacked, shots = false, 0
  for _ = 1, 600 do
    local _, m = B.step(b, 0.1, see)
    if m == "attack" then attacked = true end
    for _, e in ipairs(B.take_events(b)) do if e.kind == "shot" then shots = shots + 1 end end
  end
  assert(attacked, "bomber never attacked"); assert(shots >= 6, "shots " .. shots)
end
function T.no_attack_while_spike_invulnerable()
  local b = B.new(lcg(5), {profile = "bomber", fight = true})
  local see = {nearestDist = 200, mon = ORIGIN, spike = SP, spikeInvulnerable = true}
  for _ = 1, 600 do local _, m = B.step(b, 0.1, see); assert(m ~= "attack") end
end
function T.club_stops_attack()
  local b = B.new(lcg(5), {profile = "bomber", fight = true})
  local see = {nearestDist = 200, mon = ORIGIN, spike = SP}
  local n = 0
  repeat local _, m = B.step(b, 0.1, see); n = n + 1 until m == "attack" or n > 600
  eq(b.state, "attack")
  eq(B.hit(b, "stun"), true)
  B.step(b, 0.1, see)
  eq(b.state, "stunned"); eq(b.atk, nil)
end
function T.fossil_drops_peels()
  local b = B.new(lcg(9), {profile = "fossil_2", fight = true})
  local see = {nearestDist = 200, mon = ORIGIN, spike = SP}
  local drops = 0
  for _ = 1, 1200 do
    B.step(b, 0.1, see)
    for _, e in ipairs(B.take_events(b)) do if e.kind == "drop" then eq(e.drop, "banana"); drops = drops + 1 end end
  end
  assert(drops > 0, "no peel in 120 s")
end

function T.fight_scenario()
  local S = dofile("addon/spikegmod/lua/spikegmod/core/scenarios.lua")
  local l = S.layout("fight")
  assert(l and #l == 5)
  for _, e in ipairs(l) do
    assert(B.PROFILES[e.profile].groups, e.tag)
    assert(e.cls == "spike_monkey_" .. e.profile, e.tag)
  end
end

-- The machine gun aims 125 PSX below Spike's feet (EXE 0x80033E4C, y + 0x7D): on level ground its bullets reach a
-- still Spike only from close by; they hit the floor short of him farther away (vanilla). 3 volleys (count 3, as
-- Long) of 3 bullets each; flat ground at z 0.
local function gunVolley(g, count, dist, monZ)
  local st = {}
  local groups = {[g] = g == 0 and {count, 28, 300, 2000} or {count, 10, 400, 4000}}
  local mon, spike = {x = 0, y = 0, z = monZ or 0}, {x = dist, y = 0, z = 0}
  local ground = function() return 0 end
  A.start(st, g, count)
  local shots, hits, grounded, over = {}, 0, 0, false
  local function fly(s)
    if s.dead then return end
    for _, x in ipairs(A.shot_tick(s, spike, nil, ground)) do
      if x == "hit" then hits = hits + 1 elseif x == "ground" then grounded = grounded + 1 end
    end
  end
  while not over do
    local ev; ev, over = A.tick(st, groups, mon, spike, math.sqrt(dist ^ 2 + (monZ or 0) ^ 2) / A.U)
    for _, e in ipairs(ev) do if e.kind == "shot" then shots[#shots + 1] = A.new_shot(e.shot, e.origin, e.vel) end end
    for _, s in ipairs(shots) do fly(s) end
  end
  for _ = 1, 60 do for _, s in ipairs(shots) do fly(s) end end
  return #shots, hits, grounded
end
function T.gun_misses_still_spike_far_on_flat_ground()
  local n, hits, grounded = gunVolley(0, 3, 200)
  eq(n, 9); eq(hits, 0); eq(grounded, 9)                     -- all 9 hit the floor short of him (vanilla)
end
function T.gun_hits_still_spike_close()
  local n, hits = gunVolley(0, 3, 90)                        -- 360 PSX, inside Long's 300-2000
  eq(n, 9); assert(hits >= 1, "hits " .. hits)
  print("    gun volley hits (flat test): 90 u " .. hits .. " / 9, 200 u from 100 up " .. select(2, gunVolley(0, 3, 200, 100)) .. " / 9")
end
function T.gun_hits_from_above()
  local _, hits = gunVolley(0, 3, 200, 100)                  -- monkey on a ledge 100 u up
  assert(hits >= 1, "hits " .. hits)
end
function T.bullet_ground_sound_not_on_timeout()
  eq(A.END_SOUNDS.bullet.hit, "monkey_shot_hit"); eq(A.END_SOUNDS.bullet.ground, "monkey_shot_end")
  local s = A.new_shot("bullet", {x = 0, y = 0, z = 100}, {x = 0, y = 0, z = -10})
  local got
  while not s.dead do for _, e in ipairs(A.shot_tick(s, nil, nil, function() return 0 end)) do got = e end end
  eq(got, "ground")
end

-- helper/hitshape: the vanilla flat test against Spike's body (EXE 0x80078338; the 3-D branch 0x800782EC is dead)
function T.flat_body_test_against_spike_and_postures()
  local b = A.new_shot("bullet", {x = 31.9, y = 0, z = 32 + 47.9}, {x = 0, y = 0, z = 0})
  eq(A.hits(b, {x = 0, y = 0, z = 0}), true)                 -- corner of the cylinder: a sphere missed it
  b.pos.z = 32 + 48.1; eq(A.hits(b, {x = 0, y = 0, z = 0}), false)
  b.pos.z = -15.9; eq(A.hits(b, {x = 0, y = 0, z = 0}), true) -- 16 u below his feet still counts
  -- crouch (class 8): half extent h / 6 = 10.67 u
  b.pos.z = 32 + 26; eq(A.hits(b, {x = 0, y = 0, z = 0, posture = 8}), true)
  b.pos.z = 32 + 27; eq(A.hits(b, {x = 0, y = 0, z = 0, posture = 8}), false)
  -- ledge hang (class 6): the body hangs below the position
  b.pos.z = -32; eq(A.hits(b, {x = 0, y = 0, z = 0, posture = 6}), true)
  b.pos.z = 32 + 20; eq(A.hits(b, {x = 0, y = 0, z = 0, posture = 6}), false)
  -- a GMod-only body (CHOICE: the AABB cylinder)
  eq(A.hits(b, {x = 0, y = 0, z = 0, body = {x = 0, y = 0, z = 40, r = 16, halfH = 36}}), true)
  -- tantrum blast: 64 PSX up, r 200 -> 66 u across, |16 - (feet + 32)| < 82 vertically
  eq(A.pulse_hits({x = 0, y = 0, z = 0}, {x = 65.9, y = 0, z = 0}), true)
  eq(A.pulse_hits({x = 0, y = 0, z = 0}, {x = 66, y = 0, z = 0}), false)
  eq(A.pulse_hits({x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 65}), true)   -- the old 3-D 50 u test missed this
  eq(A.pulse_hits({x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 67}), false)
end


-- [helper/monkeyface] user: "when the monkeys attack Spike they freeze, mostly when swinging at him". The tantrum
-- (anim_38, 8 frames x 3) and the throw (anim_26, 20 frames) are one-shot sequences: the entity now draws the attack's
-- own frame (attack_cycle) and restarts at frame 0 on every replay instead of holding the last frame.
function T.attack_cycle_maps_the_compiled_frames()
  near(A.attack_cycle(7, 0), 0); near(A.attack_cycle(7, 7), 1); near(A.attack_cycle(7, 3), 3 / 7)
  near(A.attack_cycle(7, 8), 0)                                  -- a replay starts again at frame 0
  near(A.attack_cycle(4, 10), 10 / 19)                           -- the throw's release frame
  near(A.attack_cycle(0, 4), 4 / 9); near(A.attack_cycle(5, 9), 1)   -- aim poses (10 frames, held)
  near(A.attack_cycle(1, 29), 0); near(A.attack_cycle(1, 5), 5 / 29)  -- missiles: the looping idle
  eq(A.attack_cycle(3, 5), 0)                                    -- no such group: frame 0
end
function T.tantrum_anim_replays_through_the_whole_attack()
  for _, prof in ipairs({"gunner", "brawler", "pistol", "thrower", "fossil_0"}) do
    local b = B.new(fixed(0.5), {profile = prof, fight = true})
    B.start_attack(b, 7)
    local see = {nearestDist = 50, mon = ORIGIN, spike = {x = 50, y = 0, z = 0}, spikeVel = ORIGIN}
    local cycles, n = {}, 0
    while n < 100 do
      local seqName, mode = B.step(b, 1 / 30, see, {})
      if mode ~= "attack" then break end
      eq(seqName, "anim_38")
      n = n + 1; cycles[n] = b.atkCycle
    end
    eq(n, 24, prof .. ": 25 ticks of tantrum (the last one ends it; MEASURED, helper/monkeyhit)")
    local restarts, held = 0, 0
    for i = 2, n do
      if cycles[i] < cycles[i - 1] then restarts = restarts + 1; near(cycles[i], 0) end
      if cycles[i] == cycles[i - 1] then held = held + 1 end
    end
    -- the anim plays 3 times, then the blast tick shows frame 0 again (MEASURED: monkey +0x5C = first frame, 773)
    eq(restarts, 3, prof .. ": 3 plays + the blast tick at frame 0"); eq(held, 0, prof .. ": never stands on one frame")
  end
end

-- [helper/aggression] spike_monkey_aggression (NOT VANILLA when not 1)
function T.aggression_1_is_vanilla_golden()
  local groups = B.PROFILES.gunner.groups
  for g = 0, 7 do
    for _, angry in ipairs({false, true}) do
      eq(A.chance(groups, g, angry, 1), A.chance(groups, g, angry, nil))
    end
  end
  eq(A.chance(groups, 0, false, 1), 13); eq(A.chance(groups, 7, false, 1), 99); eq(A.chance(groups, 7, true, 1), 9900)
  local lo, hi = A.aggr_window(400, 3500, 1); eq(lo, 400); eq(hi, 3500)
  eq(A.aggr_cooldown(90, 1), 90); eq(A.aggr_cooldown(90, nil), 90)
  local st = {}; A.start(st, 1, 1); eq(st.cooldown, 90)
  local st1 = {aggr = 1}; A.start(st1, 1, 1); eq(st1.cooldown, 90)
end
function T.aggression_scales_chance_range_cooldown()
  local groups = B.PROFILES.gunner.groups
  eq(A.chance(groups, 0, false, 3), 39); eq(A.chance(groups, 7, false, 3), 100, "clamped")
  near(A.chance(groups, 0, false, 0.5), 6.5)
  local lo, hi = A.aggr_window(400, 3500, 3); near(lo, 400 / math.sqrt(3)); near(hi, 3500 * math.sqrt(3))
  lo, hi = A.aggr_window(400, 3500, 0.25); near(lo, 800); near(hi, 1750)
  near(A.aggr_cooldown(90, 3), 30); near(A.aggr_cooldown(90, 0.5), 180)
  local st = {aggr = 2}; A.start(st, 1, 1); near(st.cooldown, 45)
  eq(A.aggr_clamp(9), 3); eq(A.aggr_clamp(-1), 0); eq(A.aggr_clamp("x"), 1); eq(A.aggr_clamp(nil), 1)
  -- 4000 PSX: out of the gun's 3500 at 1, inside at 3 (3500 * 1.73)
  local s1 = {groups = {[0] = {1, 100, 400, 3500}}}
  eq(A.try_action(s1, 0, 4000, fixed(0)), false)
  s1.aggr = 3; eq(A.try_action(s1, 0, 4000, fixed(0)), true)
end
function T.aggression_0_never_attacks()
  local st = {groups = {[0] = {1, 100, 0, 9999}, [7] = {1, 100, 0, 9999}, [2] = {1, 100, 0, 9999}}, aggr = 0}
  for _ = 1, 50 do eq(A.pick(st, "A", 100, math.random), nil); eq(A.pick(st, "B", 100, math.random), nil) end
  local b = B.new(fixed(0.5), {profile = "gunner", fight = true}); b.aggr = 0
  -- flee next to Spike for 60 s of nodes: never an attack
  local see = {nearestDist = 60, angle = 0, los = true, noise = 1, mon = ORIGIN, spike = {x = 60, y = 0, z = 0}}
  local att = false
  for _ = 1, 600 do local _, m = B.step(b, 0.1, see, {}); if m == "attack" then att = true end end
  eq(att, false)
end
local function runLog(aggr, seed)
  local s0 = seed
  local function rng() s0 = (s0 * 1103515245 + 12345) % 2147483648; return s0 / 2147483648 end
  local b = B.new(rng, {profile = "gunner", fight = true}); b.aggr = aggr
  local see = {nearestDist = 100, angle = 0, los = true, noise = 1, mon = ORIGIN, spike = {x = 100, y = 0, z = 0}}
  local out = {}
  for _ = 1, 400 do local q, m = B.step(b, 0.1, see, {}); out[#out + 1] = q .. ":" .. m end
  return table.concat(out, ","), b
end
function T.aggression_1_runs_exactly_as_without_it()
  for seed = 1, 5 do eq(runLog(1, seed), runLog(nil, seed)) end
end
function T.aggression_3_attacks_more_and_can_attack_from_the_alert()
  local function attacks(aggr)
    local n = 0
    for seed = 1, 10 do
      local log = runLog(aggr, seed)
      for _ in log:gmatch("attack") do n = n + 1 end
    end
    return n
  end
  assert(attacks(3) > attacks(1), "more attack steps at 3")
  -- from the alert: a gunner 100 u away (400 PSX: tantrum window 0-450) right at the alert's end
  local b = B.new(fixed(0.0), {profile = "gunner", fight = true}); b.aggr = 2
  b.state, b.t, b.alerted, b.faced = "alert", B.ALERT_TIME, true, true
  local _, m = B.step(b, 0.01, {nearestDist = 100, mon = ORIGIN, spike = {x = 100, y = 0, z = 0}}, {})
  eq(m, "attack")
  local v = B.new(fixed(0.0), {profile = "gunner", fight = true}); v.aggr = 1
  v.state, v.t, v.alerted, v.faced = "alert", B.ALERT_TIME, true, true
  local _, m1 = B.step(v, 0.01, {nearestDist = 100, mon = ORIGIN, spike = {x = 100, y = 0, z = 0}}, {})
  eq(m1, "flee", "vanilla flees after the alert")
end
-- [helper/lampred] user: "stays yellow while it attacks me". A calm monkey hit (flinch / stun) or one that noticed a
-- noise keeps b.suspicious; it spotted Spike and attacked with the lamp still yellow. Vanilla clears bit 19 outside
-- the calm looks (0x800423E8), so the alert and the attack are red.
function T.attack_after_a_calm_flinch_is_red()
  local b = B.new(fixed(0.0), {profile = "gunner", fight = true}); b.aggr = 2
  local see = {nearestDist = 100, mon = ORIGIN, spike = {x = 100, y = 0, z = 0}}
  B.step(b, 1 / 30, {}, {flinched = true})
  for _ = 1, 15 do B.step(b, 1 / 30, {}, {}) end
  eq(b.suspicious, true); eq(B.light(b), 1, "calm after the hit: yellow")
  local attacked = false
  for _ = 1, 60 do
    local _, m = B.step(b, 1 / 30, see, {})
    if b.alerted then eq(B.light(b), 2, "spotted / attacking: red (" .. b.state .. ")") end
    if m == "attack" then attacked = true end
  end
  assert(attacked, "attacked after the alert (aggression 2)")
end
-- vanilla 0x80039B90 checks the misses before "alerted" in every state, attacks included: a monkey whose last calm
-- check missed (+0x249 = 1) and then attacks from a flee node is yellow until a calm check sees Spike (EXE only resets
-- +0x249 at 0x800375C0 / 0x8003C7D0 / 0x8003CC14 / 0x8003DD38, none in the attack states). Kept as vanilla.
function T.attack_with_a_missed_check_is_vanilla_yellow()
  local b = B.new(fixed(0.0), {profile = "gunner", fight = true})
  b.state, b.alerted, b.misses = "attack", true, 1
  eq(B.light(b), 1)
  b.misses = 0; eq(B.light(b), 2)
end
return T
