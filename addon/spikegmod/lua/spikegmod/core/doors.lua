-- Doors open by themselves for Spike (user, 2026-12-10; sandbox addition, CHOICE: GMod maps have doors that need +use,
-- Spike has no use button in vanilla). Pure rules; the glue is spikegmod/doors.lua.
local M = {}

M.CLASSES = {prop_door_rotating = true, func_door = true, func_door_rotating = true}
M.REACH = 40          -- GMod units in front of Spike's hull (CHOICE)
M.MIN_SPEED = 20      -- u/s toward the door: only when walking into it (CHOICE)
M.MOVING = {walk = true, jog = true, run = true, crawl = true, hoop_run = true,
             dash = true}   -- [helper/race] dash = anim 6   -- movement core states
M.COOLDOWN = 1.5      -- seconds before the same door is tried again (CHOICE)

-- Closed? prop_door_rotating m_eDoorState 0 = closed; func_door(_rotating) m_toggle_state 1 = TS_AT_BOTTOM (closed).
function M.closed(class, doorState, toggleState)
  if class == "prop_door_rotating" then return doorState == 0 end
  if class == "func_door" or class == "func_door_rotating" then return toggleState == 1 end
  return false
end

-- Should Spike open this door now? speedToward = his velocity along the facing (u/s).
function M.shouldOpen(class, doorState, toggleState, speedToward, lastTry, now)
  if not M.CLASSES[class] then return false end
  if speedToward < M.MIN_SPEED then return false end
  if lastTry and now - lastTry < M.COOLDOWN then return false end
  return M.closed(class, doorState, toggleState)
end

return M
