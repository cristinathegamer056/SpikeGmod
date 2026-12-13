-- Level hazards and surfaces of the Ape Escape maps with column collision (Stadium Attack; docs/stadium.md "In GMod").
-- Pure (no GMod API): the level data file (builder/levels/export.py level_extras: volumes, surfaces, course) and a
-- point in GMod units (x, y, z = feet). The glue is autorun/spikegmod_levels.lua (server: lava damage, the death
-- floor) and spikegmod/movement.lua / moves2.lua (Spike's lava reaction, the slide rows).
local H = {}

-- Room under / over a surface plane that still counts as standing on it: GMod's ground is found by a hull trace a
-- few units down (moves2.lua Ground: 4 u). CHOICE.
H.SURFACE_TOL = 6
-- Lava: Spike stands on the column floor 32 PSX (8 u) under the lava top (MEASURED: floor -3072, top -3104;
-- docs/stadium.md "Water, lava and the death floor"): feet at or under the top = in the slab. +1 u: CHOICE (float).
H.LAVA_ABOVE = 1
-- Other players (not Spike) on the lava: no vanilla reaction exists; CHOICE: 1 HP worth of GMod damage (20) each
-- LAVA_REPEAT seconds, the bounce period MEASURED for Spike (~2.1 s: 15 ticks of 77 + ~47 in the air).
H.LAVA_REPEAT = 2.1
H.OTHER_DAMAGE = 20

local function inXY(b, p) return p.x >= b.mins.x and p.x <= b.maxs.x and p.y >= b.mins.y and p.y <= b.maxs.y end
H.inXY = inXY

-- Vanilla surface row under the feet at p (0 = plain ground): a slide prism (rows 6 / 7) whose top plane is within
-- SURFACE_TOL of the feet. hw = the hull's half width (GMod units, default 0 = a point): GMod's box hull rests on a
-- slope by its uphill edge, so the feet at its centre sit up to hw * (|bx| + |by|) above the plane (MEASURED s9:
-- Spike's hull, half width 12, on the 1:2 slide: 6.0 u over the plane; vanilla Spike is a point on it).
function H.surfaceRow(data, p, tol, hw)
  tol = tol or H.SURFACE_TOL
  for _, s in ipairs(data and data.surfaces or {}) do
    if inXY(s, p) then
      local top = s.a + s.bx * p.x + s.by * p.y
      local lift = (hw or 0) * (math.abs(s.bx) + math.abs(s.by))
      local d = p.z - top
      if d >= -tol and d <= lift + tol then return s.row end
    end
  end
  return 0
end

-- The lava volume Spike's feet are in (grounded: the lava is a floor, class 4), or nil.
function H.lavaAt(data, p)
  for _, v in ipairs(data and data.volumes or {}) do
    if v.kind == "lava" and inXY(v, p) and p.z <= v.top + H.LAVA_ABOVE then return v end
  end
  return nil
end

-- The death floor volume p is in (class 5: the slab does not hold, anything that falls in dies), or nil.
function H.killAt(data, p)
  for _, v in ipairs(data and data.volumes or {}) do
    if v.kind == "kill" and inXY(v, p) and p.z <= v.maxs.z then return v end
  end
  return nil
end

-- Spike lands on the lava this tick? (grounded, not rising, feet in a lava volume.) The core (M.lavaHit) refuses a
-- second hit while anim 77 plays.
function H.lavaLanding(data, p, grounded, vy)
  if not grounded or (vy or 0) < 0 then return nil end
  return H.lavaAt(data, p)
end

-- Non-Spike players: damage now? st = per-player last hit time table entry (seconds).
function H.otherLavaDue(last, now) return last == nil or now - last >= H.LAVA_REPEAT end

-- A dash zone (course.dash) that p is in (feet, GMod), or nil. Region boxes are the vanilla object boxes (x +- 256,
-- y from the floor up 512, z +- 256 PSX).
function H.dashAt(course, p)
  for i, d in ipairs(course and course.dash or {}) do
    if inXY(d, p) and p.z >= d.mins.z - H.SURFACE_TOL and p.z <= d.maxs.z then return d, i end
  end
  return nil
end

-- The goal box (EXE 0x8013D060: |dx| < half x and |dz| < half z, strict, no height test).
function H.inGoal(course, p)
  local g = course and course.goal
  if not g then return false end
  return math.abs(p.x - g.x) < g.hx and math.abs(p.y - g.y) < g.hy
end

-- Data check (the level data file's hazard part; levels/movers.lua L.validate covers movers and texanims).
function H.validate(data)
  if type(data) ~= "table" then return false end
  for _, v in ipairs(data.volumes or {}) do
    if (v.kind ~= "lava" and v.kind ~= "kill") or type(v.mins) ~= "table" or type(v.maxs) ~= "table" then return false end
    if v.kind == "lava" and type(v.top) ~= "number" then return false end
  end
  for _, s in ipairs(data.surfaces or {}) do
    if type(s.a) ~= "number" or type(s.bx) ~= "number" or type(s.by) ~= "number" or type(s.row) ~= "number" then
      return false
    end
  end
  local c = data.course
  if c ~= nil and (type(c.start) ~= "table" or (c.goal ~= nil and type(c.goal.hx) ~= "number")) then return false end
  return true
end

return H
