-- [helper/spawnfx] core/spawn_fx.lua (Spike's level-entry warp, vanilla), the bolts / sphere / glow disc it adds to
-- core/catch_fx.lua, spikegmod/spawn_fx.lua (the per-spawn glue, stubbed GMod) and effects/spikegmod_spawn.lua.
local F = dofile("addon/spikegmod/lua/spikegmod/core/catch_fx.lua")
local savedSG = SpikeGmod
SpikeGmod = {CatchFx = F}
local C = dofile("addon/spikegmod/lua/spikegmod/core/spawn_fx.lua")
SpikeGmod = savedSG
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

local function run(seed)
  local st, out = C.new(seed or 777), {}
  for _ = 1, 300 do
    out[#out + 1] = C.step(st)
    if C.done(st) then return out, st end
  end
  error("the warp never ends")
end
local function count(snap, name)
  local n = 0
  for _, r in ipairs(snap.rings) do if r.name == name then n = n + 1 end end
  return n
end

-- ---------------------------------------------------------------- timing (EXE 0x8007B83C / 0x80095030 / 0x800689F0)
function T.control_is_held_30_ticks_and_spike_shows_for_the_last_8()
  eq(C.TICKS, 30); eq(C.LIFT, 512); eq(C.CENTRE_UP, 128); eq(C.ANIM, "fall")
  assert(not C.holding(nil) and not C.holding(-1))
  for k = 0, 29 do assert(C.holding(k), "held at " .. k) end
  assert(not C.holding(30), "control back at tick 30")
  for k = 0, 21 do assert(C.draw(k).hidden, "hidden at " .. k) end
  local d = C.draw(22)                                       -- counter 7
  near(d.sxz, 1 - 7 / 8); near(d.sy, 1 + 7 / 2)
  d = C.draw(28)                                             -- counter 1
  near(d.sxz, 7 / 8); near(d.sy, 1.5)
  eq(C.draw(29), nil, "counter 0: drawn as is"); eq(C.draw(30), nil); eq(C.draw(nil), nil)
end

function T.sounds_follow_the_counter()
  local got = {}
  for k = 0, 40 do for _, n in ipairs(C.soundsAt(k) or {}) do got[#got + 1] = k .. ":" .. n end end
  eq(table.concat(got, " "), "0:spawn_8 0:spawn_9 19:spawn_12 23:spawn_11 28:spawn_10")
end

-- ---------------------------------------------------------------- the effect timeline (EXE 0x8006C92C)
function T.timeline_follows_the_exe_counter()
  local s = run()
  -- bolts: 2 per tick while the counter is 17..29 (ticks 0..12), a pool of 8, drawn on odd life only
  assert(#s[1].bolts == 2, "2 new bolts drawn at once: " .. #s[1].bolts)
  local most = 0
  for k = 1, #s do most = math.max(most, #s[k].bolts) end
  assert(most <= 8, "pool of 8: " .. most)
  for k = 20, #s do eq(#s[k].bolts, 0, "no bolt at tick " .. (k - 1)) end
  -- counter 20 (tick 9): three tilted rings, delays 0 / 2 / 4
  eq(count(s[10], "burst_tilt"), 1); eq(count(s[12], "burst_tilt"), 2); eq(count(s[14], "burst_tilt"), 3)
  -- counter 18 (tick 11): sphere 230 -> 0 and the glow disc
  eq(count(s[12], "glow_disc"), 1); eq(#s[12].spheres, 1); eq(s[12].spheres[1].r, 230)
  -- counter 10 (tick 19): sphere 60 -> 240, the growing ring after 4 ticks
  local grow
  for _, sp in ipairs(s[20].spheres) do if sp.r == 60 then grow = sp end end
  assert(grow, "sphere starting at 240 >> 2")
  eq(count(s[23], "burst_grow"), 0); eq(count(s[24], "burst_grow"), 1)
  -- counter 6 (tick 23): 40 sparks (drawn from the next tick)
  local sparks = 0
  for _, sp in ipairs(s[25].sprites) do if sp.tex == "spark" then sparks = sparks + 1 end end
  assert(sparks >= 40, "40 x 0x29: " .. sparks)
  eq(s[1].monkey, nil, "no capture copy")
end

-- [helper/victory-warp] the exit warp (mode 13, EXE 0x8006CC28; MEASURED counter timing): rings / sphere / glow at
-- t = 1, sparks and the column at 7, no bolts, sounds 12 + 10; the stretch grows and he is hidden from t = 8.
local function runExit(seed)
  local st, out = C.newExit(seed or 99), {}
  for _ = 1, 300 do
    out[#out + 1] = C.step(st)
    if C.done(st) then return out, st end
  end
  error("the exit never ends")
end

function T.exit_timeline_follows_the_exe()
  local s = runExit()
  eq(C.EXIT_FX, 16)
  eq(#s[1].rings, 0, "t = 0: only list 0x112")
  -- t = 1: tilted rings with delays 0 / 2 / 4 / 6, the glow, the sphere 56 -> 224, two growing rings (delays 4, 10)
  eq(count(s[2], "burst_tilt"), 1); eq(count(s[4], "burst_tilt"), 2); eq(count(s[6], "burst_tilt"), 3)
  eq(count(s[8], "burst_tilt"), 4)
  eq(count(s[2], "glow_disc"), 1)
  eq(#s[2].spheres, 1); eq(s[2].spheres[1].r, 56, "224 >> 2")
  eq(count(s[5], "burst_grow"), 0); eq(count(s[6], "burst_grow"), 1); eq(count(s[12], "burst_grow"), 2)
  -- t = 7: the column ring and 40 sparks (drawn from the next tick)
  eq(count(s[7], "column_b"), 0); eq(count(s[8], "column_b"), 1)
  local sparks = 0
  for _, sp in ipairs(s[9].sprites) do if sp.tex == "spark" then sparks = sparks + 1 end end
  assert(sparks >= 40, "40 x 0x29: " .. sparks)
  for k = 1, #s do eq(#s[k].bolts, 0, "no bolts in the exit") end
  eq(table.concat(C.exitSoundsAt(1), " "), "spawn_12"); eq(table.concat(C.exitSoundsAt(7), " "), "spawn_10")
  assert(C.exitSoundsAt(0) == nil and C.exitSoundsAt(29) == nil)
  local a, b = runExit(5), runExit(5)
  eq(#a, #b)
end

function T.exit_draw_stretches_then_hides()
  assert(C.exitDraw(nil) == nil and C.exitDraw(-1) == nil and C.exitDraw(0) == nil)
  local d = C.exitDraw(1)
  near(d.sxz, 7 / 8, 1e-12); near(d.sy, 1.5, 1e-12)
  d = C.exitDraw(7)
  near(d.sxz, 1 / 8, 1e-12); near(d.sy, 4.5, 1e-12)
  assert(C.exitDraw(8).hidden and C.exitDraw(500).hidden, "the counter only counts up: hidden for good")
end

function T.warp_in_draw_smooth_blends_one_tick_behind()
  -- [s12] user: the warp-in stretch stepped too. Counter t = TICKS - 1 - k counts down; Spike shows from t = 7
  -- (drawn exactly on that first tick: the tick before he was hidden), then each tick blends from the last tick's
  -- stretch (t + 1) to this one's (t); t = 0 blends from t = 1 to normal; normal after the hold, as vanilla.
  for k = 0, C.TICKS - C.SHOW - 1 do assert(C.drawSmooth(k, 0.5).hidden, "hidden at k " .. k) end
  local first = C.TICKS - C.SHOW                          -- t = 7
  local a = C.drawSmooth(first, 0.3)
  local b = C.draw(first)
  near(a.sxz, b.sxz, 1e-9); near(a.sy, b.sy, 1e-9)        -- first shown tick: its own value
  for k = first + 1, C.TICKS - 2 do
    local z, w = C.drawSmooth(k, 0), C.draw(k - 1)        -- frac 0 = last tick's value
    near(z.sxz, w.sxz, 1e-9); near(z.sy, w.sy, 1e-9)
    local o, v = C.drawSmooth(k, 1), C.draw(k)            -- frac 1 = this tick's value
    near(o.sxz, v.sxz, 1e-9); near(o.sy, v.sy, 1e-9)
  end
  local h = C.drawSmooth(C.TICKS - 1, 0.25)               -- t = 0: from t = 1 toward normal
  near(h.sxz, 1 - 0.75 / 8, 1e-9); near(h.sy, 1 + 0.75 / 2, 1e-9)
  assert(C.drawSmooth(C.TICKS, 0.5) == nil and C.drawSmooth(nil, 0.5) == nil, "normal after the hold")
end

function T.exit_draw_smooth_blends_one_tick_behind()
  -- [s12] user: the exit stretch stepped (7 jumps of 1/8 width, +1/2 height at 30 Hz). Drawn between ticks it
  -- blends from the last tick's stretch to this tick's (CHOICE, as spike_smooth elsewhere); hidden on t = 8 as vanilla.
  assert(C.exitDrawSmooth(nil, 0.5) == nil and C.exitDrawSmooth(-1, 0.5) == nil and C.exitDrawSmooth(0, 0.5) == nil)
  for t = 1, 7 do
    local a, b = C.exitDrawSmooth(t, 1), C.exitDraw(t)
    near(a.sxz, b.sxz, 1e-9); near(a.sy, b.sy, 1e-9)                 -- frac 1 = this tick's value
    local z, w = C.exitDrawSmooth(t, 0), C.exitDraw(t - 1) or {sxz = 1, sy = 1}
    near(z.sxz, w.sxz, 1e-9); near(z.sy, w.sy, 1e-9)                 -- frac 0 = the last tick's value
  end
  local h = C.exitDrawSmooth(4, 0.25)
  near(h.sxz, 1 - 3.25 / 8, 1e-9); near(h.sy, 1 + 3.25 / 2, 1e-9)
  assert(C.exitDrawSmooth(8, 0).hidden and C.exitDrawSmooth(9, 0.5).hidden, "hidden from t = 8 as vanilla")
end

function T.same_seed_same_warp_other_seed_differs()
  local a, b, c = run(42), run(42), run(43)
  eq(#a, #b)
  local function sig(s) local t = {} for k = 1, 12 do local bl = s[k].bolts[1]; t[#t + 1] = bl and (bl.pts[1][1] .. "," .. bl.pts[1][2]) or "-" end return table.concat(t, ";") end
  eq(sig(a), sig(b)); assert(sig(a) ~= sig(c), "another seed, other bolts")
end

-- ---------------------------------------------------------------- bolts / sphere / disc in core/catch_fx.lua
function T.bolt_points_run_from_the_far_end_to_the_centre()
  local b = {id = 1, life = 7, seed = 0x1230, s = {700, -350, 140}, e = {-700, 350, -140}}
  local p = F.boltPoints(b)
  eq(#p, 8)
  eq(p[1][1], 700); eq(p[1][2], -350); eq(p[1][3], 140)        -- k = 7: the far end, no jitter
  eq(p[8][1], 0); eq(p[8][2], 0); eq(p[8][3], 0)               -- k = 0: the centre
  for i = 2, 7 do                                              -- inner points: k s / 7 + jitter in -64 .. -1
    local k = 8 - i
    for a = 1, 3 do
      local base = F.trunc(b.s[a] * k / 7)
      local j = p[i][a] - base
      assert(j >= -64 and j <= -1, "jitter " .. j)
    end
  end
  eq(table.concat(F.boltPoints(b)[3], ","), table.concat(p[3], ","), "the same zigzag every tick")
  b.life = 3
  eq(#F.boltPoints(b), 4, "life 3: 4 points")
end

function T.bolt_pool_overwrites_the_oldest()
  local st = F.new(5)
  for _ = 1, 9 do F.addBolt(st, 1024) end
  local n = 0
  for _ in pairs(st.bolts) do n = n + 1 end
  eq(n, 8); eq(st.boltNext, 1)
  local snap = F.step(st)
  eq(#snap.bolts, 8, "life 7: all drawn")
  eq(#F.step(st).bolts, 0, "life 6: none drawn")
  eq(#F.step(st).bolts, 8, "life 5: drawn again")
end

function T.sphere_sign_picks_shrink_or_grow()
  local st = F.new(1)
  F.addSphere(st, -230); F.addSphere(st, 240); F.addSphere(st)
  eq(st.spheres[1].r, 230); eq(st.spheres[1].target, 0)
  eq(st.spheres[2].r, 60); eq(st.spheres[2].target, 240)
  eq(st.spheres[3].r, 600); eq(st.spheres[3].target, 0, "default = the capture's")
end

function T.glow_disc_template()
  local t = F.RINGS.glow_disc
  eq(t.ro, 220); eq(t.ri, 0); eq(t.dro, 16); eq(t.dri, 35); eq(t.life, 20); eq(t.fade[1], 2); eq(t.rgb[1], 48)
  eq(F.RING_TEX_SIZE.glow_disc, 32)
  local pts = F.ringPoints({name = "glow_disc", z = 0, ro = 220, ri = 0, spin = 0, normal = {0, 1, 0}})
  for _, p in ipairs(pts) do near(p.outer[2], 0, 1e-9, "level") end
end

-- ---------------------------------------------------------------- the glue (spikegmod/spawn_fx.lua) on stubs
local G = {"SpikeGmod", "SERVER", "CLIENT", "hook", "timer", "util", "EffectData", "Vector", "CurTime", "IsValid",
           "CreateConVar", "player", "MASK_PLAYERSOLID", "NULL", "include", "Matrix", "IN_JUMP", "bit"}
local VM = {}
VM.__index = VM
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VM) end
VM.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
VM.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end

local function glue(opts, fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local env = {hooks = {}, timers = {}, effects = {}, now = 100, cv = opts.cv or 1, ceiling = opts.ceiling}
  local ok, err = pcall(function()
    SERVER, CLIENT = opts.client ~= true, opts.client == true
    bit = require("bit")
    IN_JUMP = 2
    NULL = {}
    MASK_PLAYERSOLID = 1
    hook = {Add = function(name, id, f) env.hooks[name .. ":" .. id] = f end, Run = function() end}
    timer = {Simple = function(_, f) env.timers[#env.timers + 1] = f end}
    util = {TraceHull = function(t)
              local z = t.endpos.z
              if env.ceiling and z > env.ceiling then z = env.ceiling end
              return {HitPos = vec(t.endpos.x, t.endpos.y, z), StartSolid = false}
            end,
            Effect = function(name, ed) env.effects[#env.effects + 1] = {name = name, ed = ed} end}
    EffectData = function()
      local e = {}
      function e:SetOrigin(v) self.origin = v end
      function e:SetMagnitude(m) self.mag = m end
      function e:SetEntity(x) self.ent = x end
      return e
    end
    Vector = vec
    Matrix = function() return {Scale = function(self, v) self.scale = v end} end
    CurTime = function() return env.now end
    IsValid = function(e) return e ~= nil and e ~= NULL end
    CreateConVar = function() return {GetBool = function() return env.cv ~= 0 end} end
    player = {GetAll = function() return env.players or {} end}
    include = nil
    SpikeGmod = {SpawnFxCore = C,
                 CharacterOf = function(p) return (p.model == "spike" or p.model == "jake") and p.model or nil end}
    SpikeGmod.IsSpike = function(p) return SpikeGmod.CharacterOf(p) ~= nil end
    local M = dofile("addon/spikegmod/lua/spikegmod/spawn_fx.lua")
    fn(M, env)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function ply(model, z)
  local p = {model = model, pos = vec(0, 0, z or 0), nw = {}, alive = true, SpikeWarpReady = true}
  function p:GetModel() return self.model end
  function p:Alive() return self.alive end
  function p:GetPos() return self.pos end
  function p:SetPos(v) self.pos = v end
  function p:GetHull() return vec(-12, -12, 0), vec(12, 12, 50) end
  function p:SetLocalVelocity(v) self.vel = v end
  function p:SetGroundEntity(e) self.ground = e end
  function p:GetNWFloat(k, d) return self.nw[k] or d end
  function p:SetNWFloat(k, v) self.nw[k] = v end
  function p:EnableMatrix(_, m) self.matrix = m end
  function p:DisableMatrix() self.matrix = nil end
  return p
end

function T.spawn_lifts_holds_and_sends_the_effect()
  glue({}, function(M, env)
    local p = ply("spike", 10)
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p)
    eq(#env.effects, 0, "waits for the model (next tick)")
    env.timers[1]()
    eq(#env.effects, 1); eq(env.effects[1].name, "spikegmod_spawn")
    local ed = env.effects[1].ed
    eq(ed.ent, p); near(ed.origin.z, 10 + 128); assert(ed.mag >= 0 and ed.mag <= 65535)
    near(p.pos.z, 138, 1e-9, "lifted 512 PSX = 128 u"); eq(p.ground, NULL)
    assert(M.Holding(p) and M.Hidden(p))
    env.now = 100 + 22 / 30 + 0.001
    assert(M.Holding(p) and not M.Hidden(p))
    near(M.DrawState(p).sxz, 1 / 8)
    env.now = 100 + 30 / 30 + 0.001
    assert(not M.Holding(p), "control back after 30 ticks")
    env.hooks["PlayerDeath:spikegmod_spawnfx"](p)
    eq(p.nw.SpikeWarpStart, 0)
  end)
end

function T.first_spawn_waits_until_the_client_has_loaded()
  glue({}, function(M, env)
    local p = ply("spike", 10); p.SpikeWarpReady = nil
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p); env.timers[1]()
    eq(#env.effects, 0, "still loading: no warp yet"); assert(not M.Holding(p)); eq(p.pos.z, 10)
    M.ClientReady(p)
    eq(#env.effects, 1, "warps once loaded"); assert(M.Holding(p))
    M.ClientReady(p); eq(#env.effects, 1, "once")
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p); env.timers[2]()
    eq(#env.effects, 2, "respawn: at once")
    local b = ply("spike"); b.SpikeWarpReady = nil
    function b:IsBot() return true end
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](b); env.timers[3]()
    eq(#env.effects, 3, "bots do not wait")
    local d = ply("spike"); d.SpikeWarpReady = nil
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](d); env.timers[4]()
    env.hooks["PlayerDeath:spikegmod_spawnfx"](d); d.alive = false
    M.ClientReady(d); eq(#env.effects, 3, "died while loading: no warp")
  end)
end

function T.ceiling_limits_the_lift()
  glue({ceiling = 40}, function(M, env)
    local p = ply("jake", 0)
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p); env.timers[1]()
    near(p.pos.z, 40); eq(#env.effects, 1, "Jake warps too")
  end)
end

function T.not_for_other_models_dead_players_or_convar_off()
  glue({}, function(M, env)
    local p = ply("kleiner")
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p); env.timers[1]()
    eq(#env.effects, 0); assert(not M.Holding(p))
    local d = ply("spike"); d.alive = false
    assert(not M.Start(d))
  end)
  glue({cv = 0}, function(M, env)
    local p = ply("spike")
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p); env.timers[1]()
    eq(#env.effects, 0, "spike_spawn_fx 0"); assert(not M.Holding(p)); eq(p.pos.z, 0)
  end)
end

function T.switching_to_the_model_while_alive_warps()
  glue({}, function(M, env)
    local p = ply("kleiner")
    env.players = {p}
    local think = env.hooks["Think:spikegmod_spawnfx_model"]
    think(); think()
    eq(#env.effects, 0, "first sight: no warp")
    p.model = "spike"; think()
    eq(#env.effects, 1, "switched to Spike")
    think(); eq(#env.effects, 1, "once")
    p.model = "jake"; think(); eq(#env.effects, 2, "Spike -> Jake")
    p.model = "kleiner"; think(); eq(#env.effects, 2)
    -- a spawn in progress: the spawn path warps, not the model check
    env.hooks["PlayerSpawn:spikegmod_spawnfx"](p)
    p.model = "spike"; think(); eq(#env.effects, 2, "pending spawn")
    env.timers[1](); eq(#env.effects, 3)
    think(); eq(#env.effects, 3)
  end)
end

function T.hold_move_zeroes_the_state_and_keeps_a_held_jump_held()
  glue({}, function(M)
    local mv = {buttons = 2 + 8}
    function mv:KeyDown(k) return bit.band(self.buttons, k) ~= 0 end
    function mv:GetButtons() return self.buttons end
    function mv:SetButtons(b) self.buttons = b end
    function mv:SetVelocity(v) self.vel = v end
    function mv:SetForwardSpeed(x) self.f = x end
    function mv:SetSideSpeed(x) self.s = x end
    function mv:SetUpSpeed(x) self.u = x end
    local s = {anim = "run", t = 9, vx = 100, vz = 5, vy = 4000, fallCap = 3, acc = 0.01, jumpPending = true}
    assert(M.HoldMove({}, mv, s))
    eq(s.anim, "fall"); eq(s.vx, 0); eq(s.vy, 0); eq(s.fallCap, 0); eq(s.jumpPending, false); eq(s.jumpDown, true)
    eq(mv.buttons, 8, "jump stripped"); eq(mv.vel.z, 0); eq(mv.f, 0)
    assert(M.HoldMove({}, mv, nil), "spike_move 0: no state")
  end)
end

function T.client_hides_then_stretches_spike()
  glue({client = true}, function(M, env)
    local p = ply("spike")
    p.nw.SpikeWarpStart = 100
    local pre, post = env.hooks["PrePlayerDraw:spikegmod_spawnfx"], env.hooks["PostPlayerDraw:spikegmod_spawnfx"]
    eq(pre(p), true, "hidden")
    env.now = 100 + 24 / 30 - 0.00001                        -- counter 6, end of its tick: blended to counter 6
    eq(pre(p), nil); near(p.matrix.scale.x, 1 - 6 / 8, 1e-3); near(p.matrix.scale.z, 1 + 3, 1e-3)
    post(p); eq(p.matrix, nil)
    env.now = 100 + 23 / 30 + 0.001                          -- [s12] start of counter 6: still counter 7's stretch
    eq(pre(p), nil); near(p.matrix.scale.x, 1 - 7 / 8, 0.01); post(p)
    SpikeGmod.Smooth = {on = function() return false end}  -- spike_smooth 0: the tick value, as vanilla
    eq(pre(p), nil); near(p.matrix.scale.x, 1 - 6 / 8); post(p)
    SpikeGmod.Smooth = nil
    env.now = 102
    eq(pre(p), nil); eq(p.matrix, nil)
    local o = ply("kleiner"); o.nw.SpikeWarpStart = 102
    eq(pre(o), nil, "never for other models")
  end)
end

-- ---------------------------------------------------------------- the effect (stubs)
function T.effect_plays_the_sounds_once_and_ends()
  local saved = {}
  for _, k in ipairs({"SpikeGmod", "EFFECT", "CurTime", "Vector", "IsValid", "LocalPlayer", "math", "EyePos",
                      "EyeAngles", "render", "mesh", "Material"}) do saved[k] = _G[k] end
  local ok, err = pcall(function()
    local now = 50
    local played, drawn = {}, 0
    local me = {EntIndex = function() return 3 end}
    Vector = vec
    VM.__mul = function(a, k) return vec(a.x * k, a.y * k, a.z * k) end
    VM.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
    function VM.Cross(a, b) return vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) end
    function VM.LengthSqr(a) return a.x * a.x + a.y * a.y + a.z * a.z end
    function VM.Normalize(a) local l = math.sqrt(a:LengthSqr()); a.x, a.y, a.z = a.x / l, a.y / l, a.z / l end
    CurTime = function() return now end
    IsValid = function(e) return e ~= nil end
    LocalPlayer = function() return me end
    math = setmetatable({Clamp = function(x, a, b) return math.min(math.max(x, a), b) end}, {__index = saved.math})
    EyePos = function() return vec(0, -300, 100) end
    EyeAngles = function() return {Right = function() return vec(1, 0, 0) end, Up = function() return vec(0, 0, 1) end} end
    render = {SetMaterial = function() end}
    mesh = {Begin = function() end, End = function() end, Position = function() end, TexCoord = function() end,
            Color = function() end, AdvanceVertex = function() drawn = drawn + 1 end}
    Material = function() return {IsError = function() return false end} end
    SpikeGmod = {SpawnFxCore = C, CatchFx = F,
                 SoundEvents = {Play = function(n, o) played[#played + 1] = n .. (o.self2d and "/2d" or "/3d") end}}
    SpikeGmod.FxDraw = dofile("addon/spikegmod/lua/spikegmod/fx_draw.lua")
    EFFECT = {}
    dofile("addon/spikegmod/lua/effects/spikegmod_spawn.lua")
    local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = EFFECT})
    fx:Init({GetOrigin = function() return vec(0, 0, 10) end, GetMagnitude = function() return 99 end,
             GetEntity = function() return me end})
    near(fx.Centre.z, 10 + 32, 1e-9, "centre 128 PSX up")
    local alive = true
    for i = 0, 400 do
      now = 50 + i / 60
      alive = fx:Think()
      fx:Render()
      if not alive then break end
    end
    assert(not alive, "ends")
    eq(table.concat(played, " "), "spawn_8/2d spawn_9/2d spawn_12/2d spawn_11/2d spawn_10/2d")
    assert(drawn > 0 and drawn % 3 == 0, "triangles: " .. drawn)
    assert(SpikeGmod.SpawnFxLast.ended and SpikeGmod.SpawnFxLast.bolts > 0)
  end)
  for k, v in pairs(saved) do _G[k] = v end
  VM.__mul, VM.__unm, VM.Cross, VM.LengthSqr, VM.Normalize = nil, nil, nil, nil, nil
  if not ok then error(err, 0) end
end

return T
