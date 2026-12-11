-- Doors open by themselves when a Spike player walks into them (core/doors.lua). Server: every 0.1 s a hull trace
-- ahead of each walking Spike; a closed door is "used" by him, so locked doors stay locked (and rattle), and map
-- logic that listens to OnOpen / the player still runs.
local C = SpikeGmod.DoorsCore
local M = {}
local tried = setmetatable({}, {__mode = "k"})

function M.Check(ply)
  if not SpikeGmod.IsSpike(ply) or not ply:Alive() then return false end
  -- Direction: Spike's facing while the movement core has him walking / running (pushing against a closed door
  -- stops his velocity, the stick still says "go"); without the core, his velocity.
  local fwd, speed
  local Mv = SpikeGmod.Movement
  local st = Mv and Mv.State and Mv.State(ply)
  if st and C.MOVING[st.anim] and Mv.FacingYaw then
    local y = math.rad(Mv.FacingYaw(ply))
    fwd, speed = Vector(math.cos(y), math.sin(y), 0), C.MIN_SPEED
  else
    fwd = ply:GetVelocity()
    fwd.z = 0
    speed = fwd:Length()
    if speed < 1e-3 then return false end
    fwd:Mul(1 / speed)
  end
  if speed < C.MIN_SPEED then return false end
  local mins, maxs = ply:OBBMins(), ply:OBBMaxs()
  local start = ply:GetPos()
  local tr = util.TraceHull({start = start, endpos = start + fwd * C.REACH, mins = mins, maxs = maxs, filter = ply,
    mask = MASK_PLAYERSOLID})
  local door = tr.Entity
  if not IsValid(door) then return false end
  local class = door:GetClass()
  local now = CurTime()
  if not C.shouldOpen(class, door:GetInternalVariable("m_eDoorState"), door:GetInternalVariable("m_toggle_state"),
    speed, tried[door], now) then return false end
  tried[door] = now
  door:Use(ply, ply, USE_ON, 1)
  return true
end

if SERVER and timer and timer.Create then
  timer.Create("spikegmod_doors", 0.1, 0, function()
    for _, ply in ipairs(player.GetAll()) do M.Check(ply) end
  end)
end
return M
