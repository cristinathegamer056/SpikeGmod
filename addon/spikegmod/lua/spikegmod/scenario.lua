-- Feel-test scenarios (docs/FEELTEST.md). Shared: the server runs the commands, the client draws the debug overlay.
--   spike_scenario <flee|reach|sneak|calm|fight|clear>   admin / listen-server host only. Clears all Pipo Monkeys and spawns
--                                             the layout (core/scenarios.lua) around you.
--   spike_scenario_reset                      puts you back where the last scenario started and spawns it again.
--   spike_monkey_debug 0/1                    overlay: distance to the nearest monkey and what its brain sees.
local S = SpikeGmod.Scenarios

if CreateConVar then
  CreateConVar("spike_monkey_debug", "0", {FCVAR_REPLICATED, FCVAR_NOTIFY},
    "Show the distance to the nearest Pipo Monkey and its state (1) or not (0).")
end
function SpikeGmod.MonkeyDebugOn()
  local cv = GetConVar("spike_monkey_debug")
  return cv ~= nil and cv:GetBool()
end

if SERVER then
  local last -- {name, pos, yaw}

  local function allowed(ply)
    if not IsValid(ply) then return true end -- server console
    return ply:IsAdmin() or ply:IsSuperAdmin() or (ply.IsListenServerHost and ply:IsListenServerHost())
  end

  local function clearMonkeys()
    for _, e in ipairs(ents.GetAll()) do
      if IsValid(e) and (e.SpikeMonkey == true or e:GetClass() == "spike_attack_shot") then e:Remove() end
    end
  end

  local function ground(x, y, z)
    local t = util.TraceLine({start = Vector(x, y, z + 64), endpos = Vector(x, y, z - 512),
                              mask = MASK_PLAYERSOLID_BRUSHONLY})
    return t.Hit and t.HitPos or Vector(x, y, z)
  end

  -- Spawns `name` around pos/yaw. Returns the spawned entities (in layout order).
  function SpikeGmod.SpawnScenario(name, pos, yaw)
    local list = S.layout(name)
    if not list then return nil end
    clearMonkeys()
    local out = {}
    for i, e in ipairs(list) do
      local x, y, myaw = S.place({x = pos.x, y = pos.y, z = pos.z}, yaw, e)
      local ent = ents.Create(e.cls or "spike_monkey")
      if IsValid(ent) then
        ent.Profile = e.profile
        ent.Stay = e.stay     -- holds its place when calm (no vanilla walks), so the layout's distances stay put
        ent:SetPos(ground(x, y, pos.z))
        ent:SetAngles(Angle(0, myaw, 0))
        ent:Spawn()
        if IsValid(ent) then
          if e.passive then ent.NearestPlayer = function() return nil end end
          ent:SetNWString("SpikeTag", e.tag)
          ent.SpikeScenario = name
          out[i] = ent
        end
      end
    end
    return out
  end

  local function run(ply, name)
    if not allowed(ply) then
      if IsValid(ply) then ply:ChatPrint("spike_scenario: admins / the listen-server host only") end
      return
    end
    if name == "clear" then clearMonkeys(); last = nil; return end
    if not S.layout(name) then
      local msg = "spike_scenario: unknown name '" .. tostring(name) .. "' (" .. table.concat(S.NAMES, ", ") .. ", clear)"
      if IsValid(ply) then ply:ChatPrint(msg) else print(msg) end
      return
    end
    if not IsValid(ply) then print("spike_scenario: run it from a player (it uses your position)") return end
    local pos, yaw = ply:GetPos(), ply:EyeAngles().y
    last = {name = name, pos = pos, yaw = yaw}
    SpikeGmod.SpawnScenario(name, pos, yaw)
    ply:ChatPrint("spike_scenario " .. name .. ": see docs/FEELTEST.md. spike_scenario_reset to repeat.")
  end

  concommand.Add("spike_scenario", function(ply, _, args) run(ply, args[1]) end, function(cmd)
    local out = {}
    for _, n in ipairs(S.NAMES) do out[#out + 1] = cmd .. " " .. n end
    out[#out + 1] = cmd .. " clear"
    return out
  end, "Feel test: clear the Pipo Monkeys and spawn a layout around you (flee, reach, sneak, calm, fight, clear).")

  concommand.Add("spike_scenario_reset", function(ply)
    if not allowed(ply) then return end
    if not last then
      if IsValid(ply) then ply:ChatPrint("spike_scenario_reset: run spike_scenario <name> first") end
      return
    end
    if IsValid(ply) then
      ply:SetPos(last.pos)
      ply:SetEyeAngles(Angle(0, last.yaw, 0))
      ply:SetVelocity(-ply:GetVelocity())
    end
    SpikeGmod.SpawnScenario(last.name, last.pos, last.yaw)
  end, nil, "Feel test: back to where the last spike_scenario started, monkeys respawned.")
end

if CLIENT then
  -- 1 PSX unit = 0.25 GMod units, shown both ways so numbers match research/NOTES.md.
  hook.Add("HUDPaint", "spikegmod_monkey_debug", function()
    if not SpikeGmod.MonkeyDebugOn() then return end
    local lp = LocalPlayer()
    if not IsValid(lp) then return end
    local me = lp:GetPos()
    local best, bestD
    for _, e in ipairs(ents.GetAll()) do
      if IsValid(e) and e.SpikeMonkey == true then
        local d = me:Distance(e:GetPos())
        if not bestD or d < bestD then best, bestD = e, d end
        local sp = (e:GetPos() + Vector(0, 0, 70)):ToScreen()
        if sp.visible then
          draw.SimpleText(string.format("%s %.0f", e:GetNWString("SpikeTag", ""), d), "DermaDefault", sp.x, sp.y,
            color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM)
        end
      end
    end
    local y = ScrH() * 0.6
    local line = best and string.format("nearest monkey %s: %.0f u (%.0f PSX)", best:GetNWString("SpikeTag", "?"),
      bestD, bestD / 0.25) or "no monkeys"
    draw.SimpleText(line, "DermaLarge", 20, y, color_white)
    if best then
      draw.SimpleText(best:GetNWString("SpikeDbg", ""), "DermaDefaultBold", 20, y + 34, color_white)
    end
  end)
end
