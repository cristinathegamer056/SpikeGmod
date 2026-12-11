local C = dofile("addon/spikegmod/lua/spikegmod/core/doors.lua")
local T = {}
function T.opens_closed_doors_when_walking_into_them()
  assert(C.shouldOpen("prop_door_rotating", 0, nil, 100, nil, 10))
  assert(C.shouldOpen("func_door", nil, 1, 100, nil, 10))
  assert(C.shouldOpen("func_door_rotating", nil, 1, 100, nil, 10))
end
function T.leaves_open_or_moving_doors_alone()
  assert(not C.shouldOpen("prop_door_rotating", 2, nil, 100, nil, 10))   -- open
  assert(not C.shouldOpen("prop_door_rotating", 1, nil, 100, nil, 10))   -- opening
  assert(not C.shouldOpen("func_door", nil, 0, 100, nil, 10))            -- at top (open)
  assert(not C.shouldOpen("func_door", nil, 3, 100, nil, 10))            -- closing
end
function T.needs_walking_toward_and_a_cooldown()
  assert(not C.shouldOpen("prop_door_rotating", 0, nil, 5, nil, 10))     -- standing still / backing off
  assert(not C.shouldOpen("prop_door_rotating", 0, nil, 100, 9.5, 10))   -- tried 0.5 s ago
  assert(C.shouldOpen("prop_door_rotating", 0, nil, 100, 8, 10))
end
function T.other_entities_are_not_doors()
  assert(not C.shouldOpen("prop_physics", 0, 1, 100, nil, 10))
  assert(not C.shouldOpen("func_button", 0, 1, 100, nil, 10))
end
return T
