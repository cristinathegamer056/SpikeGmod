-- Pure per-player animation bookkeeping (no GMod API). Shared by client and server.
local M = {}

M.MIN_MOVE = 3.75 -- CHOICE: matches anim_pick MIN_MOVE (half the slowest vanilla step, 7.5 u/s): below this horizontal speed the player counts as still

function M.new()
  return {stillTime = 0, jumpTime = nil}
end

-- Advance state by dt seconds given horizontal speed and ground contact. Returns the state.
function M.update(s, speed, onGround, dt)
  if onGround then
    s.jumpTime = nil
    if speed < M.MIN_MOVE then s.stillTime = s.stillTime + dt else s.stillTime = 0 end
  else
    s.stillTime = 0
    if s.jumpTime == nil then s.jumpTime = 0 else s.jumpTime = s.jumpTime + dt end
  end
  return s
end

-- Is the player's live hull/view already the target? cur/target: {viewZ=, maxsX=, maxsZ=}.
function M.dimsMatch(cur, target)
  return cur.viewZ == target.viewZ and cur.maxsX == target.maxsX and cur.maxsZ == target.maxsZ
end

-- Should RefreshHull write the dims? Players that were never Spike are left alone.
function M.needsHullApply(everSpike, isSpike, cur, target)
  if not isSpike and not everSpike then return false end
  return not M.dimsMatch(cur, target)
end

return M
