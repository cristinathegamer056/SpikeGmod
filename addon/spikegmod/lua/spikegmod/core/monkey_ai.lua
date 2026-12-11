-- Improved monkey AI (helper/monkeyai, user request 2026-12-10, docs/ROADMAP.md). NOT VANILLA: ConVar
-- spike_monkey_ai 1 (default) turns it on, 0 keeps the exact vanilla detection (core/monkey_brain.lua). It only adds
-- inputs to the vanilla brain ("who noticed what, when"): hearing, a longer / shorter sight by bearing with line of
-- sight, monkeys warning each other, and a search of the last known spot before calming down. Vanilla states, anims
-- and reactions stay. Pure logic, no GMod globals (positions are {x, y, z} tables, GMod units). Every number here
-- is a CHOICE (not measured from the game); docs/monkeys_study.md section 12.
local M = {}

-- ------------------------------------------------------------------------------------------------ hearing
-- Noise radius per event kind (u). A monkey inside the radius hears it; a wall between them (one trace) halves the
-- radius. Inside ALERT_FRAC of the (possibly halved) radius, or for a `loud` kind anywhere inside it, the monkey is
-- alerted at once (vanilla alert -> flee); otherwise it turns to look toward the noise (the vanilla directed look,
-- yellow lamp) and then goes to check the spot (search). Walking slowly and crawling are (almost) silent.
M.NOISE = {
  step_walk  = {r = 40},                 -- slow walk: only right next to a monkey
  step_jog   = {r = 250},
  step_run   = {r = 450},
  land       = {r = 250},
  land_hard  = {r = 600},                -- a landing faster than LAND_HARD_SPEED
  swing_club = {r = 300},
  swing_net  = {r = 250},
  punch      = {r = 400},
  sling_shot = {r = 350},
  hoop       = {r = 350},
  flyer      = {r = 400},
  rccar_motor = {r = 300},
  rccar_blast = {r = 1000, loud = true},
  explosion  = {r = 1200, loud = true},
  screech    = {r = 600, loud = true},   -- a monkey warning the others (see "warning")
}
M.WALL_FACTOR = 0.5         -- a blocked noise carries half as far
M.ALERT_FRAC = 0.5          -- heard within half its reach: alerted at once
M.LAND_HARD_SPEED = 600     -- u/s fall speed at landing for land_hard (GMod's fall damage starts at ~526)

-- Radius of a kind (u), or nil for an unknown kind.
function M.noise_radius(kind)
  local n = M.NOISE[kind]
  return n and n.r or nil
end

-- What a monkey at distance d makes of a noise: "alert", "notice" or nil (not heard). blocked = a wall between.
function M.hear(d, kind, blocked)
  local n = M.NOISE[kind]
  if not n or not d then return nil end
  local r = n.r * (blocked and M.WALL_FACTOR or 1)
  if d > r then return nil end
  if n.loud or d <= r * M.ALERT_FRAC then return "alert" end
  return "notice"
end

-- Does the hearing check need a wall trace? Only when the answer depends on it (between half and full reach).
function M.needs_trace(d, kind)
  local r = M.noise_radius(kind)
  return r ~= nil and d > r * M.WALL_FACTOR and d <= r
end

-- The step noise of a Spike from his movement anim (spikegmod/movement.lua names; nil = silent). Crouching,
-- crawling, swimming, standing: nil. anim nil (spike_move 0): from the horizontal speed.
local GAIT = {walk = "step_walk", jog = "step_jog", run = "step_run", hold_jog = "step_jog", hold_run = "step_run",
              hoop_run = "step_run", fly_spin_run = "step_run", fly_spin_walk = "step_walk",
              dash = "step_run"}   -- [helper/race] the dash zone run (anim 6)
M.SPEED_RUN, M.SPEED_JOG, M.SPEED_WALK = 250, 120, 10   -- u/s, for spike_move 0
function M.step_noise(anim, speed, crouching)
  if crouching then return nil end
  if anim then return GAIT[anim] end
  speed = speed or 0
  if speed >= M.SPEED_RUN then return "step_run" end
  if speed >= M.SPEED_JOG then return "step_jog" end
  if speed >= M.SPEED_WALK then return "step_walk" end
  return nil
end

-- The landing noise for a fall speed (u/s, positive down).
function M.land_noise(speed)
  if (speed or 0) >= M.LAND_HARD_SPEED then return "land_hard" end
  return "land"
end

-- Of two heard noises keep the stronger ("alert" over "notice", then the nearer).
function M.stronger(a, b)
  if not a then return b end
  if not b then return a end
  if a.level ~= b.level then return a.level == "alert" and a or b end
  return (a.dist or 0) <= (b.dist or 0) and a or b
end

-- ------------------------------------------------------------------------------------------------ sight
-- On top of the vanilla test (notice distance by Spike's noise class, cone by state, MonkeyBrain.detects): any calm
-- state also sees Spike within base * FRONT_MULT inside +-FRONT_HALF deg of its facing, base * SIDE_MULT up to
-- SIDE_HALF, and BACK_RANGE behind, as long as the line of sight is clear (walls and solid props; the entity traces
-- it staggered, every LOS_EVERY s). base = MonkeyBrain.notice_range for his noise class.
M.FRONT_HALF, M.FRONT_MULT = 60, 1.5
M.SIDE_HALF, M.SIDE_MULT = 120, 1.0
M.BACK_RANGE = 100
M.LOS_FREE = 62.5           -- as vanilla (250 PSX): this close no line of sight is needed
M.LOS_EVERY = 0.3           -- s between one monkey's line-of-sight traces

-- Sight range (u) for a bearing a (deg, [0, 360), 0 = straight ahead, MonkeyBrain.bearing).
function M.sight_range(base, a)
  if a == nil then return base * M.FRONT_MULT end
  local off = a > 180 and 360 - a or a
  if off <= M.FRONT_HALF then return base * M.FRONT_MULT end
  if off <= M.SIDE_HALF then return base * M.SIDE_MULT end
  return math.min(M.BACK_RANGE, base)
end

function M.sees(d, a, base, los)
  if not d or not base then return false end
  if d >= M.sight_range(base, a) then return false end
  if los == false and d >= M.LOS_FREE then return false end
  return true
end

-- ------------------------------------------------------------------------------------------------ warning
-- An alerted monkey screeches once per alert (the vanilla alert voice) WARN_DELAY s after it is alerted; monkeys
-- that hear it (noise "screech": loud, so alerted inside its reach, half through a wall) are alerted too. A monkey
-- alerted by a screech does not screech itself (no chain storms).
M.WARN_DELAY = 0.4

-- Call every brain step with the brain's alerted flag. Returns true on the step the screech should go out.
-- w = the monkey's warning record (a table it keeps).
function M.warn_step(w, alerted, now, byScreech)
  if not alerted then w.since, w.done, w.quiet = nil, nil, nil; return false end
  if w.done then return false end
  if not w.since then w.since = now; w.quiet = byScreech and true or false end
  if w.quiet then w.done = true; return false end
  if now - w.since >= M.WARN_DELAY then w.done = true; return true end
  return false
end

-- ------------------------------------------------------------------------------------------------ search
-- Instead of calming straight down (vanilla: two missed calm checks), and after a noise it only noticed, the monkey
-- walks to the last spot it saw or heard Spike at (calm walk speed, navmesh path when there is one), looks around
-- with the vanilla look anims (left, right, back), then goes back to the vanilla calm cycle.
M.SEARCH_GO_MAX = 10        -- s: gives up walking there after this
M.SEARCH_ARRIVE = 40        -- u: close enough
M.SEARCH_LOOKS = {"look_left", "look_right", "look_back"}

function M.copy_pos(p) return p and {x = p.x, y = p.y, z = p.z} or nil end

return M
