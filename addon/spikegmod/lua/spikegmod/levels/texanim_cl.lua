-- Ape Escape level maps: scrolling textures (smoke, flames), client only. Offsets come from SpikeGmod.Levels.texOffset
-- (movers.lua); applied as the material's $basetexturetransform. Called from the loader on ae_* maps.
local L = SpikeGmod.Levels
local M = {}

-- data: the per-map table (movers.lua header). Hooks a Think that animates every texanim (scroll, flip).
function M.start(data)
  local mats = {}
  for i, a in ipairs(data.texanims) do
    local m = Material(a.material)
    if m and not m:IsError() then mats[i] = m end
  end
  local t0 = CurTime()
  local mtx = Matrix()
  hook.Add("Think", "SpikeGmod_LevelTexAnim", function()
    local t = CurTime() - t0
    for i, a in ipairs(data.texanims) do
      local m = mats[i]
      if m then
        local u, v
        if a.kind == "flip" then u, v = L.flipOffset(a, t) else u, v = L.texOffset(a, t) end
        mtx:SetTranslation(Vector(u, v, 0))
        m:SetMatrix("$basetexturetransform", mtx)
      end
    end
  end)
end

return M
