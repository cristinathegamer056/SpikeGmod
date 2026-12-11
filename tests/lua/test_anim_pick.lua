-- core modules are pure: loaded by path via dofile (GMod uses include())
local P = dofile("addon/spikegmod/lua/spikegmod/core/anim_pick.lua")

local function S(t)
  local s = {speed = 0, onGround = true, jumpTime = nil, stillTime = 0,
             swing = nil, swingTime = 0, waterLevel = 0, crouching = false}
  for k, v in pairs(t or {}) do s[k] = v end
  return s
end
local function eq(a, b) if a ~= b then error("expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local T = {}
function T.idle_when_still()
  local n, r, l = P.pick(S())
  eq(n, "idle"); eq(r, 1); eq(l, true)
end
-- spike_move 0 fallback, EXE rates: walk/jog m/128 frame per tick at trunc(m/8) PSX/tick (rate = speed / 120 u/s),
-- run 1 frame per tick at any speed (0x80061E1C). User report: the run played 1.5x fast (old GUESS speed/150).
function T.walk_at_60()
  local n, r, l = P.pick(S{speed = 60})
  eq(n, "walk"); eq(l, true); eq(r, 0.5)                    -- m 64..71 walk: 8 PSX/tick, rate ~0.5
end
function T.jog_between_walk_and_run()
  local n, r = P.pick(S{speed = 90})
  eq(n, "jog"); eq(r, 0.75)                                  -- m 96: 12 PSX/tick, rate 96/128
  n, r = P.pick(S{speed = 112.5}); eq(n, "jog"); eq(r, 112.5 / 120)
end
function T.run_is_one_frame_per_tick()
  local n, r = P.pick(S{speed = 225})                        -- vanilla run 30 PSX/tick
  eq(n, "run"); eq(r, 1)
  local _, r2 = P.pick(S{speed = 1000}); eq(r2, 1)
  eq((P.pick(S{speed = 113})), "run")
  eq((P.pick(S{speed = 3})), "idle")
  eq((P.pick(S{speed = 7.5})), "walk")                       -- slowest vanilla step 1 PSX/tick
end
function T.jump_start_then_jump()
  eq((P.pick(S{onGround = false, jumpTime = 0})), "jump_start")
  eq((P.pick(S{onGround = false, jumpTime = 2 / 30})), "jump_start")
  eq((P.pick(S{onGround = false, jumpTime = 3 / 30 + 0.001})), "jump")
end
-- helper/movement: vanilla gait from core/movement.lua (stick class picks the anim; walk/jog rate m/128)
function T.vanilla_gait_picks_anim_and_rate()
  local n, r = P.pick(S{speed = 300, gait = "walk", gaitRate = 0.25})
  eq(n, "walk"); eq(r, 0.25)
  n, r = P.pick(S{speed = 10, gait = "jog", gaitRate = 100 / 128})
  eq(n, "jog"); eq(r, 100 / 128)
  n, r = P.pick(S{speed = 30, gait = "run", gaitRate = 1})
  eq(n, "run"); eq(r, 1)
  eq((P.pick(S{speed = 200, gait = "idle"})), "idle")        -- speed alone no longer picks walk/run
  eq((P.pick(S{gait = "jump_start", onGround = true})), "jump_start")
  eq((P.pick(S{gait = "djump_start", onGround = false})), "double_jump_start")
  eq((P.pick(S{gait = "djump_land"})), "double_jump_land")
  eq((P.pick(S{gait = "fall", onGround = false})), "jump")
end
function T.fidget_after_901_ticks()   -- EXE 0x80060820, MEASURED anim 128 at 30.2 s
  eq((P.pick(S{stillTime = 30})), "idle")
  local t0 = 901 / 30
  -- no fidget state passed: bank 3 (idle_fidget_1..3, 38/38/73 frames) with the coin seeded 0
  eq((P.pick(S{stillTime = t0})), "idle_fidget_1")
  eq((P.pick(S{stillTime = t0 + 37 / 30})), "idle_fidget_1")
  eq((P.pick(S{stillTime = t0 + 39 / 30})), "idle_fidget_2")
  local n, _, loop = P.pick(S{stillTime = t0 + 40 / 30})
  eq(loop, true)                                   -- 129 -> 129 row: loops (apeexport LOOPS)
end

-- helper/react: the 8 banks (GAME DATA rows, builder/tests/test_anim_graph.py TestFidgetBanks checks them on the disc)
function T.fidget_bank_pick_never_repeats()
  eq(P.pickBank(13, nil), 5)
  eq(P.pickBank(13, 5), 6, "same as the last bank -> next one")
  eq(P.pickBank(15, 7), 0, "wraps")
  local last
  for tick = 0, 200, 7 do local b = P.pickBank(tick, last); assert(b ~= last); last = b end
end

function T.fidget_bank_rows()
  local function walk(bank, seed, frames)
    local fs, out = P.fidgetNew(bank, seed), {}
    for f = 0, frames do
      local n = P.fidgetSeq(fs, f)
      if out[#out] ~= n then out[#out + 1] = n end
    end
    return out
  end
  -- bank 4: 128 -> 129 -> 130 -> 131 -> 132 -> 129
  local w = walk(4, 0, 37 + 126 + 34 + 13 + 17 + 5)
  eq(table.concat(w, " "), "b19_4_00 b19_4_01 b19_4_02 b19_4_03 b19_4_04 b19_4_01")
  -- bank 6: 128 -> 129 -> 130, 130 loops
  eq(table.concat(walk(6, 0, 60 + 38 + 118 * 3), " "), "b19_6_00 b19_6_01 b19_6_02")
  assert(P.FIDGET_LOOP.b19_6_02 and not P.FIDGET_LOOP.b19_6_01)
  -- bank 1: 129 ends -> coin: 130 or 129 again; over a long idle both happen, 130 always back to 129
  local fs, seen, prev = P.fidgetNew(1, 12345), {}, nil
  for f = 0, 30 * 120 do
    local n = P.fidgetSeq(fs, f)
    if n ~= prev then
      if prev == "b19_1_02" then eq(n, "b19_1_01", "130 -> 129") end
      seen[n] = true; prev = n
    end
  end
  assert(seen.b19_1_02 and seen.b19_1_01, "the coin picks 130 sometimes")
  for k = 0, 7 do eq(P.fidgetName(k, 0), k == 3 and "idle_fidget_1" or ("b19_" .. k .. "_00")) end
end

function T.fidget_state_is_used()
  local t0 = 901 / 30
  local fs = P.fidgetNew(5, 0)
  eq((P.pick(S{stillTime = t0, fidget = fs})), "b19_5_00")
  eq((P.pick(S{stillTime = t0 + 40 / 30, fidget = fs})), "b19_5_01")
end
function T.club_chain_order()
  local frames = {8, 1, 3, 19, 4}
  local t = 0
  for i = 1, 5 do
    eq((P.pick(S{swing = "club", swingTime = (t + 0.5) / 30})), "club_swing_" .. i)
    t = t + frames[i]
  end
  eq((P.pick(S{swing = "club", swingTime = 0})), "club_swing_1")
  local n, _, l = P.pick(S{swing = "club", swingTime = 99})
  eq(n, "club_swing_5"); eq(l, false)
end
function T.net_chain_order()
  eq((P.pick(S{swing = "net", swingTime = 0})), "net_swing_start")
  eq((P.pick(S{swing = "net", swingTime = 11.5 / 30})), "net_swing")
  eq((P.pick(S{swing = "net", swingTime = 41.5 / 30})), "net_swing_end")
  eq((P.pick(S{swing = "net", swingTime = 99})), "net_swing_end")
end
function T.water_falls_back_to_idle()
  eq((P.pick(S{waterLevel = 2})), "idle")
  eq((P.pick(S{crouching = true, speed = 100})), "idle")
end
function T.swimming_in_the_air_is_idle()
  eq((P.pick(S{onGround = false, waterLevel = 3, jumpTime = 0})), "idle")
  eq((P.pick(S{onGround = false, waterLevel = 3, jumpTime = 5})), "idle")
  eq((P.pick(S{onGround = false, waterLevel = 0, jumpTime = 5})), "jump")
end

function T.test_swing_seq_from_server_wins()
  -- vanilla gadget use names the sequence (core/swing.lua); hold sequences loop
  local name, rate, loop = P.pick(S{swingSeq = "club_swing_1", speed = 200})
  eq(name, "club_swing_1"); eq(rate, 1); eq(loop, false)
  name, rate, loop = P.pick(S{swingSeq = "club_swing_4"})
  eq(name, "club_swing_4"); eq(loop, true)
  eq((P.pick(S{swingSeq = "net_swing"})), "net_swing")
  eq((P.pick(S{swingSeq = ""})), "idle")
end
return T
