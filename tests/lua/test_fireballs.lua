-- helper/stadium-fireballs: Stadium Attack's lava fireballs (pure Lua, levels/fireballs.lua). Evidence:
-- docs/stadium.md "Lava fireballs" (EXE overlay 0x8013DAEC; MEASURED flight law, hit and knock). The fireball list is a
-- hand-made stub in the level data file's format (builder/levels/actors.py level_fireballs), not game data.
local F = dofile("addon/spikegmod/lua/spikegmod/levels/fireballs.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e, msg) if math.abs(a - b) > e then error((msg or "") .. ": " .. a .. " vs " .. b, 2) end end
local T = {}

-- record (-2816, -3072, -3328) PSX -> GMod (x / 4, z / 4, -y / 4)
local list = {{pos = {x = -704, y = -832, z = 768}, type = 0x2F, model = "m.mdl"},
              {pos = {x = -1216, y = -1088, z = 768}, type = 0x2F, model = "m.mdl"}}

T.generator_and_draws = function()
  eq(F.lcg(0), 1); eq(F.lcg(65535), (65535 * 5 + 1) % 65536)
  -- EXE 0x80056CE0 integer path (mult 0x80808081): v * 4096 / 255 rounded down, mod 4096
  for v = 0, 255 do eq(F.angleOf(v), math.floor(v * 4096 / 255) % 4096, "angle " .. v) end
  eq(F.angleOf(255), 0); eq(F.angleOf(128), 2056)
  eq(F.vyOf(0), -120); eq(F.vyOf(255), -159)            -- -120 - (5 * 255 >> 5) = -159
end

T.flight_law_matches_measured_samples = function()
  -- MEASURED (flog.py, ball 0): relaunch with vy0 -136 at y -3072; two ticks later y -3332 (= -260), vy -128
  local L = {drop = 0, vy0 = -136}
  eq(F.dy(L, 2), -260)
  eq(F.dy(L, 0), 0)
end

T.periods = function()
  eq(F.period(-120, 0), 60); eq(F.period(-136, 0), 68); eq(F.period(-159, 0), 79)
  eq(F.period(-120, 100), 59); eq(F.period(-159, 100), 78)     -- the first launch starts 100 under the record
  for v = -159, -120 do
    local P = F.period(v, 0)
    assert(F.dy({drop = 0, vy0 = v}, P) > 0 and F.dy({drop = 0, vy0 = v}, P - 1) <= 0)
  end
end

T.launch_circle = function()
  local s = F.newSim(list, 1234)
  for t = 0, 3000, 37 do
    local k, L = F.launchAt(s, 1, t)
    local R = (k == 1) and F.START_R or F.LAUNCH_R
    near(math.sqrt(L.dx * L.dx + L.dz * L.dz), R, 1.5, "radius")
    assert(L.vy0 <= -120 and L.vy0 >= -159)
    assert(t >= L.T and t < L.T + L.P)
  end
  local k1, L1 = F.launchAt(s, 1, 0); eq(k1, 1); eq(L1.T, 0); eq(L1.drop, 100)
  local k2, L2 = F.launchAt(s, 1, L1.P); eq(k2, 2); eq(L2.T, L1.P); eq(L2.drop, 0)
end

T.same_seed_same_flight_any_order = function()
  -- every client and the server build their own sim: same seed -> same positions, whatever order ticks are asked in
  local a, b = F.newSim(list, 777), F.newSim(list, 777)
  local p1 = F.pos(a, 2, 5000)
  for t = 0, 5000, 13 do F.pos(b, 2, t) end
  local p2 = F.pos(b, 2, 5000)
  eq(p1.x, p2.x); eq(p1.y, p2.y); eq(p1.z, p2.z)
  local back = F.pos(b, 2, 10); local fresh = F.pos(F.newSim(list, 777), 2, 10)
  eq(back.z, fresh.z)
  local c = F.newSim(list, 778)                          -- another seed: another flight
  local diff = false
  for t = 0, 600, 10 do if F.pos(c, 2, t).z ~= F.pos(a, 2, t).z then diff = true end end
  assert(diff)
  assert(F.newSim(list, 777).balls[1].ra ~= F.newSim(list, 777).balls[2].ra, "balls get their own streams")
end

T.positions_in_gmod_units = function()
  local s = F.newSim(list, 5)
  local _, L = F.launchAt(s, 1, 0)
  local p = F.pos(s, 1, 0)
  near(p.x, -704 + L.dx / 4, 1e-9); near(p.y, -832 + L.dz / 4, 1e-9)
  near(p.z, 768 - 100 / 4, 1e-9)                         -- 100 PSX under the record = 25 u lower
  local top = -math.huge
  for t = 0, L.P - 1 do top = math.max(top, F.pos(s, 1, t).z) end
  assert(top > 768 + 400 and top < 768 + 800, "apex " .. top)   -- 1800..3160 PSX over the record
end

T.relaunch_tick_attack_is_the_old_point = function()
  local s = F.newSim(list, 42)
  local _, L1 = F.launchAt(s, 1, 0)
  local t = L1.P                                          -- the relaunch tick
  local a, d = F.attackPos(s, 1, t), F.pos(s, 1, t)
  near(a.x, -704 + L1.dx / 4, 1e-9)
  assert(a.z < 768, "attack under the record height")
  near(d.z, 768, 1e-9)                                    -- drawn: back at the record height, new point
  local r = F.relaunches(s, 1, 0, t)
  eq(#r, 1); eq(r[1].t, t); near(r[1].pos.z, 768, 1e-9)
  eq(#F.relaunches(s, 1, t, t), 0)
  local many = F.relaunches(s, 1, 0, 30 * 60)             -- a minute: 22..30 launches (60..79 ticks each)
  assert(#many >= 22 and #many <= 30, #many)
end

T.draw_pos_is_smooth_and_not_blended_across_a_relaunch = function()
  local s = F.newSim(list, 9)
  local _, L1 = F.launchAt(s, 1, 0)
  local p = F.drawPos(s, 1, 10.5)
  near(p.z, (F.pos(s, 1, 10).z + F.pos(s, 1, 11).z) / 2, 1e-9)
  local q = F.drawPos(s, 1, L1.P - 0.5)
  eq(q.z, F.pos(s, 1, L1.P - 1).z)
end

T.attack_test = function()
  local hp = {x = 0, y = 0, z = 900}
  -- Spike's feet 32 u under the ball = his centre on it
  assert(F.touches(hp, {x = 0, y = 0, z = 868}))
  assert(F.touches(hp, {x = 40.9, y = 0, z = 868}), "reach (100 + 64) / 4 = 41")
  assert(not F.touches(hp, {x = 41, y = 0, z = 868}))
  assert(F.touches(hp, {x = 0, y = 0, z = 868 + 56.9}), "vertical (100 + 128) / 4 = 57")
  assert(not F.touches(hp, {x = 0, y = 0, z = 868 + 57}))
  assert(not F.touches(hp, {x = 0, y = 0, z = 868 - 57}))
end

T.hits_follow_the_ball = function()
  local s = F.newSim(list, 3)
  local _, L = F.launchAt(s, 1, 200)
  local t = L.T + 20
  local hp = F.attackPos(s, 1, t)
  local h = F.hitsAt(s, t, {x = hp.x, y = hp.y, z = hp.z - 32})
  eq(#h, 1); eq(h[1].i, 1)
  eq(#F.hitsAt(s, t + 15, {x = hp.x, y = hp.y, z = hp.z - 32}), 0)   -- the ball has moved on
end

T.knock_is_row_2 = function()
  eq(F.KNOCK, 0x202)
  local row = Mv.KNOCK_TABLE[F.KNOCK % 256]
  eq(row[1], 40); eq(row[2], 682)                         -- EXE table 0x800B0250 [2]; MEASURED ~21 across, 34.6 up
  near(40 * math.cos(682 * 2 * math.pi / 4096), 20.0, 0.1)
  near(40 * math.sin(682 * 2 * math.pi / 4096), 34.6, 0.1)
  local s = {anim = "idle", vx = 0, vy = 0, vz = 0}
  eq(Mv.react(s, 1, 0, F.KNOCK), "knock")                 -- anim 29 (MEASURED)
end

T.sounds_and_range = function()
  eq(#F.HIT_SOUNDS, 4)                                    -- sound_events.lua MAX_NAMES
  eq(F.HIT_SOUNDS[1], "spike_hit_2"); eq(F.HIT_SOUNDS[3], "spike_knock")
  eq(F.SOUNDS[1], "stadium_fireball"); eq(F.SOUNDS[2], "stadium_fireball_2")
  assert(F.inSoundRange({x = 0, y = 0}, {x = 639, y = 0}))
  assert(not F.inSoundRange({x = 0, y = 0}, {x = 460, y = 460}), "a circle, not a box")
end

T.validate = function()
  assert(F.validate(nil)); assert(F.validate(list))
  assert(not F.validate({{pos = {x = 0, y = 0}, model = "m"}}))
  assert(not F.validate({{pos = {x = 0, y = 0, z = 0}}}))
  assert(not F.validate(5))
end

return T
