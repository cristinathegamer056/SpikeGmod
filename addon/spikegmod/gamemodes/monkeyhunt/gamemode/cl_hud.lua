-- Monkey Hunt HUD (NOT VANILLA, docs/MONKEYHUNT.md). Draws only what the server sent (MH.CL, cl_init.lua).
-- Top centre: timer, monkeys left, your count, team / co-op totals (clean GMod HUD; positions GUESS, below the
-- vanilla chip counter's spot). Bottom right: the vanilla monkey row (hud_layout.lua + the disc's monkey icons) with
-- one icon per monkey of the round. Centre: countdown, results.
local R = MH.Round

surface.CreateFont("MHBig", {font = "Roboto", size = 64, weight = 800})
surface.CreateFont("MHMid", {font = "Roboto", size = 30, weight = 700})
surface.CreateFont("MHSmall", {font = "Roboto", size = 20, weight = 500})

local WHITE, SHADOW, GOLD = Color(255, 255, 255), Color(0, 0, 0, 200), Color(255, 210, 60)
local function text(s, font, x, y, col, ax, ay)
  draw.SimpleTextOutlined(s, font, x, y, col or WHITE, ax or TEXT_ALIGN_CENTER, ay or TEXT_ALIGN_TOP, 2, SHADOW)
end

local function myId() local lp = LocalPlayer() return IsValid(lp) and MH.PlayerId(lp) or "" end
local function remaining(cl) return math.max(0, (cl.te or 0) - CurTime()) end

-- ------------------------------------------------------------------------------------- vanilla monkey row
local rowMat
local function rowMaterial()
  if rowMat == nil then
    rowMat = Material("spikegmod/hud/monkey_icons")
    if rowMat:IsError() then rowMat = false end
  end
  return rowMat
end

local function drawRow(cl)
  local L = SpikeGmod and SpikeGmod.HudLayout
  local m = rowMaterial()
  if not L or not m then return false end
  if SpikeGmod.HudHidden and SpikeGmod.HudHidden() then return true end
  local n, c = R.row_icons(cl.placed, cl.left, L.MAX_ICONS)
  if n == 0 then return true end
  local cvs = GetConVar("spike_hud_scale")
  local cva = GetConVar("spike_hud_anchor")
  local rects = L.monkey_row(n, c, ScrW(), ScrH(), 0, {anchor = cva and cva:GetString() or "edge",
    scale = math.Clamp(cvs and cvs:GetFloat() or 1, 0.25, 4), lift = 0})
  local frame = L.anim_frame(math.floor(CurTime() / L.TICK))
  surface.SetMaterial(m)
  surface.SetDrawColor(255, 255, 255, 255)
  render.PushFilterMag(TEXFILTER.POINT)
  render.PushFilterMin(TEXFILTER.POINT)
  for _, r in ipairs(rects) do
    local u0, v0, u1, v1 = L.uv(r.caught, frame)
    surface.DrawTexturedRectUV(r.x, r.y, r.w, r.h, u0, v0, u1, v1)
  end
  render.PopFilterMin()
  render.PopFilterMag()
  return true
end

-- ------------------------------------------------------------------------------------- panels
local function drawRoundInfo(cl)
  local y0 = ScrH() * 0.10
  local rs = cl.rs or {}
  local lines, y = {}, y0   -- {text, font, colour, y}
  if (cl.rs or cl.set or {}).time ~= R.UNLIMITED then   -- no timer in an unlimited round (user; rs = this round)
    lines[#lines + 1] = {R.clock(remaining(cl)), "MHBig", remaining(cl) <= 10 and Color(255, 90, 80) or WHITE, y}
    y = y + 66
  end
  lines[#lines + 1] = {string.format("Monkeys left: %d / %d", cl.left or 0, cl.placed or 0), "MHMid", WHITE, y}
  y = y + 32
  lines[#lines + 1] = {"You: " .. tostring((cl.scores or {})[myId()] or 0), "MHMid", GOLD, y}
  y = y + 32
  if rs.mode == "teams" then
    local ts = cl.ts or {0, 0}
    local mine = (cl.teams or {})[myId()]
    lines[#lines + 1] = {string.format("Blue %d  -  %d Red", ts[1] or 0, ts[2] or 0), "MHMid", WHITE, y}
    if mine then lines[#lines + 1] = {"You are " .. MH.TeamName(mine), "MHSmall", MH.TeamColor(mine), y + 30} end
  elseif rs.mode == "coop" then
    local best = cl.best
    lines[#lines + 1] = {string.format("Together: %d%s", cl.total or 0,
      best and best.total and ("   (best " .. best.total .. ")") or ""), "MHMid", WHITE, y}
  end
  -- [helper/racehud] centred, moved left only if the vanilla gadget cross / slingback panel would cover it (big
  -- spike_hud_scale values: the cross grows toward the centre): core/hud_layout.lua centre_clear
  local x = ScrW() / 2
  local L = SpikeGmod and SpikeGmod.HudLayout
  local avoid = SpikeGmod and SpikeGmod.HudAvoidRects and SpikeGmod.HudAvoidRects() or {}
  if L and L.centre_clear and #avoid > 0 then
    local bw, bottom = 0, y0
    for _, ln in ipairs(lines) do
      surface.SetFont(ln[2])
      local w, h = surface.GetTextSize(ln[1])
      bw, bottom = math.max(bw, w + 4), math.max(bottom, ln[4] + h)
    end
    x = L.centre_clear(x, y0, bw, bottom - y0, avoid)
  end
  for _, ln in ipairs(lines) do text(ln[1], ln[2], x, ln[4], ln[3]) end
end

local function drawLobby(cl)
  local lp = LocalPlayer()
  local x, y = ScrW() / 2, ScrH() * 0.06
  text("Monkey Hunt: lobby", "MHMid", x, y)
  local s = cl.set or R.DEFAULTS
  text(string.format("Next round: %s, %d monkeys, %s, %s", R.MODE_NAMES[s.mode] or "?", s.count or 0,
    R.time_label(s.time or 0), s.random and "random mix" or (#(s.types or {}) .. " type(s)")), "MHSmall", x, y + 34)
  text(IsValid(lp) and MH.IsHost(lp) and "F1 or !hunt: round menu (you are the host)"
    or "F1 or !hunt: round settings and team pick. The host starts the round.", "MHSmall", x, y + 58)
  if cl.content == false then
    text("The Spike models are not installed: build the addon from your own disc first (README).", "MHSmall", x,
      y + 82, Color(255, 120, 90))
  elseif cl.nav == false then
    text("No navmesh on this map: monkeys spawn near the spawn points. The host can generate one in the menu.",
      "MHSmall", x, y + 82, Color(255, 200, 120))
  end
end

-- [helper/mhsound] vanilla Time Attack countdown sprites "3" "2" "1" "START!" (core/mh_count.lua M.quads; atlas
-- built from the disc by builder/hudtex.py). Without the build: the plain text below.
local countMat
local function countMaterial()
  if countMat == nil then
    countMat = Material("spikegmod/hud/countdown")
    if countMat:IsError() then countMat = false end
  end
  return countMat
end

function MH.DrawCountSprite(left)
  local C, m = MH.Count, countMaterial()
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

local function drawCountdown(cl)
  if MH.DrawCountSprite(remaining(cl)) then return end
  local left = math.ceil(remaining(cl))
  text(left > 0 and tostring(left) or "GO!", "MHBig", ScrW() / 2, ScrH() * 0.35, GOLD, TEXT_ALIGN_CENTER,
    TEXT_ALIGN_CENTER)
end

local function drawResults(cl)
  local r = cl.res
  if type(r) ~= "table" then return end
  local w, h = math.min(700, ScrW() - 40), math.min(520, ScrH() - 80)
  local x0, y0 = (ScrW() - w) / 2, (ScrH() - h) / 2
  draw.RoundedBox(8, x0, y0, w, h, Color(0, 0, 0, 200))
  local x, y = ScrW() / 2, y0 + 14
  text(R.announce(r, MH.TeamName), "MHMid", x, y, GOLD)
  y = y + 40
  if r.mode == "coop" then
    text(string.format("Total %d of %d", r.total or 0, r.placed or 0), "MHMid", x, y)
    y = y + 32
    if r.new_best then text("New best for this map!", "MHMid", x, y, GOLD)
    elseif type(r.old_best) == "table" then text("Best: " .. tostring(r.old_best.total), "MHSmall", x, y) end
    y = y + 36
  elseif r.mode == "teams" then
    local ts = r.team_scores or {0, 0}
    text(string.format("Blue %d  -  %d Red", ts[1] or 0, ts[2] or 0), "MHMid", x, y)
    y = y + 40
  end
  for i, row in ipairs(r.rows or {}) do
    if y > y0 + h - 30 then break end
    local col = (r.mode == "teams") and MH.TeamColor(row.team) or WHITE
    text(string.format("%d.  %s", i, tostring(row.name)), "MHSmall", x0 + 40, y, col, TEXT_ALIGN_LEFT)
    text(tostring(row.n), "MHSmall", x0 + w - 40, y, col, TEXT_ALIGN_RIGHT)
    y = y + 24
  end
  text(string.format("Back to the lobby in %d s", math.ceil(remaining(cl))), "MHSmall", x, y0 + h - 26)
end

hook.Add("HUDPaint", "monkeyhunt_hud", function()
  local cl = MH.CL
  if not cl then return end
  if cl.s == "lobby" then drawLobby(cl)
  elseif cl.s == "countdown" then drawCountdown(cl)
  elseif cl.s == "playing" then
    if MH.CountEnd and CurTime() - MH.CountEnd < 1 then MH.DrawCountSprite(MH.CountEnd - CurTime()) end   -- START! tail
    drawRoundInfo(cl)
    if not drawRow(cl) then
      text(string.format("Monkeys: %d / %d", (cl.placed or 0) - (cl.left or 0), cl.placed or 0), "MHMid",
        ScrW() - 20, ScrH() - 60, WHITE, TEXT_ALIGN_RIGHT)
    end
  elseif cl.s == "results" then
    -- [helper/victory] the results wait for a victory still playing (its pose and "wins!" line, spikegmod/victory.lua)
    if not (SpikeGmod and SpikeGmod.Victory and SpikeGmod.Victory.Busy and SpikeGmod.Victory.Busy()) then drawResults(cl) end
  end
  if cl.gen then   -- [helper/navconfirm] while the host builds a navmesh (no progress API: elapsed time)
    text(R.navgen_label(cl.gent and (CurTime() - cl.gent) or 0), "MHMid", ScrW() / 2, ScrH() * 0.42,
      Color(255, 200, 120))
  end
  if cl.msg and cl.msg ~= "" and cl.s == "playing" and RealTime() - (MH.PlayingSince or 0) < 12 then  -- CHOICE 12 s
    text(cl.msg, "MHSmall", ScrW() / 2, ScrH() - 140, Color(255, 200, 120))
  end
end)
