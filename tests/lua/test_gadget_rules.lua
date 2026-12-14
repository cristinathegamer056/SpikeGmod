local G = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")
local A = dofile("addon/spikegmod/lua/spikegmod/core/anim_pick.lua")
local T = {}

local function monkey(o) o = o or {}; o.isMonkey = true; if o.alive == nil then o.alive = true end; return o end
local function ply(o) o = o or {}; o.isPlayer = true; if o.alive == nil then o.alive = true end; return o end

function T.test_pvp_off_ignores_players()
  assert(G.can_affect(ply(), 10, false) == false)
  assert(G.can_affect(ply(), 10, true) == true)
  assert(G.can_affect(monkey(), 10, false) == true)
end

function T.test_spawn_protection_blocks_catch()
  local p = ply({spawnProtectedUntil = 13})
  assert(G.can_affect(p, 12, true) == false)
  assert(G.on_net(p) == "catch")
  assert(G.can_affect(p, 13.5, true) == true)
end

function T.test_club_skips_stunned_and_immune_players()
  local p = ply({stunned = true})
  assert(G.can_affect(p, 10, true, "club") == false)
  assert(G.can_affect(p, 10, true, "net") == true)  -- stun then net
  local q = ply({stunImmuneUntil = 12})
  assert(G.can_affect(q, 11, true, "club") == false)
  assert(G.can_affect(q, 11, true, "net") == true)
  assert(G.can_affect(q, 12.5, true, "club") == true)
  assert(G.can_affect(ply(), 10, true, "club") == true)
  assert(G.STUN_IMMUNE == 2)
end

function T.test_monkey_caught_once()
  local m = monkey()
  assert(G.can_affect(m, 1, true) == true)
  m.caught = true
  assert(G.can_affect(m, 1, true) == false)
end

function T.test_dead_player_ignored()
  assert(G.can_affect(ply({alive = false}), 1, true) == false)
end

function T.test_club_stuns_net_catches()
  assert(G.on_club(monkey()) == "stun" and G.on_net(monkey()) == "catch")
  assert(G.on_club({}) == nil and G.on_net({}) == nil)
  assert(G.SPAWN_PROTECT == 3)
  -- [s12] user: a stunned player gets back up once the fall is over: the stun lasts the knock-down chain + get-up
  local A = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")
  local f = 0
  for _, name in ipairs(A.KNOCKDOWN) do f = f + A.FRAMES[name] end
  f = f + A.FRAMES.knockdown_getup
  assert(math.abs(G.STUN_TIME - f / 30) < 1e-9, "stun = the fall and the get-up: " .. G.STUN_TIME .. " vs " .. f / 30)
  -- broad-phase radii from the vanilla spheres: club 50 + 36 + 16, net 64 + 36 + 16
  assert(G.REACH_CLUB == 102 and G.REACH_NET == 116)
end

function T.test_hit_due_frame_boundary()
  -- vanilla: club:5 (club_swing_1) frame 4, net:0 (net_swing_start) frame 9 (disc entry 8 event lists)
  assert(G.CLUB_HIT_FRAME == 4 and G.CLUB_HIT_FRAME < A.FRAMES.club_swing_1)
  assert(G.NET_HIT_FRAME == 9 and G.NET_HIT_FRAME < A.FRAMES.net_swing_start)
  assert(G.hit_due("club", 3 / 30) == false)
  assert(G.hit_due("club", 4 / 30) == true)
  assert(G.hit_due("club", 4 / 30 - 1e-9) == true)
  assert(G.hit_due("net", 8.9 / 30) == false)
  assert(G.hit_due("net", 9 / 30) == true)
  assert(G.hit_due("bogus", 5) == false)
end

function T.test_chain_length()
  assert(math.abs(G.chain_length("club") - 35 / 30) < 1e-9)
  assert(math.abs(G.chain_length("net") - 48 / 30) < 1e-9)
  local sum = 0
  for _, s in ipairs(A.CHAINS.club) do sum = sum + A.FRAMES[s] end
  assert(sum == 35)
  sum = 0
  for _, s in ipairs(A.CHAINS.net) do sum = sum + A.FRAMES[s] end
  assert(sum == 48)
end

function T.test_swing_valid()
  local ok = {valid = true, alive = true, sameWeapon = true, sameStart = true, frozen = false}
  assert(G.swing_valid(ok) == true)
  for _, k in ipairs({"valid", "alive", "sameWeapon", "sameStart"}) do
    local c = {}
    for a, b in pairs(ok) do c[a] = b end
    c[k] = false
    assert(G.swing_valid(c) == false, k)
  end
  local f = {}
  for a, b in pairs(ok) do f[a] = b end
  f.frozen = true
  assert(G.swing_valid(f) == false)
  -- netted and respawned: swing was cleared, start no longer matches
  assert(G.swing_valid({valid = true, alive = true, sameWeapon = true, sameStart = false, frozen = false}) == false)
end
-- Reach (vanilla hit volumes, gadget_rules.lua). Spike at the origin facing +x. Monkeys use the game's body:
-- radius 16, 64 tall, centre 32 above the feet (what catch.lua passes).
local function spike(o)
  o = o or {}
  return {x = o.x or 0, y = o.y or 0, eyeZ = (o.z or 0) + 44, feetZ = o.z or 0, fx = o.fx or 1, fy = o.fy or 0}
end
local function box(cx, cy, z, half, h)
  return {mins = {x = cx - half, y = cy - half, z = z}, maxs = {x = cx + half, y = cy + half, z = z + h}}
end
local function monkeyAt(cx, cy, z)
  local t = box(cx, cy, z or 0, 10, 40)
  t.radius, t.halfH, t.centerZ = G.MONKEY_RADIUS, G.MONKEY_HALF_H, (z or 0) + G.MONKEY_HALF_H
  return t
end

function T.test_vanilla_body_and_spheres()
  assert(G.MONKEY_RADIUS == 16 and G.MONKEY_HALF_H == 32)
  local c1, c2, n = G.CLUB_SPHERES[1], G.CLUB_SPHERES[2], G.NET_SPHERE
  assert(c1.fwd == 8 and c1.up == 74 and c1.r == 36)
  assert(c2.fwd == 50 and c2.up == 70 and c2.r == 36)
  assert(n.fwd == 64 and n.up == 32 and n.r == 36)
end

function T.test_club_reach_straight_ahead()
  -- helper/hitshape: the vanilla flat test (EXE 0x80078338): frame 5 (50 ahead, 70 up, r 36) vs a monkey (r 16,
  -- centre 32 up, half 32): horizontal < 52, vertical 38 < 68 -> up to 102 ahead (the old 3-D sphere: ~85.5)
  for _, d in ipairs({0, 20, 40, 60, 85, 101.9}) do assert(G.in_reach(spike(), monkeyAt(d, 0), "club") == true, d) end
  assert(G.in_reach(spike(), monkeyAt(102, 0), "club") == false)
  -- frame-4 body over Spike's head (8 ahead, 74 up): 43 behind is hit, 45 is not (was 20 / 25)
  assert(G.in_reach(spike(), monkeyAt(-43, 0), "club") == true)
  assert(G.in_reach(spike(), monkeyAt(-45, 0), "club") == false)
  local hit, d = G.in_reach(spike(), monkeyAt(102, 0), "club")
  assert(hit == false and math.abs(d - 102) < 1e-9)
end

function T.test_club_reach_side_and_height()
  assert(G.in_reach(spike(), monkeyAt(50, 51), "club") == true)
  assert(G.in_reach(spike(), monkeyAt(50, 53), "club") == false)
  assert(G.in_reach(spike(), monkeyAt(0, 50), "club") == true, "frame 4 beside Spike: 50.6 < 52")
  assert(G.in_reach(spike(), monkeyAt(0, 52), "club") == false)
  assert(G.in_reach(spike(), monkeyAt(100, 0, 38), "club") == true)
  -- height: frame 4 (74 up, 42 from a monkey 50 ahead) reaches a monkey centre up to 74 + 68 = 142 (feet 110)
  assert(G.in_reach(spike(), monkeyAt(50, 0, 109), "club") == true)
  assert(G.in_reach(spike(), monkeyAt(50, 0, 111), "club") == false)
  assert(G.in_reach(spike({fx = 0, fy = 0}), monkeyAt(45, 0), "club") == false)
  assert(G.in_reach(spike(), monkeyAt(45, 0), "bogus") == false)
end

function T.test_net_reach()
  -- horizontal gap to the sphere at 64 ahead < 52: 12 < d < 116 straight ahead
  assert(G.in_reach(spike(), monkeyAt(12, 0), "net") == false) -- at Spike's feet: under the net
  assert(G.in_reach(spike(), monkeyAt(13, 0), "net") == true)
  assert(G.in_reach(spike(), monkeyAt(115, 0), "net") == true)
  assert(G.in_reach(spike(), monkeyAt(116, 0), "net") == false)
  assert(G.in_reach(spike(), monkeyAt(64, 51), "net") == true)
  assert(G.in_reach(spike(), monkeyAt(64, 53), "net") == false)
  -- vertical: |gap| < 36 + 32
  assert(G.in_reach(spike(), monkeyAt(64, 0, 67), "net") == true)
  assert(G.in_reach(spike(), monkeyAt(64, 0, 69), "net") == false)
  assert(G.in_reach(spike(), monkeyAt(-45, 0), "net") == false)
  assert(G.in_reach(spike({fx = -1}), monkeyAt(-45, 0), "net") == true)
end

function T.test_reach_diagonal_aim_and_players()
  local d = 45 / math.sqrt(2)
  assert(G.in_reach(spike({fx = 3, fy = 3}), monkeyAt(d, d), "club") == true)
  -- player target: AABB defaults (radius = half width, centre mid-height)
  assert(G.in_reach(spike(), box(45, 0, 0, 12, 50), "club") == true)
  assert(G.in_reach(spike(), box(45, 0, 0, 12, 50), "net") == true)
  assert(G.in_reach(spike(), box(-45, 0, 0, 16, 72), "club") == false)
  assert(G.in_reach(spike(), box(120, 0, 0, 12, 50), "club") == false)
end

function T.test_per_frame_volumes()
  local V = G.VOL
  assert(G.CLUB_SPHERES[1].frame == 4 and G.CLUB_SPHERES[2].frame == 5 and G.NET_SPHERE.frame == 9)
  -- frame-4 sphere alone (over Spike's head, 8 ahead): 20 behind hits, 70 ahead does not; frame 5 the other way
  assert(G.in_reach(spike(), monkeyAt(-20, 0), "club", V.club_f4) == true)
  assert(G.in_reach(spike(), monkeyAt(70, 0), "club", V.club_f4) == false)
  assert(G.in_reach(spike(), monkeyAt(70, 0), "club", V.club_f5) == true)
  assert(G.in_reach(spike(), monkeyAt(-20, 0), "club", V.club_f5) == false)
  -- the net sphere keeps its horizontal test when passed by key
  assert(G.in_reach(spike(), monkeyAt(64, 0, 67), "net", V.net_f9) == true)
  assert(G.in_reach(spike(), monkeyAt(64, 0, 69), "net", V.net_f9) == false)
end

function T.test_spin_rings_all_round()
  -- Decoded type-6 bodies on the club (EXE 0x8007C468), means over the spin poses: body 1 41.5 out, 30.75 up, r 44;
  -- body 2 61 out, 31.25 up, r 36; swept round Spike (GUESS). Monkey centre 32 up, radius 16.
  local V, R = G.VOL, G.SPIN_RINGS
  assert(V.spin == R and #R == 2)
  assert(R[1].fwd == 41.5 and R[1].up == 30.75 and R[1].r == 44 and R[1].ring)
  assert(R[2].fwd == 61 and R[2].up == 31.25 and R[2].r == 36 and R[2].ring)
  for _, a in ipairs({0, 90, 180, 270, 45}) do
    local c, s = math.cos(math.rad(a)), math.sin(math.rad(a))
    assert(G.in_reach(spike(), monkeyAt(64 * c, 64 * s), "club", V.spin) == true, a)
    assert(G.in_reach(spike(), monkeyAt(112.9 * c, 112.9 * s), "club", V.spin) == true, a)
    assert(G.in_reach(spike(), monkeyAt(113.1 * c, 113.1 * s), "club", V.spin) == false, a)
  end
  -- body 1 covers the inside: a monkey at Spike's feet is hit (the old single ring missed < 12)
  assert(G.in_reach(spike(), monkeyAt(0, 0), "club", V.spin) == true)
  assert(G.in_reach(spike({fx = 0, fy = 0}), monkeyAt(-64, 0), "club", V.spin) == true)
  -- height (flat test): body 1 (30.75 up, r 44) reaches a monkey centre up to 30.75 + 76 = 106.75 (feet 74.75)
  assert(G.in_reach(spike(), monkeyAt(61, 0, 74), "club", V.spin) == true)
  assert(G.in_reach(spike(), monkeyAt(61, 0, 76), "club", V.spin) == false)
  assert(G.REACH_SPIN == 113)
end

-- club:5 frame 6 type-6 event (decoded by helper/flinch, wired by helper/movefix): two bodies on the club in the
-- frame-6 pose, 232 / 321 PSX ahead, 87 up, r 176 / 144 (58 / 80.25 ahead, 21.75 up, r 44 / 36 u); stun (0x24).
function T.test_club_f6_volume()
  local V, F = G.VOL, G.CLUB_F6
  assert(V.club_f6 == F and #F == 2)
  assert(F[1].fwd == 58 and F[1].up == 21.75 and F[1].r == 44 and not F[1].ring)
  assert(F[2].fwd == 80.25 and F[2].up == 21.75 and F[2].r == 36 and not F[2].ring)
  -- body 2 reaches a monkey centre (32 up, r 16) to 80.25 + 52 = 132.25 ahead (flat test; the sphere gave 131.2)
  assert(G.in_reach(spike(), monkeyAt(132.2, 0), "club", V.club_f6) == true)
  assert(G.in_reach(spike(), monkeyAt(132.3, 0), "club", V.club_f6) == false)
  -- body 1 covers up to Spike himself, not behind him
  assert(G.in_reach(spike(), monkeyAt(0, 0), "club", V.club_f6) == true)
  assert(G.in_reach(spike(), monkeyAt(-5, 0), "club", V.club_f6) == false)
  assert(G.ATTACK.club_f6 == 0x24 and G.club_effect("club_f6") == "stun")
  -- broad phase covers it (catch.lua uses G.reach)
  assert(G.REACH_CLUB_F6 == 132.25 and G.reach("club", "club_f6") == 132.25)
  assert(G.reach("club", "spin") == G.REACH_SPIN and G.reach("club", "club_f4") == G.REACH_CLUB)
  assert(G.reach("club") == G.REACH_CLUB and G.reach("net", "net_f9") == G.REACH_NET)
end

function T.test_spin_flinches_swing_stuns()
  -- attack types (GAME DATA): club:5 0x24 -> stun, spin 0x14 -> flinch (EXE 0x800420C4)
  assert(G.ATTACK.spin == 0x14 and G.ATTACK.club_f4 == 0x24 and G.ATTACK.club_f5 == 0x24)
  assert(G.club_effect("spin") == "flinch")
  assert(G.club_effect("club_f4") == "stun" and G.club_effect("club_f5") == "stun")
  assert(G.club_effect(nil) == "stun")                     -- old attack-button path = the club:5 swing
  assert(G.on_club(monkey(), "spin") == "flinch" and G.on_club(ply(), "spin") == "flinch")
  assert(G.on_club(monkey(), "club_f5") == "stun" and G.on_club(monkey()) == "stun")
  assert(G.on_club({}, "spin") == nil)
  assert(G.on_net(monkey(), "net_f9") == "catch")
  assert(G.FLINCH_IMMUNE == 1)
end
-- helper/hitshape: the vanilla body test and bodies (EXE 0x80078338, 0x80077C28, 0x80078344)
function T.test_flat_body_test_and_postures()
  local tg = {x = 0, y = 0, z = 32, r = 16, halfH = 32}
  assert(G.flat_hit({x = 51.9, y = 0, z = 32, r = 36}, tg) and not G.flat_hit({x = 52, y = 0, z = 32, r = 36}, tg))
  assert(G.flat_hit({x = 0, y = 0, z = 32 + 67.9, r = 36}, tg) and not G.flat_hit({x = 0, y = 0, z = 100, r = 36}, tg))
  -- a corner the old sphere missed
  assert(G.flat_hit({x = 50, y = 0, z = 32 + 60, r = 36}, tg))
  local b = G.spike_body({x = 0, y = 0, z = 0})
  assert(b.z == 32 and b.r == 16 and b.halfH == 32)
  b = G.spike_body({x = 0, y = 0, z = 0}, 8)
  assert(b.z == 32 and math.abs(b.halfH - 64 / 6) < 1e-9, "crouch: h / 3")
  b = G.spike_body({x = 0, y = 0, z = 0}, 6)
  assert(b.z == -32 and b.halfH == 32, "ledge hang: the body hangs below the position")
  local m = G.monkey_body({x = 1, y = 2, z = 3})
  assert(m.z == 35 and m.r == 16 and m.halfH == 32)
  local a = G.aabb_body({x = -10, y = -5, z = 0}, {x = 10, y = 5, z = 70})
  assert(a.z == 35 and a.r == 5 and a.halfH == 35)
end

return T
