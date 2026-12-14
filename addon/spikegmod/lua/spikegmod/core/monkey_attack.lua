-- Pipo Monkeys that fight back: the vanilla action groups, their attack states and their projectiles. Pure logic,
-- no GMod globals (vectors are {x, y, z} tables, z up). The brain (core/monkey_brain.lua) runs the pickers and the
-- attack states; lua/entities/spike_monkey.lua turns the brain's fire events into spike_attack_shot entities.
--
-- Vanilla source: docs/monkeys_study.md section 8 (helper/fight, 2026-12-10). Origin tags as docs/ROADMAP.md:
-- EXE = read from the game's code (address named), GAME DATA = monkey records (disc entry 83 / 91), GUESS / CHOICE.
-- Units: GMod u = PSX * 0.25, 1 tick = 1/30 s, velocities in u per tick. PSX y points down; here z points up.
local M = {}

M.U = 0.25
M.TICK = 1 / 30
local U = M.U

-- ------------------------------------------------------------------------------------------------ action groups
-- Monkey record +0x1E + 8 * g: {enable / count, chance %, min dist, max dist} (PSX) per group g = 0..7 (GAME DATA).
-- Table 0x800AEBB4 (8 bytes per group: repeat kind, state, held item, -, picker flags) (EXE):
--   g0 state 0x21 machine gun     repeat 3   item 5 (hand)   pickers A + C   fires kind 1 every 4 ticks
--   g1 state 0x22 missile pack    repeat 1   item 7 (back)   pickers A + C   fires kind 6 every 5 ticks, 90-tick cooldown
--   g2 state 0x23 banana peel     repeat 1   -               picker  B       drops kind 5 (in flee_2)
--   g3 state 0x1B (kind 8 roll)   repeat 1   -               none            no record uses it; not implemented
--   g4 state 0x1C rock throw      repeat 1   -               picker  A       throws kind 7 at anim frame 10
--   g5 state 0x38 blaster         repeat 1   item 6 (hand)   pickers A + C   fires kind 2 every 5 ticks
--   g6 state 0x39 bomb            repeat 1   -               picker  B       drops kind 10 (in flee_2)
--   g7 state 0x37 tantrum         repeat 3   -               picker  A       one-tick blasts round the monkey
-- Anim ranges (table 0x800AE940 [state]): 0x21 / 0x38 -> 27 (aim poses, 10 frames), 0x22 -> 0 (idle), 0x23 / 0x39
-- -> 7 (flee_2), 0x1C -> 26 (20 frames), 0x37 -> 38 (8 frames). Picker C (0x800374B8) only runs in states 0x1E /
-- 0x20 (vehicles), not ported.
M.GROUPS = {
  [0] = {name = "gun", rep = 3, pick = "A", seq = "anim_27", aimed = true, every = 4, shot = "bullet",
         held = "monkey_gun", sounds = {{"monkey_gun", 1}, {"monkey_gun", 3}}},
  [1] = {name = "missiles", rep = 1, pick = "A", seq = "idle", loop = 29, seqLoops = true, every = 5, shot = "missile",
         held = "monkey_pack", cooldown = 90, sounds = {{"monkey_missile", 5}}},
  [2] = {name = "banana", rep = 1, pick = "B", drop = "banana", sounds = {{"monkey_flee_cry", 0}}},
  [4] = {name = "throw", rep = 1, pick = "A", seq = "anim_26", loop = 20, atFrame = 10, shot = "rock",
         sounds = {{"monkey_throw", 2}}},
  [5] = {name = "blaster", rep = 1, pick = "A", seq = "anim_27", aimed = true, every = 5, shot = "bullet2",
         held = "monkey_blaster", sounds = {{"monkey_blaster", 3}}},
  [6] = {name = "bomb", rep = 1, pick = "B", drop = "bomb", sounds = {{"monkey_flee_cry", 0}}},
  [7] = {name = "tantrum", rep = 3, pick = "A", seq = "anim_38", loop = 8, pulses = {3, 7}, voice = true,
         sounds = {}},
}
-- Held item models (disc entry 8 block 0xD788, descriptors 0x800F4630; EXE 0x8003A214 draws the item of every enabled
-- group whose table entry has one, all the time, on the bone in the item header +4 (matrix index - 1)).
M.HELD = {
  monkey_gun = {bone = "monkey_b16", item = 5},       -- header bone 17 = the hand of the 2-7-12-16 arm
  monkey_blaster = {bone = "monkey_b16", item = 6},
  monkey_pack = {bone = "monkey_b02", item = 7},      -- header bone 3
}
-- Model paths (builder/monkeyattack.py writes them from the player's disc; optional content: without them the held
-- items are not drawn and the shots are sprites).
M.MODELS = {
  monkey_gun = "models/spikegmod/monkey_gun.mdl",
  monkey_blaster = "models/spikegmod/monkey_blaster.mdl",
  monkey_pack = "models/spikegmod/monkey_pack.mdl",
  monkey_missile = "models/spikegmod/monkey_missile.mdl",   -- block 0x8E18 item 1
  monkey_rock = "models/spikegmod/monkey_rock.mdl",         -- item 3
  monkey_bomb = "models/spikegmod/monkey_bomb.mdl",         -- item 12
}
function M.held_items(groups)
  local out = {}
  for g = 0, 7 do
    local spec = M.GROUPS[g]
    if spec and spec.held and groups and groups[g] and groups[g][1] ~= 0 then out[#out + 1] = spec.held end
  end
  table.sort(out)
  return out
end

-- ------------------------------------------------------------------------------------------------ pickers
-- TryAction 0x8003710C: group enabled, Spike's distance (monkey +0x20C, 3-D, PSX) in [min, max], g1 off cooldown
-- (+0x174), rand % 100 < chance (0x80037068: while the monkey is "angry" (+0xD4 > 0) g7's chance is x100 and every
-- other group's chance is its group number) -> +0x222 = repeat * count, state = the group's state.
-- Pickers 0x8003738C (A) / 0x80037420 (B): return at once while Spike is invulnerable (Spike +0xEA != 0); else up
-- to 12 tries of g = rand & 7 among the groups with the picker's flag.
M.TRIES = 12
-- [helper/aggression] Aggression (ConVar spike_monkey_aggression, st.aggr; user request 2026-12-10). 1 (or nil) =
-- exactly vanilla (the code paths below are the vanilla ones, untouched). NOT VANILLA otherwise, every rule a CHOICE:
-- 0 = never attack; a = aggression: chance x a (clamped to 100 %), the [min, max] distance window x sqrt(a) (min / sqrt(a),
-- max * sqrt(a): wider above 1, narrower below), the missile cooldown / a; a >= ALERT_PICK_MIN: picker A also runs
-- once at the end of the alert (core/monkey_brain.lua), before the monkey starts to flee.
M.AGGR_MIN, M.AGGR_MAX, M.AGGR_DEFAULT = 0, 3, 1
M.ALERT_PICK_MIN = 2
local function vanillaAggr(a) return a == nil or a == 1 end
function M.aggr_clamp(a)
  a = tonumber(a)
  if not a or a ~= a then return M.AGGR_DEFAULT end
  return math.min(math.max(a, M.AGGR_MIN), M.AGGR_MAX)
end
-- Chance (%) scaled by aggression a.
function M.aggr_chance(c, a)
  if vanillaAggr(a) then return c end
  return math.min(100, c * a)
end
-- The distance window [lo, hi] (PSX) scaled by aggression a.
function M.aggr_window(lo, hi, a)
  if vanillaAggr(a) then return lo, hi end
  local k = math.sqrt(a)
  if k <= 0 then return math.huge, -math.huge end
  return lo / k, hi * k
end
-- A cooldown (ticks) scaled by aggression a.
function M.aggr_cooldown(t, a)
  if vanillaAggr(a) or not t then return t end
  if a <= 0 then return t end
  return t / a
end

function M.chance(groups, g, angry, aggr)
  local r = groups[g]
  if not r then return 0 end
  local c
  if angry then c = g == 7 and r[2] * 100 or g else c = r[2] end
  return M.aggr_chance(c, aggr)   -- [helper/aggression] (vanilla: c itself)
end

function M.try_action(st, g, distPSX, rng)
  local r = st.groups and st.groups[g]
  if not r or r[1] == 0 then return false end
  if st.aggr == 0 then return false end                            -- [helper/aggression] 0: never attacks
  local lo, hi = M.aggr_window(r[3], r[4], st.aggr)                -- [helper/aggression] (vanilla: r[3], r[4])
  if distPSX < lo or distPSX > hi then return false end
  if g == 1 and (st.cooldown or 0) > 0 then return false end
  if math.floor(rng() * 100) >= M.chance(st.groups, g, st.angry, st.aggr) then return false end
  return true
end

-- which = "A" | "B". Returns the group picked or nil.
function M.pick(st, which, distPSX, rng, spikeInvulnerable)
  if spikeInvulnerable or not distPSX then return nil end
  for _ = 1, M.TRIES do
    local g = math.floor(rng() * 8) % 8
    local spec = M.GROUPS[g]
    if spec and spec.pick == which and M.try_action(st, g, distPSX, rng) then return g end
  end
  return nil
end

-- Angry monkeys (EXE 0x80032F24, called by the flee node chooser 0x80038120 at every node): +0xD4 counts down by one
-- per node; at 0 (and the node's flag bit 20 clear: level data, taken as clear) rand % 100 < 3 makes it 4. While
-- angry the node chooser takes any neighbour (no turn limit) and g7's chance is x100.
M.ANGRY_CHANCE, M.ANGRY_NODES = 3, 4
function M.node_angry(st, rng)
  if (st.angryNodes or 0) > 0 then st.angryNodes = st.angryNodes - 1 end
  if (st.angryNodes or 0) <= 0 and math.floor(rng() * 100) < M.ANGRY_CHANCE then st.angryNodes = M.ANGRY_NODES end
  st.angry = (st.angryNodes or 0) > 0
  return st.angry
end

-- ------------------------------------------------------------------------------------------------ attack states
-- One attack, counted in game ticks. Per tick while +0x222 > 0 (EXE 0x8003E6C0..):
--   g0 / g5: tick & 3 == 0 / tick % 5 == 0 and Spike in [min, max] -> one shot, +0x222 - 1 (0x80033E4C)
--   g1:      tick % 5 == 0 and in range -> one missile, +0x222 - 1 (0x80033DF0)
--   g4:      anim frame == first + 10 and in range -> one rock, +0x222 - 1 (0x800343B0)
--   g7:      in range: anim frame offset 3 or 7 -> a bump blast (kind 3); every anim end +0x222 - 1; at 0 -> the hit
--            blast (kind 4) on the next tick (MEASURED, helper/monkeyhit)
-- At an anim end with +0x222 > 0 the anim plays again; at 0 the monkey flees (0x8003F0BC -> 0x800378C0).
-- Out of range a gun / missile / throw attack just keeps replaying its anim (vanilla); CHOICE: we give up after
-- MAX_IDLE_TICKS so a monkey cannot stand forever when Spike walks away.
M.MAX_IDLE_TICKS = 150   -- CHOICE (5 s)

-- [helper/monkeyface] The drawn cycle of an attack anim at the attack's game frame (the entity sets it on every brain
-- step and plays on at rate 1 = 30 fps = one vanilla frame a tick in between; the aim poses at rate 0). The builder
-- compiles a one-shot sequence of n frames (cycle = f / (n - 1)) and a looping one with its first frame again at the
-- end (cycle = f / n; builder/apeexport.py loop_frames). Before, the entity applied the cycle to the aimed guns only:
-- the tantrum (anim_38, 8 frames, played 3 x count times) and the rock throw (anim_26, 20 frames) are one-shot
-- sequences, so after one play they held their last frame for the rest of the attack, and they began at the cycle
-- the flee loop was at (Source's ResetSequence keeps the cycle when the old sequence loops): the "freeze".
function M.attack_cycle(g, frame)
  local spec = M.GROUPS[g]
  if not spec then return 0 end
  local n = spec.aimed and 10 or spec.loop
  if not n or n < 2 then return 0 end
  frame = math.max(frame or 0, 0)
  if spec.seqLoops then return (frame % n) / n end
  return math.min(frame % n, n - 1) / (n - 1)
end

function M.start(st, g, count)
  local spec = M.GROUPS[g]
  st.atk = {g = g, left = spec.rep * math.max(count or 1, 1), tick = 0, frame = 0, idle = 0}
  if g == 1 then st.cooldown = M.aggr_cooldown(spec.cooldown, st.aggr) end   -- [helper/aggression] (vanilla: 90)
  if spec.aimed then st.atk.frame = 4 end   -- EXE 0x800372E4: g0 / g5 start on frame first + 4 (level aim)
  return st.atk
end

-- Aim pose frame (EXE 0x80034034): s = the shot direction's vertical part (sine, 4096 = straight). |s| < 0x424
-- (15 deg) -> 4; < 0xB50 (45 deg) -> 6 aiming up, 2 aiming down; steeper -> 8 up, 0 down. After a shot the frame
-- is +1 (recoil). upSine: > 0 = Spike above the monkey.
function M.aim_frame(upSine)
  local a = math.abs(upSine) * 4096
  if a < 0x424 then return 4 end
  if a < 0xB50 then return upSine >= 0 and 6 or 2 end
  return upSine >= 0 and 8 or 0
end

-- Gun aim point (EXE 0x80033E4C): Spike's position plus 400 PSX * (sin, cos) of tick * 4096 / 100 (a circle round
-- him, once per 100 ticks), 125 PSX lower for the machine gun; the shot leaves 3 x 64 PSX ahead and 100 - 2 x 64 * s
-- above the monkey, at 128 PSX / tick (g0) or 1.8 x 64 = 115 (g5). Returns origin, velocity (u, u per tick).
-- Spike's position is his FEET (body pool, see M.SPIKE_MID): the machine gun aims 125 PSX (31 u) BELOW his feet (PSX
-- y + 0x7D = down; 0x80033F4C), so on level ground its bullets hit the floor short of a still Spike: they only reach
-- him when the sweep puts the aim point far behind him, when he is close, or when the monkey shoots from above. The
-- blaster aims at his feet. The sweep phase is the global frame counter (*0x800AEB60) in vanilla; here the attack's
-- own tick (CHOICE: same pattern, arbitrary phase).
M.GUN_SWEEP, M.GUN_DROP = 400 * U, 125 * U
M.SHOT_SPEED = {bullet = 128 * U, bullet2 = 115 * U}
function M.gun_shot(g, tick, mon, spike)
  local th = tick * 2 * math.pi / 100
  local tx = spike.x + math.sin(th) * M.GUN_SWEEP
  local ty = spike.y + math.cos(th) * M.GUN_SWEEP
  local tz = spike.z - (g == 0 and M.GUN_DROP or 0)
  local dx, dy, dz = tx - mon.x, ty - mon.y, tz - mon.z
  local len = math.sqrt(dx * dx + dy * dy + dz * dz)
  if len < 1e-6 then dx, dy, dz, len = 1, 0, 0, 1 end
  dx, dy, dz = dx / len, dy / len, dz / len
  local origin = {x = mon.x + dx * 3 * 64 * U, y = mon.y + dy * 3 * 64 * U, z = mon.z + 100 * U + dz * 2 * 64 * U}
  local sp = M.SHOT_SPEED[g == 0 and "bullet" or "bullet2"]
  return origin, {x = dx * sp, y = dy * sp, z = dz * sp}, dz
end

-- Missile launch velocities (EXE table 0x800AF800, 5 x (x, y, z) PSX per tick, picked by a counter that runs mod 5),
-- turned by the monkey's facing toward Spike (0x80014804 + 0x800300B0). PSX y = up (negated here); x = right and z =
-- forward of the facing: GUESS on the axis order of the rotation.
M.MISSILE_FAN = {{0, -40, 0}, {-28, -10, -11}, {23, -15, -15}, {-14, -22, 5}, {17, -25, 7}}
function M.missile_launch(i, mon, spike)
  local v = M.MISSILE_FAN[(i % 5) + 1]
  local fx, fy = spike.x - mon.x, spike.y - mon.y
  local l = math.sqrt(fx * fx + fy * fy)
  if l < 1e-6 then fx, fy, l = 1, 0, 1 end
  fx, fy = fx / l, fy / l
  local rx, ry = fy, -fx                                   -- right of the facing
  local side, up, fwd = v[1] * U, -v[2] * U, v[3] * U
  return {x = mon.x, y = mon.y, z = mon.z + 200 * U},      -- spawned 200 PSX above the monkey (0x80033CCC)
         {x = rx * side + fx * fwd, y = ry * side + fy * fwd, z = up}
end

-- Rock throw (EXE 0x80059518, kind 7): from 200 PSX above the monkey toward Spike's position + 16 ticks of his
-- velocity; horizontal velocity = offset * (1024 - clamp(dy / 3, -1024, 1024)) / 1024 / 24 (dy = PSX height
-- difference, positive when Spike is lower), vertical -48 PSX / tick (up).
function M.rock_throw(mon, spike, spikeVel)
  local o = {x = mon.x, y = mon.y, z = mon.z + 200 * U}
  local tx = spike.x + (spikeVel and spikeVel.x or 0) * 16
  local ty = spike.y + (spikeVel and spikeVel.y or 0) * 16
  local dyPSX = (o.z - spike.z) / U
  local k = (1024 - math.max(-1024, math.min(1024, dyPSX / 3))) / 1024 / 24
  return o, {x = (tx - o.x) * k, y = (ty - o.y) * k, z = 48 * U}
end

-- Steps one attack tick. mon / spike: positions; distPSX: 3-D distance; spikeVel: u per tick. Returns the list of
-- events for the entity ({kind = "shot", shot, origin, vel} | {kind = "pulse", hit = bool} | {kind = "sound", name,
-- delay}) and whether the attack is over.
function M.tick(st, groups, mon, spike, distPSX, spikeVel)
  local a = st.atk
  local g, spec = a.g, M.GROUPS[a.g]
  local r = groups[g]
  local lo, hi = M.aggr_window(r[3], r[4], st.aggr)   -- [helper/aggression] the same window as the pick (vanilla: r[3], r[4])
  local inRange = distPSX and distPSX >= lo and distPSX <= hi
  local ev = {}
  local function sounds() for _, s in ipairs(spec.sounds) do ev[#ev + 1] = {kind = "sound", name = s[1], delay = s[2]} end end
  a.tick = a.tick + 1
  if st.cooldown and st.cooldown > 0 then st.cooldown = st.cooldown - 1 end
  if spec.aimed then
    if a.left > 0 and inRange and a.tick % spec.every == 0 then
      local o, v, s = M.gun_shot(g, a.tick, mon, spike)
      a.frame = M.aim_frame(s) + 1
      ev[#ev + 1] = {kind = "shot", shot = spec.shot, origin = o, vel = v}
      sounds()
      a.left = a.left - 1
      a.idle = 0
    elseif a.left > 0 then
      a.idle = a.idle + 1
      local _, _, s = M.gun_shot(g, a.tick, mon, spike)
      a.frame = M.aim_frame(s)
    end
    -- the aim poses are held, not played: the attack ends on the tick after the last shot (CHOICE: vanilla waits
    -- for the anim end, which a held pose never reaches; 0x8003EB54 is not reached either)
    return ev, a.left <= 0 or a.idle >= M.MAX_IDLE_TICKS
  end
  if g == 1 then
    a.frame = (a.frame + 1) % spec.loop
    if a.left > 0 and inRange and a.tick % spec.every == 0 then
      st.fan = (st.fan or 0) + 1
      local o, v = M.missile_launch(st.fan, mon, spike)
      ev[#ev + 1] = {kind = "shot", shot = "missile", origin = o, vel = v}
      ev[#ev + 1] = {kind = "sound", name = "monkey_missile_fly", delay = 0}   -- 76, 2D PlaySe in the spawn (0x80059508)
      sounds()
      a.left = a.left - 1
      a.idle = 0
    elseif a.left > 0 then a.idle = a.idle + 1 end
    return ev, (a.left <= 0 and a.frame == 0) or a.idle >= M.MAX_IDLE_TICKS
  end
  if g == 4 then
    a.frame = a.frame + 1
    if a.frame == spec.atFrame and a.left > 0 and inRange then
      local o, v = M.rock_throw(mon, spike, spikeVel)
      ev[#ev + 1] = {kind = "shot", shot = "rock", origin = o, vel = v}
      sounds()
      a.left = a.left - 1
      a.idle = 0
    elseif a.left > 0 and a.frame == spec.atFrame then a.idle = a.idle + spec.loop end
    if a.frame >= spec.loop then
      a.frame = 0
      if a.left <= 0 then return ev, true end
    end
    return ev, a.idle >= M.MAX_IDLE_TICKS
  end
  if g == 7 then
    -- [helper/monkeyhit] MEASURED (research copy slot 7, write traces t3 / t4, docs/monkeyhit.md): the third anim's
    -- end is seen one tick after its frame 7 (the frame wraps to 0 with +0x222 = 0), and the kind-4 blast and the
    -- flee start come on that tick: Spike's knockdown lands one tick after the last bump, the monkey stands 25 ticks.
    -- Before, the blast came on the frame-7 tick together with the last bump and the player's one-contact-per-tick
    -- queue (spikegmod/reactions.lua) dropped the knockdown.
    if a.final then
      ev[#ev + 1] = {kind = "pulse", hit = true}                       -- kind 4 (0x8003EBCC)
      return ev, true
    end
    if a.tick == 1 then ev[#ev + 1] = {kind = "voice"} end              -- pickA, EXE 0x80037348
    if inRange and (a.frame == spec.pulses[1] or a.frame == spec.pulses[2]) then
      ev[#ev + 1] = {kind = "pulse", hit = false}
      ev[#ev + 1] = {kind = "sound", name = "monkey_throw", delay = 0}  -- 72 with each kind-3 blast (0x8003EB24)
    end
    a.frame = a.frame + 1
    if a.frame >= spec.loop then
      a.frame = 0
      a.left = a.left - 1
      if a.left <= 0 then a.final = true end                          -- the blast on the next tick (MEASURED)
    end
    return ev, false
  end
  return ev, true
end

-- ------------------------------------------------------------------------------------------------ projectiles
-- Shot kinds (EXE spawn 0x80059304, jump table 0x800A5310; update 0x80059FA4, jump table 0x800A5338; draw 0x80059B54
-- (models from entry 8 block 0x8E18, descriptors 0x800F4C30 + 16 * item)). Hits are attack bodies (0x80059A54 ->
-- 0x80071E44(6)) read by Spike's contact handler 0x80066FC8: Damage(body +0x24 & 0xF), the hurt sound only for
-- +0x24 & 0xFF00 = 0x300 / 0x200 / 0x400 (52 / 51 / 53; no monkey attack sets it), knockback by +0x26.
--   bullet  kind 1  particle (0x80084AC8): 128 PSX / tick, 56 ticks, body r 64, Damage(1), knock 0x200
--   bullet2 kind 2  particle: 115 PSX / tick, 128 ticks (GUESS: default life byte 0x80), body r 64, Damage(1), 0x200
--   missile kind 6  item 1: homing (below), body r 40 when within 128 PSX, Damage(1), knock 0x200
--   rock    kind 7  item 3: lob, body r 32 when within 128 PSX horizontally, Damage(1), knock 0
--   banana  kind 5  sprite (entry 2: tpage 0x5B, CLUT 0x7CAD, 8 frames 32 x 32 at v 64): trip body r 128, 0x600
--   bomb    kind 10 particle + item 12: 32 PSX / tick toward Spike, falls (+0x22 = 8), body r 64, Damage(1)
-- Knock 0x200 / 0 -> Spike anim 29 + sound 95 + voice 137 (0x800677D8, table 0x800B0250 [0] = speed 0).
-- radius = the shot's attack body (PSX r, scaled); up = body centre above the shot's position (0x80059A54 puts the
-- body of a model shot 64 PSX above it, y - 0x40; particle bodies sit on the particle, 0x80085094).
M.SHOTS = {
  bullet  = {life = 56, radius = 64 * U, up = 0, damage = 1, model = nil},
  bullet2 = {life = 128, radius = 64 * U, up = 0, damage = 1, model = nil},
  missile = {life = 91, radius = 40 * U, up = 64 * U, damage = 1, model = "monkey_missile"},
  rock    = {life = 300, radius = 32 * U, up = 64 * U, damage = 1, model = "monkey_rock"},  -- life: CHOICE cap
  banana  = {life = 90, radius = 80 * U, damage = 0, trip = true},     -- radius here = the trip trigger (80 PSX)
  bomb    = {life = 128, radius = 64 * U, up = 0, damage = 1, model = "monkey_bomb"},
}

-- Spike's body (GAME DATA, body pool 0x800BBDA0 in the Fossil Field RAM capture, entry 0: kind 1, owner Spike
-- 0x800EC1E0, at his position = his feet, r 64, h 256). A body of kind 1-5 is tested at its centre, position - h / 2
-- (0x80077C28) = 128 PSX above the feet. [helper/hitshape] The test against a shot body (kind 6) is FLAT (0x80078088
-- at 0x80078338; its 3-D branch 0x800782EC is dead code, it tests the target's kind): horizontal distance < r_shot +
-- r_spike and vertical gap from the centre < r_shot + h / 2. So a bullet (r 64) hits when it passes within 128 PSX
-- (32 u) of Spike's axis, from 64 PSX (16 u) below his feet to 320 PSX (80 u) above them (was: within 32 u of the
-- point 32 u above his feet). Postures (0x80077CD4, 0x80078344): ledge hang (class 6) centre h / 2 BELOW the
-- position; crouch / crawl (class 8) vertical half extent h / 6.
M.SPIKE_R, M.SPIKE_MID, M.SPIKE_HEIGHT = 64 * U, 128 * U, 256 * U

-- The body a shot is tested against: target = {x, y, z (feet), posture = movement class or nil, body = {x, y, z
-- (centre), r, halfH} for a GMod-only player (CHOICE: from its bounds)}.
function M.target_body(t)
  if t.body then return t.body end
  local z, hh = t.z + M.SPIKE_MID, M.SPIKE_HEIGHT / 2
  if t.posture == 6 then z = t.z - M.SPIKE_MID end
  if t.posture == 8 then hh = M.SPIKE_HEIGHT / 6 end
  return {x = t.x, y = t.y, z = z, r = M.SPIKE_R, halfH = hh}
end

-- An attack body att = {x, y, z (centre), r} against a target (as above): the flat test.
function M.body_hits(att, t)
  local b = M.target_body(t)
  local dx, dy = att.x - b.x, att.y - b.y
  return math.sqrt(dx * dx + dy * dy) < att.r + b.r and math.abs(att.z - b.z) < att.r + b.halfH
end

-- Does shot s (at its current position) touch a Spike / player standing at feet {x, y, z} (see M.target_body)?
function M.hits(s, feet)
  local spec = M.SHOTS[s.kind]
  return M.body_hits({x = s.pos.x, y = s.pos.y, z = s.pos.z + (spec.up or 0), r = spec.radius}, feet)
end

-- One projectile. s = {kind, pos, vel, t (ticks), ...}; ground = function(pos) -> ground z under pos or nil.
function M.new_shot(kind, origin, vel)
  return {kind = kind, pos = {x = origin.x, y = origin.y, z = origin.z}, vel = {x = vel.x, y = vel.y, z = vel.z},
          t = 0, dead = false, hit = false, landed = false, homing = true, frame = 0, frameT = 3}
end

local function clamp(v, m) return math.max(-m, math.min(m, v)) end

-- Missile (EXE 0x8005A260): every tick pos += vel; until it comes within 0x960F (196 PSX, measured from 128 PSX
-- below it) of Spike it steers: v = v * 475 / 512 + 16 * unit(target - pos), target = Spike + 4 ticks of his
-- velocity (2 vertically) and 128 PSX up; |vx|, |vz| <= 28, |vy| <= 26 PSX / tick. After that it falls (vy + 2 per
-- tick). It explodes (effect 0x102, sound 77, camera shake) 64 PSX above the ground or at tick 91.
M.MISSILE = {near = 196 * U, accel = 16 * U, damp = 475 / 512, maxH = 28 * U, maxV = 26 * U, fall = 2 * U,
             aimUp = 128 * U, lead = 4, leadV = 2, boom = 64 * U}

-- Steps one tick; spike = {x, y, z} feet, spikeVel (u / tick). Returns events: "hit", "boom", "trip", "dust", "end".
function M.shot_tick(s, spike, spikeVel, groundZ)
  local spec = M.SHOTS[s.kind]
  local ev = {}
  s.t = s.t + 1
  local p, v = s.pos, s.vel
  local function dist3(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z; return math.sqrt(dx * dx + dy * dy + dz * dz) end
  if s.kind == "bullet" or s.kind == "bullet2" then
    -- particle 0x80084C94: straight line (no gravity: flags 0); its body (r 64) touching Spike -> end with the hit
    -- sound (0x80084C04 arg 0); touching the world (body +0x2C = 0xA0000000, set by 0x80078780) -> end with the
    -- second sound; life out -> end, silent. World shape: GUESS (0x80078C9C tests r and 2r; here the body's
    -- bottom reaching the ground).
    p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
    local gz = groundZ and groundZ(p)
    if spike and not s.hit and M.hits(s, spike) then
      s.hit = true; s.dead = true; ev[#ev + 1] = "hit"
    elseif gz and p.z - spec.radius <= gz then s.dead = true; ev[#ev + 1] = "ground"
    elseif s.t >= spec.life then s.dead = true; ev[#ev + 1] = "end" end
    return ev
  end
  if s.kind == "missile" then
    local m = M.MISSILE
    p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
    if spike then
      local probe = {x = p.x, y = p.y, z = p.z - m.aimUp}
      local d = dist3(probe, spike)
      if s.homing and d <= m.near then s.homing = false end
      if s.homing then
        local sv = spikeVel or {x = 0, y = 0, z = 0}
        local tx, ty = spike.x + sv.x * m.lead - p.x, spike.y + sv.y * m.lead - p.y
        local tz = spike.z + sv.z * m.leadV + m.aimUp - p.z
        local l = math.sqrt(tx * tx + ty * ty + tz * tz)
        if l > 1e-6 then tx, ty, tz = tx / l, ty / l, tz / l end
        v.x = clamp(v.x * m.damp + tx * m.accel, m.maxH)
        v.y = clamp(v.y * m.damp + ty * m.accel, m.maxH)
        v.z = clamp(v.z * m.damp + tz * m.accel, m.maxV)
      end
      if not s.hit and M.hits(s, spike) then s.hit = true; ev[#ev + 1] = "hit" end
    end
    if not s.homing or not spike then v.z = v.z - m.fall end
    local gz = groundZ and groundZ(p)
    if (gz and p.z <= gz + m.boom) or s.t >= spec.life then s.dead = true; ev[#ev + 1] = "boom" end
    return ev
  end
  if s.kind == "rock" then
    -- EXE 0x8005A678: pos += vel; in flight vy + 4 per tick (max 384 down); on the ground: vy = -20, horizontal / 4,
    -- then it bounces (vy + 8 per tick, vy = -vy / 2 on the ground; dust below -10) and is gone once a bounce is
    -- under 7 PSX / tick (0x8005A9C4).
    p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
    local gz = groundZ and groundZ(p)
    if not s.landed then
      v.z = math.max(v.z - 4 * U, -384 * U)
      if v.z < 0 and gz and p.z <= gz then
        p.z = gz; v.z = 20 * U; v.x = v.x / 4; v.y = v.y / 4; s.landed = true; ev[#ev + 1] = "dust"
      end
    else
      v.z = v.z - 8 * U
      if gz and p.z <= gz then
        p.z = gz
        v.z = -v.z / 2
        if v.z < 7 * U then s.dead = true; ev[#ev + 1] = "end"
        elseif v.z > 10 * U then ev[#ev + 1] = "dust" end
      end
    end
    if spike and not s.hit and M.hits(s, spike) then s.hit = true; ev[#ev + 1] = "hit" end
    if s.t >= spec.life then s.dead = true end
    return ev
  end
  if s.kind == "banana" then
    -- EXE 0x8005A04C: falls (vy + 6 per tick) to the ground, the 8-frame spin advances every 2 ticks (frames 0-4 in
    -- the air, up to 7 on the ground); on the ground a timer runs to 90 (blinking from 60); Spike within 80 PSX
    -- (3-D) -> trip body (r 128, 0x600: anim 47 + sound 74, no damage) and the peel flies off (vy -32, random
    -- horizontal -16..15, timer 60).
    local gz = groundZ and groundZ(p)
    if not s.landed then
      p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
      v.z = v.z - 6 * U
      s.frameT = s.frameT - 1
      if s.frameT <= 0 then s.frameT = 2; if s.frame < 4 then s.frame = s.frame + 1 end end
      if gz and p.z <= gz then p.z = gz; s.landed = true; s.t = 0; ev[#ev + 1] = "dust" end
    else
      if s.flying then
        p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
        v.z = v.z - 6 * U
      elseif spike and dist3(p, spike) < spec.radius then
        s.flying = true; s.t = 60; ev[#ev + 1] = "trip"
        v.z = 32 * U
        v.x, v.y = (math.floor((s.rand or math.random)() * 32) - 16) * U, (math.floor((s.rand or math.random)() * 32) - 16) * U
      end
      s.frameT = s.frameT - 1
      if s.frameT <= 0 then s.frameT = 2; if s.frame < 7 then s.frame = s.frame + 1 end end
      if s.t >= spec.life then s.dead = true end
    end
    return ev
  end
  if s.kind == "bomb" then
    p.x, p.y, p.z = p.x + v.x, p.y + v.y, p.z + v.z
    v.z = v.z - 8 * U
    if spike and not s.hit and M.hits(s, spike) then s.hit = true; ev[#ev + 1] = "hit" end
    local gz = groundZ and groundZ(p)
    if (gz and p.z <= gz) or s.t >= spec.life then s.dead = true; ev[#ev + 1] = "boom" end   -- GUESS: dies on the ground
    return ev
  end
  s.dead = true
  return ev
end

-- Bomb drop (EXE 0x8005982C, kind 10): 200 PSX above the monkey, horizontal unit(Spike - monkey) * 32 PSX / tick,
-- vertical 46 PSX / tick DOWN (PSX +y), gravity +8 (particle +0x22).
function M.bomb_drop(mon, spike)
  local dx, dy = spike.x - mon.x, spike.y - mon.y
  local l = math.sqrt(dx * dx + dy * dy)
  if l < 1e-6 then dx, dy, l = 1, 0, 1 end
  return {x = mon.x, y = mon.y, z = mon.z + 200 * U}, {x = dx / l * 32 * U, y = dy / l * 32 * U, z = -46 * U}
end
-- Banana drop (EXE 0x80059780, kind 5): 200 PSX above the monkey, vy -20 (up), no horizontal speed.
function M.banana_drop(mon)
  return {x = mon.x, y = mon.y, z = mon.z + 200 * U}, {x = 0, y = 0, z = 20 * U}
end


-- Tantrum blasts (EXE kinds 3 / 4, 0x80033CCC(3 / 4) at the monkey's own position, body r 200 PSX for one tick):
-- kind 3 (frames 3 and 7 of each anim): Damage(0) and a zero-speed bump (+0x26 0x102: table 0x800B0264 [2] = 0) ->
-- Spike anim 27 + voice 136 + sound 91; kind 4 (after the third anim): Damage(1), knock 0x201 = table 0x800B0250 [1]
-- = speed 24 PSX / tick at 682 / 4096 turn (60 deg) up and away -> anim 29 + sound 95 + voice 137.
M.PULSE_RADIUS = 200 * U
M.PULSE_UP = 64 * U       -- helper/rcblast: the body sits 64 PSX above the monkey (0x80059A54, y - 0x40)
-- [helper/hitshape] a tantrum blast (kind 6, r 200, 64 PSX above the monkey at mon = its feet) on a target (see
-- M.target_body): the flat body test. Was: 3-D distance from the monkey's feet to the player's feet < 200 PSX.
function M.pulse_hits(mon, t)
  return M.body_hits({x = mon.x, y = mon.y, z = mon.z + M.PULSE_UP, r = M.PULSE_RADIUS}, t)
end
-- helper/rcblast: the peel's trip body (0x8005A23C -> 0x80059A54: kind 6, r 128, code 0x600, 64 PSX up)
M.PEEL_TRIP_R, M.PEEL_TRIP_UP = 128 * U, 64 * U
M.PUSH = {speed = 24 * U, angle = 682 / 4096 * 360}
function M.push_velocity(mon, spike)
  local dx, dy = spike.x - mon.x, spike.y - mon.y
  local l = math.sqrt(dx * dx + dy * dy)
  if l < 1e-6 then dx, dy, l = 1, 0, 1 end
  local a = math.rad(M.PUSH.angle)
  local h, z = M.PUSH.speed * math.cos(a), M.PUSH.speed * math.sin(a)
  return {x = dx / l * h, y = dy / l * h, z = z}
end

-- ------------------------------------------------------------------------------------------------ hits in GMod
-- Every monkey hit is Damage(1) in vanilla. GMod damage for it (CHOICE, kept in step with core/health.lua: any hit
-- = Damage(1), >= 100 = Damage(5); and core/sound_logic.lua HIT_STRENGTH_DMG {20, 40}: < 20 = strength 1, 20-39 = 2,
-- 40-99 = 3, >= 100 = strength 0): monkey hits deal 10 (strength-1 bucket). Vanilla plays no strength sound for a
-- monkey hit (their bodies carry no 0x300 / 0x200 / 0x400): it plays the knockback's 95 + voice 137, sent with the
-- hit as ent.SpikeHitSounds (sound_events.lua). Non-Spike players take the same 10.
M.DAMAGE = 10
M.HIT_SOUNDS = {"spike_knock", "spike_voice_hurt"}     -- 95 + 137 (0x80067914 / 0x8006896C(9))
M.BUMP_SOUNDS = {"spike_bump", "spike_voice_136"}      -- 91 + 136 (0x800676CC / 0x8006896C(8))
M.TRIP_SOUNDS = {"spike_trip"}                         -- 74 (0x800672B8)
-- GMod damage type per hit (CHOICE): melee blast -> DMG_CLUB, bullets -> DMG_BULLET, missiles / bombs -> DMG_BLAST,
-- rocks -> DMG_CLUB. Names, resolved by the entity (no GMod globals here).
M.DMG_TYPE = {bullet = "DMG_BULLET", bullet2 = "DMG_BULLET", missile = "DMG_BLAST", bomb = "DMG_BLAST",
              rock = "DMG_CLUB", pulse = "DMG_CLUB"}

-- Bullet end sounds (EXE 0x80084C78 args, played by 0x80084C04): kind 1 107 on a body hit / 89 on the world, kind 2
-- 90 / none; a bullet that runs out of life is silent (0x80084C04 arg 2).
M.END_SOUNDS = {bullet = {hit = "monkey_shot_hit", ground = "monkey_shot_end"}, bullet2 = {hit = "monkey_shot2_hit"}}

return M
