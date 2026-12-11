local PS = dofile("addon/spikegmod/lua/spikegmod/core/player_state.lua")
local function eq(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local T = {}
function T.new_state_is_grounded_and_still()
  local s = PS.new()
  eq(s.stillTime, 0); eq(s.jumpTime, nil)
end
function T.still_time_grows_when_slow()
  local s = PS.new()
  PS.update(s, 0, true, 0.5); PS.update(s, 3.7, true, 0.5)   -- below MIN_MOVE 3.75 (half of 1 PSX/tick)
  eq(s.stillTime, 1.0)
end
function T.still_time_resets_on_move()
  local s = PS.new()
  PS.update(s, 0, true, 2)
  PS.update(s, 5, true, 0.1)
  eq(s.stillTime, 0)
end
function T.jump_time_nil_on_ground()
  local s = PS.new()
  PS.update(s, 0, true, 0.1)
  eq(s.jumpTime, nil)
end
function T.jump_time_counts_in_air_and_resets_on_landing()
  local s = PS.new()
  PS.update(s, 0, false, 0.1)
  eq(s.jumpTime, 0)
  PS.update(s, 0, false, 0.25)
  eq(s.jumpTime, 0.25)
  PS.update(s, 0, true, 0.1)
  eq(s.jumpTime, nil)
  PS.update(s, 0, false, 0.1)
  eq(s.jumpTime, 0)
end
function T.still_time_does_not_grow_in_air()
  local s = PS.new()
  PS.update(s, 0, true, 1)
  PS.update(s, 0, false, 1)
  eq(s.stillTime, 0)
end
local SP = {viewZ = 44, maxsX = 12, maxsZ = 50}
local DF = {viewZ = 64, maxsX = 16, maxsZ = 72}
function T.hull_apply_when_spike_and_stock()
  eq(PS.needsHullApply(true, true, DF, SP), true)
end
function T.hull_skip_when_already_right()
  eq(PS.needsHullApply(true, true, SP, SP), false)
end
function T.hull_reapplied_after_respawn_reset_view_only()
  eq(PS.needsHullApply(true, true, {viewZ = 64, maxsX = 12, maxsZ = 50}, SP), true)
end
function T.hull_never_spike_left_alone()
  eq(PS.needsHullApply(false, false, SP, DF), false)
end
function T.hull_restored_when_no_longer_spike()
  eq(PS.needsHullApply(true, false, SP, DF), true)
  eq(PS.needsHullApply(true, false, DF, DF), false)
end
return T
