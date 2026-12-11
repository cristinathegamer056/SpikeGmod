-- Slingback ammo panel (helper/ammohud): core/hud_layout.lua sling_* (EXE drawer 0x800813D8, docs/slingback.md
-- "Ammo panel") and spikegmod/hud.lua's paint hook on a draw stub.
local L = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua")
local T = {}

local function near(a, b, e) return math.abs(a - b) <= (e or 1e-6) end

function T.slide_in_is_the_vanilla_sequence()
  local s = L.sling_new()
  assert(L.sling_tick(s) == nil)                      -- never picked: nothing
  L.sling_select(s)
  local got = {}
  for _ = 1, 13 do got[#got + 1] = L.sling_tick(s) end
  local want = {400, 390, 380, 370, 360, 350, 340, 330, 320, 310, 300, 300, 300}
  for i = 1, #want do assert(got[i] == want[i], i .. ": " .. tostring(got[i])) end
  L.sling_select(s)                                   -- picked again: from 400 again (0x8007ADC4)
  assert(L.sling_tick(s) == 400)
end

function T.sling_run_ticks_at_30_hz()
  local s = L.sling_new()
  L.sling_select(s)
  assert(L.sling_run(s, 0) == 400)
  assert(L.sling_run(s, 1 / 30 + 1e-9) == 400)        -- first tick draws 400, then moves
  assert(L.sling_run(s, 1 / 30 + 1e-9) == 390)
  assert(L.sling_run(s, 1) == 300)                    -- a long frame: caught up and in place
end

function T.rows_order_and_positions()
  local r = L.sling_rects(1, 7, 12, 300, 1920, 1080, {})
  assert(#r == 10, #r)   -- row 0: icon + infinity; row 1: icon + 2 digits + 2 bar layers; row 2: icon + 2 digits
  -- PS1 order is the reverse of adding: row 2 first (ones, tens, icon), then row 1 (sub, semi, digits, icon), row 0
  assert(r[1].what == "digit" and r[1].glyph == 2 and r[2].glyph == 1 and r[3].what == "icon" and r[3].glyph == 2)
  assert(r[4].what == "hl_sub" and r[4].blend == "sub" and r[5].what == "hl_semi" and r[5].blend == nil)
  assert(r[6].glyph == 7 and r[7].glyph == 0 and r[8].what == "icon" and r[8].glyph == 1)
  assert(r[9].what == "inf" and r[10].what == "icon" and r[10].glyph == 0)
  -- 1920 x 1080, edge anchor: 4.5 px per PS1 line, 3.75 per PS1 column (384-wide frame on a 4:3 picture)
  local icon0 = r[10]
  assert(icon0.x == math.floor(1920 - (384 - 321) * 3.75 + 0.5) and icon0.y == 1080 - (240 - 90) * 4.5)
  assert(icon0.w == 60 and icon0.h == 72)
  assert(r[8].y == 1080 - (240 - 102) * 4.5 and r[3].y == 1080 - (240 - 114) * 4.5)      -- rows 12 apart
  assert(r[7].x == math.floor(1920 - (384 - 337) * 3.75 + 0.5) and r[7].y == math.floor(1080 - (240 - 105) * 4.5 + 0.5))
  assert(r[6].x - r[7].x == 30 and r[7].w == 30 and near(r[7].h, 50, 0.5))                -- 8 x 11 digits
  assert(r[4].x == math.floor(1920 - (384 - 314) * 3.75 + 0.5) and r[4].w == 180)         -- bar 48 x 16 at x + 14
  -- off screen while sliding in from 400
  for _, q in ipairs(L.sling_rects(0, 0, 0, 400, 1920, 1080, {})) do assert(q.x >= 1920, q.what .. " " .. q.x) end
end

function T.counts_two_digits_with_leading_zero()
  local r = L.sling_rects(0, 5, 0, 300, 1280, 720, {})
  -- type 0 selected: bar on row 0; row 1 count 05, row 2 count 00
  local digits = {}
  for _, q in ipairs(r) do if q.what == "digit" then digits[#digits + 1] = q.glyph end end
  assert(table.concat(digits, ",") == "0,0,5,0", table.concat(digits, ","))   -- row 2 ones, tens, row 1 ones, tens
  for _, q in ipairs(L.sling_rects(2, 123, 0, 300, 1280, 720, {})) do
    if q.what == "digit" then assert(q.glyph <= 9) end
  end
end

function T.atlas_uvs()
  local u0, v0, u1, v1 = L.sling_uv("inf")
  assert(near(u0, 80 / 128) and near(v0, 22 / 64) and near(u1, 96 / 128) and near(v1, 33 / 64))
  u0, v0 = L.sling_uv("digit", 7)
  assert(near(u0, 88 / 128) and near(v0, 11 / 64))
  u0, v0, u1, v1 = L.sling_uv("icon", 2)
  assert(near(u0, 32 / 128) and near(v0, 0) and near(u1, 48 / 128) and near(v1, 16 / 64))
  u0, v0 = L.sling_uv("hl_sub")
  assert(near(u0, 0) and near(v0, 32 / 64))
end

-- ------------------------------------------------------------------------------------------------ hud.lua
local NAMES = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateClientConVar", "concommand", "Material", "LocalPlayer",
               "IsValid", "RealTime", "CurTime", "ScrW", "ScrH", "surface", "render", "TEXFILTER", "draw", "GetGlobalInt",
               "math", "color_white", "TEXT_ALIGN_RIGHT", "TEXT_ALIGN_BOTTOM", "BLEND_ONE", "BLEND_ZERO",
               "BLENDFUNC_REVERSE_SUBTRACT", "BLENDFUNC_ADD"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(NAMES) do saved[k] = _G[k] end
  local hooks, quads, now, blends = {}, {}, 0, {}
  local ok, err = pcall(function()
    SERVER, CLIENT = false, true
    local m = setmetatable({}, {__index = math}); m.Clamp = function(v, a, b) return math.min(math.max(v, a), b) end
    math = m
    hook = {Add = function(name, id, f) hooks[name] = hooks[name] or {}; hooks[name][id] = f end}
    local cv = function(v) return {GetBool = function() return v ~= "0" end, GetFloat = function() return tonumber(v) or 0 end,
                                   GetString = function() return v end} end
    CreateClientConVar = function(n, v) return cv(v) end
    concommand = {Add = function() end}
    Material = function() return {IsError = function() return false end} end
    IsValid = function(e) return e ~= nil end
    RealTime = function() return now end
    CurTime = function() return now end
    ScrW = function() return 1920 end
    ScrH = function() return 1080 end
    GetGlobalInt = function() return 0 end
    BLEND_ONE, BLEND_ZERO, BLENDFUNC_REVERSE_SUBTRACT, BLENDFUNC_ADD = 1, 0, 3, 0
    surface = {SetMaterial = function() end, SetDrawColor = function() end,
               DrawTexturedRectUV = function(x, y, w, h, u0, v0) quads[#quads + 1] = {x, y, w, h, u0, v0, blends.on} end}
    render = {PushFilterMag = function() end, PushFilterMin = function() end, PopFilterMag = function() end,
              PopFilterMin = function() end, OverrideBlend = function(on, a, b, f) blends.on = on and f or nil end}
    TEXFILTER = {POINT = 1}
    local wep = {cls = "spike_slingback"}
    function wep:GetClass() return self.cls end
    local lp = {nw = {SpikeSlingType = 1, SpikeSlingAmmo1 = 3, SpikeSlingAmmo2 = 0}, alive = true, wep = wep}
    function lp:Alive() return self.alive end
    function lp:Health() return 100 end
    function lp:GetNWInt(k, d) local v = self.nw[k]; if v == nil then return d end return v end
    function lp:GetActiveWeapon() return self.wep end
    LocalPlayer = function() return lp end
    SpikeGmod = {HudLayout = L, HealthCore = dofile("addon/spikegmod/lua/spikegmod/core/health.lua"),
                 Health = {Managed = function() return false end}, SoundEvents = {Play = function() end}}
    dofile("addon/spikegmod/lua/spikegmod/hud.lua")
    fn(hooks.HUDPaint.spikegmod_sling_hud, lp, quads, function(t) now = t end)
  end)
  for _, k in ipairs(NAMES) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function clear(q) for k = #q, 1, -1 do q[k] = nil end end

function T.hud_draws_the_panel_while_the_slingback_is_held()
  withStubs(function(paint, lp, quads, set)
    set(1); paint()
    assert(SpikeGmod.SlingHudDebug().held == true and SpikeGmod.SlingHudDebug().draw == 400)
    for i = 1, 12 do clear(quads); set(1 + i / 30 + 1e-6); paint() end
    local d = SpikeGmod.SlingHudDebug()
    assert(d.draw == 300, d.draw)
    assert(#quads == 10, "row 0: 2, row 1 (selected): 5, row 2: 3; got " .. #quads)
    local subs = 0
    for i, q in ipairs(quads) do
      if q[7] then subs = subs + 1; assert(d.rects[i].what == "hl_sub" and q[7] == BLENDFUNC_REVERSE_SUBTRACT) end
    end
    assert(subs == 1, "one subtract layer (the selected bar), got " .. subs)
    -- the counts and the type come from the NW ints
    lp.nw.SpikeSlingType, lp.nw.SpikeSlingAmmo2 = 2, 9
    clear(quads); set(2); paint()
    local bars, nine = {}, false
    for _, r in ipairs(SpikeGmod.SlingHudDebug().rects) do
      if r.what == "hl_semi" then bars[#bars + 1] = r.y end
      if r.what == "digit" and r.glyph == 9 then nine = true end
    end
    assert(#bars == 1 and bars[1] == 1080 - (240 - 114) * 4.5 and nine, "bar on the homing row, 09 shown")
  end)
end

function T.hud_hides_when_put_away_dead_or_menu_and_slides_again()
  withStubs(function(paint, lp, quads, set)
    set(1); paint()
    for i = 1, 12 do set(1 + i / 30 + 1e-6); paint() end
    assert(SpikeGmod.SlingHudDebug().draw == 300)
    lp.wep = {GetClass = function() return "spike_club" end}
    clear(quads); set(2); paint()
    assert(#quads == 0 and SpikeGmod.SlingHudDebug().rects == nil, "club held: no panel")
    lp.wep = {GetClass = function() return "spike_slingback" end}
    clear(quads); set(3); paint()
    assert(SpikeGmod.SlingHudDebug().draw == 400, "picked again: slides in from 400")
    SpikeGmod.GadgetMenu = {IsOpen = function() return true end}
    clear(quads); set(3.5); paint()
    assert(#quads == 0, "gadget menu open: hidden")
    SpikeGmod.GadgetMenu = nil
    lp.alive = false
    clear(quads); set(4); paint()
    assert(#quads == 0, "dead: hidden")
  end)
end

return T
