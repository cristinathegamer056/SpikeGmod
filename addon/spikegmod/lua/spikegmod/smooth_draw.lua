-- helper/smooth (client): the drawn values of the gadgets and of Spike's body, blended between the 30 Hz ticks
-- (core/smooth.lua). Every draw path AND the shadow copies (shadow_proxy.lua) read these, so the shadow moves with
-- what is on screen. Each function returns the logic value itself when spike_smooth is 0 or the helper is missing.
-- Nothing here is written back to the logic: these values are only drawn.
local Sm = SpikeGmod.Smooth
local M = {}

-- Snaps (no blend). Vanilla turns 0x155 = 29.97 deg a tick (core/movement.lua TURN_STEP, core/radar.lua TURN): a
-- bigger change in one tick is an instant turn (the punch's snap to the right stick, action 15; a respawn; the look
-- view entered) and is drawn at once. CHOICE: 60 deg = two turn steps.
M.YAW_SNAP = 60
M.SWIM_PITCH_SNAP = 45            -- CHOICE (degrees): the swim pitch moves in small steps; a dive start is a jump
M.CAR_SNAP = 64                   -- GUESS (u): the car moves 42 PSX = 10.5 u a tick; more = put down again / blasted

local function now() return Sm.now() end
local function counter() return CurTime() end   -- the client's 30 Hz logic counter floor(CurTime() * 30)

-- ------------------------------------------------------------------------------------------------ Magic Punch
-- SpikePunchE (input_sv.lua, once a tick: e = (e + target) / 2, EXE 0x8007A84C). 0 = rest (drawLocal: REST).
-- No snap: vanilla never jumps e either (the contact sets the target, e still halves toward it).
function M.PunchE(ply)
  local e = ply:GetNWInt("SpikePunchE", 0)
  if e <= 0 then e = (SpikeGmod.Punch and SpikeGmod.Punch.REST) or 0x400 end
  if not Sm then return e end
  return Sm.Value(ply, "punchE", e, now())
end

-- ------------------------------------------------------------------------------------------------ Stun Club blade
-- [helper/clubglow] SpikeBlade (L = 0x800F5148, once a tick, core/swing.lua bladeStep) -> the drawn blade scale.
-- The clamped length (0..0x800, what is drawn) is blended. A new swing resets L to 0 (vanilla jumps): a change of
-- more than BLADE_SNAP in one tick is drawn at once (CHOICE: a plain tick moves at most |v| = 0x320 = 800).
M.BLADE_SNAP = 1024
function M.ClubBlade(ply)
  local W = SpikeGmod.Swing
  local L = math.max(0, math.min(ply:GetNWFloat("SpikeBlade", 0), (W and W.BLADE_MAX) or 0x800))
  if Sm then L = Sm.Value(ply, "clubBlade", L, now(), {snap = M.BLADE_SNAP}) end
  return W and W.bladeScale(L) or (L + 2048) / 4096
end

-- ------------------------------------------------------------------------------------------------ Super Hoop
-- SpikeHoopC (charge, once a tick) -> ring scale; SpikeHoopOX / OY (the hoop's offset from the hips while charging).
function M.HoopC(ply)
  local c = ply:GetNWInt("SpikeHoopC", 0)
  if not Sm then return c end
  return Sm.Value(ply, "hoopC", c, now())
end

function M.HoopOffset(ply)
  local x, y = ply:GetNWFloat("SpikeHoopOX", 0), ply:GetNWFloat("SpikeHoopOY", 0)
  if Sm then
    local t = now()
    x, y = Sm.Value(ply, "hoopOX", x, t), Sm.Value(ply, "hoopOY", y, t)
  end
  return Vector(x, y, 0)
end

-- Ring spin: RotY(250 x tick) (core/hoop.lua ringYaw), at the fractional counter.
function M.RingYaw()
  local H = SpikeGmod.Hoop
  if not Sm then return H.ringYaw(math.floor(counter() * 30)) end
  return Sm.tickLerp(H.ringYaw, counter(), {period = 360})
end

-- ------------------------------------------------------------------------------------------------ Monkey Radar
-- SpikeRadarYaw (the beam's yaw, turned 30 deg a tick toward the stick, input_sv.lua).
function M.RadarYaw(ply)
  local y = ply:GetNWFloat("SpikeRadarYaw", 0)
  if not Sm then return y end
  return Sm.Value(ply, "radarYaw", y, now(), {period = 360, snap = M.YAW_SNAP})
end

-- Screens spin Rx(frame << 7) while on (core/radar.lua screen_angle), 4096 a turn.
function M.RadarScreenAngle(on)
  local R = SpikeGmod.Radar
  if not on then return 0 end
  if not Sm then return R.screen_angle(math.floor(counter() * 30), on) end
  return Sm.tickLerp(function(k) return R.screen_angle(k, on) end, counter(), {period = 4096})
end

-- Beam texture offset (core/radar.lua beam_uv): v scrolls one texel a tick over a 32-texel strip.
function M.BeamUV(n)
  local R = SpikeGmod.Radar
  local u = R.beam_uv(0, n)
  if not Sm then return u, select(2, R.beam_uv(math.floor(counter() * 30), n)) end
  return u, Sm.tickLerp(function(k) local _, v = R.beam_uv(k, n) return v end, counter(), {period = 32})
end

-- The L2 close-up's switch flash (core/radar.lua flash_value: 200, 140, 80 on the 3 ticks after the switch; nothing
-- after). Between ticks a blend; after the last tick it fades to 0 (= no darkening) by the tick it ends on.
-- `t` = ticks since the switch (fractional). Returns nil when over.
function M.FlashValue(t)
  local R = SpikeGmod.Radar
  local k = math.floor(t)
  local a = R.flash_value(k)
  if not a then return nil end
  if not (Sm and Sm.on()) then return a end
  local b = R.flash_value(k + 1) or 0
  return a + (b - a) * Sm.clamp01(t - k)
end

-- ------------------------------------------------------------------------------------------------ server entities
-- An entity the server moves once a 30 Hz tick (the RC car: SetPos / SetAngles in its Tick; monkeys: the facing
-- turns once a tick, MonkeyBrain.turn_tick). GMod's own interpolation blends the server's 66 Hz snapshots, so a value
-- set on 2 or 3 of them in a row moves on one and holds on the others. Here the last networked values
-- (GetNetworkOrigin / GetNetworkAngles: not interpolated) are blended over one tick instead and set as the render
-- origin / angles. opt = {pos = bool, ang = bool, posSnap = u, angSnap = deg, yawOnly = bool}.
-- Returns pos (or nil), ang (or nil); both nil with spike_smooth 0 (the caller clears its render overrides).
function M.Entity(ent, opt)
  if not (Sm and Sm.on()) then
    if Sm then Sm.Forget(ent) end
    return nil, nil
  end
  local t = now()
  local pos, ang
  if opt.pos then
    local p = ent.GetNetworkOrigin and ent:GetNetworkOrigin() or ent:GetPos()
    local last = Sm.store[ent] and Sm.store[ent].px
    if last and last.b and opt.posSnap then
      local o = Sm.store[ent]
      local dx, dy, dz = p.x - o.px.b, p.y - o.py.b, p.z - o.pz.b
      if dx * dx + dy * dy + dz * dz > opt.posSnap * opt.posSnap then
        Sm.Forget(ent, "px"); Sm.Forget(ent, "py"); Sm.Forget(ent, "pz")
      end
    end
    pos = Vector(Sm.Value(ent, "px", p.x, t), Sm.Value(ent, "py", p.y, t), Sm.Value(ent, "pz", p.z, t))
  end
  if opt.ang then
    local a = ent.GetNetworkAngles and ent:GetNetworkAngles() or ent:GetAngles()
    local o = {period = 360, snap = opt.angSnap}
    if opt.yawOnly then
      ang = Angle(a.p, Sm.Value(ent, "ay", a.y, t, o), a.r)
    else
      ang = Angle(Sm.Value(ent, "ap", a.p, t, o), Sm.Value(ent, "ay", a.y, t, o), Sm.Value(ent, "ar", a.r, t, o))
    end
  end
  return pos, ang
end

-- Applies M.Entity's result to the entity (render origin / angles, bones redone this frame), or clears it.
function M.ApplyEntity(ent, opt)
  local pos, ang = M.Entity(ent, opt)
  if pos then ent:SetRenderOrigin(pos) elseif opt.pos then ent:SetRenderOrigin() end
  if ang then ent:SetRenderAngles(ang) elseif opt.ang then ent:SetRenderAngles() end
  if ent.InvalidateBoneCache then ent:InvalidateBoneCache() end
  return pos, ang
end

M.CAR = {pos = true, ang = true, posSnap = M.CAR_SNAP, angSnap = 90}   -- angSnap GUESS: no car turn rate measured
-- Monkeys turn at most 0x1FE = 44.8 deg a tick (MonkeyBrain.ATTACK_TURN g7; flee 0xAA = 14.9): a bigger change is
-- an instant turn (the alert's face-Spike, a hop start; EXE 0x80040170) and is drawn at once. CHOICE: 50 deg.
M.MONKEY = {ang = true, yawOnly = true, angSnap = 50}

-- A monkey's held hop frame (EXE 0x8003F530, MonkeyBrain.hop_frame: +1 a tick, held in the middle), networked as
-- SpikeHopF (-1 = not hopping): the cycle drawn, blended between ticks. nil when not hopping.
function M.MonkeyHopCycle(ent, frames)
  local f = ent:GetNWInt("SpikeHopF", -1)
  if f < 0 then
    if Sm then Sm.Forget(ent, "hopF") end
    return nil
  end
  if Sm then f = Sm.Value(ent, "hopF", f, now(), {snap = 2}) end   -- CHOICE: more than 2 frames in a tick = a cut
  return f / math.max(frames - 1, 1)
end

-- ------------------------------------------------------------------------------------------------ Spike's body
-- The yaw (and swim pitch) Spike is drawn with. tickDriven: the yaw comes from a 30 Hz value (the movement core's
-- facing, the L2 look yaw); false = the spike_move 0 fallback that already turns every frame (drawn as is).
function M.BodyAngles(ply, yaw, pitch, tickDriven)
  if not Sm or not tickDriven then
    if Sm then Sm.Forget(ply, "bodyYaw"); Sm.Forget(ply, "bodyPitch") end
    return pitch, yaw
  end
  local t = now()
  return Sm.Value(ply, "bodyPitch", pitch, t, {period = 360, snap = M.SWIM_PITCH_SNAP}),
         Sm.Value(ply, "bodyYaw", yaw, t, {period = 360, snap = M.YAW_SNAP})
end

return M
