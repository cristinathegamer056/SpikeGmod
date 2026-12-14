-- [helper/capture] spikegmod/capture.lua on stubs: who is frozen, for how long, and what the freeze keeps.
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function load(now)
  local env = setmetatable({}, {__index = _G})
  env._G = env
  env.SERVER, env.CLIENT = true, false
  env.CurTime = function() return now[1] end
  env.IsValid = function(e) return e ~= nil and e.valid ~= false end
  env.bit = bit or require("bit")
  env.IN_FORWARD, env.IN_JUMP, env.IN_ATTACK = 8, 2, 1
  env.hooks = {}
  env.hook = {Add = function(n, id, fn) env.hooks[n] = fn end}
  env.Vector = function(x, y, z) return {x = x, y = y, z = z} end
  env.include = function() error("no include") end
  env.SpikeGmod = {CaptureCore = dofile("addon/spikegmod/lua/spikegmod/core/capture.lua"),
                   IsSpike = function(p) return p.spike end}
  local chunk = assert(loadfile("addon/spikegmod/lua/spikegmod/capture.lua"))
  setfenv(chunk, env)
  return chunk(), env
end
local function player(spike)
  local nw = {}
  local p = {spike = spike, alive = true, nw = nw}
  function p:IsPlayer() return true end
  function p:Alive() return self.alive end
  function p:GetNWFloat(k, d) return nw[k] or d end function p:SetNWFloat(k, v) nw[k] = v end
  function p:GetNWInt(k, d) return nw[k] or d end function p:SetNWInt(k, v) nw[k] = v end
  function p:GetNWBool(k, d) if nw[k] == nil then return d end return nw[k] end function p:SetNWBool(k, v) nw[k] = v end
  function p:GetNWString(k, d) return nw[k] or d end
  return p
end

function T.catcher_frozen_38_ticks_others_not()
  local now = {10}
  local CA = load(now)
  local a, b = player(true), player(true)
  assert(CA.Start(a))
  assert(CA.Locked(a)); assert(not CA.Locked(b), "nobody else")
  now[1] = 10 + 37.5 / 30; assert(CA.Locked(a))
  now[1] = 10 + 38 / 30 + 0.001; assert(not CA.Locked(a), "38 ticks")
end

function T.last_catch_stays_frozen_until_the_victory_pose()
  -- [s12] user: after the last catch Spike stood up before the pose. Vanilla stays in mode 8 until the pose (tick 20
  -- of the victory, docs/victory.md). A capture marked for a victory (NW SpikeCaptureHold, set by victory.lua's
  -- deferred Play) keeps Frozen past the 38 ticks: while the victory has not started (at most HOLD_WAIT s), then
  -- until its pose. Locked itself (the net hug, the capture camera) still ends on tick 38. Other captures: unchanged.
  local now = {10}
  local CA, env = load(now)
  local vstart, anim = 0, 20
  env.SpikeGmod.Victory = {Start0 = function() return vstart end,
    Tick = function() if vstart > 0 then return math.floor((now[1] - vstart) * 30 + 1e-6) end end,
    Core = {ANIM_AT = anim}}
  local a, b = player(true), player(true)
  assert(CA.Start(a)); assert(CA.Start(b))
  a:SetNWBool(CA.NW_HOLD, true)
  local endT = 10 + 38 / 30
  now[1] = endT + 0.01
  assert(not CA.Locked(a), "the capture itself ends on 38")
  assert(CA.Frozen(a), "still frozen: the victory has not started yet")
  assert(not CA.Frozen(b), "a normal capture ends on 38")
  vstart = endT
  now[1] = endT + 19.5 / 30; assert(CA.Frozen(a), "frozen up to the pose")
  now[1] = endT + 20 / 30 + 0.001; assert(not CA.Frozen(a), "the victory holds him from the pose on")
  vstart = 0; now[1] = endT + CA.HOLD_WAIT + 0.01
  assert(not CA.Frozen(a), "no victory came: free after HOLD_WAIT")
  now[1] = 20; assert(CA.Start(a)); eq(a.nw[CA.NW_HOLD], false, "a new capture clears the mark")
end

function T.second_catch_does_not_restart_and_non_spike_never_starts()
  local now = {10}
  local CA = load(now)
  local a = player(true)
  assert(CA.Start(a)); now[1] = 10.5
  assert(not CA.Start(a), "a capture is running")
  eq(a.nw.SpikeCaptureStart, 10)
  assert(not CA.Start(player(false)), "only Spike players")
  local dead = player(true); dead.alive = false
  assert(not CA.Start(dead))
end

function T.swing_clock_skips_the_frozen_ticks()
  local now = {10}
  local CA = load(now)
  local a = player(true)
  a.nw.SpikeSwingKind, a.nw.SpikeSwingStart = "net", 9.8
  CA.Start(a)
  assert(math.abs(a.nw.SpikeSwingStart - (9.8 + 38 / 30)) < 1e-9)
end

function T.direction_is_lcg_bit8_and_both_happen()
  local now = {10}
  local CA = load(now)
  CA.lcg = 0
  local seen = {}
  for _ = 1, 64 do seen[CA.NextDir()] = true end
  assert(seen[0] and seen[1], "both directions")
  CA.lcg = 0x33; eq(CA.NextDir(), 1)            -- 0x33 * 5 + 1 = 0x100: bit 8 set
  CA.lcg = 0x10; eq(CA.NextDir(), 0)            -- 0x51
end

function T.hold_move_keeps_spot_and_velocity()
  local now = {10}
  local CA = load(now)
  local a = player(true)
  CA.Start(a)
  local st = {o = {x = 1, y = 2, z = 3}, v = {x = 50, y = 0, z = -10}, buttons = 8 + 2 + 1 + 64}
  local mv = {}
  function mv:GetOrigin() return st.o end function mv:SetOrigin(o) st.o = o end
  function mv:GetVelocity() return st.v end function mv:SetVelocity(v) st.v = v end
  function mv:SetForwardSpeed(x) st.f = x end function mv:SetSideSpeed() end function mv:SetUpSpeed() end
  function mv:GetButtons() return st.buttons end function mv:SetButtons(b) st.buttons = b end
  assert(CA.HoldMove(a, mv))
  st.o = {x = 9, y = 9, z = 9}
  CA.HoldMove(a, mv)
  eq(st.o.x, 1, "held where he stood"); eq(st.v.x, 50, "velocity kept for after"); eq(st.f, 0)
  eq(st.buttons, 64, "no move / jump / attack buttons")
end

function T.clear_on_death_and_spawn()
  local now = {10}
  local CA, env = load(now)
  local a = player(true)
  CA.Start(a); env.hooks.PlayerDeath(a)
  assert(not CA.Locked(a))
  CA.Start(a); env.hooks.PlayerSpawn(a)
  assert(not CA.Locked(a))
end

return T
