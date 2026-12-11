-- spikegmod/hud.lua (client) on a draw stub: the health HUD paints cookies / lives / chips without Lua errors and
-- with the vanilla counts, and hides GMod's health number for a managed Spike player.
local T = {}

local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateClientConVar", "concommand", "Material", "LocalPlayer",
           "IsValid", "RealTime", "CurTime", "ScrW", "ScrH", "surface", "render", "TEXFILTER", "draw", "GetGlobalInt",
           "math", "color_white", "TEXT_ALIGN_RIGHT", "TEXT_ALIGN_BOTTOM"}

local function withStubs(fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, quads, now = {}, {}, 0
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
    surface = {SetMaterial = function() end, SetDrawColor = function() end,
               DrawTexturedRectUV = function(x, y, w, h, u0, v0, u1, v1) quads[#quads + 1] = {x, y, w, h, u0, v0} end}
    render = {PushFilterMag = function() end, PushFilterMin = function() end, PopFilterMag = function() end,
              PopFilterMin = function() end}
    TEXFILTER = {POINT = 1}
    local lp = {nw = {SpikeHP = 3, SpikeLives = 5, SpikeChips = 0}, alive = true}
    function lp:Alive() return self.alive end
    function lp:Health() return 60 end
    function lp:GetNWInt(k, d) local v = self.nw[k]; if v == nil then return d end return v end
    function lp:GetActiveWeapon() return nil end
    LocalPlayer = function() return lp end
    local HC = dofile("addon/spikegmod/lua/spikegmod/core/health.lua")
    SpikeGmod = {HudLayout = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua"), HealthCore = HC,
                 Health = {Managed = function() return true end}, SoundEvents = {Play = function() end}}
    dofile("addon/spikegmod/lua/spikegmod/hud.lua")
    fn(hooks, lp, quads, function(t) now = t end)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

function T.paints_cookies_and_hides_gmod_health()
  withStubs(function(hooks, lp, quads, set)
    set(1); hooks.HUDPaint.spikegmod_health_hud()
    for k = #quads, 1, -1 do quads[k] = nil end
    set(1.1); hooks.HUDPaint.spikegmod_health_hud()
    assert(#quads == 4, "flame + 3 cookies, got " .. #quads)
    assert(hooks.HUDShouldDraw.spikegmod_health_hud("CHudHealth") == false)
    assert(hooks.HUDShouldDraw.spikegmod_health_hud("CHudAmmo") == nil)
  end)
end

function T.chip_and_life_pickup_show_counters()
  withStubs(function(hooks, lp, quads, set)
    set(1); hooks.HUDPaint.spikegmod_health_hud()
    lp.nw.SpikeChips, lp.nw.SpikeLives = 5, 6
    hooks.SpikeHealthPickupLocal.spikegmod_hud("chip_big", 5, false)
    hooks.SpikeHealthPickupLocal.spikegmod_hud("life", 0, true)
    for i = 0, 1 do
      for k = #quads, 1, -1 do quads[k] = nil end
      set(1.2 + i * 0.1); hooks.HUDPaint.spikegmod_health_hud()
    end
    -- flame + 3 cookies + 2 chip digits + shirt + "x" + old lives number (5 - 2 = 4, one digit)
    assert(#quads == 9, "got " .. #quads)
    local d = SpikeGmod.HealthHudDebug()
    assert(d.chips.timer > 0 and d.lives.gain > 0)
  end)
end

-- vanilla 0x80080EDC: no in-play HUD on the gadget menu page (states 0xA-0xC)
function T.gadget_menu_hides_the_hud()
  withStubs(function(hooks, lp, quads, set)
    local open = true
    GetGlobalInt = function() return 3 end   -- free monkeys on the map: the monkey row has icons
    SpikeGmod.GadgetMenu = {IsOpen = function() return open end}
    assert(SpikeGmod.HudHidden() == true)
    set(1); hooks.HUDPaint.spikegmod_health_hud(); hooks.HUDPaint.spikegmod_hud()
    set(1.1); hooks.HUDPaint.spikegmod_health_hud(); hooks.HUDPaint.spikegmod_hud()
    assert(#quads == 0, "menu open: nothing drawn, got " .. #quads)
    assert(SpikeGmod.HealthHudDebug().rects == nil)
    open = false
    assert(SpikeGmod.HudHidden() == false)
    set(1.2); hooks.HUDPaint.spikegmod_health_hud()
    assert(#quads == 4, "menu closed: flame + 3 cookies, got " .. #quads)
    hooks.HUDPaint.spikegmod_hud()
    assert(#quads > 4, "menu closed: the monkey row draws again, got " .. #quads)
    SpikeGmod.GadgetMenu = nil
    assert(SpikeGmod.HudHidden() == false)
  end)
end

return T
