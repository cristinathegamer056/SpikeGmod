-- Spike Race HUD (docs/RACE.md "HUD"). Draws only what the server sent (SR.CL state, SR.Live positions).
-- Top centre: race clock, the next gate's distance and height hint (the arrow is 3D, cl_world.lua).
-- Right: your position, big.
-- Left: everyone's live position. Centre: the vanilla 3-2-1 sprites (shared countdown), results.
-- Plain GMod text (CHOICE / GUESS layout): vanilla's race HUD pieces are listed in docs/RACE.md "Vanilla".
local R = SR.Race

surface.CreateFont("SRHuge", {font = "Roboto", size = 96, weight = 900})
surface.CreateFont("SRBig", {font = "Roboto", size = 56, weight = 800})
surface.CreateFont("SRMid", {font = "Roboto", size = 28, weight = 700})
surface.CreateFont("SRSmall", {font = "Roboto", size = 20, weight = 500})

local WHITE, SHADOW, GOLD, GREY = Color(255, 255, 255), Color(0, 0, 0, 200), Color(255, 210, 60), Color(170, 170, 170)
local POS_COL = {Color(255, 210, 60), Color(220, 220, 235), Color(220, 150, 90)}
local function text(s, font, x, y, col, ax, ay)
  draw.SimpleTextOutlined(s, font, x, y, col or WHITE, ax or TEXT_ALIGN_CENTER, ay or TEXT_ALIGN_TOP, 2, SHADOW)
end
-- {{text, font, ...}, ...} -> {{w, h}, ...} (the 2 px outline on both sides counted in the width)
local function textSizes(lines)
  local out = {}
  for i, ln in ipairs(lines) do
    surface.SetFont(ln[2])
    local w, h = surface.GetTextSize(ln[1])
    out[i] = {w + 4, h}
  end
  return out
end
local function myId() local lp = LocalPlayer() return IsValid(lp) and SR.PlayerId(lp) or "" end
local function nameOf(id) return tostring(((SR.CL or {}).names or {})[id] or id) end

-- my live row: {id, cp, dist, fin, out}, my position
local function mine()
  local id = myId()
  for i, row in ipairs((SR.Live or {}).o or {}) do if row[1] == id then return row, i end end
  return nil
end

-- ------------------------------------------------------------------------------------------------ lobby
local function drawLobby(cl)
  local lp = LocalPlayer()
  local x, y = ScrW() / 2, ScrH() * 0.06
  text(cl.building and "Spike Race: building a random course..." or "Spike Race: lobby", "SRMid", x, y)
  local s = cl.set or R.DEFAULTS
  text(string.format("Next race: %d checkpoints + finish, %s, %s, %s, %s", s.checkpoints or 0,
    R.length_label(s.length or 0), s.rings and ((s.ring_count or 0) .. " speed rings") or "no speed rings",
    R.GADGET_NAMES[s.gadgets] or "?", string.format("%d s for the others after the winner", R.FINISH_GRACE)),
    "SRSmall", x, y + 34)
  text(IsValid(lp) and SR.IsHost(lp) and "F1 or !race: race menu (you are the host)"
    or "F1 or !race: race settings. The host starts the race.", "SRSmall", x, y + 58)
  if type(cl.best) == "table" then
    text(string.format("Record for these settings: %s by %s", R.clock(cl.best.time), tostring(cl.best.name)),
      "SRSmall", x, y + 82, GOLD)
  end
  if cl.content == false then
    text("The Spike models are not installed: build the addon from your own disc first (README).", "SRSmall", x,
      y + 106, Color(255, 120, 90))
  elseif cl.nav == false then
    text("No navmesh on this map: courses follow traced paths near the spawn points. The host can generate one.",
      "SRSmall", x, y + 106, Color(255, 200, 120))
  end
end

-- ------------------------------------------------------------------------------------------------ racing
local function drawPositions(cl, x, y)
  local live = (SR.Live or {}).o or {}
  local me = myId()
  for i, row in ipairs(live) do
    if i > 12 then text(string.format("... %d more", #live - 12), "SRSmall", x, y, GREY, TEXT_ALIGN_LEFT) break end
    local done = row[4] >= 0
    local line = string.format("%s  %s", R.ordinal(i), nameOf(row[1]))
    local right = done and R.clock(row[4]) or (row[5] == 1 and "out" or string.format("%d/%d", row[2], cl.ncp or 0))
    local col = row[1] == me and GOLD or (row[5] == 1 and GREY or WHITE)
    text(line, "SRSmall", x, y, col, TEXT_ALIGN_LEFT)
    text(right, "SRSmall", x + 260, y, col, TEXT_ALIGN_RIGHT)
    y = y + 22
  end
end

local function drawRacing(cl)
  local x = ScrW() / 2
  local now = CurTime()
  local row, pos = mine()
  local done = row and row[4] >= 0
  local elapsed = done and row[4] or math.max(0, now - (cl.ts or now))
  text(R.clock(elapsed), "SRBig", x, ScrH() * 0.04, done and GOLD or WHITE)
  if not done and cl.te and cl.te > 0 then   -- someone finished: the rest have R.FINISH_GRACE s
    local left = cl.te - now
    text("Finish closes in " .. R.clock(math.max(0, left)), "SRMid", x, ScrH() * 0.04 + 58,
      left <= 10 and Color(255, 90, 80) or GOLD)
  end
  if row and not done and row[5] ~= 1 then
    local k = row[2] + 1
    local c = cl.course
    local g = c and c.g and c.g[k + 1]
    local lp = LocalPlayer()
    if g and IsValid(lp) then
      -- the arrow itself is 3D, above Spike (cl_world.lua, core/sr_arrow.lua): here its gate, distance and height
      local p = lp:GetPos()
      local ay = ScrH() * 0.04 + 110
      local dist = row[3] >= 0 and row[3] or math.floor(math.sqrt((g[1] - p.x) ^ 2 + (g[2] - p.y) ^ 2))
      text(string.format("%s  %d u", k == (cl.ncp or 0) and "Finish" or ("Checkpoint " .. k), dist), "SRSmall", x, ay)
      local hint = SR.Arrow.hint(g[3] - p.z)   -- "↑ 120 u" / "↓ 120 u" past 64 u up / down
      if hint then text(hint, "SRSmall", x, ay + 24, g[3] > p.z and Color(140, 220, 255) or Color(255, 170, 110)) end
    end
  end
  if pos then
    -- [helper/racehud] the position block keeps clear of the vanilla gadget cross / slingback panel (top right):
    -- core/hud_layout.lua corner_block around SpikeGmod.HudAvoidRects() (hud.lua)
    local col = POS_COL[pos] or WHITE
    local lines = {{R.ordinal(pos), "SRHuge", col}, {string.format("of %d", #((SR.Live or {}).o or {})), "SRMid", col}}
    if row then lines[3] = {string.format("Gates %d / %d", row[2], cl.ncp or 0), "SRMid", WHITE} end
    local avoid = SpikeGmod and SpikeGmod.HudAvoidRects and SpikeGmod.HudAvoidRects() or {}
    local block = SpikeGmod.HudLayout.corner_block(textSizes(lines), ScrW(), ScrH(), avoid)
    for i, ln in ipairs(lines) do
      text(ln[1], ln[2], block.lines[i][1], block.lines[i][2], ln[3], TEXT_ALIGN_RIGHT)
    end
  else
    text("Watching the race (you join the next one)", "SRMid", x, ScrH() * 0.80, GREY)
  end
  -- [helper/racelist] the positions list starts below the vanilla cookie stack (top left) when they would overlap
  local nrows = math.min(#((SR.Live or {}).o or {}), 13)
  local avoidL = SpikeGmod and SpikeGmod.HudAvoidRectsLeft and SpikeGmod.HudAvoidRectsLeft() or {}
  drawPositions(cl, 24, SpikeGmod.HudLayout.below_avoid(24, ScrH() * 0.30, 260, nrows * 22, avoidL))
  if done then text("FINISHED! " .. R.ordinal(pos or 0), "SRBig", x, ScrH() * 0.30, GOLD) end
  -- boost streaks (CHOICE look; the boost itself is the vanilla ring's, spikegmod/gm/boost.lua)
  if SR.BoostAt and now - SR.BoostAt < SR.Boost.DURATION then
    local f = 1 - (now - SR.BoostAt) / SR.Boost.DURATION
    surface.SetDrawColor(255, 220, 140, 90 * f)
    for i = 1, 14 do
      local a = i / 14 * math.pi * 2 + now * 3
      local r0, r1 = ScrH() * 0.38, ScrH() * (0.46 + 0.05 * math.sin(i + now * 9))
      surface.DrawLine(x + math.cos(a) * r0, ScrH() / 2 + math.sin(a) * r0, x + math.cos(a) * r1,
        ScrH() / 2 + math.sin(a) * r1)
    end
  end
end

-- ------------------------------------------------------------------------------------------------ results
local function drawResults(cl)
  local r = cl.res
  if type(r) ~= "table" then return end
  local w, h = math.min(720, ScrW() - 40), math.min(560, ScrH() - 80)
  local x0, y0 = (ScrW() - w) / 2, (ScrH() - h) / 2
  draw.RoundedBox(8, x0, y0, w, h, Color(0, 0, 0, 200))
  local x, y = ScrW() / 2, y0 + 14
  text(R.announce(r), "SRMid", x, y, GOLD)
  y = y + 40
  if r.new_best then text("New record for this map and course settings!", "SRMid", x, y, GOLD) y = y + 32
  elseif r.new_session then text("Best time of the session!", "SRMid", x, y, GOLD) y = y + 32 end
  if type(r.best) == "table" then
    text(string.format("Record: %s by %s (%s)", R.clock(r.best.time), tostring(r.best.name), tostring(r.best.date or "")),
      "SRSmall", x, y)
    y = y + 22
  end
  if type(r.session_best) == "table" then
    text(string.format("Session best: %s by %s", R.clock(r.session_best.time), tostring(r.session_best.name)),
      "SRSmall", x, y)
    y = y + 22
  end
  y = y + 10
  for _, row in ipairs(r.rows or {}) do
    if y > y0 + h - 30 then break end
    local col = row.id == myId() and GOLD or (row.dnf and GREY or WHITE)
    text(string.format("%s   %s", R.ordinal(row.pos), tostring(row.name)), "SRSmall", x0 + 40, y, col, TEXT_ALIGN_LEFT)
    local right = row.time and R.clock(row.time) or (row.left and "left" or string.format("DNF (%d/%d)", row.cp or 0,
      r.ncp or 0))
    text(right, "SRSmall", x0 + w - 40, y, col, TEXT_ALIGN_RIGHT)
    y = y + 24
  end
  text(string.format("Back to the lobby in %d s", math.ceil(math.max(0, (cl.te or 0) - CurTime()))), "SRSmall", x,
    y0 + h - 26)
end

hook.Add("HUDPaint", "spikerace_hud", function()
  local cl = SR.CL
  if not cl then return end
  if cl.s == "lobby" then drawLobby(cl)
  elseif cl.s == "countdown" then
    if not SR.CD:draw((cl.te or 0) - CurTime()) then
      local left = math.ceil((cl.te or 0) - CurTime())
      text(left > 0 and tostring(left) or "START!", "SRHuge", ScrW() / 2, ScrH() * 0.35, GOLD, TEXT_ALIGN_CENTER,
        TEXT_ALIGN_CENTER)
    end
    drawPositions(cl, 24, ScrH() * 0.30)
  elseif cl.s == "racing" then
    local te = SR.CD:lastEnd()
    if te and CurTime() - te < 1 then SR.CD:draw(te - CurTime()) end   -- START! tail
    drawRacing(cl)
  elseif cl.s == "results" then
    -- [helper/victory] the results wait for a victory still playing (its pose and "wins!" line, spikegmod/victory.lua)
    if not (SpikeGmod and SpikeGmod.Victory and SpikeGmod.Victory.Busy and SpikeGmod.Victory.Busy()) then drawResults(cl) end
  end
  if cl.gen then
    text(R.navgen_label(cl.gent and (CurTime() - cl.gent) or 0), "SRMid", ScrW() / 2, ScrH() * 0.42,
      Color(255, 200, 120))
  end
  if cl.msg and cl.msg ~= "" and cl.s == "racing" and RealTime() - (SR.RacingSince or 0) < 12 then   -- CHOICE 12 s
    text(cl.msg, "SRSmall", ScrW() / 2, ScrH() - 140, Color(255, 200, 120))
  end
end)
