-- helper/moves2: GMod glue for Spike's slopes, wall bump, pushing, ledge hang and bars (shared, run from the Move hook
-- in spikegmod/movement.lua). The vanilla rules are in core/movement.lua ("helper/moves2" block); this file maps
-- vanilla's terrain / object tests onto GMod traces. docs/moves2.md has the evidence and every CHOICE.
-- GMod units: 1 PSX = 0.25 u.
local Core = SpikeGmod.MoveCore
local M = {}

local PSX = 0.25
M.WALKABLE_Z = 0.7                   -- GMod: the engine stands on normals with z >= 0.7 (gamemovement.cpp)
M.STEEP_Z = 512 / math.sqrt(512 * 512 + 4096 * 4096)   -- vanilla row 0 limit A (gradient 4096 / 512): z < 0.124
M.VERTICAL_Z = 0.01                  -- CHOICE: below this a face is a wall (cond 21), above it a steep face (bump)
M.WALL_REACH = 2                     -- CHOICE: u in front of the hull that count as touching (vanilla: contact)
M.BUMP_MIN = Core.TRIP_STOP          -- CHOICE: only a move of more than 4 PSX/tick into the face bumps (cond 32 speed)
M.LEDGE_REACH = 6                    -- CHOICE: u in front of the hull searched for a ledge wall
M.LEDGE_RAISE = Core.LEDGE_RAISE * PSX        -- EXE: feet 256 PSX = 64 u below the ledge top when grabbed
M.LEDGE_WINDOW = 64 * PSX                     -- CHOICE: +- 64 PSX (16 u) around it (the bar test's height window)
M.LEDGE_BACK = 63 * PSX                       -- GAME DATA: anim 14 root 63 PSX behind the origin (body at the wall)
M.BAR_HANG = Core.BAR_HANG * PSX              -- EXE: origin 64 u below the bar line
M.BAR_REACH = Core.BAR_REACH * PSX             -- EXE: 16 u from the bar line, +- 16 u in height (reference GUESS)

local cvPushMass = CreateConVar("spike_push_mass", "250", {FCVAR_ARCHIVE, FCVAR_REPLICATED},
  "Heaviest physics prop (kg) Spike pushes like a vanilla block; heavier or frozen props are walls he strains against.")
local cvLedge = CreateConVar("spike_ledge_grab", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
  "1 = Spike grabs ledges when he falls against them (CHOICE: vanilla only hangs at the top of climbable vines). 0 = off.")
M.cvPushMass, M.cvLedge = cvPushMass, cvLedge

local function trHull(ply, a, b)
  local mins, maxs = ply:GetHull()
  return util.TraceHull({start = a, endpos = b, mins = mins, maxs = maxs, mask = MASK_PLAYERSOLID, filter = ply})
end
local function trLine(ply, a, b)
  if not util.TraceLine then return {Hit = false, Fraction = 1, HitPos = b} end
  return util.TraceLine({start = a, endpos = b, mask = MASK_PLAYERSOLID, filter = ply})
end
local function faceVec(yaw) local r = math.rad(yaw) return Vector(math.cos(r), math.sin(r), 0) end
M.faceVec = faceVec

-- Physics prop Spike can push (CHOICE): an unfrozen VPhysics entity, not a player / NPC, mass <= spike_push_mass.
function M.Pushable(ent)
  if not IsValid(ent) or (ent.IsWorld and ent:IsWorld()) then return false end
  if ent:IsPlayer() or (ent.IsNPC and ent:IsNPC()) or (ent.IsNextBot and ent:IsNextBot()) then return false end
  if ent.SpikePushBlock then return true end
  if ent:GetMoveType() ~= MOVETYPE_VPHYSICS then return false end
  local phys = ent:GetPhysicsObject()
  if not IsValid(phys) or not phys:IsMotionEnabled() then return false end
  return phys:GetMass() <= cvPushMass:GetFloat()
end

-- Ground gradient under Spike (vanilla +0x104 / +0x106 from the ground probe). Row = the vanilla surface row where an
-- Ape Escape map says so (spikegmod/levels/hazards.lua: Stadium Attack's slides, rows 6 / 7, from the columns'
-- surface words, GAME DATA), else 0 (CHOICE: GMod's own surfaces have no rows).
function M.Ground(ply, pos)
  local tr = trHull(ply, pos + Vector(0, 0, 1), pos - Vector(0, 0, 4))
  if not tr.Hit or not tr.HitNormal then return nil end
  local n = tr.HitNormal
  local gx, gz = Core.gradient(n.x, n.y, n.z)
  local HZ, data = SpikeGmod.Hazards, SpikeGmod.LevelData
  local row = HZ and data and HZ.surfaceRow(data, {x = pos.x, y = pos.y, z = pos.z}, nil, ply:OBBMaxs().x) or 0
  return {gx = gx, gz = gz, row = row}
end

-- What the hull touches in front (facing): a wall for cond 21 (and whether it is a pushable block), or a steep face
-- for the wall bump (EXE 0x800668A0; GMod: CHOICE mapping, see docs/moves2.md).
function M.Front(ply, pos, s)
  local f = faceVec(s.face)
  local tr = trHull(ply, pos + Vector(0, 0, 1), pos + Vector(0, 0, 1) + f * M.WALL_REACH)
  if not tr.Hit or tr.StartSolid or not tr.HitNormal then return nil, nil end
  local n = tr.HitNormal
  if n.z >= M.WALKABLE_Z then return nil, nil end
  local h = math.sqrt(n.x * n.x + n.y * n.y)
  if h <= 0 then return nil, nil end
  local nx, ny = n.x / h, n.y / h
  if math.abs(n.z) < M.VERTICAL_Z then
    return {nx = nx, ny = ny, pushable = M.Pushable(tr.Entity), ent = tr.Entity}, nil
  end
  if n.z > 0 and n.z < M.STEEP_Z then
    local into = -(s.vx * nx + s.vz * ny) / 4096          -- PSX/tick into the face
    if into > M.BUMP_MIN then return nil, {ux = -nx, uz = -ny} end
  end
  return nil, nil
end

-- Fill the core's inputs for this command (ground, wall, bump, ground behind a hanging Spike).
function M.Inputs(ply, mv, s, inp, grounded)
  local pos = mv:GetOrigin()
  if grounded then
    inp.ground = M.Ground(ply, pos)
    if s.anim == "jog" or s.anim == "run" or Core.PUSH[s.anim] or s.anim == "walk" then
      inp.wall, inp.bump = M.Front(ply, pos, s)
    end
  end
  if s.anim == "ledge_hang" then
    -- cond 61: ground 128 PSX behind (pos - facing >> 5) less than 256 PSX below the origin
    local p = pos - faceVec(s.face) * (Core.LEDGE_BEHIND * PSX)
    local tr = trLine(ply, p + Vector(0, 0, 1), p - Vector(0, 0, Core.LEDGE_RAISE * PSX))
    inp.groundBehind = tr.Hit and true or false
  end
end

-- Ledge grab (CHOICE trigger, vanilla geometry): falling (vy >= 0) in a jump / fall state, a wall within 30 deg of
-- the facing (cond 21's angle) whose top is 64 u +- 16 u above the feet, room for the hull on top. The origin goes
-- onto the ledge top, 63 PSX (15.75 u) in from the edge (anim 14 draws the body hanging at the wall).
local GRAB = {fall = true, jump = true, djump = true, jump_start = false}
function M.LedgeGrab(ply, mv, s)
  if not cvLedge:GetBool() or not GRAB[s.anim] or s.vy < 0 then return false end
  local pos = mv:GetOrigin()
  local f = faceVec(s.face)
  local mins, maxs = ply:GetHull()
  local tr = trHull(ply, pos, pos + f * M.LEDGE_REACH)
  if not tr.Hit or tr.StartSolid or not tr.HitNormal or tr.HitNormal.z >= M.WALKABLE_Z then return false end
  local h = math.sqrt(tr.HitNormal.x ^ 2 + tr.HitNormal.y ^ 2)
  if h <= 0 or not Core.cond21(s, {nx = tr.HitNormal.x / h, ny = tr.HitNormal.y / h}) then return false end
  local half = math.max(maxs.x, maxs.y)
  local edge = tr.HitPos + f * half                       -- on the wall plane (axis-aligned hull: CHOICE approximation)
  local probe = edge + f * 2
  local top = M.LEDGE_RAISE + M.LEDGE_WINDOW
  local down = trLine(ply, Vector(probe.x, probe.y, pos.z + top + 2), Vector(probe.x, probe.y, pos.z))
  if not down.Hit or down.StartSolid or not down.HitNormal or down.HitNormal.z < M.WALKABLE_Z then return false end
  local rise = down.HitPos.z - pos.z
  if math.abs(rise - M.LEDGE_RAISE) > M.LEDGE_WINDOW then return false end
  local target = Vector(edge.x, edge.y, down.HitPos.z + 0.1) + f * M.LEDGE_BACK
  local fit = trHull(ply, target, target)
  if fit.StartSolid or fit.Hit then return false end
  mv:SetOrigin(target)
  mv:SetVelocity(Vector(0, 0, 0))
  s.face = math.deg(math.atan2(-tr.HitNormal.y / h, -tr.HitNormal.x / h)) % 360   -- facing the wall (climb mode)
  Core.ledgeGrab(s)
  return true
end

-- Action 20 (let go): 128 PSX back, 256 PSX down, if the hull fits there (else straight down, CHOICE).
function M.LedgeDrop(ply, mv, s)
  local pos = mv:GetOrigin()
  local back = pos - faceVec(s.face) * (Core.LEDGE_DROP_BACK * PSX)
  local want = back - Vector(0, 0, Core.LEDGE_DROP_DOWN * PSX)
  local tr = trHull(ply, back, want)
  if not trHull(ply, back, back).StartSolid then mv:SetOrigin(tr.HitPos or want) end
end

-- ------------------------------------------------------------------ bars
-- Bar ends in world space: entities that expose GetBarEnds() (spike_bar; CHOICE: GMod maps have no vanilla bars).
function M.Bars()
  if not ents or not ents.FindByClass then return {} end
  return ents.FindByClass("spike_bar")
end

-- Hang position for parameter t (P0's weight, 4096 = at P0): P0*t + P1*(1-t), 64 u below the line (EXE 0x80068244..).
function M.BarPoint(p0, p1, t)
  local k = t / 4096
  return Vector(p0.x * k + p1.x * (1 - k), p0.y * k + p1.y * (1 - k), p0.z * k + p1.z * (1 - k) - M.BAR_HANG)
end

-- Is origin pos close enough to grab the bar p0-p1? -> t or nil. Horizontal distance to the line <= 16 u and inside
-- the segment (EXE 0x80076F24..0x80077300); the hang origin (64 u below the line) within +- 16 u of pos (GUESS: the
-- vanilla height test reads a probe point whose offset is not decoded).
function M.BarT(pos, p0, p1)
  local dx, dy = p1.x - p0.x, p1.y - p0.y
  local L2 = dx * dx + dy * dy
  if L2 <= 0 then return nil end
  local u = ((pos.x - p0.x) * dx + (pos.y - p0.y) * dy) / L2
  if u < 0 or u > 1 then return nil end
  local cx, cy = p0.x + dx * u, p0.y + dy * u
  if (pos.x - cx) ^ 2 + (pos.y - cy) ^ 2 > M.BAR_REACH ^ 2 then return nil end
  local bz = p0.z + (p1.z - p0.z) * u
  if math.abs(pos.z - (bz - M.BAR_HANG)) > M.BAR_REACH then return nil end
  -- vanilla t = |pos - P1| / (|pos - P0| + |pos - P1|) * 4096 (0x8007B6A0..0x8007B6FC, P0's weight)
  return math.floor((1 - u) * 4096)
end

-- Grab check (EXE 0x80060E54: bar contact, not already on it, +0x34 >= 0 = not rising). Airborne only (CHOICE: vanilla
-- bars hang above jump height, so contact implies the air).
function M.BarStart(ply, mv, s, grounded)
  if grounded or s.vy < 0 or Core.swimming(s) or Core.BAR[s.anim] then return false end
  local pos = mv:GetOrigin()
  for _, bar in ipairs(M.Bars()) do
    if IsValid(bar) and bar.GetBarEnds then
      local p0, p1 = bar:GetBarEnds()
      local t = M.BarT(pos, p0, p1)
      if t then
        ply.SpikeBar = bar
        Core.barGrab(s, t)
        return true
      end
    end
  end
  return false
end

-- The bar move (replaces the engine move, like the swim). save = movement.lua's DT writer.
function M.BarMove(ply, mv, s, stick, save, frameTime)
  local bar = ply.SpikeBar
  local ok = IsValid(bar) and bar.GetBarEnds
  local p0, p1
  if ok then p0, p1 = bar:GetBarEnds() end
  local inp = {stick = stick, contact = ok and true or false}
  if ok then
    local d = p1 - p0
    local h = math.sqrt(d.x * d.x + d.y * d.y)
    inp.bar = {dx = h > 0 and d.x / h or 1, dz = h > 0 and d.y / h or 0, len = math.sqrt(d.x ^ 2 + d.y ^ 2 + d.z ^ 2) / PSX}
  end
  s.acc = (s.acc or 0) + frameTime
  local pos = mv:GetOrigin()
  local n, res = 0, nil
  while s.acc >= Core.TICK and n < 4 do
    res = Core.barTick(s, inp)
    s.acc = s.acc - Core.TICK
    n = n + 1
    if res then break end
    -- EXE: each axis eased halfway to the hang point every tick
    local tgt = M.BarPoint(p0, p1, s.barT)
    pos = Vector((pos.x + tgt.x) / 2, (pos.y + tgt.y) / 2, (pos.z + tgt.z) / 2)
  end
  if s.acc > Core.TICK then s.acc = 0 end
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(IN_JUMP)))
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  if res then                                            -- jump off / lost the bar: the normal move takes over
    ply.SpikeBar = nil
    if ply.SetGroundEntity then ply:SetGroundEntity(NULL) end
    local vx, vy, vz = Core.gmodVelocity(s)
    mv:SetVelocity(Vector(vx, vy, vz))
    save(ply, s)
    return nil
  end
  mv:SetOrigin(pos)
  mv:SetVelocity(Vector(0, 0, 0))
  save(ply, s)
  return true
end

-- After this command's ticks: let go of a ledge, push the block, the bump sound (server).
function M.After(ply, mv, s, inp)
  if s.ledgeDrop then s.ledgeDrop = nil; M.LedgeDrop(ply, mv, s) end
  if SERVER and s.bumped then
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(ply, ply:GetPos(), {"spike_wall_bump"}, ply) end
  end
  s.bumped = nil
  -- vanilla blocks move with Spike (motion 11 speed); GMod physics props get that horizontal velocity (server)
  if SERVER and s.anim == "push" and inp and inp.wall and inp.wall.pushable and IsValid(inp.wall.ent) then
    local ent = inp.wall.ent
    local vx, vy = Core.gmodVelocity(s)
    if ent.SpikePushed then ent:SpikePushed(ply, Vector(vx, vy, 0))
    else
      local phys = ent:GetPhysicsObject()
      if IsValid(phys) then
        local v = phys:GetVelocity()
        phys:SetVelocity(Vector(vx, vy, v.z))
        phys:Wake()
      end
    end
  end
end

return M
