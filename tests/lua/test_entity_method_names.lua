-- Scripted entities/weapons must not define methods named like engine Entity methods: the engine's C function wins
-- (spike_rccar_car had ENT:Input, so every tick called Entity:Input and errored; fixed 2026-12-10).
local T = {}
local ENGINE = {"Input", "Fire", "Spawn", "Remove", "Ignite", "Extinguish", "SetPos", "GetPos", "SetAngles",
  "GetAngles", "EmitSound", "StopSound", "SetModel", "GetModel", "Health", "SetHealth", "Visible", "Activate",
  "Respawn", "TakeDamage", "SetVelocity", "GetVelocity", "SetParent", "GetParent", "SetOwner", "GetOwner",
  "DrawModel", "SetColor", "GetColor", "IsValid", "EntIndex", "GetClass", "SetNoDraw", "GetNoDraw"}
function T.no_engine_method_names_in_ents_or_sweps()
  local bad = {}
  for _, dir in ipairs({"entities", "weapons"}) do
    local p = io.popen('dir /b "addon\\spikegmod\\lua\\' .. dir .. '\\*.lua" 2>nul || ls addon/spikegmod/lua/' .. dir .. '/*.lua')
    for f in p:lines() do
      local path = f:find("/") and f or ("addon/spikegmod/lua/" .. dir .. "/" .. f)
      local src = assert(io.open(path)):read("*a")
      for _, n in ipairs(ENGINE) do
        if src:find("function ENT:" .. n .. "%(") or src:find("function SWEP:" .. n .. "%(") then bad[#bad + 1] = path .. " " .. n end
      end
    end
    p:close()
  end
  assert(#bad == 0, "engine method names overridden: " .. table.concat(bad, ", "))
end
return T
