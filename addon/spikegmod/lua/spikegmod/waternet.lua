-- [helper/sounds2] The Water Net in game (both realms). Pure rules and the evidence: core/waternet.lua, docs/waternet.md.
--
-- Server (30 Hz ticks): a swimming Spike player (movement core anims swim_idle / swim / swim_hurt...) who presses R3
-- (pad: R3 -> IN_RELOAD, input.lua; keyboard: the reload key) shoots the Water Net, as vanilla: one net at a time, it
-- flies 15 ticks along his swim body direction from his hands, catching monkeys / NPCs / players (spike_pvp) its
-- growing body touches (the net's catch, catch.lua WaterNetHit), and ends early when it leaves the water or meets the
-- world. The held gadget is not changed and does nothing while Spike swims (vanilla skips the gadget step in water);
-- out of the water it is back at once. spike_dive 0 (no Water Net yet) = no shot either (CHOICE, the dive's gate).
-- Client: the Water Net model in Spike's hand while he swims (gadget_draw.lua), the swim loop sounds 115 / 63, the
-- air warning 35, and the flying net (entities/spike_waternet_net.lua).
local W = SpikeGmod.WaterNetCore
local M = {Core = W}

-- Is ply a swimming Spike (vanilla 0x80068B7C)? Both realms (the movement core's networked anim).
function M.Swimming(ply)
  if not IsValid(ply) or not SpikeGmod.IsSpike(ply) then return false end
  local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  return st ~= nil and W.swimming(st.anim)
end
SpikeGmod.WaterNetSwimming = M.Swimming

local function allowed()
  local mv = SpikeGmod.Movement
  return not (mv and mv.cvWaterNet) or mv.cvWaterNet:GetBool()
end

-- The hands' midpoint (vanilla: matrices 15 and 16 = bones 14 and 15), else the body centre (CHOICE).
function M.HandsPos(ply)
  local a, b = ply:LookupBone("spike_b14"), ply:LookupBone("spike_b15")
  if a and b then
    local pa, pb = ply:GetBonePosition(a), ply:GetBonePosition(b)
    if pa and pb then return (pa + pb) * 0.5 end
  end
  return ply:WorldSpaceCenter()
end

if SERVER then
  M.nets = setmetatable({}, {__mode = "k"})   -- ply -> {n = core state, ent = the drawn net, done = caught set}

  local function water(x, y, z)
    return bit.band(util.PointContents(Vector(x, y, z)), CONTENTS_WATER) ~= 0
  end
  local function blocked(x0, y0, z0, x1, y1, z1)
    local tr = util.TraceLine({start = Vector(x0, y0, z0), endpos = Vector(x1, y1, z1), mask = MASK_SOLID_BRUSHONLY})
    return tr.Hit and not tr.StartSolid
  end
  M.env = {water = water, blocked = blocked}

  local function remove(ply)
    local r = M.nets[ply]
    if r and IsValid(r.ent) then r.ent:Remove() end
    M.nets[ply] = nil
  end
  M.Remove = remove

  -- Shoot now if the vanilla gate allows it. force = skip the R3 edge (test bridge). Returns true when a net left.
  function M.Shoot(ply)
    if not IsValid(ply) or not SpikeGmod.IsSpike(ply) then return false end
    local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
    if not st then return false end
    local ok = W.canShoot({anim = st.anim, hp = ply:Alive() and ply:Health() or 0, look = false,
                           out = M.nets[ply] ~= nil, allowed = allowed()})   -- plain look mode: not known here (GUESS: off)
    if not ok then return false end
    local p = M.HandsPos(ply)
    local d = W.dir(st.face, st.pitch)
    local n = W.new({x = p.x, y = p.y, z = p.z}, d)
    local r = {n = n, done = {}}
    M.nets[ply] = r
    local e = ents.Create("spike_waternet_net")
    if IsValid(e) then
      e:SetPos(p)
      local pa, ya = W.upAngles(d)
      e:SetAngles(Angle(pa, ya, 0))
      e:SetOwner(ply)
      e:Spawn()
      r.ent = e
    end
    local SE = SpikeGmod.SoundEvents
    if SE and SE.SendSounds then SE.SendSounds(ply, p, {W.SOUND}, ply) end   -- 40, 2-D for the shooter
    hook.Run("SpikeWaterNetShot", ply)                                     -- rumble 255 / 6 (rumble.lua)
    M.Tick(ply)                                                             -- vanilla: the net's first tick runs at once
    return true
  end

  -- One tick of ply's net (vanilla 0x8007C6CC).
  function M.Tick(ply)
    local r = M.nets[ply]
    if not r then return end
    local out = W.step(r.n, M.env)
    local e = r.ent
    if IsValid(e) then
      e:SetPos(Vector(r.n.x, r.n.y, r.n.z))
      e:SetT(r.n.t); e:SetScale(W.scale(r.n))
    end
    if out.body and ply:Alive() and SpikeGmod.Catch and SpikeGmod.Catch.WaterNetHit then
      r.bodies = (r.bodies or 0) + 1
      SpikeGmod.Catch.WaterNetHit(ply, Vector(out.body.x, out.body.y, out.body.z), out.body.r, r.done)
    end
    if out.gone then remove(ply) end
  end

  local last = nil
  hook.Add("Think", "spikegmod_waternet", function()
    local tick = math.floor(CurTime() * 30)
    if last == nil then last = tick end
    local n = math.min(tick - last, 4)
    last = tick
    for _ = 1, n do
      for _, ply in ipairs(player.GetAll()) do
        if M.Swimming(ply) and ply:Alive() then
          local r3 = ply:KeyDown(IN_RELOAD)
          local shot = r3 and not ply.SpikeWNR3 and M.Shoot(ply)      -- Shoot runs the new net's first tick itself
          if not shot and M.nets[ply] then M.Tick(ply) end
          ply.SpikeWNR3 = r3
        else
          ply.SpikeWNR3 = IsValid(ply) and ply:KeyDown(IN_RELOAD) or false
          -- vanilla only steps (and draws) the net while Spike swims; out of the water it is taken away (CHOICE)
          if M.nets[ply] then remove(ply) end
        end
      end
    end
  end)
  hook.Add("PlayerDisconnected", "spikegmod_waternet", remove)
  hook.Add("PlayerSpawn", "spikegmod_waternet", remove)

  -- Test bridge snapshot.
  function M.Debug(ply)
    local r = M.nets[ply]
    return {swimming = M.Swimming(ply), out = r ~= nil, t = r and r.n.t or 0, bodies = r and r.bodies or 0,
            caught = ply:GetNWInt("MonkeyCatches", 0)}
  end
  return M
end

-- ============================================================================================ client
-- Swim loop (vanilla 0x80068BC0, 2-D for Spike himself; other players: the 3-D fade, CHOICE as the gadget loops):
-- 115 (stroke) or 63 (fast stroke, R1/R2 held in anim 71), two looped keys each. The local player's R1/R2 is his
-- jump key; for other players the fast stroke is told by speed (CHOICE: above the midpoint of the vanilla stroke 21
-- and dash 32 PSX per tick).
M.FAST_SPEED = (21 + 32) / 2 * 7.5       -- GMod units per second
local loops = setmetatable({}, {__mode = "k"})
local cvSound

local function stopLoop(st)
  for _, h in ipairs(st.h or {}) do h:Stop() end
  st.h, st.kind = nil, nil
end

local function swimSound(ply, now)
  local st = loops[ply]
  if not st then st = {}; loops[ply] = st end
  local mv = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
  local kind = nil
  if mv and ply:Alive() and not (cvSound and not cvSound:GetBool()) then
    local v = ply:GetVelocity()
    local fast
    if ply == LocalPlayer() then fast = ply:KeyDown(IN_JUMP) else fast = v:Length() > M.FAST_SPEED end
    kind = W.swimLoop(mv.anim, fast, (math.abs(v.x) + math.abs(v.y) + math.abs(v.z)) / 7.5)
  end
  if kind ~= st.kind then
    stopLoop(st)
    local SE = SpikeGmod.SoundEvents
    if kind and SE and SE.LoopStart then
      st.h = {}
      for _, name in ipairs(W.LOOP_SOUNDS[kind]) do
        local h = SE.LoopStart(name, {ent = ply, self2d = ply == LocalPlayer()})
        if h then st.h[#st.h + 1] = h end
      end
    end
    st.kind = kind
  else
    for _, h in ipairs(st.h or {}) do h:Update() end
  end
end

-- Air warning 35 (EXE 0x80061450..0x800614C4): Spike's own, 2-D; only the local player hears his (CHOICE: vanilla has
-- one Spike). Air from the movement core (networked flags, movement.lua Debug).
local lastAirTick = -1
local function airWarn(ply)
  local tick = math.floor(CurTime() * 30)
  if tick == lastAirTick then return end
  lastAirTick = tick
  local mv = SpikeGmod.Movement
  local d = mv and mv.Debug and mv.Debug(ply)
  local core = SpikeGmod.MoveCore
  if not d or not d.air or not core or not core.airWarn then return end
  if (d.anim == "swim_idle" or d.anim == "swim") and core.airWarn(d.air, tick) then
    local SE = SpikeGmod.SoundEvents
    if SE and SE.Play then SE.Play("spike_air_warn", {ent = ply, self2d = true}) end
  end
end

hook.Add("Think", "spikegmod_waternet_sounds", function()
  if cvSound == nil and GetConVar then cvSound = GetConVar("spike_sound") or false end
  local now = CurTime()
  for _, ply in ipairs(player.GetAll()) do
    if M.Swimming(ply) then swimSound(ply, now)
    elseif loops[ply] then stopLoop(loops[ply]); loops[ply] = nil end
  end
  local lp = LocalPlayer()
  if IsValid(lp) and M.Swimming(lp) and lp:Alive() then airWarn(lp) end
end)

return M
