-- Spike's state -> animation mapping (stun, noclip, ladder, swim, crouch); research/NOTES.md "Spike's animation graph".
local A = dofile("addon/spikegmod/lua/spikegmod/core/anim_state.lua")
local P = dofile("addon/spikegmod/lua/spikegmod/core/anim_pick.lua")

local function S(t)
  local s = {speed = 0, speed3d = 0, vz = 0, onGround = true, jumpTime = nil, stillTime = 0,
             swing = nil, swingTime = 0, waterLevel = 0, crouching = false, moveType = "walk", stunned = false}
  for k, v in pairs(t or {}) do s[k] = v end
  return s
end
local function pick(t) return A.pick(S(t), P.pick) end
local function eq(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local T = {}

-- plain ground states still come from anim_pick, unchanged
function T.ground_states_fall_through_to_anim_pick()
  eq((pick{}), "idle")
  eq((pick{speed = 60}), "walk")
  eq((pick{speed = 250}), "run")
  eq((pick{onGround = false, jumpTime = 0}), "jump_start")
  eq((pick{stillTime = 31}), "idle_fidget_1")
end
function T.swings_are_anim_picks()
  eq((pick{swing = "club", swingTime = 0}), "club_swing_1")
  eq((pick{swing = "net", swingTime = 0, waterLevel = 3, onGround = false}), "net_swing_start")
  eq((pick{swing = "", speed = 60}), "walk")
  -- helper/input's server-named swing sequence goes to anim_pick untouched, even in water / noclip
  local seen
  local base = function(s) seen = s.swingSeq return "club_spin_cw", 1, false end
  eq((A.pick(S{swingSeq = "club_spin_cw", waterLevel = 3, onGround = false}, base)), "club_spin_cw"); eq(seen, "club_spin_cw")
  eq((A.pick(S{swingSeq = "", moveType = "noclip"}, base)), "swim_idle")
end

-- stun: knock-down chain 29 -> 30 -> 31 -> 32 (held), get-up 33 timed to end with the freeze
function T.stun_chain_in_order()
  local f = {5, 1, 13, 14}
  local names = {"knockdown_start", "knockdown_air", "knockdown_land", "knockdown_lie"}
  local t = 0
  for i = 1, 4 do
    local n, r, l = pick{stunned = true, stunTime = (t + 0.5) / 30, stunLeft = 4}
    eq(n, names[i]); eq(r, 1); eq(l, false)
    t = t + f[i]
  end
  eq((pick{stunned = true, stunTime = 3, stunLeft = 2}), "knockdown_lie")   -- held while frozen
end
function T.stun_get_up_in_the_last_15_frames()
  eq((pick{stunned = true, stunTime = 4.6, stunLeft = 0.4}), "knockdown_getup")
  eq((pick{stunned = true, stunTime = 4.4, stunLeft = 0.6}), "knockdown_lie")
  eq((pick{stunned = true, stunTime = 0, stunLeft = nil}), "knockdown_start")
end
function T.stun_beats_swing_water_and_noclip()
  eq((pick{stunned = true, stunTime = 0, stunLeft = 5, swing = "club"}), "knockdown_start")
  eq((pick{stunned = true, stunTime = 0, stunLeft = 5, waterLevel = 3}), "knockdown_start")
  eq((pick{stunned = true, stunTime = 0, stunLeft = 5, moveType = "noclip"}), "knockdown_start")
end
function T.not_stunned_is_normal()
  eq((pick{stunned = false, stunTime = 0, stunLeft = -3}), "idle")
end

-- swimming: swim_idle (70) still, swim (71) moving; wading on the ground stays on foot
function T.swim_idle_and_swim()
  local n, r, l = pick{waterLevel = 3, onGround = false}
  eq(n, "swim_idle"); eq(r, 1); eq(l, true)
  n, r, l = pick{waterLevel = 2, onGround = false, speed3d = 150}
  eq(n, "swim"); eq(r, 1); eq(l, true)                     -- 1 frame per tick at any speed (EXE 0x80062240)
  eq(select(2, pick{waterLevel = 3, onGround = false, speed3d = 5000}), 1)
end
function T.wading_is_walking()
  eq((pick{waterLevel = 2, onGround = true, speed = 60, speed3d = 60}), "walk")
  eq((pick{waterLevel = 2, onGround = true}), "idle")
  eq((pick{waterLevel = 1, onGround = false, jumpTime = 1}), "jump")
  eq((pick{waterLevel = 3, onGround = true}), "swim_idle")   -- fully under water, even standing on the bottom
end
function T.swimming_never_fidgets()
  eq((pick{waterLevel = 3, onGround = false, stillTime = 30}), "swim_idle")
end

-- noclip (CHOICE): swim poses
function T.noclip_uses_swim_poses()
  eq((pick{moveType = "noclip", onGround = false}), "swim_idle")
  local n, r = pick{moveType = "noclip", onGround = false, speed3d = 200}
  eq(n, "swim"); eq(r, 1)
end

-- ladder = vanilla climb mode (EXE 0x80067CAC; GMod ladders mapped to it: CHOICE). 1 frame per tick (0x80067DC0).
function T.ladder_climb_anims()
  eq((pick{moveType = "ladder", ladderTime = 0}), "climb_grab")              -- 56, 5 frames
  local n, r, l = pick{moveType = "ladder", ladderTime = 1, vz = 100}
  eq(n, "climb"); eq(r, 1); eq(l, true)                                     -- 58 up
  n, r, l = pick{moveType = "ladder", ladderTime = 1, vz = 0}
  eq(n, "climb_idle"); eq(r, 1); eq(l, true)                                -- 57
  eq((pick{moveType = "ladder", ladderTime = 1, vz = -200, climbDownTime = 0}), "climb_down_start")   -- 59
  eq((pick{moveType = "ladder", ladderTime = 1, vz = -200, climbDownTime = 1}), "climb_down")         -- 60
end
function T.ladder_beats_water()
  eq((pick{moveType = "ladder", waterLevel = 3, onGround = false, ladderTime = 1}), "climb_idle")
end
function T.ladder_tracking()
  local st = {}
  A.trackLadder(st, true, 0, 0.1); eq(st.ladderTime, 0)
  A.trackLadder(st, true, -100, 0.1); eq(st.ladderTime, 0.1); eq(st.climbDownTime, 0)
  A.trackLadder(st, true, -100, 0.1); eq(st.climbDownTime, 0.1)
  A.trackLadder(st, false, 0, 0.1); eq(st.ladderTime, nil)
end
-- swimming: the core's swim state names the anim; 1 frame per tick (EXE 0x80062240)
function T.swim_from_core_gait()
  local n, r, l = pick{gait = "swim", waterLevel = 3, onGround = false, speed3d = 0}
  eq(n, "swim"); eq(r, 1); eq(l, true)
  eq((pick{gait = "swim_idle", waterLevel = 2, onGround = false, speed3d = 300}), "swim_idle")
end

-- crouch: crouch_start (16) -> crouch (17) / crawl (19); release -> crouch_end (18)
function T.crouch_start_then_crouch_or_crawl()
  eq((pick{crouching = true, crouchTime = 0}), "crouch_start")
  eq((pick{crouching = true, crouchTime = 9 / 30}), "crouch_start")
  local n, _, l = pick{crouching = true, crouchTime = 11 / 30}
  eq(n, "crouch"); eq(l, true)
  local n2, r2, l2 = pick{crouching = true, crouchTime = 2, speed = 40}
  eq(n2, "crawl"); eq(r2, 1); eq(l2, true)
end
function T.crouch_end_after_release_when_still()
  eq((pick{uncrouchTime = 0}), "crouch_end")
  eq((pick{uncrouchTime = 13 / 30}), "crouch_end")
  eq((pick{uncrouchTime = 15 / 30}), "idle")
  eq((pick{uncrouchTime = 0, speed = 60}), "walk")       -- moving off: no stand-up pause
end
function T.crouch_in_the_air_is_jump()
  eq((pick{crouching = true, crouchTime = 0, onGround = false, jumpTime = 1}), "jump")
end
function T.track_times_crouch_and_release()
  local st = {}
  A.track(st, true, 0.1); eq(st.crouchTime, 0)
  A.track(st, true, 0.1); eq(st.crouchTime, 0.1)
  A.track(st, false, 0.1); eq(st.uncrouchTime, 0); eq(st.crouchTime, nil)
  A.track(st, false, 0.2); eq(st.uncrouchTime, 0.2)
  local fresh = {}
  A.track(fresh, false, 0.1); eq(fresh.uncrouchTime, nil)
end
function T.frame_counts_match_the_range_table()
  -- entry 8 range table (first, last): 16 = 233-242, 18 = 273-286, 29 = 444-448, 30 = 449, 31 = 450-462,
  -- 32 = 463-476, 33 = 477-491 (research/NOTES.md "Spike's animation graph")
  eq(A.FRAMES.crouch_start, 10); eq(A.FRAMES.crouch_end, 14)
  eq(A.FRAMES.knockdown_start, 5); eq(A.FRAMES.knockdown_air, 1); eq(A.FRAMES.knockdown_land, 13)
  eq(A.FRAMES.knockdown_lie, 14); eq(A.FRAMES.knockdown_getup, 15)
end
-- vanilla movement on: AnimState.pick -> anim_pick with the core's gait (walk / jog / run at m/128), the server's
-- swingSeq still wins, and the core's crawl state drives crawl vs crouch by the stick (not by a guessed speed)
function T.movement_gait_through_the_wrapper()
  local n, r, l = pick{gait = "jog", gaitRate = 100 / 128, speed = 0}
  eq(n, "jog"); eq(r, 100 / 128); eq(l, true)
  eq((pick{gait = "run", gaitRate = 1, speed = 225}), "run")
  eq((pick{gait = "walk", gaitRate = 0.3, speed = 400}), "walk")          -- the core's gait, not the speed
  eq((pick{gait = "run", swingSeq = "club_swing_1"}), "club_swing_1")
  eq((pick{gait = "jump", onGround = false}), "jump")
  eq((pick{gait = "crawl", gaitM = 40, crouching = true, crouchTime = 2, speed = 0}), "crawl")
  eq((pick{gait = "crawl", gaitM = 0, crouching = true, crouchTime = 2, speed = 37}), "crouch")
end

-- monkeys hear the gait (spike_monkey.lua Sense: AnimPick with the core's gait -> noise class, GAME DATA)
function T.monkey_noise_follows_the_vanilla_gait()
  local B = dofile("addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
  local function cls(t)
    local s = {speed = 0, onGround = true, jumpTime = 1, stillTime = 0, waterLevel = 0, crouching = false, swingSeq = ""}
    for k, v in pairs(t) do s[k] = v end
    return B.noise_class(P.pick(s))
  end
  eq(cls{gait = "walk", speed = 60}, 3)
  eq(cls{gait = "jog", speed = 90}, 2)        -- the old speed rule called 90 u/s a walk (class 3)
  eq(cls{gait = "run", speed = 225}, 1)
  eq(cls{gait = "fall", onGround = false}, 2)
  eq(cls{gait = "idle", swingSeq = "club_swing_1"}, 2)
end

-- helper/react: every core reaction state has a sequence, the reaction wins over a swing, loops as the rows say
function T.reactions_pick_their_sequences()
  local Mv = dofile("addon/spikegmod/lua/spikegmod/core/movement.lua")
  for state in pairs(Mv.REACT) do assert(A.REACT_SEQ[state], "no sequence for " .. state) end
  assert(A.REACT_SEQ.swim_hurt == "swim_hurt")
  local n, _, loop = pick{gait = "knock", swingSeq = "club_swing_1"}
  eq(n, "knockdown_start"); eq(loop, false)
  n, _, loop = pick{gait = "launch", onGround = false}
  eq(n, "launched"); eq(loop, true)
  eq((pick{gait = "trip"}), "trip")
  eq((pick{gait = "trip_end"}), "trip_getup")
  eq((pick{gait = "hard_land"}), "hard_landing")
  eq((pick{gait = "hurt_2"}), "hurt_2")
end


-- helper/gadgetfix: EXE 0x80065694: the hold family for gadgets 2 / 5 / 7 (radar, punch, RC car) only
function T.hold_family_gadgets()
  for _, c in ipairs({"spike_radar", "spike_punch", "spike_rccar"}) do eq(A.holdsGadget(c), true) end
  for _, c in ipairs({"spike_club", "spike_net", "spike_slingback", "spike_hoop", "spike_flyer", "weapon_pistol"}) do
    eq(A.holdsGadget(c), false)
  end
  eq(A.holdsGadget(nil), false)
  eq(pick({hold = A.holdsGadget("spike_radar"), gait = "jog", ret = "jog"}), "hold_jog")
end

return T
