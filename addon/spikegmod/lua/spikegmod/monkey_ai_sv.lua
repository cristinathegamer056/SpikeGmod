-- [helper/monkeyai] Improved monkey AI, the GMod side (core/monkey_ai.lua has the rules; NOT VANILLA, ConVar
-- spike_monkey_ai, defined in entities/spike_monkey.lua). Server: noise events reach the monkeys that can hear them
-- (event-driven: one distance check per live monkey, one wall trace only when it decides), from Spike / Jake players'
-- steps and landings, gadget swings and shots, the RC car's motor and blast, and explosions. Client: the debug view
-- (spike_monkey_debug 1, admins only): hearing rings and each monkey's last known spot.
local AI = SpikeGmod.MonkeyAI

local function aiOn()
  local cv = GetConVar("spike_monkey_ai")
  return cv == nil or cv:GetBool()
end
local function debugOn() return SpikeGmod.MonkeyDebugOn and SpikeGmod.MonkeyDebugOn() end

if SERVER then
  util.AddNetworkString("spikegmod_monkey_noise")
  SpikeGmod.MonkeyRegistry = SpikeGmod.MonkeyRegistry or {}
  local EAR_Z, SRC_Z = 32, 16   -- trace heights above the monkey's feet / the noise (u, CHOICE)

  -- A noise of `kind` (core/monkey_ai.lua NOISE) at pos; src = the entity making it (not told about it). Returns the
  -- number of monkeys that heard it.
  function SpikeGmod.MonkeyNoise(pos, kind, src)
    if not aiOn() or not pos then return 0 end
    local r = AI.noise_radius(kind)
    if not r then return 0 end
    local n = 0
    local reg = SpikeGmod.MonkeyRegistry
    for m in pairs(reg) do
      if not IsValid(m) then
        reg[m] = nil
      elseif m ~= src and m.Hear and not m:GetCaught() then
        local mp = m:GetPos()
        local d = mp:Distance(pos)
        if d <= r then
          local blocked = false
          if AI.needs_trace(d, kind) then
            local tr = util.TraceLine({start = pos + Vector(0, 0, SRC_Z), endpos = mp + Vector(0, 0, EAR_Z),
                                       mask = MASK_SOLID_BRUSHONLY})
            blocked = tr.Hit
          end
          local level = AI.hear(d, kind, blocked)
          if level then
            m:Hear({kind = kind, level = level, pos = {x = pos.x, y = pos.y, z = pos.z}, dist = d})
            n = n + 1
          end
        end
      end
    end
    if debugOn() then
      local admins = {}
      for _, p in ipairs(player.GetAll()) do if p:IsAdmin() then admins[#admins + 1] = p end end
      if #admins > 0 then
        net.Start("spikegmod_monkey_noise")
        net.WriteVector(pos); net.WriteFloat(r); net.WriteString(kind); net.WriteUInt(n, 8)
        net.Send(admins)
      end
    end
    return n
  end

  local function isSpike(ply)
    return IsValid(ply) and ply:IsPlayer() and ply:Alive() and SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply)
  end
  local function noise(ply, kind) if isSpike(ply) then SpikeGmod.MonkeyNoise(ply:GetPos(), kind, ply) end end

  -- Steps, swings and the RC car motor: polled every POLL s (steps every other poll).
  local POLL = 0.1
  local tick = 0
  timer.Create("spikegmod_monkey_ai", POLL, 0, function()
    if not aiOn() or next(SpikeGmod.MonkeyRegistry) == nil then return end
    tick = tick + 1
    for _, ply in ipairs(player.GetAll()) do
      if isSpike(ply) then
        if tick % 2 == 0 and ply:OnGround() then
          local st = SpikeGmod.Movement and SpikeGmod.Movement.State and SpikeGmod.Movement.State(ply)
          local k = AI.step_noise(st and st.anim, ply:GetVelocity():Length2D(), ply:Crouching())
          if k then SpikeGmod.MonkeyNoise(ply:GetPos(), k, ply) end
        end
        local serial = ply:GetNWInt("SpikeSwingSerial", 0)
        if serial ~= (ply.SpikeAISwing or 0) then
          ply.SpikeAISwing = serial
          local kind = ply:GetNWString("SpikeSwingKind", "")
          if kind ~= "" then noise(ply, kind == "net" and "swing_net" or "swing_club") end
        end
      end
    end
    if SpikeGmod.RCCars then
      for _, car in ipairs(SpikeGmod.RCCars()) do
        local p = car:GetPos()
        local last = car.SpikeAILast
        car.SpikeAILast = p
        if tick % 2 == 0 and last and p:Distance2D(last) > 3 then SpikeGmod.MonkeyNoise(p, "rccar_motor", car) end
      end
    end
  end)

  hook.Add("OnPlayerHitGround", "spikegmod_monkey_ai", function(ply, inWater, onFloater, speed)
    if not inWater then noise(ply, AI.land_noise(speed)) end
  end)
  hook.Add("SpikePunchHit", "spikegmod_monkey_ai", function(ply) noise(ply, "punch") end)
  hook.Add("SpikeSlingFired", "spikegmod_monkey_ai", function(ply) noise(ply, "sling_shot") end)
  hook.Add("SpikeHoopDash", "spikegmod_monkey_ai", function(ply) noise(ply, "hoop") end)
  hook.Add("SpikeWaterNetShot", "spikegmod_monkey_ai", function(ply) noise(ply, "swing_net") end)
  hook.Add("SpikeFlyerRumble", "spikegmod_monkey_ai", function(ply)
    if (ply.SpikeAIFly or 0) > CurTime() then return end   -- at most every 0.3 s (CHOICE)
    ply.SpikeAIFly = CurTime() + 0.3
    noise(ply, "flyer")
  end)
  hook.Add("EntityRemoved", "spikegmod_monkey_ai", function(ent)
    if IsValid(ent) and ent.SpikeRCCar == true and ent.gone then SpikeGmod.MonkeyNoise(ent:GetPos(), "rccar_blast", ent) end
  end)
  local lastBlast = {t = 0}
  hook.Add("EntityTakeDamage", "spikegmod_monkey_ai_blast", function(ent, dmg)
    if not dmg:IsExplosionDamage() then return end
    local p = dmg:GetDamagePosition()
    local now = CurTime()
    if lastBlast.p and now - lastBlast.t < 0.2 and lastBlast.p:Distance(p) < 100 then return end   -- one blast once
    lastBlast.p, lastBlast.t = p, now
    SpikeGmod.MonkeyNoise(p, "explosion", nil)
  end)
end

if CLIENT then
  local rings = {}
  net.Receive("spikegmod_monkey_noise", function()
    local p, r, kind, n = net.ReadVector(), net.ReadFloat(), net.ReadString(), net.ReadUInt(8)
    rings[#rings + 1] = {p = p, r = r, kind = kind, n = n, t = CurTime()}
    if #rings > 64 then table.remove(rings, 1) end
  end)
  local RING_LIFE = 1.0
  local function circle(p, r, col)
    local seg, prev = 32, nil
    for i = 0, seg do
      local a = i / seg * math.pi * 2
      local q = p + Vector(math.cos(a) * r, math.sin(a) * r, 4)
      if prev then render.DrawLine(prev, q, col, true) end
      prev = q
    end
  end
  hook.Add("PostDrawTranslucentRenderables", "spikegmod_monkey_ai_debug", function(depth, sky)
    if sky or not debugOn() then return end
    local lp = LocalPlayer()
    if not (IsValid(lp) and lp:IsAdmin()) then return end
    local now = CurTime()
    for i = #rings, 1, -1 do
      local g = rings[i]
      local age = now - g.t
      if age > RING_LIFE then table.remove(rings, i)
      else
        local a = 255 * (1 - age / RING_LIFE)
        circle(g.p, g.r, Color(255, 200, 40, a))
        circle(g.p, g.r * AI.WALL_FACTOR, Color(255, 120, 40, a))
      end
    end
    for _, e in ipairs(ents.GetAll()) do
      if IsValid(e) and e.SpikeMonkey == true then
        local k = e:GetNWVector("SpikeAILast", Vector(0, 0, -32768))
        if k.z > -30000 then
          render.DrawLine(e:GetPos() + Vector(0, 0, 40), k + Vector(0, 0, 8), Color(255, 60, 60), true)
          render.DrawWireframeBox(k, Angle(0, 0, 0), Vector(-8, -8, 0), Vector(8, 8, 16), Color(255, 60, 60), true)
        end
      end
    end
  end)
end
