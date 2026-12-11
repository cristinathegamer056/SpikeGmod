-- Cookie dispenser (helper/dispenser, docs/dispenser.md): the pure rules (core/dispenser.lua) and the entity
-- (entities/spike_cookie_dispenser.lua) and dropped cookie (entities/spike_pickup.lua StartDrop) on stubs. Says nothing
-- about the real engine (traces, triggers, networking, the model).
local T = {}
local D = dofile("addon/spikegmod/lua/spikegmod/core/dispenser.lua")
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

-- ---------------------------------------------------------------- pure rules
function T.use_cooldown_and_animation_as_vanilla()
  local d = D.new()
  assert(D.ready(d))
  assert(D.use(d), "first use")
  eq(d.frame, 58); eq(d.cool, 90); eq(d.state, 1)
  assert(not D.use(d), "not while the hit plays")
  for _ = 1, 29 do D.tick(d) end
  eq(d.state, 1); eq(d.frame, 87)
  D.tick(d)
  eq(d.state, 0, "back to idle after 30 ticks"); eq(d.frame, 0)
  assert(not D.use(d), "cooldown still running (90 ticks)")
  for _ = 1, 59 do D.tick(d) end
  eq(d.cool, 1); assert(not D.use(d))
  D.tick(d)
  assert(D.use(d), "used again after 90 ticks: it refills")
end

function T.idle_loops_0_to_57()
  local d = D.new()
  for _ = 1, 57 do D.tick(d) end
  eq(d.frame, 57)
  D.tick(d)
  eq(d.frame, 0)
end

function T.frame_at_matches_the_tick_rules()
  eq(D.frame_at(0, 0), 58)
  eq(D.frame_at(29 / 30 + 0.001, 0), 87)
  eq(D.frame_at(1.0 + 0.001, 0), 0, "idle frame 0 right after the hit")
  eq(D.frame_at(nil, 57 / 30 + 0.001), 57)
  eq(D.frame_at(nil, 58 / 30 + 0.001), 0)
end

function T.which_attacks_trigger_it()
  for _, s in ipairs({"club", "spin", "crawl_club", "pellet", "punch", "hoop", "flyer"}) do
    assert(D.triggers(s, 50), s)
  end
  for _, s in ipairs({"net", "waternet", "blast", "car", "monkey_shot", "tantrum", "body", "nope"}) do
    assert(not D.triggers(s, 50), s)
  end
  assert(not D.triggers("club", nil), "no player: no use")
  assert(D.triggers("pellet", 127.9)); assert(not D.triggers("pellet", 128), "Spike within 512 PSX = 128 u")
end

function T.box_and_volume_tests()
  local p = {x = 0, y = 0, z = 0}
  assert(D.touches({x = 0, y = 0, z = 40, r = 1}, p), "inside")
  assert(D.touches({x = 25, y = 0, z = 40, r = 6}, p), "box half 20 + r 6 > 25")
  assert(not D.touches({x = 27, y = 0, z = 40, r = 6}, p))
  assert(not D.touches({x = 0, y = 0, z = 75, r = 10}, p), "box 64 tall")
  local sw = {x = -40, y = 0, feetZ = 0, fx = 1, fy = 0}
  assert(D.volume_touches(sw, {fwd = 30, up = 30, r = 10}, p))
  assert(not D.volume_touches(sw, {fwd = 0, up = 30, r = 10}, p))
  assert(D.volume_touches({x = 0, y = -40, feetZ = 0, fx = 1, fy = 0}, {fwd = 30, up = 30, r = 10, ring = true}, p),
         "the spin ring is tested at its point nearest the dispenser")
end

function T.drop_uses_the_two_lcgs()
  local r = {a = 0, b = 0}
  local c = D.drop({x = 0, y = 0, z = 0}, r)
  -- a: 0 -> 1 -> 6 -> 31 ; b: 0 -> 1 ; draws (x >> 8) & 31 are all 0 for such small states
  eq(r.a, 31); eq(r.b, 1)
  eq(c.vx, -16); eq(c.vz, -16); eq(c.vy, -31); eq(c.spin, 0)
  r = {a = 0x7FFF, b = 0x1234}
  for _ = 1, 50 do
    c = D.drop({x = 0, y = 0, z = 0}, r)
    assert(c.vx >= -16 and c.vx <= 15 and c.vz >= -16 and c.vz <= 15, "spread")
    assert(c.vy <= -31 and c.vy >= -62, "always up")
  end
end

function T.flight_bounces_settles_and_goes()
  local c = {x = 0, y = -320, z = 0, vx = 3, vy = -40, vz = 0, state = 0, age = 0, timer = 0}
  local ground = function() return 0 end            -- flat floor at y = 0: rest at -64
  local bounces, settled = 0, nil
  for t = 1, 200 do
    local ev = D.fly(c, ground)
    if ev == "bounce" then bounces = bounces + 1 end
    if c.state == 1 and not settled then settled = t end
    assert(c.y <= -64, "never under the rest height")
  end
  assert(bounces >= 1 and settled and settled <= D.AIR_MAX + 1, "it came to rest")
  eq(c.y, -64)
  local gone
  for t = 1, 300 do if D.fly(c, ground) == "gone" then gone = t break end end
  assert(gone and gone <= D.LIFE, "gone within 240 ticks of resting")
end

function T.flight_stops_after_90_ticks_without_ground()
  local c = {x = 0, y = 0, z = 0, vx = 0, vy = -40, vz = 0, state = 0, age = 0, timer = 0}
  for _ = 1, 91 do D.fly(c, function() return nil end) end
  eq(c.state, 1); eq(c.timer, D.LIFE - 0)
end

function T.wall_halves_and_reverses()
  local c = {x = 0, y = 0, z = 0, vx = 10, vy = 0, vz = -7, state = 0, age = 0, timer = 0}
  D.fly(c, function() return -300 end)              -- ground far above: a wall
  eq(c.x, 0); eq(c.z, 0); eq(c.vx, -5); eq(c.vz, 3)
end

function T.blink_in_the_last_45_ticks()
  assert(D.visible(0)); assert(D.visible(46)); assert(D.visible(45)); assert(not D.visible(44)); assert(D.visible(1))
end

-- ---------------------------------------------------------------- the entity on stubs
local function stubs()
  local W = {now = 10, made = {}, sounds = {}, hooks = {}}
  local saved = {}
  local function set(k, v) if saved[k] == nil then saved[k] = {rawget(_G, k)} end rawset(_G, k, v) end
  W.restore = function() for k, v in pairs(saved) do rawset(_G, k, v[1]) end end
  local V = {}
  V.__index = V
  V.__add = function(a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}, V) end
  V.__sub = function(a, b) return setmetatable({x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}, V) end
  function V:Distance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.y - o.y) ^ 2 + (self.z - o.z) ^ 2) end
  set("Vector", function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end)
  set("Angle", function() return {} end)
  set("AddCSLuaFile", function() end)
  set("SERVER", true); set("CLIENT", false)
  set("CurTime", function() return W.now end)
  set("IsValid", function(e) return type(e) == "table" and not e.removed end)
  set("file", {Exists = function() return true end})
  set("hook", {Run = function(n, ...) W.hooks[#W.hooks + 1] = n end})
  for k, v in pairs({MOVETYPE_NONE = 0, SOLID_BBOX = 2, RENDERGROUP_OPAQUE = 1, COLLISION_GROUP_WEAPON = 11}) do set(k, v) end
  set("math", setmetatable({random = function(a, b) return a end}, {__index = math}))
  local E = {}
  E.__index = E
  function E:SetModel(m) self.model = m end
  function E:DrawShadow(b) self.shadow = b end
  function E:SetMoveType() end function E:SetSolid() end function E:SetCollisionGroup() end
  function E:SetTrigger() end function E:UseTriggerBounds() end
  function E:SetCollisionBounds(a, b) self.mins, self.maxs = a, b end
  function E:SetPos(p) self.pos = p end
  function E:GetPos() return self.pos end
  function E:Spawn() if self.Initialize then self:Initialize() end end
  function E:Remove() self.removed = true end
  function E:NextThink() end
  function E:SetNWFloat(k, v) self[k] = v end
  function E:SetHitTime(t) self.hitTime = t end
  function E:GetHitTime() return self.hitTime or 0 end
  local pickupBase = setmetatable({}, {__index = E})
  local env = setmetatable({ENT = pickupBase}, {__index = _G})
  assert(loadfile("addon/spikegmod/lua/entities/spike_pickup.lua", "t", env))()
  local cookieENT = setmetatable({PICKUP = "cookie", MODEL = "m"}, {__index = pickupBase})
  set("ents", {Create = function(cls)
    local e = setmetatable({class = cls}, {__index = cookieENT})
    W.made[#W.made + 1] = e
    return e
  end, FindInBox = function() return W.inBox or {} end})
  set("util", {TraceLine = function(t) return {Hit = true, HitPos = Vector(t.start.x, t.start.y, 0)} end})
  set("SpikeGmod", {DispenserCore = D,
    SoundEvents = {SendSounds = function(ent, pos, list, who) W.sounds[#W.sounds + 1] = {list[1], who} end},
    Health = {Pickup = function(ply, name) W.taken = {ply, name} return true end}})
  local dENT = setmetatable({}, {__index = E})
  env = setmetatable({ENT = dENT}, {__index = _G})
  assert(loadfile("addon/spikegmod/lua/entities/spike_cookie_dispenser.lua", "t", env))()
  W.newDispenser = function(pos)
    local e = setmetatable({pos = pos or Vector(0, 0, 0)}, {__index = dENT})
    e:Initialize()
    return e
  end
  W.player = function(pos)
    return {pos = pos, IsPlayer = function() return true end, Alive = function() return true end,
            GetPos = function(self) return self.pos end}
  end
  return W
end

local function with(fn)
  local W = stubs()
  local ok, err = pcall(fn, W)
  W.restore()
  if not ok then error(err, 0) end
end

function T.entity_dispenses_three_cookies_and_refills()
  with(function(W)
    local d = W.newDispenser(Vector(100, 0, 0))
    eq(d.shadow, false, "no GMod shadow")
    eq(d.maxs.z, 64); eq(d.maxs.x, 20)
    assert(d.SpikeDispenser and ENT == nil)
    local spike = W.player(Vector(150, 0, 0))
    assert(not d:GadgetHit(spike, "net"), "the net does nothing")
    assert(not d:GadgetHit(W.player(Vector(300, 0, 0)), "club"), "too far (128 u)")
    assert(d:GadgetHit(spike, "club"), "club hit")
    eq(#W.made, 3, "three cookies")
    for _, c in ipairs(W.made) do
      eq(c.class, "spike_cookie"); eq(c.pos.z, 80, "80 u above (0x140 PSX)"); assert(c.drop, "flying")
    end
    eq(W.sounds[1][1], "dispenser_hit"); eq(W.sounds[1][2], spike, "2-D for the hitter")
    eq(d:GetHitTime(), 10)
    assert(not d:GadgetHit(spike, "pellet"), "cooldown")
    W.now = W.now + 2.9; d:Think()
    assert(not d:GadgetHit(spike, "pellet"), "cooldown still 3 s")
    W.now = W.now + 0.2; d:Think()
    assert(d:GadgetHit(spike, "pellet"), "again after 90 ticks")
    eq(#W.made, 6)
  end)
end

function T.dropped_cookie_flies_lands_and_is_taken()
  with(function(W)
    local d = W.newDispenser(Vector(0, 0, 0))
    d.MonkeyHunt = 3
    d:GadgetHit(W.player(Vector(10, 0, 0)), "punch")
    local c = W.made[1]
    eq(c.MonkeyHunt, 3, "a hunt dispenser's cookies are the round's")
    for _ = 1, 100 do W.now = W.now + 1 / 30; c:Think() end
    eq(c.drop.state, 1, "resting")
    assert(math.abs(c.pos.z - 16) < 1e-6, "rests 16 u (64 PSX) above the floor")
    assert(c.SpikeDropDie and c.SpikeDropDie > W.now, "blink time sent")
    local ply = {IsPlayer = function() return true end}
    W.inBox = {ply}
    W.now = W.now + 1 / 30; c:Think()
    eq(W.taken[2], "cookie"); assert(c.removed, "taken")
  end)
end

function T.dropped_cookie_goes_after_its_time()
  with(function(W)
    local d = W.newDispenser(Vector(0, 0, 0))
    d:GadgetHit(W.player(Vector(10, 0, 0)), "club")
    local c = W.made[2]
    for _ = 1, D.AIR_MAX + D.LIFE + 5 do W.now = W.now + 1 / 30; c:Think() if c.removed then break end end
    assert(c.removed, "gone")
  end)
end

-- [helper/disp100] an idle, ready dispenser sleeps (NextThink IDLE_THINK); used = every tick until ready again
function T.idle_dispenser_sleeps_between_thinks()
  local D = dofile("addon/spikegmod/lua/spikegmod/core/dispenser.lua")
  local d = D.new()
  eq(D.think_delay(d), D.IDLE_THINK)
  assert(D.use(d))
  eq(D.think_delay(d), 0)
  for _ = 1, D.COOLDOWN do D.tick(d) end
  eq(D.think_delay(d), D.IDLE_THINK, "ready again: sleeps")
end

return T
