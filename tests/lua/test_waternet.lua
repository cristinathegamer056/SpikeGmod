-- [helper/sounds2] The Water Net core (spikegmod/core/waternet.lua): the vanilla shot gate, flight, catch body,
-- end and swim loop choice (EXE values cited in the module and docs/waternet.md).
local T = {}
local W = dofile("addon/spikegmod/lua/spikegmod/core/waternet.lua")

local function near(a, b, e) return math.abs(a - b) < (e or 1e-6) end
local function eq(a, b) if a ~= b then error("expected [" .. tostring(b) .. "] got [" .. tostring(a) .. "]", 2) end end

function T.shoots_only_while_swimming_alive_and_free()
  for _, a in ipairs({"swim_idle", "swim", "swim_hurt"}) do
    assert(W.canShoot({anim = a, hp = 5}), a)
  end
  assert(not W.canShoot({anim = "idle", hp = 5}))        -- on land R3 is the crouch hide / ammo / RC car
  assert(not W.canShoot({anim = "swim", hp = 0}))        -- HP 0
  assert(not W.canShoot({anim = "swim", hp = 5, out = true}))   -- one net at a time (0x800F51E0)
  assert(not W.canShoot({anim = "swim", hp = 5, look = true}))  -- plain look mode
  assert(not W.canShoot({anim = "swim", hp = 5, allowed = false}))   -- spike_dive 0 (CHOICE gate)
end

function T.direction_follows_the_swim_body()
  local d = W.dir(0, 0)
  assert(near(d.x, 1) and near(d.y, 0) and near(d.z, 0))
  d = W.dir(90, 0x300)                                    -- facing +y, nose down 67.5 deg (dive)
  assert(near(d.x, 0, 1e-9) and near(d.y, math.cos(math.rad(67.5))) and near(d.z, -math.sin(math.rad(67.5))))
end

function T.flies_16_units_a_tick_with_a_growing_body()
  local n = W.new({x = 0, y = 0, z = 0}, W.dir(0, 0))
  local wet = {water = function() return true end, blocked = function() return false end}
  for t = 1, 15 do
    local o = W.step(n, wet)
    assert(o.body, t)
    assert(near(o.body.x, 16 * t), o.body.x)             -- 64 PSX = 16 GMod units per tick
    assert(near(o.body.r, 4 * t), o.body.r)              -- radius 16 t PSX
    eq(n.t, t + 1)
  end
  for t = 16, 20 do                                       -- lingers 5 ticks, no body, no move
    local o = W.step(n, wet)
    assert(not o.body and not o.gone, t)
    assert(near(n.x, 240))
  end
  local o = W.step(n, wet)                                -- t = 21: gone
  assert(o.gone); eq(n.t, 0)
  assert(near(W.scale(n), (0x200 + 21 * 0x400) / 4096))   -- +0x400 every tick from 0x200
end

function T.ends_out_of_the_water_or_at_the_world()
  local n = W.new({x = 0, y = 0, z = 0}, W.dir(0, 0))
  local probe
  local env = {water = function(x, y, z) probe = z; return x < 40 end, blocked = function() return false end}
  assert(W.step(n, env).body); assert(near(probe, -8))    -- probed 32 PSX = 8 u below the net
  assert(W.step(n, env).body)                             -- x 32
  local o = W.step(n, env)                                -- x 48: out of the water
  assert(not o.body); eq(n.t, 17)                         -- t forced to 16, then +1
  local m = W.new({x = 0, y = 0, z = 0}, W.dir(0, 0))
  o = W.step(m, {water = function() return true end, blocked = function() return true end})
  assert(not o.body); eq(m.t, 17)
end

function T.catch_test_is_the_flat_net_test()
  local body = {x = 0, y = 0, z = 0, r = 20}
  assert(W.hits(body, {x = 35, y = 0, z = 0, radius = 16, halfH = 32}))
  assert(not W.hits(body, {x = 37, y = 0, z = 0, radius = 16, halfH = 32}))
  assert(W.hits(body, {x = 0, y = 0, z = 50, radius = 16, halfH = 32}))
  assert(not W.hits(body, {x = 0, y = 0, z = 53, radius = 16, halfH = 32}))
end

function T.monkey_at_the_water_edge_is_caught()
  -- a monkey standing on the bank: its centre 32 u above its feet, feet at the surface (z 0); Spike treading water
  -- shoots level with his hands 8 u under the surface from 100 u away. Water ends at x = 90 (the bank). The net stops
  -- at the bank (tick 6) but its tick-5 body (r 20 at x 80) already reaches the monkey.
  local n = W.new({x = 0, y = 0, z = -8}, W.dir(0, 0))
  local env = {water = function(x, y, z) return x < 90 and z < 0 end, blocked = function() return false end}
  local monkey = {x = 100, y = 0, z = 32, radius = 16, halfH = 32}
  local caught = false
  for _ = 1, 21 do
    local o = W.step(n, env)
    if o.body and W.hits(o.body, monkey) then caught = true end
  end
  assert(caught)
  -- shot 20 u deep, the same monkey is out of reach (vertical gap 52 = r 20 + half height 32, not below it)
  n = W.new({x = 0, y = 0, z = -20}, W.dir(0, 0))
  caught = false
  for _ = 1, 21 do
    local o = W.step(n, env)
    if o.body and W.hits(o.body, monkey) then caught = true end
  end
  assert(not caught)
end

function T.colour_fades_after_ten()
  eq(W.colour(10), 255); eq(W.colour(11), 204); eq(W.colour(15), 0); eq(W.colour(20), 0)
  assert(W.secondPass(15)); assert(not W.secondPass(16)); assert(W.secondPass(17))
end

function T.swim_loop_choice()
  eq(W.swimLoop("swim", false, 0), "stroke")              -- anim 71: 0x73 even when slow
  eq(W.swimLoop("swim", true, 0), "fast")                 -- R1/R2: 0x3F
  eq(W.swimLoop("swim_idle", false, 9), "stroke")         -- moving >= 9 PSX/tick
  eq(W.swimLoop("swim_idle", false, 8.9), nil)
  eq(W.swimLoop("idle", false, 50), nil)
  eq(#W.LOOP_SOUNDS.stroke, 2); eq(#W.LOOP_SOUNDS.fast, 2)
end

function T.net_model_up_axis_along_the_flight()
  local p, y = W.upAngles({x = 1, y = 0, z = 0}); assert(near(p, 90) and near(y, 0))
  p, y = W.upAngles({x = 0, y = 0, z = 1}); assert(near(p, 0))
  p, y = W.upAngles({x = 0, y = 1, z = 0}); assert(near(p, 90) and near(y, 90))
end

return T
