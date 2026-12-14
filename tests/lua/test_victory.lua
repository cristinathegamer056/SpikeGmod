-- [helper/victory] core/victory.lua (the stage-clear victory, vanilla), its sparkle kinds in core/catch_fx.lua, the
-- glue spikegmod/victory.lua and effects/spikegmod_victory.lua on GMod stubs, the anim pick, the music jingle, and the
-- gamemode hooks (Spike Race first finisher, Monkey Hunt winners per mode).
local F = dofile("addon/spikegmod/lua/spikegmod/core/catch_fx.lua")
local savedSG = SpikeGmod
SpikeGmod = {CatchFx = F}
local C = dofile("addon/spikegmod/lua/spikegmod/core/victory.lua")
SpikeGmod = savedSG
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg)
  if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end
end

-- ---------------------------------------------------------------- timeline (EXE camera scripts, 0x8009546C)
function T.timeline_follows_the_camera_scripts()
  eq(C.ANIM_AT, 20, "last_monkey_get: 6 x (18 3) + (18 2) = 20 ticks")
  eq(C.SPARKLE_AT, 22, "stage_clear's 22 3 runs on tick 22 (MEASURED: list 0x119 spawned on 22, after the particle update)")
  eq(C.IDLE_AT, 103, "request 0x14 83 ticks after 0x13")
  eq(C.WARP_AT, 118, "event 13 15 ticks after the idle (MEASURED)")
  eq(C.FX_AT, 119); eq(C.HIDE_AT, 127); eq(C.LENGTH, 135, "the exit effect's 16 ticks")
  eq(C.BLUR_TICKS, 24)
  eq(C.ANIM_FRAMES, 75)
  eq(C.ANIM, "victory")
  eq(C.SPARKLE_LIST, 0x119)
  eq(table.concat(C.soundsAt(0), " "), "spawn_9 spawn_10")
  assert(C.soundsAt(1) == nil)
end

function T.afterimage_blends_every_frame_at_the_vanilla_fade()
  -- [s12] user: the zoom looked stepped under the afterimage. DrawMotionBlur(a, 1, 1/30) snapshots the screen only
  -- every 1/30 s and draws it opaque: the whole view updated at 30 Hz. Now a frame goes in every frame, its alpha set
  -- so the trail keeps vanilla's fade: half the old picture left per tick (EXE: B / 2 + F / 2).
  near(C.blurAddAlpha(1 / 30), 0.5, 1e-9)
  local keep = 1
  for _ = 1, 4 do keep = keep * (1 - C.blurAddAlpha(1 / 120)) end
  near(keep, 0.5, 1e-9, "4 frames at 120 fps keep as much as one tick")
  eq(C.blurAddAlpha(0), 0); near(C.blurAddAlpha(1), 1, 1e-6)
  local src = io.open("addon/spikegmod/lua/spikegmod/victory.lua"):read("*a")
  assert(src:find("DrawMotionBlur(Core.blurAddAlpha(FrameTime()), 1, 0)", 1, true), "every frame on the client")
end

function T.client_holds_your_music_until_spike_is_back()
  -- [s12] the glue: victory.lua's client Think holds the music while your own victory runs, releases it once you
  -- are back and alive (music.lua Hold / Release tested in test_music.lua)
  local src = io.open("addon/spikegmod/lua/spikegmod/victory.lua"):read("*a")
  assert(src:find("M.MusicHold(LocalPlayer and LocalPlayer())", 1, true), "called every client frame")
  local f = assert(src:match("(function M%.MusicHold%(lp%).-\nend)"))
  local calls = {}
  local env = setmetatable({IsValid = function(x) return x ~= nil end, SpikeGmod = {}}, {__index = _G})
  local nw, alive = 0, true
  env.t0 = function() return nw end
  local M = {}
  env.M = M
  local mu = {held = false}
  function mu.Hold() mu.held = true; calls[#calls + 1] = "hold" end
  function mu.Release() mu.held = false; calls[#calls + 1] = "release" end
  env.SpikeGmod.Music = mu
  local chunk = assert(loadstring(f))
  setfenv(chunk, env)(); local hold = M.MusicHold
  local lp = {Alive = function() return alive end}
  hold(lp); eq(#calls, 0, "no victory: nothing")
  nw = 50; hold(lp); hold(lp); eq(calls[1], "hold"); eq(mu.held, true)
  nw = 0; alive = false; hold(lp); eq(mu.held, true, "dead: waits for the respawn")
  alive = true; hold(lp); eq(calls[#calls], "release"); eq(mu.held, false)
  hold(lp); eq(calls[#calls], "release", "nothing more")
end

function T.phase_by_tick()
  local p = C.at(0)
  assert(p and not p.anim and not p.locked and p.blur == 1 and not p.jingle, "tick 0: blur, free")
  p = C.at(19)
  assert(not p.anim and not p.locked, "he can still move until tick 20 (vanilla)")
  p = C.at(20)
  assert(p.anim and p.locked and p.jingle, "tick 20: pose, lock, jingle")
  near(p.blur, 4 / 24, 1e-9)
  p = C.at(24)
  assert(p.blur == nil, "blur over after 24")
  p = C.at(102)
  assert(p.anim and p.locked and not p.jingle and not p.hold and p.seq == nil)
  assert(C.at(-1) == nil and C.at(nil) == nil)
  -- [helper/victory-warp] the exit: no control back (vanilla), the jump, the warp, hidden for good
  p = C.at(103)
  assert(not p.anim and p.locked and p.hold and p.seq == "idle" and not p.hidden and p.warp == nil)
  eq(C.at(104).seq, "jump_start"); eq(C.at(106).seq, "jump"); eq(C.at(109).seq, "double_jump_start")
  eq(C.at(117).seq, "double_jump")
  p = C.at(118)
  eq(p.warp, -1, "event 13 tick"); assert(p.draw == nil and not p.hidden)
  p = C.at(119)
  eq(p.warp, 0); assert(p.draw == nil, "t = 0: scale 1")
  p = C.at(120)
  near(p.draw.sxz, 7 / 8, 1e-9); near(p.draw.sy, 1.5, 1e-9)
  p = C.at(126)
  near(p.draw.sxz, 1 / 8, 1e-9); near(p.draw.sy, 4.5, 1e-9)
  p = C.at(127)
  assert(p.hidden and p.draw.hidden and not p.gone)
  p = C.at(135)
  assert(p.hidden and p.gone and p.locked and p.hold and p.seq == "double_jump")
  p = C.at(100000)
  assert(p and p.gone and p.hidden, "gone until the gamemode clears him")
end

function T.tick_and_remaining()
  eq(C.tick(10, 10), 0)
  eq(C.tick(10, 10 + 20 / 30), 20, "exact tick boundary")
  assert(C.tick(0, 5) == nil and C.tick(10, 9) == nil and C.tick(nil, 1) == nil)
  near(C.remaining(10, 10), 135 / 30, 1e-9)
  near(C.remaining(10, 11), 135 / 30 - 1, 1e-9)
  eq(C.remaining(10, 10 + 5), 0)
  eq(C.remaining(0, 4), 0)
end

-- ---------------------------------------------------------------- [helper/victory-warp] the exit path (MEASURED)
function T.exit_path_matches_the_research_copy()
  local rise, anims = C.exitPath()
  -- research copy, slot 9, 3 runs: y -1536 -> -1591 (r 1), -1978 (r 13), -1982 (r 14); anim 8 at r 1-2, 9 at 3-5,
  -- 53 at 6-13, 54 at 14
  eq(rise[0], 0); eq(rise[1], 55); eq(rise[13], 442); eq(rise[14], 446); eq(C.EXIT_RISE, 446)
  local want = {[0] = "idle", "jump_start", "jump_start", "jump", "jump", "jump", "double_jump_start",
                "double_jump_start", "double_jump_start", "double_jump_start", "double_jump_start",
                "double_jump_start", "double_jump_start", "double_jump_start", "double_jump"}
  for r = 0, 14 do eq(anims[r], want[r], "anim at r " .. r) end
  -- the moves read in the copy (int velocity): 54 49 43 38 32 | 47 42 36 31 25 20 15 9 4 (+1 on the jump tick)
  local moves = {}
  for r = 1, 14 do moves[r] = rise[r] - rise[r - 1] end
  eq(table.concat(moves, " "), "55 49 43 38 32 47 42 36 31 25 20 15 9 4")
  for r = 1, 14 do eq(C.at(C.IDLE_AT + r).seq, anims[r]) end
end

function T.rise_by_time()
  eq(C.riseAt(nil), 0); eq(C.riseAt(50), 0); eq(C.riseAt(103), 0)
  eq(C.riseAt(104), 55); near(C.riseAt(104.5), (55 + 104) / 2, 1e-9, "linear between ticks (CHOICE)")
  eq(C.riseAt(117), 446); eq(C.riseAt(118), 446); eq(C.riseAt(5000), 446, "frozen at the warp")
end

-- ---------------------------------------------------------------- the sparkle (list 0x119)
local function run(seed)
  local st, out = C.new(seed or 4321), {}
  for _ = 1, 400 do
    out[#out + 1] = C.step(st)
    if C.done(st) then return out, st end
  end
  error("the sparkle never ends")
end

function T.sparkle_list_is_gold_blue_pink()
  local l = F.LISTS[0x119]
  eq(#l, 6)
  local kinds = {}
  for _, e in ipairs(l) do kinds[#kinds + 1] = string.format("%X:%d", e[1], e[2]) end
  eq(table.concat(kinds, " "), "2C:5 2A:5 2E:5 2D:2 2B:2 2F:2", "GAME DATA 0x800B1728")
  for _, k in ipairs({0x2C, 0x2D, 0x2E, 0x2F}) do assert(F.SCRIPTS[k], "script " .. k) end
  for _, t in ipairs({"spark_gold", "spark_pink", "puff_gold", "puff_pink"}) do assert(F.TEX[t], t) end
end

function T.sparkle_appears_at_tick_24_and_ends()
  local out = run(4321)
  -- [helper/victorysparkle] the first burst spawns on 20 (drawn from 21); list 0x119 spawns on 22 after the particle
  -- update (vanilla, MEASURED), first runs on 23 and is drawn from 24 (a particle is drawn before its update, EXE
  -- 0x80069C5C: its size comes then)
  for i = 1, C.ANIM_AT + 1 do eq(#out[i].sprites, 0, "nothing before 21 (tick " .. (i - 1) .. ")") end
  assert(#out[C.ANIM_AT + 2].sprites > 0, "the first burst on 21")
  local function n119(o)
    local n = {}
    for _, s in ipairs(o.sprites) do n[s.tex] = (n[s.tex] or 0) + 1 end
    return n
  end
  local at, before, first = n119(out[C.SPARKLE_AT + 1]), n119(out[C.SPARKLE_AT + 2]), n119(out[C.SPARKLE_AT + 3])
  eq(out[C.SPARKLE_AT + 3].tick, 24)
  assert(not at.spark and not at.puff_gold, "list 0x119 not drawn on 22")
  assert(not before.spark and not before.puff_gold, "list 0x119 not drawn on 23")
  eq(first.spark_gold, 5); eq(first.spark, 5); eq(first.spark_pink, 5)
  eq(first.puff_gold, 2); eq(first.puff, 2); eq(first.puff_pink, 2)
  -- the bursts go on till the exit and fade out during the warp-out (MEASURED: the last stars gone by ~130)
  assert(#out > C.IDLE_AT and #out < C.LENGTH + 5, "ends after the exit jump, during the warp-out (" .. #out .. ")")
end

-- [helper/victorysparkle] ---------------------------------------- the pose's bursts (list 0x103, EXE 0x800629D4)
function T.bursts_every_fifth_pose_frame()
  eq(C.poseFrame(20), 1090, "MEASURED: 1090 on tick 20"); eq(C.poseFrame(93), 1163); eq(C.poseFrame(94), 1089, "loop")
  local at = {}
  for k = 0, 200 do if C.burstAt(k) then at[#at + 1] = k end end
  eq(#at, 17)
  eq(at[1], 20); eq(at[2], 25); eq(at[17], 100, "the last on 100: anim 72 ends on 103")
  for i = 2, #at do eq(at[i] - at[i - 1], 5) end
  eq(C.BURST_LIST, 0x103)
  local l = F.LISTS[0x103]
  eq(#l, 3)
  eq(l[1][1], 0x28); eq(l[1][2], 14); eq(l[1][3], 8)
  eq(l[2][1], 0x26); eq(l[2][2], 10); eq(l[2][3], 2); eq(l[2][4], -64, "0x26 64 PSX above the centre")
  eq(l[3][1], 0x03); eq(l[3][2], 8); eq(l[3][3], 2)
end

function T.burst_centre_circles_like_the_research_copy()
  -- MEASURED (research copy, Fossil Field): the mean of each burst's 0x03 particles minus Spike's pos, by the logic
  -- counter c: (rsin / 32, -rsin / 32 - 128, rcos / 32) with a = 360 c; here from the effect centre (y - 128)
  local m = {[1345] = {124, -252, 29}, [1335] = {110, -238, -64}, [1325] = {35, -163, -122},
             [1320] = {12, -140, 127}, [1340] = {-126, -2, 18}, [1300] = {127, -255, -6}}
  for c, v in pairs(m) do
    local o = C.burstOffset(c)
    eq(o[1], v[1], "x " .. c); eq(o[2] - 128, v[2], "y " .. c); eq(o[3], v[3], "z " .. c)
  end
end

function T.burst_particles_start_like_vanilla()
  local st = C.new(99)
  for _ = 0, C.ANIM_AT do C.step(st) end              -- through tick 20: the first burst spawned and ran once
  local n, origin = {}, C.burstOffset(C.ANIM_AT)
  for i = 1, C.POOL do
    local p = st.slots[i]
    if p and p.alive then
      n[p.kind] = (n[p.kind] or 0) + 1
      if p.kind == 0x28 then eq(p.rgb[1], 126, "MEASURED rgb 126 after the spawn tick"); eq(p.tex, "star_gold") end
      if p.kind == 0x03 then eq(p.rgb[1], 76, "MEASURED rgb 76"); eq(p.blend, "quarter") end
      if p.kind == 0x26 then eq(p.tex, nil, "an invisible emitter"); eq(p.w, 5) end
    end
  end
  assert(n[0x28] >= 14 and n[0x28] <= 21 and n[0x26] >= 10 and n[0x26] <= 11 and n[0x03] >= 8 and n[0x03] <= 9)
  -- 0x26 draws gold streaks (entry 4); the star twinkles between its two frames
  local s = C.step(st)
  assert(#s.streaks >= 10)
  for _, k in ipairs(s.streaks) do eq(k.tex, "spark_gold") end
  local seen = {}
  for _ = 1, 6 do
    for _, sp in ipairs(C.step(st).sprites) do seen[sp.tex] = true end
  end
  assert(seen.star_gold and seen.star_gold2 and seen.smoke, "both star frames and the glow")
  assert(origin[2] == -origin[1])
end

function T.sprite_size_is_4_psx_a_unit()
  -- EXE 0x80069A24: width px = 328 w / (SZ3 >> 2). MEASURED: size 40 at view z 894 -> a 58 px wide POLY_FT4 (size 20
  -- -> 29), = 4 w PSX across at that depth (328 x 160 / 894 = 58.7); the old reading (w PSX) gives 14.7.
  eq(F.SPRITE_UNITS, 4)
  near(328 * 40 / math.floor(894 / 4), 58.8, 0.1)
  near(328 * (F.sizeUnits(40) / 0.25) / 894, 58.7, 0.1, "40 GMod units = 160 PSX across")
  eq(F.sizeUnits(20), 20); eq(F.sizeUnits(5), 5, "the 0x26 streak: 5 u wide")
end

function T.pool_holds_100_and_nothing_spawns_after_the_pose()
  local st = C.new(5)
  local maxId, top = 0, 0
  for k = 0, 400 do
    C.step(st)
    local live = 0
    for i = 1, C.POOL do local p = st.slots[i]; if p and p.alive then live = live + 1 end end
    assert(live <= C.POOL)
    if live > top then top = live end
    if k == 100 then maxId = st.nextId end
    if k > 100 then eq(st.nextId, maxId, "no spawn after the last burst (tick " .. k .. ")") end
    if C.done(st) then break end
  end
  assert(top >= 95, "the pool fills up as in vanilla (~100 seen): " .. top)
end

function T.same_seed_same_sparkle()
  local a, b, c = run(7), run(7), run(8)
  local function key(o) local s = o[C.SPARKLE_AT + 3].sprites[1] return s.pos[1] .. "," .. s.pos[2] .. "," .. s.w end
  eq(key(a), key(b))
  assert(key(a) ~= key(c), "another seed differs")
end

-- ---------------------------------------------------------------- jingle and label (CHOICE)
function T.jingle_once_then_resume()
  local js, act = C.jingleStart(nil, 10)
  eq(act, "start")
  local js2, act2 = C.jingleStart(js, 12)
  eq(act2, "busy"); assert(js2 == js)
  local _, a3 = C.jingleTick(js, 16)
  assert(a3 == nil)
  local js4, a4 = C.jingleTick(js, 10 + C.JINGLE_SOUND)
  eq(a4, "resume"); assert(js4 == nil)
end

function T.label()
  eq(C.label({"Ann"}), "Ann wins!")
  eq(C.label({"Ann", "Bob"}), "Ann and Bob win!")
  eq(C.label({"A", "B", "C"}), "A, B and C win!")
  eq(C.label({"A", "B", "C", "D", "E"}), "A, B and 3 more win!")
  eq(C.label({}), "")
end

-- ---------------------------------------------------------------- the anim pick
function T.victory_pose_wins_every_other_anim()
  local AS = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")
  local base = function() return "idle", 1, true end
  local n, r, l = AS.pick({victory = true, stunned = true, gait = "idle", onGround = true}, base)
  eq(n, "victory"); eq(r, 1); eq(l, true)
  n = AS.pick({victory = true, hold = true, gait = "idle", onGround = true}, base)
  eq(n, "victory", "holding the radar / punch: still the pose")
  n = AS.pick({victory = false, gait = "idle", onGround = true, speed = 0}, base)
  assert(n ~= "victory")
  -- [helper/victory-warp] the exit's sequences, played once at 1 frame a tick, over reactions and the gait
  n, r, l = AS.pick({victorySeq = "double_jump_start", stunned = true, gait = "run", onGround = true}, base)
  eq(n, "double_jump_start"); eq(r, 1); eq(l, false)
end

-- ---------------------------------------------------------------- the glue on stubs
local G = {"SpikeGmod", "SERVER", "CLIENT", "hook", "util", "net", "concommand", "CurTime", "IsValid", "player", "bit",
           "Vector", "math", "include", "IN_FORWARD", "IN_JUMP", "IN_ATTACK", "IN_DUCK", "IN_USE", "EffectData",
           "COLLISION_GROUP_IN_VEHICLE", "COLLISION_GROUP_PLAYER", "MASK_PLAYERSOLID"}
local VM = {}
VM.__index = VM
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VM) end

local function glue(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local env = {hooks = {}, now = 100, sent = {}, players = {}, runs = {}}
  local ok, err = pcall(function()
    SERVER, CLIENT = true, false
    bit = require("bit")
    IN_FORWARD, IN_JUMP, IN_ATTACK, IN_DUCK, IN_USE = 8, 2, 1, 4, 32
    Vector = vec
    COLLISION_GROUP_IN_VEHICLE, COLLISION_GROUP_PLAYER, MASK_PLAYERSOLID = 10, 5, 0x1400B
    hook = {Add = function(name, id, f) env.hooks[name] = f end, Run = function(n, x) env.runs[#env.runs + 1] = {n, x} end}
    util = {AddNetworkString = function() end,
            TraceHull = function(t)   -- env.ceiling = a ceiling's z (the hull's top stops there)
              local top = t.endpos.z
              if env.ceiling and top + t.maxs.z > env.ceiling then top = env.ceiling - t.maxs.z end
              return {HitPos = vec(t.endpos.x, t.endpos.y, math.max(t.start.z, top)), StartSolid = false}
            end}
    concommand = {Add = function(name, f) env.cmds = env.cmds or {}; env.cmds[name] = f end}
    local cur
    net = {Start = function(n) cur = {name = n, vals = {}} end,
           WriteUInt = function(v) cur.vals[#cur.vals + 1] = v end, WriteEntity = function(v) cur.vals[#cur.vals + 1] = v end,
           WriteVector = function(v) cur.vals[#cur.vals + 1] = v end, WriteString = function(v) cur.vals[#cur.vals + 1] = v end,
           Broadcast = function() env.sent[#env.sent + 1] = cur end}
    CurTime = function() return env.now end
    IsValid = function(e) return e ~= nil end
    player = {GetAll = function() return env.players end}
    include = nil
    SpikeGmod = {VictoryCore = C}
    local M = dofile("addon/spikegmod/lua/spikegmod/victory.lua")
    fn(M, env)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function ply(name, alive)
  local p = {name = name, nw = {}, alive = alive ~= false, pos = vec(1, 2, 3), group = 5, nodraw = false}
  function p:IsPlayer() return true end
  function p:GetCollisionGroup() return self.group end
  function p:SetCollisionGroup(g) self.group = g end
  function p:SetNoDraw(v) self.nodraw = v end
  function p:DrawShadow(v) self.shadow = v end
  function p:DrawWorldModel(v) self.wm = v end
  function p:SetPos(v) self.pos = v end
  function p:GetHull() return vec(-8, -8, 0), vec(8, 8, 36) end
  function p:IsListenServerHost() return true end
  function p:Nick() return self.name end
  function p:Alive() return self.alive end
  function p:GetPos() return self.pos end
  function p:GetNWFloat(k, d) return self.nw[k] or d end
  function p:SetNWFloat(k, v) self.nw[k] = v end
  function p:GetNWBool(k, d) local v = self.nw[k] if v == nil then return d end return v end
  function p:SetNWBool(k, v) self.nw[k] = v end
  return p
end

function T.play_networks_the_start_and_holds_the_controls()
  glue(function(M, env)
    local a, b, dead = ply("Ann"), ply("Bob"), ply("Cy", false)
    env.players = {a, b, dead}
    eq(M.Play({a, dead}), 1, "the dead one gets no pose")
    eq(a.nw[M.NW], 100); assert(dead.nw[M.NW] == nil and b.nw[M.NW] == nil)
    eq(#env.sent, 1)
    local v = env.sent[1].vals
    eq(env.sent[1].name, "spikegmod_victory")
    eq(v[1], 1); assert(v[2] == a); eq(v[3].z, 3)
    eq(v[#v], "Ann and Cy win!", "the dead one stays in the line")
    -- tick 0..19: free; 20..102: locked and posing
    assert(not M.Locked(a) and not M.AnimActive(a))
    env.now = 100 + 20 / 30
    assert(M.Locked(a) and M.AnimActive(a))
    assert(not M.Locked(b), "not a winner")
    near(M.Remaining(env.now), 115 / 30, 1e-6)
    env.now = 100 + 103 / 30 + 1e-6
    assert(M.Locked(a) and not M.AnimActive(a) and M.Holding(a), "no control back: the exit (vanilla)")
    eq(M.Seq(a), "idle")
    env.now = 100 + 135 / 30 + 1e-6
    eq(M.Remaining(env.now), 0)
    assert(M.Gone(a) and M.Hidden(a) and M.Locked(a))
    a.alive = false
    env.now = 100 + 1
    assert(not M.Locked(a), "a dead winner is not held")
    -- a single player and custom names
    M.Play(b, {names = {"Blue team"}})
    eq(env.sent[2].vals[#env.sent[2].vals], "Blue team wins!")
    env.hooks.PlayerSpawn(b)
    eq(b.nw[M.NW], 0, "a respawn ends it")
  end)
end

function T.lock_move_strips_input_and_horizontal_speed()
  glue(function(M, env)
    local mv = {b = 2 + 8 + 1 + 64, vel = vec(100, 50, -30)}
    function mv:SetForwardSpeed(v) self.f = v end
    function mv:SetSideSpeed(v) self.s = v end
    function mv:SetUpSpeed(v) self.u = v end
    function mv:GetButtons() return self.b end
    function mv:SetButtons(v) self.b = v end
    function mv:GetVelocity() return self.vel end
    function mv:SetVelocity(v) self.vel = v end
    M.LockMove(mv)
    eq(mv.f, 0); eq(mv.s, 0); eq(mv.b, 64, "jump / forward / attack stripped, others kept")
    eq(mv.vel.x, 0); eq(mv.vel.y, 0); eq(mv.vel.z, -30, "gravity stays (CHOICE)")
  end)
end

function T.glue_is_wired_into_movement_input_player_and_init()
  local function src(p) local f = assert(io.open(p, "rb")) local s = f:read("*a") f:close() return s end
  local L = "addon/spikegmod/lua/"
  assert(src(L .. "spikegmod/movement.lua"):find("VI.Locked(ply)", 1, true), "movement holds")
  assert(src(L .. "spikegmod/input_sv.lua"):find("SpikeGmod.Victory.Locked(ply)", 1, true), "gadgets held")
  assert(src(L .. "spikegmod/player.lua"):find("SpikeGmod.Victory.AnimActive(ply)", 1, true), "pose picked")
  -- [helper/victory-warp]
  assert(src(L .. "spikegmod/movement.lua"):find("VI.HoldMove(ply, mv", 1, true), "movement: the exit path")
  assert(src(L .. "spikegmod/player.lua"):find("SpikeGmod.Victory.Seq(ply)", 1, true), "exit sequences picked")
  assert(src(L .. "spikegmod/catch.lua"):find("SpikeGmod.Victory.Hidden(ent)", 1, true), "no club / net hit")
  assert(src(L .. "spikegmod/health.lua"):find("SpikeGmod.Victory.Hidden(ent)", 1, true), "no damage")
  assert(src(L .. "spikegmod/reactions.lua"):find("SpikeGmod.Victory.Hidden(ply)", 1, true), "no knock")
  assert(src(L .. "entities/spike_monkey.lua"):find("SpikeGmod.Victory.Hidden(ply)", 1, true), "monkeys ignore him")
  assert(src(L .. "spikegmod/shadow.lua"):find("VI.Hidden(ent)", 1, true), "no shadow")
  assert(src(L .. "spikegmod/gadget_draw.lua"):find("VI.Warping(ply)", 1, true), "no gadget")
  local init = src(L .. "autorun/spikegmod_init.lua")
  assert(init:find('VictoryCore = "spikegmod/core/victory.lua"', 1, true))
  assert(init:find("SpikeGmod.Victory = include(VICTORY)", 1, true))
  assert(init:find("AddCSLuaFile(VICTORY)", 1, true))
end

-- [helper/victory-warp] several winners at once: all hidden on the same tick, not solid, not hittable; a respawn,
-- a death or Clear brings each back; spike_victory brings you back by itself.
function T.winners_hide_together_and_come_back()
  glue(function(M, env)
    local a, b, c, d = ply("Ann"), ply("Bob"), ply("Cy"), ply("Di")
    env.players = {a, b, c, d}
    eq(M.Play({a, b, c}), 3)
    local function hidden(...) for _, p in ipairs({...}) do if not (p.nodraw and p.group == 10 and p.shadow == false
      and p.wm == false) then return false end end return true end
    env.now = 100 + 126 / 30 + 1e-6; env.hooks.Think()
    assert(not a.nodraw and not b.nodraw and not c.nodraw, "visible (stretched) until HIDE_AT")
    env.now = 100 + 127 / 30 + 1e-6; env.hooks.Think()
    assert(hidden(a, b, c), "three winners hidden on the same tick")
    assert(not d.nodraw and d.group == 5, "not a winner")
    eq(env.hooks.EntityTakeDamage(a), true, "no damage while hidden")
    assert(env.hooks.EntityTakeDamage(d) == nil)
    env.now = 100 + 60; env.hooks.Think()
    assert(hidden(a, b, c), "still hidden a minute later (until the gamemode respawns him)")
    eq(#M.Players(), 3)
    env.hooks.PlayerSpawn(a)
    assert(not a.nodraw and a.group == 5 and a.shadow == true and a.wm == true and a.nw[M.NW] == 0, "respawn: back")
    b.alive = false; env.hooks.PlayerDeath(b)
    assert(not b.nodraw and b.group == 5 and b.nw[M.NW] == 0, "death: back")
    env.hooks.PlayerDisconnected(c)
    M.active[c] = nil
    eq(#M.Players(), 0)
    -- a new win while gone: back first, then the new one
    M.Play({a}); env.now = env.now + 5; env.hooks.Think()
    assert(a.nodraw); M.Play({a})
    assert(not a.nodraw and a.nw[M.NW] == env.now, "restarted visible")
  end)
end

function T.test_command_waits_for_a_face_button_then_warps_back()
  -- [s12] user: after spike_victory Spike stays gone until triangle, circle, square or cross (or keys 1-4) is pressed
  glue(function(M, env)
    local a = ply("Ann")
    env.players = {a}
    local warped = 0
    SpikeGmod.SpawnFx = {Start = function(p) warped = warped + 1; assert(p == a) end}
    env.cmds.spike_victory(a, nil, {})
    eq(a.nw[M.NW_TEST], true, "the client knows it waits")
    a.SpikeVictoryBase = vec(5, 6, 7)
    env.now = 100 + (M.Core.LENGTH - 1) / 30 + 1e-6; env.hooks.Think()
    assert(a.nodraw and warped == 0)
    env.cmds.spike_victory_back(a, nil, {})
    eq(warped, 0, "not before the warp-out is over")
    env.now = 100 + 600 / 30; env.hooks.Think()
    eq(warped, 0, "no timer: still gone 20 s later"); assert(a.nodraw)
    local b = ply("Bob"); env.cmds.spike_victory_back(b, nil, {})
    eq(warped, 0, "someone else's press does nothing")
    env.cmds.spike_victory_back(a, nil, {})
    eq(warped, 1); assert(not a.nodraw and a.nw[M.NW] == 0)
    eq(a.nw[M.NW_TEST], false); eq(a.pos.z, 7, "back where he stood")
    env.cmds.spike_victory_back(a, nil, {}); eq(warped, 1, "once")
  end)
end

function T.client_face_button_asks_to_come_back()
  local src = io.open("addon/spikegmod/lua/spikegmod/input.lua"):read("*a")
  assert(src:find("spike_victory_back", 1, true) and src:find("WaitingBack", 1, true), "input.lua sends the press")
  local v = io.open("addon/spikegmod/lua/spikegmod/victory.lua"):read("*a")
  assert(v:find("function M.WaitingBack", 1, true), "shared WaitingBack")
end

function T.hold_move_follows_the_exit_path_and_stops_under_a_ceiling()
  glue(function(M, env)
    local a = ply("Ann")
    M.Play(a)
    local function mvOf(o)
      local mv = {o = o, b = 2 + 64}
      function mv:GetOrigin() return self.o end
      function mv:SetOrigin(v) self.o = v end
      function mv:SetVelocity(v) self.vel = v end
      function mv:SetForwardSpeed() end
      function mv:SetSideSpeed() end
      function mv:SetUpSpeed() end
      function mv:GetButtons() return self.b end
      function mv:SetButtons(v) self.b = v end
      return mv
    end
    local mv = mvOf(vec(10, 20, 30))
    env.now = 100 + 103 / 30 + 1e-6
    local s = {vx = 5, vz = 5, vy = 5}
    eq(M.HoldMove(a, mv, s), true, "no engine move")
    near(mv.o.z, 30, 0.01); eq(s.vx, 0); eq(mv.b, 64, "jump stripped")
    env.now = 100 + 104 / 30 + 1e-6
    M.HoldMove(a, mv)
    near(mv.o.z, 30 + 55 * 0.25, 1e-3, "jump tick: 55 PSX")
    eq(mv.o.x, 10)
    env.now = 100 + 200 / 30
    M.HoldMove(a, mv)
    near(mv.o.z, 30 + 446 * 0.25, 1e-9, "frozen at the top")
    -- a new victory under a ceiling 60 u above the head
    env.now = 500; M.Play(a); env.ceiling = 30 + 36 + 60
    env.now = 500 + 103 / 30 + 1e-6
    local mv2 = mvOf(vec(0, 0, 30))
    M.HoldMove(a, mv2)
    env.now = 500 + 300 / 30
    M.HoldMove(a, mv2)
    near(mv2.o.z, 90, 1e-9, "stops under the ceiling (CHOICE)")
  end)
end

-- ---------------------------------------------------------------- the effect (client)
function T.warpout_effect_runs_on_the_winners_clock()
  local S = dofile("addon/spikegmod/lua/spikegmod/core/spawn_fx.lua")
  local saved = {}
  for _, k in ipairs({"SpikeGmod", "EFFECT", "CurTime", "Vector", "IsValid", "LocalPlayer", "math"}) do saved[k] = _G[k] end
  local ok, err = pcall(function()
    local now = 50
    local played, drawn = {}, 0
    local me = {EntIndex = function() return 3 end, GetNWFloat = function(_, k) return k == "SpikeVictoryStart" and 10 or 0 end}
    Vector = vec
    VM.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
    VM.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
    CurTime = function() return now end
    IsValid = function(e) return e ~= nil end
    LocalPlayer = function() return me end   -- my own warp: 2-D sounds
    math = setmetatable({Clamp = function(x, a, b) return math.min(math.max(x, a), b) end}, {__index = saved.math})
    SpikeGmod = {VictoryCore = C, SpawnFxCore = S, CatchFx = F,
                 SoundEvents = {Play = function(n, o) played[#played + 1] = n .. (o.self2d and "/2d" or "/3d") end},
                 FxDraw = {DrawSnap = function(_, s) drawn = drawn + #s.rings end}}
    EFFECT = {}
    dofile("addon/spikegmod/lua/effects/spikegmod_warpout.lua")
    local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = EFFECT})
    now = 10 + 118 / 30 + 0.02     -- made a little late on this client
    fx:Init({GetOrigin = function() return vec(0, 0, 100) end, GetMagnitude = function() return 7 end,
             GetEntity = function() return me end})
    near(fx.Born, 10 + C.FX_AT / 30, 1e-9, "the clock is the winner's start + FX_AT")
    near(fx.Centre.z, 132, 1e-9)
    local alive, at12
    for i = 0, 600 do
      now = 10 + 118 / 30 + 0.02 + i / 60
      alive = fx:Think()
      fx:Render()
      if not at12 and #played == 1 then at12 = (now - fx.Born) * 30 end
      if not alive then break end
    end
    assert(not alive, "ends")
    eq(table.concat(played, " "), "spawn_12/2d spawn_10/2d")
    assert(at12 >= 1 and at12 < 1.2, "sound 12 at t = 1: " .. tostring(at12))
    assert(drawn > 0 and SpikeGmod.WarpOutLast.ended)
  end)
  for k, v in pairs(saved) do _G[k] = v end
  VM.__add, VM.__sub = nil, nil
  if not ok then error(err, 0) end
end

function T.effect_plays_the_warp_sounds_and_the_sparkle()
  local saved = {}
  for _, k in ipairs({"SpikeGmod", "EFFECT", "CurTime", "Vector", "IsValid", "LocalPlayer", "math"}) do saved[k] = _G[k] end
  local ok, err = pcall(function()
    local now = 50
    local played, drawn = {}, 0
    local me = {EntIndex = function() return 3 end, GetPos = function() return vec(0, 0, 10) end}
    Vector = vec
    VM.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
    VM.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
    CurTime = function() return now end
    IsValid = function(e) return e ~= nil end
    LocalPlayer = function() return {} end   -- someone else won: 3-D sounds
    math = setmetatable({Clamp = function(x, a, b) return math.min(math.max(x, a), b) end}, {__index = saved.math})
    SpikeGmod = {VictoryCore = C, CatchFx = F,
                 SoundEvents = {Play = function(n, o) played[#played + 1] = n .. (o.self2d and "/2d" or "/3d") end},
                 FxDraw = {DrawSnap = function(_, s) drawn = drawn + #s.sprites end}}
    EFFECT = {}
    dofile("addon/spikegmod/lua/effects/spikegmod_victory.lua")
    local fx = setmetatable({SetRenderBoundsWS = function() end}, {__index = EFFECT})
    fx:Init({GetOrigin = function() return vec(0, 0, 10) end, GetMagnitude = function() return 99 end,
             GetEntity = function() return me end})
    near(fx.Centre.z, 10 + 32, 1e-9, "centre 128 PSX up")
    local alive = true
    for i = 0, 600 do
      now = 50 + i / 60
      alive = fx:Think()
      fx:Render()
      if not alive then break end
    end
    assert(not alive, "ends")
    eq(table.concat(played, " "), "spawn_9/3d spawn_10/3d")
    assert(drawn > 0, "sprites drawn")
    assert(SpikeGmod.VictoryFxLast.ended and SpikeGmod.VictoryFxLast.sprites > 21, "bursts + list 0x119: " ..
      tostring(SpikeGmod.VictoryFxLast.sprites))
  end)
  for k, v in pairs(saved) do _G[k] = v end
  VM.__add, VM.__sub = nil, nil
  if not ok then error(err, 0) end
end

-- ---------------------------------------------------------------- the gamemodes
local GM = "addon/spikegmod/gamemodes/"
function T.race_first_finisher_only_and_results_wait()
  local R = dofile(GM .. "spikerace/gamemode/core/sr_race.lua")
  local st = R.new()
  assert(R.start(st, 0, {grace = 30}, {{id = "a", name = "A"}, {id = "b", name = "B"}}, 1))
  R.tick(st, 10)
  eq(R.pass(st, "b", 1, 12), "finish")
  assert(R.is_winner(st, "b") and not R.is_winner(st, "a"))
  eq(R.pass(st, "a", 1, 13), "finish")
  assert(R.is_winner(st, "b") and not R.is_winner(st, "a"), "the second finisher gets nothing")
  eq(R.tick(st, 14, 2.5), "end")
  near(st.t_end, 14 + R.RESULTS_TIME + 2.5, 1e-9, "results stay the victory's remaining time longer")
  local st2 = R.new()
  R.start(st2, 0, {grace = 30}, {{id = "a", name = "A"}}, 1)
  assert(not R.is_winner(st2, "a"), "a new race clears the winner")
end

function T.monkeyhunt_victors_per_mode()
  local R = dofile(GM .. "monkeyhunt/gamemode/core/mh_round.lua")
  local rows = {{id = "a", n = 3, team = 1}, {id = "b", n = 3, team = 2}, {id = "c", n = 1, team = 1},
                {id = "d", n = 0, team = 2}}
  eq(table.concat(R.victors({mode = "ffa", rows = rows}), ","), "a,b", "ffa: the top score, a tie shares")
  eq(#R.victors({mode = "ffa", rows = {{id = "a", n = 0}}}), 0, "nobody wins with 0")
  eq(table.concat(R.victors({mode = "teams", rows = rows, win_team = 2}), ","), "b,d", "teams: the whole team")
  eq(#R.victors({mode = "teams", rows = rows, win_team = 0}), 0, "draw: nobody")
  eq(#R.victors({mode = "coop", rows = rows, reason = "all"}), 4, "coop: everyone when all caught")
  eq(#R.victors({mode = "coop", rows = rows, reason = "time", new_best = true}), 4, "or a new best")
  eq(#R.victors({mode = "coop", rows = rows, reason = "time"}), 0)
  eq(#R.victors(nil), 0)
  local st = {state = "results", t_end = 20}
  R.hold_results(st, 3)
  eq(st.t_end, 23)
  st.state = "lobby"; R.hold_results(st, 3)
  eq(st.t_end, 23, "only during the results")
end

function T.gamemodes_call_the_victory()
  local function src(p) local f = assert(io.open(p, "rb")) local s = f:read("*a") f:close() return s end
  local sr = src(GM .. "spikerace/gamemode/init.lua")
  assert(sr:find("R.is_winner(ST, id)", 1, true) and sr:find("SpikeGmod.Victory.Play(ply)", 1, true))
  assert(sr:find("SpikeGmod.Victory.Remaining(now)", 1, true))
  assert(sr:find("V.Hidden(ply)", 1, true), "race: hidden winners respawn at the lobby (freeAll) / next race")
  assert(not sr:find("V.Players()", 1, true), "race: no respawn at the race end (a one-racer race ends on the finish tick)")
  local mh = src(GM .. "monkeyhunt/gamemode/init.lua")
  assert(mh:find("R.victors(r)", 1, true) and mh:find("V.Play(plys", 1, true) and mh:find("R.hold_results", 1, true))
  for _, p in ipairs({"spikerace/gamemode/cl_hud.lua", "monkeyhunt/gamemode/cl_hud.lua"}) do
    assert(src(GM .. p):find("SpikeGmod.Victory.Busy()", 1, true), p .. ": results wait")
  end
end

function T.victory_waits_for_a_running_capture()
  -- [s12] User (Monkey Hunt): catching the last monkey started the jingle during the capture. Vanilla: the stage
  -- clear comes after mode 8 (the capture). Play defers until no winner is capture-locked; Remaining counts the wait.
  glue(function(M, env)
    local savedTimer = timer
    local timers = {}
    timer = {Simple = function(d, f) timers[#timers + 1] = {d, f} end}
    local ok, err = pcall(function()
      local a = ply("Ann")
      env.players = {a}
      local capStart = 99.5                                    -- 0.5 s into the 38-tick capture
      SpikeGmod.Capture = {Core = {TICKS = 38, TICK = 1 / 30},
        Start0 = function() return capStart end,
        Locked = function(_, now) return capStart > 0 and (now or env.now) < capStart + 38 / 30 end}
      eq(M.Play({a}), 1, "counted as started")
      eq(a.nw[M.NW], nil, "no pose while the capture runs"); eq(#env.sent, 0, "no jingle yet")
      eq(#timers, 1)
      local left = capStart + 38 / 30 - env.now
      assert(timers[1][1] >= left and timers[1][1] < left + 0.1, "waits for the capture's end: " .. timers[1][1])
      -- [helper/victorycam] MEASURED: tick 0 = capture tick 38 (the first unfrozen tick), no extra tick
      assert(math.abs(timers[1][1] - left) < 1e-6, "starts on capture tick 38: " .. timers[1][1] - left)
      assert(M.Remaining(env.now) > left, "results wait for the capture and the victory")
      env.now = env.now + timers[1][1]; capStart = 0
      timers[1][2]()
      eq(a.nw[M.NW], env.now, "the pose starts after the capture"); eq(#env.sent, 1)
    end)
    timer = savedTimer
    if not ok then error(err, 0) end
  end)
end

function T.results_wait_while_a_capture_runs()
  -- [s12] User (Monkey Hunt): after the last catch the results popped up at once. The victory now waits for the
  -- capture (Play defers), so the client's Busy (results hidden) must also hold during a capture and a short grace
  -- after it, until the victory message arrives. Loaded as the client, unknown GMod calls are no-ops.
  local nop
  nop = setmetatable({}, {__call = function() return nop end, __index = function() return nop end})
  local players, capStart = {{}}, 0
  local env = setmetatable({SERVER = false, CLIENT = true, CurTime = function() return 100 end,
    player = {GetAll = function() return players end},
    SpikeGmod = {VictoryCore = C, Capture = {Core = {TICKS = 38, TICK = 1 / 30}, Start0 = function() return capStart end}}},
    {__index = function(_, k) local v = _G[k]; if v ~= nil then return v end return nop end})
  local chunk = assert(loadfile("addon/spikegmod/lua/spikegmod/victory.lua"))
  setfenv(chunk, env)
  local M = chunk()
  assert(not M.Busy(100), "nothing running")
  capStart = 99.5
  assert(M.Busy(100), "busy during the capture")
  assert(M.Busy(capStart + 38 / 30 + M.CAPTURE_GRACE - 0.01), "busy in the grace after it")
  assert(not M.Busy(capStart + 38 / 30 + M.CAPTURE_GRACE + 0.01), "free after the grace")
end

return T
