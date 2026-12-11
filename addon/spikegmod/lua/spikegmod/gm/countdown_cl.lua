-- CLIENT glue of the vanilla 3-2-1 for the Spike gamemodes ([helper/race]; logic spikegmod/gm/countdown.lua). Spike
-- Race uses it; Monkey Hunt still has its own copy of the same glue (cl_init.lua / cl_hud.lua, tested by
-- test_mh_count.lua) and can switch to this one later.
--   local CD = include("spikegmod/gm/countdown_cl.lua").new(Count)
--   CD:sounds(state, key, countdownEnd, now)   every frame: plays the beeps / start sound once each (2-D)
--   CD:draw(left)                              HUDPaint: the "3" "2" "1" "START!" sprites; false = no atlas built
local M = {}
M.__index = M

function M.new(Count) return setmetatable({C = Count, st = {}, key = nil, te = nil}, M) end

-- state: the gamemode's state name ("countdown" while counting, then "racing" / "playing"); key: one id per countdown;
-- te: the networked countdown end (server CurTime). Returns the names played.
function M:sounds(state, key, te, now, playingName)
  local names = {}
  if state == "countdown" and te then
    self.key, self.te = key, te
    names = self.C.step(self.st, key, te - now)
  elseif self.key then
    -- the server can switch before this client's clock reached the end: finish the last countdown
    if state == (playingName or "racing") then names = self.C.step(self.st, self.key, math.min(0, self.te - now)) end
    self.key = nil
  end
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  for _, name in ipairs(names) do
    if SE and SE.Play then SE.Play(name, {self2d = true}) end
  end
  return names
end

-- The end time of the last countdown (the "START!" sprite's tail is drawn after it).
function M:lastEnd() return self.te end

local mat
local function material()
  if mat == nil then
    mat = Material("spikegmod/hud/countdown")
    if mat:IsError() then mat = false end
  end
  return mat
end

-- Draw the sprite for `left` seconds to the start. Returns false when the atlas is not built (draw your own text).
function M:draw(left)
  local C, m = self.C, material()
  if not m then return false end
  local digit, age = C.sprite_at(left)
  if not digit then return true end
  local k = ScrH() / C.FRAME_H
  surface.SetMaterial(m)
  for _, q in ipairs(C.quads(digit, age)) do
    local g = math.min(255, q.grey * 2)
    surface.SetDrawColor(g, g, g, 255)
    local w, h = q.w * k, q.h * k
    surface.DrawTexturedRectUV(ScrW() / 2 - w / 2, ScrH() / 2 - h / 2, w, h, q.u / 256, 0, (q.u + q.uw) / 256,
      C.H / 32)
  end
  return true
end

return M
