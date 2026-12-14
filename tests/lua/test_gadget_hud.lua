-- In-play gadget cross and air meter (helper/gadgethud): core/hud_layout.lua cross_* / air_* (EXE 0x80081664,
-- 0x80081180, docs/HUD.md "Gadget cross") and spikegmod/hud.lua's paint hook on a draw stub.
local L = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua")
local T = {}

local CLASSES = {[0] = "spike_club", "spike_net", "spike_radar", "spike_slingback", "spike_hoop", "spike_punch",
                 "spike_flyer", "spike_rccar"}
local function indexOf(c) for k = 0, 7 do if CLASSES[k] == c then return k end end return nil end
local SLOTS = {[0] = "spike_club", nil, nil, "spike_net"}   -- vanilla save: club on triangle, net on cross

function T.mode_rules()
  assert(L.cross_mode({held = "spike_club"}) == "cross")
  assert(L.cross_mode({held = nil}) == nil, "no gadget in hand (vanilla held 9): nothing")
  assert(L.cross_mode({held = "spike_club", swimming = true}) == "air", "swimming: the air meter instead")
  assert(L.cross_mode({held = nil, swimming = true}) == "air", "the air meter does not need a gadget")
  assert(L.cross_mode({held = "spike_club", mode_ok = false}) == nil, "vanilla scene modes 1-3, 9, 11")
end

function T.cross_items_order_positions_and_held()
  local items = L.cross_items(SLOTS, "spike_club", {288, 17}, indexOf)
  -- reverse order of adding: halo, then (button, icon) for cross, circle, square, triangle
  local seq = {}
  for _, it in ipairs(items) do seq[#seq + 1] = it.what .. (it.slot and it.slot or "") end
  assert(table.concat(seq, ",") == "halo,button3,slot_icon3,button2,button1,button0,slot_icon0", table.concat(seq, ","))
  local by = {}
  for _, it in ipairs(items) do by[it.what .. (it.slot or "")] = it end
  assert(by.halo.x == 288 and by.halo.y == 17 and by.halo.w == 48 and by.halo.kind == "add")
  -- triangle (312, 40): held club -> lit button (u + 32), icon 3 px lower (y - 14)
  assert(by.button0.x == 296 and by.button0.y == 24 and by.button0.ax == 32 and by.button0.ay == 32)
  assert(by.slot_icon0.x == 296 and by.slot_icon0.y == 26 and by.slot_icon0.ax == 0)
  -- cross (312, 72): net, not held -> plain button (u = 3 * 64), icon at y - 17
  assert(by.button3.y == 56 and by.button3.ax == 192 and by.slot_icon3.y == 55 and by.slot_icon3.ax == 32)
  -- square (286, 56) / circle (338, 56): empty -> button only
  assert(by.button1.x == 270 and by.button1.y == 40 and by.button1.ax == 64 and by.slot_icon1 == nil)
  assert(by.button2.x == 322 and by.button2.ax == 128)
  -- held gadget in no slot: no lit button, no halo
  local none = L.cross_items(SLOTS, "spike_slingback", nil, indexOf)
  for _, it in ipairs(none) do assert(it.what ~= "halo" and (it.what ~= "button" or it.ax % 64 == 0)) end
end

function T.halo_target_and_ease()
  local t = L.halo_target(SLOTS, "spike_club")
  assert(t[1] == 288 and t[2] == 17)
  assert(L.halo_target(SLOTS, "spike_hoop") == nil)
  local pos, ys = {288, 17}, {}
  local tgt = L.halo_target(SLOTS, "spike_net")   -- (288, 49)
  for _ = 1, 7 do L.halo_step(pos, tgt); ys[#ys + 1] = pos[2] end
  -- (pos + target) >> 1: 33 41 45 47 48 48 48 -- the EXE's shift stops one pixel short going down (vanilla quirk)
  assert(table.concat(ys, " ") == "33 41 45 47 48 48 48", table.concat(ys, " "))
  pos = {288, 49}
  L.halo_step(pos, {288, 17}); assert(pos[2] == 33)
  for _ = 1, 6 do L.halo_step(pos, {288, 17}) end
  assert(pos[2] == 17, "going up it lands exactly")
end

local function area(poly)   -- shoelace on a y-down screen: > 0 = clockwise as seen
  local s = 0
  for i = 1, #poly do
    local a, b = poly[i], poly[i % #poly + 1]
    s = s + a[1] * b[2] - b[1] * a[2]
  end
  return s
end

function T.air_meter_ring_and_colours()
  local full = L.air_items(600)
  assert(#full == 40 + 2, "600 air = 40 segments of 15, then the dial's two layers")
  assert(full[41].what == "dial" and full[42].what == "dial_add" and full[42].kind == "add", "dial drawn on top")
  assert(full[41].x == 280 and full[41].y == 28 and full[41].w == 64 and full[41].h == 64)
  assert(full[1].colour == L.AIR_COLOURS.blue)
  -- first segment starts at the left (angle -0x800: x = 312 - 28, y = 60), outer then inner radius
  local p = full[1].poly
  assert(p[1][1] == 284 and p[1][2] == 60 and p[2][1] == 300 and p[2][2] == 60, p[1][1] .. "," .. p[2][1])
  -- PS1 rsin(-0x7C0) = -401: x = 312 + (cos * 28 >> 12), y = 60 - (sin * 28 >> 12), arithmetic shifts
  assert(L.rsin(-0x7C0) == -401 and L.rcos(-0x7C0) == -4076)
  assert(p[4][1] == 312 + math.floor(-4076 * 28 / 4096) and p[4][2] == 60 - math.floor(-401 * 28 / 4096))
  for _, q in ipairs(full) do if q.poly then assert(area(q.poly) > 0, "screen-clockwise for surface.DrawPoly") end end
  -- last segment ends at -0x800 + 40 * 0x40 = 0x200 (45 deg up right)
  local last = full[40].poly
  assert(last[4][1] == 312 + math.floor(L.rcos(0x200) * 28 / 4096) and last[4][2] == 60 - math.floor(L.rsin(0x200) * 28 / 4096))
  local y = L.air_items(299)
  assert(#y == 20 + 2 and y[1].colour == L.AIR_COLOURS.yellow, "ceil(299 / 15) = 20 segments, yellow under 300")
  local r = L.air_items(149)
  assert(#r == 10 + 2 and r[1].colour == L.AIR_COLOURS.red)
  assert(#L.air_items(1) == 3, "any air draws one segment (do-while)")
  assert(#L.air_items(0) == 2, "no air: the dial alone")
end

function T.mapper_1280x720_and_scaling()
  local rect, point = L.cross_mapper(1280, 720, {})
  -- 720 lines / 240 = 3 px per PS1 line, x 3 * 320 / 384 = 2.5 per PS1 column; right edge anchored, top from 0
  local x, y, w, h = rect({x = 296, y = 24, w = 32, h = 32})
  assert(x == 1060 and y == 72 and w == 80 and h == 96, ("%d %d %d %d"):format(x, y, w, h))
  local px, py = point({312, 60})
  assert(px == 1280 - 72 * 2.5 and py == 180)
  -- 1920 x 1080: same place as the gadget menu page's cross (gadget_menu.lua mapper, "edge")
  x, y, w, h = L.cross_mapper(1920, 1080, {})({x = 296, y = 24, w = 32, h = 32})
  assert(x == math.floor(1920 - 88 * 3.75 + 0.5) and y == 108 and w == 120 and h == 144)
  -- 21:9 with the 4:3 anchor: inside the centred picture
  x = L.cross_mapper(2560, 1080, {anchor = "43"})({x = 296, y = 24, w = 32, h = 32})
  assert(x == math.floor((2560 + 1440) / 2 - 88 * 3.75 + 0.5), x)
  -- 5:4 letterbox: the picture's top, not the screen's
  _, y = L.cross_mapper(1280, 1024, {})({x = 296, y = 24, w = 32, h = 32})
  assert(y == math.floor((1024 - 960) / 2 + 24 * 4 + 0.5), y)
  -- every element stays on screen at 1280 x 720 (rightmost: circle button, x 354)
  for _, it in ipairs(L.cross_items(SLOTS, "spike_club", {288, 17}, indexOf)) do
    local a, b, c, d = rect(it)
    assert(a >= 0 and b >= 0 and a + c <= 1280 and b + d <= 720, it.what)
  end
  -- neighbouring edges meet (both edges rounded)
  local a1, _, w1 = rect({x = 270, y = 40, w = 32, h = 32})
  local a2 = rect({x = 302, y = 40, w = 32, h = 32})
  assert(a1 + w1 == a2)
end

function T.atlas_layout_matches_builder()
  local f = io.open("builder/hudtex.py", "r")
  local src = f:read("*a"); f:close()
  local dx, dy = src:match("'dial': %((%d+), (%d+)%)")
  local ax, ay = src:match("'dial_add': %((%d+), (%d+)%)")
  assert(tonumber(dx) == L.MENU_A.dial[1] and tonumber(dy) == L.MENU_A.dial[2])
  assert(tonumber(ax) == L.MENU_A.dial_add[1] and tonumber(ay) == L.MENU_A.dial_add[2])
  assert(src:match("MENU_SIZE = %((%d+), (%d+)%)") == tostring(L.MENU_ATLAS_H))
end

-- ------------------------------------------------------------------------------------------------ hud.lua
local NAMES = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateClientConVar", "concommand", "Material", "LocalPlayer",
               "IsValid", "RealTime", "CurTime", "ScrW", "ScrH", "surface", "render", "TEXFILTER", "draw", "GetGlobalInt",
               "math", "color_white", "TEXT_ALIGN_RIGHT", "TEXT_ALIGN_BOTTOM", "BLEND_ONE", "BLEND_ZERO",
               "BLENDFUNC_REVERSE_SUBTRACT", "BLENDFUNC_ADD", "GetConVar"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(NAMES) do saved[k] = _G[k] end
  local hooks, quads, polys, now, blends = {}, {}, {}, 0, {}
  local ok, err = pcall(function()
    SERVER, CLIENT = false, true
    local m = setmetatable({}, {__index = math}); m.Clamp = function(v, a, b) return math.min(math.max(v, a), b) end
    math = m
    hook = {Add = function(name, id, f) hooks[name] = hooks[name] or {}; hooks[name][id] = f end}
    local cv = function(v) return {GetBool = function() return v ~= "0" end, GetFloat = function() return tonumber(v) or 0 end,
                                   GetString = function() return v end} end
    CreateClientConVar = function(n, v) return cv(v) end
    local slots = {v = "spike_club,,,spike_net"}
    GetConVar = function(n) if n == "spike_gadget_slots" then return {GetString = function() return slots.v end} end end
    concommand = {Add = function() end}
    Material = function() return {IsError = function() return false end} end
    IsValid = function(e) return e ~= nil end
    RealTime = function() return now end
    CurTime = function() return now end
    ScrW = function() return 1280 end
    ScrH = function() return 720 end
    GetGlobalInt = function() return 0 end
    BLEND_ONE, BLEND_ZERO, BLENDFUNC_REVERSE_SUBTRACT, BLENDFUNC_ADD = 1, 0, 3, 7
    draw = {NoTexture = function() end, SimpleText = function() end}
    surface = {SetMaterial = function() end, SetDrawColor = function() end,
               DrawPoly = function(v) polys[#polys + 1] = v end,
               DrawTexturedRectUV = function(x, y, w, h, u0, v0) quads[#quads + 1] = {x, y, w, h, u0, v0, blends.on} end}
    render = {PushFilterMag = function() end, PushFilterMin = function() end, PopFilterMag = function() end,
              PopFilterMin = function() end, OverrideBlend = function(on, a, b, f) blends.on = on and f or nil end}
    TEXFILTER = {POINT = 1}
    local function wep(c) return {GetClass = function() return c end} end
    local lp = {alive = true, wep = wep("spike_club"), air = nil, spike = true, nw = {}}
    function lp:Alive() return self.alive end
    function lp:Health() return 100 end
    function lp:GetNWInt(k, d) local v = self.nw[k]; if v == nil then return d end return v end
    function lp:GetActiveWeapon() return self.wep end
    LocalPlayer = function() return lp end
    SpikeGmod = {HudLayout = L, HealthCore = dofile("addon/spikegmod/lua/spikegmod/core/health.lua"),
                 Health = {Managed = function() return false end}, SoundEvents = {Play = function() end},
                 Controls = dofile("addon/spikegmod/lua/spikegmod/core/controls.lua"),
                 InputSrc = dofile("addon/spikegmod/lua/spikegmod/core/input_src.lua"),
                 IsSpike = function(p) return p.spike end,
                 Movement = {Air = function(p) return p.air end}}
    dofile("addon/spikegmod/lua/spikegmod/hud.lua")
    local W = {lp = lp, quads = quads, polys = polys, wep = wep, slots = slots, blends = blends, hooks = hooks}
    fn(hooks.HUDPaint.spikegmod_gadget_hud, W, function(t) now = t end)
  end)
  for _, k in ipairs(NAMES) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

local function clear(q) for k = #q, 1, -1 do q[k] = nil end end
local function find(rects, what, slot)
  for _, r in ipairs(rects or {}) do if r.what == what and (slot == nil or r.slot == slot) then return r end end
end

function T.hud_draws_the_cross_with_the_held_club()
  withStubs(function(paint, W, set)
    set(1); paint()
    local d = SpikeGmod.GadgetHudDebug()
    assert(d.mode == "cross" and d.held == "spike_club" and d.sprites == true, tostring(d.mode))
    assert(#W.quads == 7 and #d.rects == 7, "halo + 4 buttons + 2 icons, got " .. #W.quads)
    assert(d.halo[1] == 288 and d.halo[2] == 17, "snapped to the triangle on the first frame")
    local halo = find(d.rects, "halo")
    assert(halo.x == 1280 - 96 * 2.5 and halo.y == 51 and halo.w == 120 and halo.h == 144)
    assert(W.quads[1][7] == BLENDFUNC_ADD and W.quads[2][7] == nil, "halo additive, first; buttons normal")
    local tri = find(d.rects, "button", 0)
    assert(tri.x == 1060 and tri.y == 72 and tri.ax == 32, "lit triangle at 1280 x 720")
    -- switch to the net: the halo eases down at 30 Hz, the cross button lights, the club icon goes up 3 px
    W.lp.wep = W.wep("spike_net")
    clear(W.quads); set(1 + 1 / 30 + 1e-6); paint()
    d = SpikeGmod.GadgetHudDebug()
    assert(d.halo[2] == 33, d.halo[2])
    assert(find(d.rects, "button", 3).ax == 192 + 32 and find(d.rects, "button", 0).ax == 32 - 32)
    assert(find(d.rects, "slot_icon", 0).y == math.floor(23 * 3 + 0.5))
    for i = 2, 10 do set(1 + i / 30 + 1e-6); paint() end
    assert(SpikeGmod.GadgetHudDebug().halo[2] == 48, "settles one pixel short (EXE shift)")
  end)
end

function T.hud_swim_menu_no_gadget_dead_and_not_spike()
  withStubs(function(paint, W, set)
    set(1); paint()
    W.lp.air = 450
    clear(W.quads); set(2); paint()
    local d = SpikeGmod.GadgetHudDebug()
    assert(d.mode == "air" and #W.polys == 30 and #W.quads == 2, "air 450: 30 ring segments + dial, got " .. #W.polys)
    assert(find(d.rects, "dial").x == 1280 - 104 * 2.5 and find(d.rects, "dial").y == 84)
    W.lp.air = nil
    SpikeGmod.GadgetMenu = {IsOpen = function() return true end}
    clear(W.quads); clear(W.polys); set(3); paint()
    assert(#W.quads == 0 and SpikeGmod.GadgetHudDebug().rects == nil, "gadget menu open: the page draws its own cross")
    SpikeGmod.GadgetMenu = nil
    W.lp.wep = W.wep("weapon_physgun")
    clear(W.quads); set(4); paint()
    assert(#W.quads == 0 and SpikeGmod.GadgetHudDebug().mode == nil, "no Spike gadget in hand: nothing (vanilla 9)")
    W.lp.wep = W.wep("spike_net")
    set(5); paint()
    W.lp.alive, W.lp.wep = false, nil
    clear(W.quads); set(6); paint()
    assert(SpikeGmod.GadgetHudDebug().held == "spike_net" and #W.quads == 7, "dead: the last cross stays")
    W.lp.alive, W.lp.wep = true, W.wep("spike_club")
    set(7); paint()
    assert(SpikeGmod.GadgetHudDebug().halo[2] == 17, "respawn = level init: the halo snaps")
    W.slots.v = "spike_slingback,spike_club,,spike_net"
    clear(W.quads); set(8); paint()
    local d2 = SpikeGmod.GadgetHudDebug()
    assert(find(d2.rects, "button", 1).ax == 64 + 32 and find(d2.rects, "slot_icon", 0).ax == 3 * 32,
           "slots follow spike_gadget_slots")
    W.lp.spike = false
    clear(W.quads); set(9); paint()
    assert(#W.quads == 0, "not a Spike player: nothing")
  end)
end

function T.hud_hides_during_the_own_victory_and_comes_back()
  -- [s12] user: the cookies and the gadget HUD hide while your own victory runs and come back with Spike
  withStubs(function(paint, W, set)
    local on = true
    SpikeGmod.Victory = {Start0 = function(p) return (on and p == W.lp) and 50 or 0 end,
                         Phase = function(p) if on and p == W.lp then return {} end end}
    set(1); paint()
    assert(#W.quads == 0 and SpikeGmod.GadgetHudDebug().rects == nil, "hidden during the victory")
    assert(SpikeGmod.HudVictoryHidden(W.lp), "shared test for the cookie / sling HUDs")
    on = false
    clear(W.quads); set(2); paint()
    assert(#W.quads == 7, "back with Spike")
    SpikeGmod.Victory = nil
  end)
  local src = io.open("addon/spikegmod/lua/spikegmod/hud.lua"):read("*a")
  local _, n = src:gsub("if victoryHidden%(lp%) then", "")
  assert(n == 3, "the cookie (health), sling and gadget HUDs all check it, got " .. n)
end

function T.hud_respects_spike_hud_off()
  withStubs(function(paint, W, set)
    local saved = CreateClientConVar
    -- spike_hud is read at load: reload hud.lua with "0"
    CreateClientConVar = function(n, v) local x = (n == "spike_hud") and "0" or v
      return {GetBool = function() return x ~= "0" end, GetFloat = function() return tonumber(x) or 0 end,
              GetString = function() return x end} end
    local hooks = {}
    hook = {Add = function(name, id, f) hooks[id] = f end}
    dofile("addon/spikegmod/lua/spikegmod/hud.lua")
    CreateClientConVar = saved
    set(1); hooks.spikegmod_gadget_hud()
    assert(#W.quads == 0)
  end)
end

function T.killfeed_starts_below_the_cross()
  local y = L.killfeed_y({{y = 51, h = 144}, {y = 72, h = 96}}, 720, 0.04)
  assert(math.abs(y - (195 + 8) / 720) < 1e-9, y)
  assert(L.killfeed_y({}, 720, 0.04) == 0.04)
  assert(L.killfeed_y(nil, 720, 0.04) == 0.04)
  assert(L.killfeed_y({{y = 0, h = 10}}, 720, 0.5) == 0.5)   -- never moved up
end
-- Hard landing: GMod's red damage flash is hidden for a moment for the local Spike only; the hook never cancels damage.
function T.no_red_flash_after_a_hard_landing()
  withStubs(function(paint, W, set)
    local hit, should = W.hooks.OnPlayerHitGround.spikegmod_fall_noflash, W.hooks.HUDShouldDraw.spikegmod_fall_noflash
    set(10)
    assert(should("CHudDamageIndicator") == nil, "shown before any landing")
    assert(hit(W.lp, false, false, 300) == nil and should("CHudDamageIndicator") == nil, "soft landing keeps it")
    assert(hit({spike = true}, false, false, 900) == nil and should("CHudDamageIndicator") == nil, "another player")
    W.lp.spike = false
    hit(W.lp, false, false, 900)
    assert(should("CHudDamageIndicator") == nil, "a non-Spike model keeps GMod's flash")
    W.lp.spike = true
    assert(hit(W.lp, false, false, 900) == nil, "nil: the fall damage is not cancelled")
    assert(should("CHudDamageIndicator") == false, "hidden after a hard landing")
    set(10 + SpikeGmod.FALL_FLASH_HIDE + 0.01)
    assert(should("CHudDamageIndicator") == nil, "back after the window")
  end)
end

return T
