-- Pure gadget rules (no GMod globals). Loaded with include() in GMod.
local M = {}

-- Seconds a stunned player stays frozen. USER CHOICE (s12; was a 5 s GUESS): he gets back up once the fall is over =
-- Spike's knock-down chain (start 5 + air 1 + land 13 + lie 14 frames) + the get-up (15), at 30 fps (anim_state.lua).
M.STUN_TIME = (5 + 1 + 13 + 14 + 15) / 30
M.SPAWN_PROTECT = 3    -- GUESS: seconds of protection after any spawn
M.STUN_IMMUNE = 2      -- GUESS: seconds a player is immune to the club after a stun ends
-- CHOICE (no vanilla data: Spike's club never hits Spike): a spin hit on a player = a brief flinch, no freeze, then
-- the monkey's club immunity mirrored (30 ticks, EXE 0x80035C48 sets monkey +0xE2 = 30).
M.FLINCH_IMMUNE = 30 / 30
-- Reach = the game's own hit volumes (research/NOTES.md "Gadget hit volumes (vanilla)"). The swing places a sphere
-- in Spike's frame (forward / up from his feet) through an animation event (EXE 0x80064454, event lists in disc
-- entry 8 at 0x291BC club / 0x2A14C net: offset bytes x8, radius byte x8). GMod units = PSX x 0.25.
-- Club (event type 2 -> body kind 6, EXE 0x80078088): the flat body test (M.flat_hit, helper/hitshape; was a 3-D
--   sphere test, from a misread of the dead branch 0x800782EC). Spheres on club:5 frame 4 (fwd 32, up 296, r 144 PSX) and frame 5
--   (fwd 200, up 280, r 144). A third attack at frame 6 (event type 6, EXE 0x8007C468, decoded below at the spin):
--   two bodies on the club, in the club:5 frame-6 pose 232 and 321 PSX ahead, 87 up, r 176 / 144 (blade 1456).
--   Wired as M.CLUB_F6 (key club_f6, core/swing.lua M.HIT club:5 tick 7), attack type 0x24 (stun).
-- Net (event type 3 -> body kind 8, EXE 0x80078338): HORIZONTAL distance < r + target radius and vertical gap
--   < r + target half-height. Sphere on net:0 frame 9 at fwd 256, up 128, r 144 PSX.
-- Monkey body (RAM, monkey +0x44/+0x46): radius 64, height 256 PSX, centre half the height above its feet
--   (EXE 0x80077C88).
local U = 0.25
-- `frame` = the animation frame (0-based, 1 per 30 Hz tick) of the vanilla sequence whose event places the sphere:
-- club:5 = model sequence club_swing_1, net:0 = net_swing_start. core/swing.lua tests each sphere on that tick only.
M.CLUB_SPHERES = {
  {frame = 4, fwd = 32 * U, up = 296 * U, r = 144 * U},   -- GAME DATA: club:5 frame 4 (8, 74, 36 u)
  {frame = 5, fwd = 200 * U, up = 280 * U, r = 144 * U},  -- GAME DATA: club:5 frame 5 (50, 70, 36 u)
}
-- club:5 frame 6, event type 6 (attack 0x24), decoded by helper/flinch (research/NOTES.md "Club spin flinch and the
-- type-6 event"): body 1 at (A + 7B) / 8 near the blade base, radius 144 + 32; body 2 at (5A + 3B) / 8, radius 144.
-- Placed with the hand bone in the club:5 frame-6 pose (disc entry 8, blade 1456): 232 and 321 PSX straight ahead,
-- both 87 up (wt/flinch-scratch/f6.py). Blade 1456 in club:5 = the measured swing blade (core/swing.lua BLADE; its
-- ramp inside club:5 is GUESS).
M.CLUB_F6 = {
  {frame = 6, fwd = 232 * U, up = 87 * U, r = 176 * U},   -- body 1 (58, 21.75, 44 u)
  {frame = 6, fwd = 321 * U, up = 87 * U, r = 144 * U},   -- body 2 (80.25, 21.75, 36 u)
}
M.NET_SPHERE = {frame = 9, fwd = 256 * U, up = 128 * U, r = 144 * U, flat = true}  -- GAME DATA: net:0 frame 9
                                                                                   -- (64, 32, 36 u)
-- Club spin (club:10 / club:11 = club_spin_cw / _ccw; the spin ends club:12/13 too). GAME DATA (entry 8 +0x291BC):
-- one event per spin anim, frame 0, type 6, radius byte 18 (144 PSX), attack type u16 0x14 (record bytes 12-13).
-- Type 6 DECODED (helper/flinch, EXE 0x8007C468 called from 0x8006493C): it ignores the event's offset bytes and puts
-- two kind-6 bodies (flat body test, like the type-2 spheres: helper/hitshape) on the club itself, between the blade's base B
-- (0x800F515C) and its tip A (0x800F5154): body 1 at (A + 7B) / 8, radius 144 + 32; body 2 at (5A + 3B) / 8,
-- radius 144. RAM captures (research/captures, hit matrix 0x800F5124): B = the blade origin, hand frame (16, 74, -8),
-- A = B + 208 along the blade axis x blade scale (0x800 + 0x800F5148) / 4096. Placed with Spike's hand bone
-- (spike_b14) in the spin poses (disc anims club:10/11/12/13 frame 0, blade 1456 = core/swing.lua BLADE, GUESS for the
-- spin) the bodies sit, from Spike's feet: body 1 153-177 PSX out, 112-132 up; body 2 236-249 out, 106-144 up
-- (wt/flinch-scratch/f6.py, not in git). Kept as their means. Attack type 0x14 = a flinch, not a stun (EXE
-- 0x800420C4: type & 0xF0 = 0x10 -> monkey anim 0x40 = range 43; core/monkey_brain.lua).
-- GUESS (two): the event is live on every spin tick (club:10/11 are one-frame loops), and Spike turns 30 deg per
-- tick, so each body is modelled swept all round him (a ring). The game tests it only at the current facing, so a
-- monkey behind Spike is reached within one turn (12 ticks), not at once.
M.SPIN_RINGS = {
  {fwd = 166 * U, up = 123 * U, r = 176 * U, ring = true},  -- body 1 (41.5 out, 30.75 up, r 44 u)
  {fwd = 244 * U, up = 125 * U, r = 144 * U, ring = true},  -- body 2 (61 out, 31.25 up, r 36 u)
}
-- Attack type per hit volume (GAME DATA, event bytes 12-13): club:5 0x24 (stun), spin 0x14 (flinch). The net's
-- type-3 event has none (it catches).
-- Crawl swing (main anim 52, helper/react; GAME DATA club list record 34 07 02 00 | 00 f0 e0 12 | .. | 24 00 02 02:
-- frame 7, type 2, offset (0, -16, -32) x8 = 128 up, 256 ahead, radius 18 x8 = 144, attack 0x24; net list: frame 7,
-- type 3, the same offsets = the net:0 sphere).
M.CRAWL_CLUB = {frame = 7, fwd = 256 * U, up = 128 * U, r = 144 * U}
M.CRAWL_NET = {frame = 7, fwd = 256 * U, up = 128 * U, r = 144 * U, flat = true}
-- Ground pound (helper/poundnet; EXE + RAM captures research/captures/gadget_net_ram.bin / gadget_club_ram.bin, the
-- event lists of every gadget set, pointer table 0x800F4DE0 + 16 k + 0xC; docs/moves_study.md "Ground pound"):
--   net set (k 2, list 0x8012D14C), record 0x8012D15C: 17 00 03 00 | 00 F0 00 19 = anim 23 (pound_fall) frame 0,
--     type 3 (8-byte record, EXE 0x800646C4): body kind 8 (the net's catch) at Spike's feet + R x (0, -16, 0) x 8 =
--     128 PSX UP, radius 0x19 x 8 = 200 PSX; gates: mode 0x800F44A2 != 0xB and HP (+0xE8) > 0.
--   club set (k 1, list 0x8012C1BC), record 0x8012C2C8: anim 23 frame 0, type 2 (16-byte record, EXE 0x8006456C):
--     body kind 6 at the feet (offset 0, 0, 0), radius 200 PSX, attack u16 0x0734 (& 0xF0 = 0x30: the LONG stun,
--     EXE 0x800420C4), code 0x0202.
--   The same type-2 record (attack 0x0734, r 200) is in EVERY other gadget set too (k = held byte + 1): k 3 (radar,
--     0x8012D178), 4 (slingback, 0x8012EC58), 5 (hoop, 0x8012FCB0), 6 (punch, 0x80131230), 7 (flyer, 0x80132670),
--     8 (RC car, 0x8013268C), 9 (the unlisted toy hammer, 0x80133AC0). Held byte 9 (put away) skips the gadget list;
--     the main list (0x8012A9D0) has no anim-23 event, so no gadget = no body. No set has an event on anims 21 / 22 /
--     69 (only 24 pound_hurt frame 1 type 4 arg 1, not a hit). The Water Net is not a held gadget (no pound in water).
--   When: anim 23 is a 1-frame loop; the transition pass (0x80062BF8) runs before the event pass (0x80063508) and
--     SetAnim (0x80064208) zeroes +0x8A, so frame 0 matches on EVERY tick of the fall, from the tick 22 -> 23 to the
--     last airborne tick (the landing tick is already anim 69: no body). One body per tick; it lives that tick.
--   GUESS: Spike's rotation 0x800F4730 is taken as yaw only during the fall (the net body straight above the feet).
M.POUND_CLUB = {fwd = 0, up = 0, r = 200 * U}            -- 50 u at the feet
M.POUND_NET = {fwd = 0, up = 128 * U, r = 200 * U}       -- 50 u, 32 u above the feet
M.REACH_POUND = 200 * U + 64 * U                          -- 66 u (+ the broad phase's 32)
M.ATTACK = {club_f4 = 0x24, club_f5 = 0x24, club_f6 = 0x24, spin = 0x14, crawl_club = 0x24, pound_club = 0x0734}
-- Hit volumes by key (core/swing.lua M.HIT names them; input_sv.lua passes the key to Catch.HitTest).
M.VOL = {
  club_f4 = {M.CLUB_SPHERES[1]}, club_f5 = {M.CLUB_SPHERES[2]}, club_f6 = M.CLUB_F6, net_f9 = {M.NET_SPHERE},
  spin = M.SPIN_RINGS, crawl_club = {M.CRAWL_CLUB}, crawl_net = {M.CRAWL_NET},
  pound_club = {M.POUND_CLUB}, pound_net = {M.POUND_NET},
}

-- The pound body for the held gadget (input_sv.lua kind: club / net / sling / radar / hoop / flyer / rccar / punch;
-- nil = no gadget). Returns the hit test kind and the volume key, or nil (no gadget: the main set has no event).
function M.pound_volume(gadget)
  if not gadget then return nil end
  if gadget == "net" then return "net", "pound_net" end
  return "club", "pound_club"
end
-- Is this movement core state the pound's fall (main anim 23)?
function M.pound_live(anim) return anim == "pound_fall" end
-- Old attack-button path (weapons -> Catch.StartSwing, one test per swing): every sphere of the gadget at once.
local DEFAULT_VOL = {club = M.CLUB_SPHERES, net = {M.NET_SPHERE}}
M.MONKEY_RADIUS = 64 * U     -- RAM monkey +0x44 = 64 PSX -> 16 u
M.MONKEY_HALF_H = 256 * U / 2 -- RAM monkey +0x46 = 256 PSX -> body 64 u tall, centre 32 u above the feet
-- Broad-phase radii (the farthest a target centre can be from Spike's origin and still be hit) for FindInSphere.
M.REACH_CLUB = 200 * U + 144 * U + 64 * U  -- 102 u (club, horizontal)
M.REACH_NET = 256 * U + 144 * U + 64 * U   -- 116 u (net, horizontal)
M.REACH_SPIN = 244 * U + 144 * U + 64 * U  -- 113 u (spin body 2; body 1 reaches 101.5)
M.REACH_CLUB_F6 = 321 * U + 144 * U + 64 * U  -- 132.25 u (club:5 frame 6 body 2; body 1 reaches 118)
-- Broad-phase radius for a hit volume key (nil = the old one-test path of the gadget).
function M.reach(kind, volKey)
  if volKey == "spin" then return M.REACH_SPIN end
  if volKey == "club_f6" then return M.REACH_CLUB_F6 end
  if volKey == "crawl_club" or volKey == "crawl_net" then return M.REACH_NET end   -- 256 ahead + 144 + 64 = 116 u
  if volKey == "pound_club" or volKey == "pound_net" then return M.REACH_POUND end
  return kind == "club" and M.REACH_CLUB or M.REACH_NET
end

local FPS = 30
-- Old attack-button path only (non-Spike players, spike_gesture 0; Spike with the gesture engine uses core/swing.lua,
-- which tests each sphere on its own frame). Hit frame = frames into the swing chain when the game tests the volume:
-- club:5 (club_swing_1) frame 4 (first sphere; frame 5 second), net:0 (net_swing_start) frame 9. GAME DATA (event
-- lists above). Here both spheres of the club are tested at frame 4 (Spike barely moves in one tick).
M.CLUB_HIT_FRAME = 4
M.NET_HIT_FRAME = 9
M.CLUB_CHAIN_FRAMES = 35
M.NET_CHAIN_FRAMES = 48

local HIT = {club = M.CLUB_HIT_FRAME, net = M.NET_HIT_FRAME}
local LEN = {club = M.CLUB_CHAIN_FRAMES, net = M.NET_CHAIN_FRAMES}

-- Has the hit frame been reached after `elapsed` seconds? Integer-frame compare with epsilon.
function M.hit_due(kind, elapsed)
  local f = HIT[kind]
  if not f then return false end
  return math.floor(elapsed * FPS + 1e-6) >= f
end

function M.hit_time(kind) return HIT[kind] and HIT[kind] / FPS or nil end
function M.chain_length(kind) return LEN[kind] and LEN[kind] / FPS or nil end

-- Is the swing still valid when its hit timer fires? Plain booleans from the caller.
function M.swing_valid(s)
  return s.valid == true and s.alive == true and s.sameWeapon == true
    and s.sameStart == true and s.frozen ~= true
end

-- target = {isPlayer, isMonkey, caught, spawnProtectedUntil, alive, stunned, stunImmuneUntil}
-- kind = "club" or "net" (optional). The club never hits a stunned or stun-immune player (no chain-freeze);
-- the net still catches a stunned player ("stun then net").
function M.can_affect(t, now, pvp, kind)
  if t.alive == false then return false end
  if t.isMonkey then return not t.caught end
  if t.isPlayer then
    if not pvp then return false end
    if t.spawnProtectedUntil and now < t.spawnProtectedUntil then return false end
    if kind == "club" then
      if t.stunned then return false end
      if t.stunImmuneUntil and now < t.stunImmuneUntil then return false end
    end
    return true
  end
  return false
end

-- Pure reach test (no GMod globals).
-- sw = {x, y, eyeZ, feetZ, fx, fy}: swinger origin x/y, eye and feet heights, aim direction on the ground plane
--      (any length; the caller passes the eye YAW forward so looking up/down does not change it).
-- tg = {mins = {x, y, z}, maxs = {x, y, z}, radius?, centerZ?, halfH?}: target's world-space AABB; radius / centre
--      height / half-height default to the AABB's (half the narrower width, middle, half the height). The caller
--      passes the vanilla monkey body for monkeys.
-- Returns hit (bool), horizontal distance from the swinger's origin to the target's centre.
local function body(tg)
  local mn, mx = tg.mins, tg.maxs
  return (mn.x + mx.x) / 2, (mn.y + mx.y) / 2, tg.centerZ or (mn.z + mx.z) / 2,
         tg.radius or math.min(mx.x - mn.x, mx.y - mn.y) / 2, tg.halfH or (mx.z - mn.z) / 2
end

-- ------------------------------------------------------------------ the vanilla body test (helper/hitshape)
-- An attack body against a body (EXE 0x80078088 for attack kinds 6 / 7 / 8 / 12-15 against bodies of kinds 1-5,
-- 0x80078338..0x80078408; 0x80077EE8 for the explosive's blast, kind 17, against kinds 3-5: the same test): FLAT, a
-- cylinder: horizontal distance (0x80046618 with dy = 0) < r_attack + r_body, and the vertical gap from the body's
-- centre < r_attack + h_body / 2. The centre is position - h / 2 (0x80077C28: half the height above the feet). Its
-- 3-D branch (0x800782EC) tests the TARGET's kind for 6 / 7 / 12 / 13, which the loop (bodies 1-5 only) never passes:
-- dead code (earlier studies read it as the club's / shots' test). att = {x, y, z, r} (centre, radius), tg = {x, y,
-- z (centre), r, halfH}; GMod units.
function M.flat_hit(att, tg)
  local dx, dy = att.x - tg.x, att.y - tg.y
  return math.sqrt(dx * dx + dy * dy) < att.r + tg.r and math.abs(att.z - tg.z) < att.r + (tg.halfH or tg.r)
end

-- Spike's body (kind 1; RAM body pool entry 0: r 64, h 256, at his feet). posture = his movement class (core/
-- movement.lua CLASS, = Spike +0x70 >> 4): 6 (ledge hang / climb, +0x70 & 0xF0 = 0x60) -> the centre is h / 2 BELOW
-- the position (0x80077CD4); 8 (crouch / crawl, 0x80) -> the vertical half extent is h / 3 / 2 (0x80078344..
-- 0x8007838C, 0x80078088 only), the centre stays. Returns {x, y, z (centre), r, halfH} (GMod units).
M.SPIKE_R, M.SPIKE_HALF_H = 64 * U, 256 * U / 2
function M.spike_body(feet, posture)
  local z, hh = feet.z + M.SPIKE_HALF_H, M.SPIKE_HALF_H
  if posture == 6 then z = feet.z - M.SPIKE_HALF_H end
  if posture == 8 then hh = 256 * U / 3 / 2 end
  return {x = feet.x, y = feet.y, z = z, r = M.SPIKE_R, halfH = hh}
end

-- A monkey's body (kind 3; monkey +0x44 / +0x46 = 64 / 256): centre 128 PSX above its feet.
function M.monkey_body(feet)
  return {x = feet.x, y = feet.y, z = feet.z + M.MONKEY_HALF_H, r = M.MONKEY_RADIUS, halfH = M.MONKEY_HALF_H}
end

-- CHOICE (GMod-only targets: NPCs, props, other models' players): the same cylinder from the world AABB: centre,
-- half the narrower width, half the height.
function M.aabb_body(mn, mx)
  return {x = (mn.x + mx.x) / 2, y = (mn.y + mx.y) / 2, z = (mn.z + mx.z) / 2,
          r = math.min(mx.x - mn.x, mx.y - mn.y) / 2, halfH = (mx.z - mn.z) / 2}
end

function M.sphere_at(sw, s)
  if s.fwd == 0 then return sw.x, sw.y, sw.feetZ + s.up end   -- helper/poundnet: centred on Spike, no facing needed
  local fl = math.sqrt(sw.fx * sw.fx + sw.fy * sw.fy)
  if fl < 1e-6 then return nil end
  local fx, fy = sw.fx / fl, sw.fy / fl
  return sw.x + fx * s.fwd, sw.y + fy * s.fwd, sw.feetZ + s.up
end

-- vol: optional list of volumes (M.VOL[key]); nil = every sphere of the gadget (old path). Every volume uses the
-- vanilla flat body test (M.flat_hit); a `ring` (spin) is the body swept round Spike, tested at the point of its circle
-- nearest the target. (`flat` on the net's volumes is kept as a marker: all volumes are flat now, helper/hitshape.)
local function hits(sw, s, cx, cy, cz, r, hh)
  if s.ring then
    local h = math.sqrt((cx - sw.x) ^ 2 + (cy - sw.y) ^ 2) - s.fwd
    return math.abs(h) < s.r + r and math.abs(sw.feetZ + s.up - cz) < s.r + hh
  end
  local px, py, pz = M.sphere_at(sw, s)
  if not px then return false end
  return M.flat_hit({x = px, y = py, z = pz, r = s.r}, {x = cx, y = cy, z = cz, r = r, halfH = hh})
end

function M.in_reach(sw, tg, kind, vol)
  if kind ~= "club" and kind ~= "net" then return false, math.huge end
  local cx, cy, cz, r, hh = body(tg)
  local dist = math.sqrt((cx - sw.x) ^ 2 + (cy - sw.y) ^ 2)
  for _, s in ipairs(vol or DEFAULT_VOL[kind]) do
    if hits(sw, s, cx, cy, cz, r, hh) then return true, dist end
  end
  return false, dist
end

-- What a club hit does, by the volume's attack type (EXE 0x800420C4, monkey side): type & 0xF0 = 0x10 -> "flinch"
-- (monkey anim 0x40), 0x20 -> "stun" (anim 5), 0x30 -> "long_stun" (anim 0x41: the ground pound's 0x0734,
-- helper/poundnet). The old attack-button path (no volume key) is the club:5 swing: "stun".
function M.club_effect(volKey)
  local a = volKey and M.ATTACK[volKey] or 0x24
  local c = math.floor(a / 16) % 16
  if c == 1 then return "flinch" elseif c == 3 then return "long_stun" end
  return "stun"
end

function M.on_club(t, volKey)
  if t.isMonkey or t.isPlayer then return M.club_effect(volKey) end
  return nil
end

function M.on_net(t)
  if t.isMonkey or t.isPlayer then return "catch" end
  return nil
end

-- ============================================================================ Slingback Shooter (vanilla)
-- docs/slingback.md, research/NOTES.md "Slingback Shooter (vanilla)". EXE = the Fossil Field RAM capture's main EXE
-- (build/archive/controlsstudy-scratch/all.asm). GMod = PSX x 0.25 (U), 1 tick = 1/30 s. Pure: the entity
-- (entities/spike_slingback_shot.lua) does the traces and applies the effects.
-- Fire 0x8007AA98 (anim action 8 on the 131 -> 132 / 134 -> 135 rows): ammo type 0x800F51C0 picks the shot kind,
-- the direction comes from the auto-aim 0x8007CDFC, the spawner 0x80085630 / 0x80085254 makes the pellet(s), the
-- generic projectile 0x80084C94 flies them and the pellet tick 0x800856FC handles the ends (ricochet, blast).
M.SLING = {
  SPEED = 4096 / 20 * U,  -- EXE 0x80085380: unit vector (4096) * 0x66666667 >> 35 = /20 -> 204.8 PSX/tick = 51.2 u
                          -- (MEASURED 2026-12-10: velocity (-15, -7, 204))
  LIFE = 30,              -- EXE 0x80084BB8(obj, 0x1E): 30 ticks; dies when it reaches 0 BEFORE moving, so it moves 29
                          -- times = 5939 PSX (MEASURED ~29 ticks / ~5900 units, gadgets study)
  LIFE_HOMING = 90,       -- EXE 0x8008555C: kind 3 with a locked target lives 0x5A ticks
  HOMING_RISE = 60 * U,   -- EXE 0x80085554: kind 3 with a target starts with vy = -0x3C (60 PSX/tick up)
  UP = 82 * U,            -- MEASURED 2026-12-10 (research copy, slot 8): spawn 82 PSX above Spike's feet, on his axis
                          -- (the spawner copies Spike +0x1C, a model point; gadgets study measured 81)
  RADIUS = 64 * U,        -- EXE 0x80084B24: projectile body radius +0x30 = 0x40, copied to the hit body +0x20
  MAX = 4,                -- EXE 0x80085268 / 0x80085738: 4 pellet records (0x800BF300, 0x1C each)
  AIM_CHORD = 400 / 4096, -- EXE 0x8007CDFC(.., 400): |unit(to target) - facing| < 400/4096 (vertical part halved):
                          -- a cone of about 5.6 deg; nearest target wins (targets = list 0x800F51F0: the monkeys'
                          -- +0x1C points, MEASURED in the list at slot 8)
  SPREAD = 0xAA / 4096 * 360,  -- EXE 0x800B2960 {0, -0xAA, +0xAA} (rotation 0x80030890): kind 3 fires 3 pellets,
                               -- 0 and +-14.9 deg (yaw: GUESS which axis; a spread in yaw is what the code allows)
  HOMING_DAMP = 925 / 1024,    -- EXE 0x80085AA4: v = (v * 925) >> 10 per tick
  HOMING_ACC = 16 * U,         -- EXE 0x80085B78: + unit(target - pellet) >> 8 = at most 16 PSX per axis per tick
  HOMING_MAX = 96 * U,         -- EXE 0x80085BD4: each axis clamped to +-0x60
  HOMING_AIM_UP = 64 * U,      -- EXE 0x80085B50: aims 0x40 PSX above the target point
  BLAST_GROW = 48 * U,         -- EXE 0x80085CD4: explosion body radius 48 * t PSX ...
  BLAST_TICKS = 10,            -- EXE 0x80085C80: ... for t = 1..9, then gone
  RICO_BACK = 1 / 8,           -- EXE 0x800858B0: a pellet that hits something flies back at -v/8 ...
  RICO_UP = 64 * U,            -- EXE 0x800858F8: ... and up by (rand >> 8) & 63 PSX/tick
  RICO_GRAV = 12 * U,          -- EXE 0x800859A4: +12 PSX/tick each tick
  RICO_FLOOR = 32 * U,         -- EXE 0x800859B4: bounces at 32 PSX above the ground ...
  RICO_STOP = 19 * U,          -- EXE 0x80085A34: ... halves vx/vz, vy = -vy/3; gone if it then rises slower than 19
  RICO_TICKS = 60,             -- EXE 0x80085A58: gone after 60 ticks
  LOCK_MAX = 3,                -- EXE 0x8007A48C: 3 lock slots (0x800F5090, 8 bytes each)
  LOCK_MARK = 8,               -- EXE 0x8007A4EC: a new lock's marker counter starts at 8 (counts down)
}
-- Shot kinds (fire 0x8007AA98): ammo type 0 -> kind 1 (normal, unlimited); type 1 -> kind 2 while counter
-- 0x800F51C1 > 0 (each shot takes one); type 2 -> kind 3 while 0x800F51C2 > 0. An empty counter fires kind 1.
-- attack = the projectile's +0x2A, copied to its hit body +0x24 (EXE 0x800850F8); the monkey takes attack & 0xF0
-- (EXE 0x80041280): 0x20 stun, 0x30 long stun, anything else the flinch (anim 0x40). A pellet's body is kind 7,
-- resolved by the same flat body test as the club's kind 6 (M.flat_hit, helper/hitshape) and reported with the club's
-- class 0xB (fp = 0xB0000000 at 0x80078104, written at 0x800784C4), so the monkey runs the club hit path. NOT measured live (the research copy had to
-- be closed before a monkey was hit: GUESS until seen).
-- hit / wall = sounds on an object / on a wall (projectile +0x26 / +0x27, EXE 0x80084C78 args, played 3-D by
-- 0x80084C04). model = rigid item of entry 8 block 0x8E18 (table 0x800B296C by pellet state).
M.SLING_KIND = {
  [1] = {name = "normal", attack = 0xD02, hit = 95, wall = 34, model = 0},                     -- EXE 0x80085480
  [2] = {name = "explosive", attack = 0xE36, hit = 121, wall = 121, model = 11, blast = true},  -- EXE 0x800854F8
  [3] = {name = "homing", attack = 0xF24, hit = 79, wall = 79, model = 1},                     -- EXE 0x80085520
}
-- vanilla sound id -> sound name (builder/soundexport.py rows)
M.SLING_SOUNDS = {[95] = "sling_hit", [34] = "sling_wall", [121] = "sling_explosive_hit", [79] = "sling_homing_hit",
                  [24] = "sling_lock", [3] = "sling_ammo", [31] = "sling_pull", [32] = "sling_release"}
M.SLING_BLAST_ATTACK = 0xE36   -- EXE 0x80085CEC
M.SLING_LOCK_SOUND = 24        -- EXE 0x8007A4E4
M.SLING_AMMO_SOUND = 3         -- EXE 0x8007AD9C: R3 (0x8009ADA8) cycles the ammo type
M.SLING_WATER_SOUND = 114      -- EXE 0x80084F50: a projectile entering water (halves its speed; not wired)

-- Attack word -> what a monkey does (EXE 0x800420C4 switch on attack & 0xF0).
function M.attack_effect(a)
  local c = math.floor(a / 16) % 16
  if c == 2 then return "stun" elseif c == 3 then return "long_stun" end
  return "flinch"
end

-- The shot kind the fire picks; takes one from the counter it uses. ammo = {type = 0|1|2, [1] = n, [2] = n}.
function M.sling_fire_kind(ammo)
  local t = ammo and ammo.type or 0
  if (t == 1 or t == 2) and (ammo[t] or 0) > 0 then
    ammo[t] = ammo[t] - 1
    return t + 1
  end
  return 1
end

function M.sling_cycle(ammo)
  ammo.type = ((ammo.type or 0) + 1) % 3
  return ammo.type
end

local function unit(v)
  local l = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
  if l < 1e-9 then return {x = 0, y = 0, z = 0}, 0 end
  return {x = v.x / l, y = v.y / l, z = v.z / l}, l
end
M.unit3 = unit

-- Auto-aim (EXE 0x8007CDFC): feet = Spike's feet, f = his facing (unit, horizontal), targets = list of {pos = the
-- target point}. Returns the index of the nearest target inside the cone, or nil. (The game's vertical axis is y;
-- here it is z: the vertical part of the difference counts half.)
function M.sling_autoaim(feet, f, targets)
  local best, bestD = nil, math.huge
  for i, tg in ipairs(targets or {}) do
    local u, l = unit({x = tg.pos.x - feet.x, y = tg.pos.y - feet.y, z = tg.pos.z - feet.z})
    local c = math.sqrt((u.x - f.x) ^ 2 + (u.y - f.y) ^ 2 + ((u.z - (f.z or 0)) / 2) ^ 2)
    if l > 0 and c < M.SLING.AIM_CHORD and l < bestD then best, bestD = i, l end
  end
  return best
end

-- Direction of the shot: toward the auto-aim target (from the feet, EXE 0x8007ABF0) or along the facing.
function M.sling_dir(feet, f, targets)
  local i = M.sling_autoaim(feet, f, targets)
  if i then
    local t = targets[i].pos
    return unit({x = t.x - feet.x, y = t.y - feet.y, z = t.z - feet.z}), i
  end
  return unit({x = f.x, y = f.y, z = f.z or 0}), nil
end

-- Lock-on reference in L2 targeting (EXE 0x8007A350: 0x8004B54C copies the look camera's target, minus Spike's
-- feet, normalised): the camera target is 2048 PSX ahead of the eye along the view, the eye 200 above the feet
-- (core/camera.lua M.LOOK). feet = GMod position, fwd = the view's forward vector (unit).
M.LOOK_EYE_UP, M.LOOK_AHEAD = 200 * U, 2048 * U
function M.sling_look_ref(feet, fwd)
  local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
  local s = fl > 1e-9 and M.LOOK_AHEAD / fl or 0       -- 2048 ahead HORIZONTALLY (target y = pitch)
  return unit({x = fwd.x * s, y = fwd.y * s, z = M.LOOK_EYE_UP + fwd.z * s})
end

-- Yaw-rotate a direction by deg (kind 3 spread).
function M.rot_yaw(d, deg)
  local a = math.rad(deg)
  local c, s = math.cos(a), math.sin(a)
  return {x = d.x * c - d.y * s, y = d.x * s + d.y * c, z = d.z}
end

-- A new pellet. kind 1/2/3, origin = spawn point, dir = unit direction, homing = has a locked target (kind 3).
function M.sling_new(kind, origin, dir, homing)
  local S = M.SLING
  local s = {kind = kind, state = "fly", pos = {x = origin.x, y = origin.y, z = origin.z},
             vel = {x = dir.x * S.SPEED, y = dir.y * S.SPEED, z = dir.z * S.SPEED}, life = S.LIFE, t = 0,
             homing = homing == true}
  if kind == 3 and homing then s.life = S.LIFE_HOMING; s.vel.z = S.HOMING_RISE end
  return s
end

local function clampA(v, m) if v > m then return m elseif v < -m then return -m end return v end

-- How a flying pellet ends (EXE 0x80085794: projectile status 1 = it hit an object or a wall):
-- kind 1 -> ricochet (state 7), kind 2 -> blast (kind 6 at its position, state 6), kind 3 -> gone.
function M.sling_end(s, ev, env)
  local S = M.SLING
  if s.kind == 1 then
    local r = env and env.rand and env.rand() or 0.5
    s.state, s.t = "rico", 0
    s.vel = {x = -s.vel.x * S.RICO_BACK, y = -s.vel.y * S.RICO_BACK, z = math.floor(r * 64) * U}
  elseif s.kind == 2 then
    s.state, s.t, s.radius = "blast", 0, 0
    ev[#ev + 1] = {"explode"}
  else
    s.dead = true
    ev[#ev + 1] = {"gone"}
  end
end

-- One tick of a pellet. env = {
--   trace(from, to) -> nil or true when the move hits the world (walls, floor),
--   hit(pos, radius) -> nil or the target whose body the sphere touches (the entity decides who counts),
--   ground(pos) -> floor z under pos or nil, target = aim point {x, y, z} of the locked target or nil,
--   rand() -> 0..1 }.
-- Returns events: {"timeout"}, {"wall", pos}, {"hit", target}, {"explode"}, {"blast", radius}, {"bounce"}, {"gone"}.
-- s.dead ends it. Order as the EXE: life counts down before the move (0x80084CFC), then the move, then the body.
function M.sling_tick(s, env)
  local S, ev = M.SLING, {}
  env = env or {}
  if s.state == "fly" then
    s.life = s.life - 1
    if s.life <= 0 then s.dead = true; ev[#ev + 1] = {"timeout"}; return ev end
    if s.kind == 3 and s.homing and env.target then
      local d = unit({x = env.target.x - s.pos.x, y = env.target.y - s.pos.y,
                      z = env.target.z + S.HOMING_AIM_UP - s.pos.z})
      for _, k in ipairs({"x", "y", "z"}) do
        s.vel[k] = clampA(s.vel[k] * S.HOMING_DAMP + d[k] * S.HOMING_ACC, S.HOMING_MAX)
      end
    end
    local to = {x = s.pos.x + s.vel.x, y = s.pos.y + s.vel.y, z = s.pos.z + s.vel.z}
    if env.trace and env.trace(s.pos, to) then
      -- EXE 0x80084D8C: stays where it was, then the wall end (sound +0x27)
      ev[#ev + 1] = {"wall", {x = s.pos.x, y = s.pos.y, z = s.pos.z}}
      M.sling_end(s, ev, env)
      return ev
    end
    s.pos = to
    local tg = env.hit and env.hit(s.pos, S.RADIUS)
    if tg then ev[#ev + 1] = {"hit", tg}; M.sling_end(s, ev, env) end
  elseif s.state == "blast" then
    s.t = s.t + 1
    if s.t >= S.BLAST_TICKS then s.dead = true; ev[#ev + 1] = {"gone"}; return ev end
    s.radius = S.BLAST_GROW * s.t
    ev[#ev + 1] = {"blast", s.radius}
  elseif s.state == "rico" then
    s.pos = {x = s.pos.x + s.vel.x, y = s.pos.y + s.vel.y, z = s.pos.z + s.vel.z}
    s.t = s.t + 1
    s.vel.z = s.vel.z - S.RICO_GRAV
    local gz = env.ground and env.ground(s.pos)
    if gz and s.pos.z < gz + S.RICO_FLOOR then
      s.pos.z = gz + S.RICO_FLOOR
      s.vel.x, s.vel.y = s.vel.x / 2, s.vel.y / 2
      s.vel.z = -s.vel.z / 3
      if s.vel.z < S.RICO_STOP then s.dead = true; ev[#ev + 1] = {"gone"}; return ev end
      ev[#ev + 1] = {"bounce"}
    end
    if s.t >= S.RICO_TICKS then s.dead = true; ev[#ev + 1] = {"gone"} end
  end
  return ev
end

-- Lock-on (kind 3, EXE 0x8007A32C each tick of the aim anim 131 while ammo type 2 has shots): the auto-aim target
-- joins the first free slot (marker counter 8, sound 24) unless it is already locked; the locks are dropped whenever
-- Spike is not in 131 (0x8007A304). locks = list of up to 3 keys. Returns true when a new lock was taken.
function M.sling_lock(locks, key)
  if key == nil then return false end
  for i = 1, M.SLING.LOCK_MAX do if locks[i] == key then return false end end
  for i = 1, M.SLING.LOCK_MAX do
    if locks[i] == nil then locks[i] = key; return true end
  end
  return false
end

return M
