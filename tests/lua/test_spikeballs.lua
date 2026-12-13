-- helper/stadium-spikes: Stadium Attack's swinging spike balls (pure Lua, levels/spikeballs.lua). Evidence:
-- docs/stadium.md "Spike balls" (EXE overlay 0x8013D770..0x8013DA84; MEASURED phase rule). The ball list is a
-- hand-made stub in the level data file's format (builder/levels/actors.py level_balls), not game data.
local B = dofile("addon/spikegmod/lua/spikegmod/levels/spikeballs.lua")
local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, e, msg) if math.abs(a - b) > e then error((msg or "") .. ": " .. a .. " vs " .. b, 2) end end
local T = {}

local fwd = {pos = {x = 704, y = 2688, z = 565.75}, dir = 1, frame0 = 0, model = "m.mdl"}
local back = {pos = {x = 64, y = 3072, z = 565.75}, dir = -1, frame0 = 47, model = "m.mdl"}

T.frames_and_phase = function()
  eq(B.frame(fwd, 0), 0); eq(B.frame(fwd, 99), 99); eq(B.frame(fwd, 100), 0)       -- one turn = 100 ticks
  eq(B.frame(back, 0), 47); eq(B.frame(back, 1), 46); eq(B.frame(back, 48), 99)     -- backwards, wrapped
  for t = 0, 300 do eq((B.frame(fwd, t) + B.frame(back, t)) % 100, 47, "MEASURED sum") end
end

T.hit_offset_matches_builder = function()
  -- builder/tests/test_stadium_spikes.py: hit_offset(0) = (-559, 568), (25) = (-569, -559) PSX
  local x, y = B.hitOffset(0); near(x, -559 / 4, 1e-9); near(y, 568 / 4, 1e-9)
  x, y = B.hitOffset(25); near(x, -569 / 4, 1e-9); near(y, -559 / 4, 1e-9)
  for f = 0, 99 do x, y = B.hitOffset(f); near(math.sqrt(x * x + y * y), 797 / 4, 0.5) end
end

T.hit_on_the_floor = function()
  local hp = B.hitPos(fwd, 0)                        -- (704 - 139.75, 2688 + 142, 565.75)
  local feet = {x = hp.x, y = hp.y, z = 512}         -- standing on the floor (PSX -2048)
  assert(B.touches(hp, feet), "standing under the ball")
  assert(B.touches(hp, {x = hp.x + 45.9, y = hp.y, z = 512}), "reach (120 + 64) / 4 = 46")
  assert(not B.touches(hp, {x = hp.x + 46, y = hp.y, z = 512}), "strictly less")
  -- vertical: centre = feet + 32 must be within (120 + 128) / 4 = 62 of the ball height
  assert(B.touches(hp, {x = hp.x, y = hp.y, z = 565.75 - 32 + 61.9}))
  assert(not B.touches(hp, {x = hp.x, y = hp.y, z = 565.75 - 32 + 62}), "jumped high enough")
end

T.hits_at_lists_balls = function()
  local list = {fwd, back}
  local hp = B.hitPos(back, 10)
  local h = B.hitsAt(list, 10, {x = hp.x, y = hp.y, z = 512})
  eq(#h, 1); eq(h[1].i, 2)
  eq(#B.hitsAt(list, 10, {x = 0, y = 0, z = 512}), 0)
end

T.sweep_passes_a_still_player_once_a_turn = function()
  -- a player standing on the circle is touched for a few ticks once per 100-tick turn
  local hp = B.hitPos(fwd, 30)
  local p = {x = hp.x, y = hp.y, z = 512}
  local runs, inside = 0, false
  for t = 0, 299 do
    local now = B.touches(B.hitPos(fwd, t), p)
    if now and not inside then runs = runs + 1 end
    inside = now
  end
  eq(runs, 3)
end

T.knock_code_is_a_vanilla_row = function()
  eq(B.KNOCK, 0x203)
  local row = Mv.KNOCK_TABLE[B.KNOCK % 256]
  eq(row[1], 56); eq(row[2], 568)                       -- EXE table 0x800B0250 [3]
end

T.drawn_ball_is_the_hit_point = function()
  -- the model's ball (angle 360 f / 100 from +x toward +y) turned by DRAW_YAW lands on hitOffset(f)
  for f = 0, 99, 7 do
    local a = math.rad(360 * f / 100 + B.DRAW_YAW)
    local x, y = B.hitOffset(f)
    near(x, 797 / 4 * math.cos(a), 0.6); near(y, 797 / 4 * math.sin(a), 0.6)
  end
  near(B.entityYaw(), -90 + 134.47, 0.01)
end

T.sound_rules = function()
  assert(B.soundDue(0)); assert(B.soundDue(23)); assert(not B.soundDue(22))
  assert(B.nearPost(fwd, {x = 704 + 255, y = 2688})); assert(not B.nearPost(fwd, {x = 704 + 256, y = 2688}))
end

T.validate = function()
  assert(B.validate(nil)); assert(B.validate({fwd, back}))
  assert(not B.validate({{pos = {x = 0}, dir = 2, frame0 = 0, model = "m"}}))
  assert(not B.validate({{dir = 1, frame0 = 0, model = "m"}}))
end

return T
