-- Levels.moverPose / Levels.texOffset (movers.lua). Values from the dev level notes (private; players: README.md "Levels") "Fossil Field movers" and
-- "Mover parameters" (rings: 2160 / 2880 ticks per turn; tree crown: 21-tick loop; scrolls: +2 rows per tick
-- period 32 and -4 per tick period 16, 64 rows high). The data table below is a hand-made stub, not game data.
local L = dofile("addon/spikegmod/lua/spikegmod/levels/movers.lua")
local T = {}

local function near(a, b, e, m) assert(math.abs(a - b) <= (e or 1e-6), (m or "") .. ": " .. a .. " vs " .. b) end

local ring72 = {kind = "rotate", axis = "y", period_ticks = 2160, start_tick = 0, psx_sign = -1,
  base_pos = {x = 10, y = 20, z = 30}, base_ang = {p = 0, y = 0, r = 0}}
local ring96 = {kind = "rotate", axis = "y", period_ticks = 2880, start_tick = 0, psx_sign = -1,
  base_pos = {x = 0, y = 0, z = 0}, base_ang = {p = 0, y = 90, r = 0}}

T.rotate_start_and_period = function()
  local p0, a0 = L.moverPose(ring72, 0)
  local p1, a1 = L.moverPose(ring72, 72)       -- one turn = 72 s
  near(a0.y, 0, 1e-9); near(a1.y % 360, 0, 1e-9)
  near(p0.x, 10); near(p1.z, 30)                -- a rotation never moves the ring
  assert(a0.p == 0 and a0.r == 0)
end
T.rotate_half_period = function()
  local _, a = L.moverPose(ring72, 36)
  near(a.y, 180, 1e-9)
  local _, b = L.moverPose(ring96, 48)          -- 96 s ring, start yaw 90
  near((b.y - 90) % 360, 180, 1e-9)
end
T.rotate_rates = function()
  local _, a = L.moverPose(ring72, 1)
  near(a.y, 5, 0.1, "72 s ring turns 5 deg/s (angle quantised to 4096)")
  local _, b = L.moverPose(ring96, 1)
  near((b.y - 90) % 360, 3.75, 0.1, "96 s ring turns 3.75 deg/s")
end
T.rotate_is_30hz_stepped = function()
  local _, a = L.moverPose(ring72, 0.02)        -- inside tick 0
  near(a.y, 0, 1e-9)
end

local crown = {kind = "morph", period_ticks = 21, start_tick = 0, base_pos = {x = 1, y = 2, z = 3},
  base_ang = {p = 0, y = 0, r = 0}, amp = {x = 30, y = 0, z = 0},
  keys = {0, 819, 1638, 2457, 3276, 4096, 4915, 5734, 6553, 7372, 8192, 7372, 6553, 5734, 4915, 4096, 3276, 2457, 1638, 819, 0}}
T.morph_loops_on_21_ticks = function()
  local p0 = L.moverPose(crown, 0)
  local p21 = L.moverPose(crown, 21 / 30)
  near(p0.x, 1); near(p21.x, 1)
  local pm = L.moverPose(crown, 10 / 30)        -- key 8192 = full sway
  near(pm.x, 31, 1e-9)
  near(pm.y, 2); near(pm.z, 3)
end

local smoke = {kind = "scroll", u_per_tick = 0, v_per_tick = 2, period_ticks = 32, w = 64, h = 64}
local flame = {kind = "scroll", u_per_tick = 0, v_per_tick = -4, period_ticks = 16, w = 64, h = 64}
T.scroll_speed = function()
  local u, v = L.texOffset(smoke, 0)
  near(u, 0); near(v, 0)
  -- the translation is the negated picture motion (Source samples at uv + translate; movers.lua texOffset)
  u, v = L.texOffset(smoke, 1 / 30)              -- one tick: the picture moves +2 rows of 64 -> translate -2/64
  near(v, 1 - 2 / 64, 1e-9, "negative translate wraps into [0,1)")
  u, v = L.texOffset(smoke, 1)                   -- 30 ticks = 60 rows
  near(v, 1 - 60 / 64, 1e-9)
  u, v = L.texOffset(flame, 1 / 30)              -- the picture moves -4 rows -> translate +4/64
  near(v, 4 / 64, 1e-9)
end
T.scroll_wraps_each_period = function()
  local _, v = L.texOffset(smoke, 32 / 30)
  near(v, 0, 1e-9)
  _, v = L.texOffset(flame, 16 / 30)
  near(v, 0, 1e-9)
end

-- Time Station flip: 2 frames at ticks 0 / 20 of 40; texture 64 x 128 (frame h 64, tex_h 128)
local blink = {kind = "flip", material = "spikegmod/ae/anim2", frame_ticks = {0, 20}, period_ticks = 40,
  start_tick = 0, h = 64, tex_h = 128}
T.flip_frame_zero_at_start = function()
  assert(L.flipFrame(blink, 0) == 0)
  local u, v = L.flipOffset(blink, 0)
  near(u, 0); near(v, 0)
end
T.flip_frame_one_after_period = function()
  assert(L.flipFrame(blink, 19 / 30) == 0)
  assert(L.flipFrame(blink, 20 / 30) == 1)
  local u, v = L.flipOffset(blink, 20 / 30)
  near(u, 0); near(v, 0.5, 1e-9)
end
T.flip_wraps = function()
  assert(L.flipFrame(blink, 40 / 30) == 0)
  assert(L.flipFrame(blink, 60 / 30) == 1)
end
T.flip_start_tick_and_early_frames = function()
  local a = {kind = "flip", material = "m", frame_ticks = {5, 20}, period_ticks = 40, start_tick = 0, h = 64, tex_h = 128}
  assert(L.flipFrame(a, 0) == 1, "before the first frame tick: the last frame")
  assert(L.flipFrame(a, 5 / 30) == 0)
  local b = {kind = "flip", material = "m", frame_ticks = {0, 20}, period_ticks = 40, start_tick = 20, h = 64, tex_h = 128}
  assert(L.flipFrame(b, 0) == 1)
end
T.flip_validate = function()
  local function d(a) return {movers = {}, texanims = {a}} end
  local function with(k, v) local c = {}; for kk, vv in pairs(blink) do c[kk] = vv end; c[k] = v; return c end
  assert(L.validate(d(blink)))
  assert(not L.validate(d(with("frame_ticks", nil))))
  assert(not L.validate(d(with("frame_ticks", {}))))
  assert(not L.validate(d(with("frame_ticks", {20, 0}))), "ticks must ascend")
  assert(not L.validate(d(with("frame_ticks", {0, 40}))), "tick must be < period")
  assert(not L.validate(d(with("period_ticks", 0))))
  assert(not L.validate(d(with("h", nil))))
  assert(not L.validate(d(with("tex_h", 32))), "frames must fit the texture")
  assert(not L.validate(d(with("material", nil))))
end

T.tick_of = function()
  assert(L.tickOf(0) == 0 and L.tickOf(1) == 30 and L.tickOf(1 / 30) == 1)
  assert(L.tickOf(0.0999) == 2)
end

T.data_stub_shape = function()
  local d = {movers = {{ent = "ae_ring_a", kind = "rotate", axis = "y", period_ticks = 2160, start_tick = 0,
    psx_sign = -1, base_pos = {x = 0, y = 0, z = 0}, base_ang = {p = 0, y = 0, r = 0}}},
    texanims = {{material = "spikegmod/ae/smoke", kind = "scroll", u_per_tick = 0, v_per_tick = 2,
      period_ticks = 32, w = 64, h = 64}}}
  assert(L.validate(d))
  assert(not L.validate({movers = {{kind = "bogus"}}, texanims = {}}))
  assert(not L.validate({movers = {{kind = "morph", period_ticks = 21, keys = {}}}, texanims = {}}))
  assert(not L.validate({}))
end

-- SpikeGmod.Levels.driver: poses the entities once per 30 Hz tick, and looks a dead / missing handle up again by
-- name (game.CleanUpMap respawns the map's prop_dynamics; final review Important 3). Vector / Angle are stubs.
local function fakeEnt(name)
  local e = {name = name, valid = true, sets = 0}
  function e:IsValid() return self.valid end
  function e:SetPos(p) self.pos = p; self.sets = self.sets + 1 end
  function e:SetAngles(a) self.ang = a end
  return e
end
local function withVecAng(f)
  local V, A = Vector, Angle
  Vector = function(x, y, z) return {x = x, y = y, z = z} end
  Angle = function(p, y, r) return {p = p, y = y, r = r} end
  local ok, err = pcall(f)
  Vector, Angle = V, A
  if not ok then error(err, 0) end
end
local function ringData()
  local r = {}; for k, v in pairs(ring72) do r[k] = v end; r.ent = "ae_mover00"
  return {movers = {r}, texanims = {}}
end

T.driver_poses_once_per_tick = function()
  withVecAng(function()
    local e = fakeEnt("ae_mover00")
    local step = L.driver(ringData(), {e})
    step(0); step(0.01); assert(e.sets == 1, "same tick: posed once")
    step(1); assert(e.sets == 2)
    near(e.ang.y, 5, 0.1, "72 s ring at 1 s"); near(e.pos.x, 10)
  end)
end
T.driver_without_find_skips_dead = function()
  withVecAng(function()
    local e = fakeEnt("ae_mover00"); e.valid = false
    local step = L.driver(ringData(), {e})
    step(1); assert(e.sets == 0)
    step(2)                                        -- a nil handle is no error either
    local step2 = L.driver(ringData(), {})
    step2(1)
  end)
end
T.driver_refinds_after_cleanup = function()
  withVecAng(function()
    local old = fakeEnt("ae_mover00")
    local live = {ae_mover00 = old}
    local asked = {}
    local function find(name) asked[#asked + 1] = name; return live[name] end
    local step, refind = L.driver(ringData(), {old}, find)
    step(1); assert(old.sets == 1 and #asked == 0, "live handle: no lookup")
    -- game.CleanUpMap: the old entity dies, a new one with the same name takes its place
    old.valid = false
    local new = fakeEnt("ae_mover00"); live.ae_mover00 = new
    step(2)
    assert(asked[1] == "ae_mover00", "dead handle looked up by name")
    assert(new.sets == 1 and old.sets == 1, "the new entity is posed, the dead one is not")
    near(new.ang.y, 10, 0.1, "same clock: the phase continues (72 s ring at 2 s)")
    -- PostCleanupMap: refind drops every handle and repeats the current tick
    local newer = fakeEnt("ae_mover00"); live.ae_mover00 = newer
    refind(); step(2)
    assert(newer.sets == 1, "refind: posed at once, same tick")
    -- not found (yet): nothing breaks, it is tried again next tick
    live.ae_mover00 = nil; refind(); step(3)
    live.ae_mover00 = newer; step(4); assert(newer.sets == 2)
  end)
end

T.texoffset_start_tick = function()
  local a = {kind = "scroll", u_per_tick = 0, v_per_tick = 2, period_ticks = 32, w = 64, h = 64, start_tick = 4}
  local _, v0 = L.texOffset(a, 0)
  near(v0, 1 - 8 / 64, 1e-9, "start_tick 4 = 4 ticks of +2 rows (translate -8/64)")
  a.start_tick = 0
  local _, v1 = L.texOffset(a, 4 / 30)
  near(v1, v0, 1e-9)
end

T.global_name = function()
  assert(SpikeGmod and SpikeGmod.Levels == L, "SpikeGmod.Levels, not a bare global")
  assert(rawget(_G, "Levels") == nil, "no global Levels")
end

return T
