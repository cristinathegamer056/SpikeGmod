-- Vanilla monkey-row HUD (Ape Escape's own in-game monkey icons), docs/HUD.md.
-- Layout and timing: core/hud_layout.lua (EXE values). Sprites: materials/spikegmod/hud/monkey_icons (builder/hudtex.py,
-- decoded from the player's disc). Without them a plain text counter is drawn instead.
local L = SpikeGmod.HudLayout
local MONKEYS = {"spike_monkey", "spike_monkey_snow", "spike_monkey_suit"}

if SERVER then
  -- Free monkeys on the map for every client's row (a client only sees the monkeys in its own PVS).
  timer.Create("spikegmod_hud_free", 0.5, 0, function()
    local n = 0
    for _, cls in ipairs(MONKEYS) do
      for _, e in ipairs(ents.FindByClass(cls)) do
        if not (e.GetCaught and e:GetCaught()) then n = n + 1 end
      end
    end
    if GetGlobalInt("SpikeFreeMonkeys", -1) ~= n then SetGlobalInt("SpikeFreeMonkeys", n) end
  end)
  return
end

local cv_on = CreateClientConVar("spike_hud", "1", true, false, "Ape Escape monkey row HUD (0 = off)")
local cv_scale = CreateClientConVar("spike_hud_scale", "1", true, false,
  "HUD size; 1 = vanilla (32 PS1 pixels of a 240-line picture). Other values are NOT vanilla.")
local cv_anchor = CreateClientConVar("spike_hud_anchor", "edge", true, false,
  "edge = keep the vanilla distance from the right screen edge; 43 = stay inside a centred 4:3 picture")

local slider = L.new_slider()
local mat, lastCaught, lastAlive, lastT, lastRects

local function material()
  if mat == nil then
    mat = Material("spikegmod/hud/monkey_icons")
    if mat:IsError() then mat = false end
  end
  return mat
end

-- GMod's own ammo panel sits in the same corner; our gadgets have none (Ammo "none").
local function ammo_panel(ply)
  local w = ply:GetActiveWeapon()
  if not IsValid(w) or w.DrawAmmo == false then return false end
  return (w:GetPrimaryAmmoType() or -1) >= 0 or (w:Clip1() or -1) >= 0
end

concommand.Add("spike_hud_show", function() L.show(slider, false) end)

-- Vanilla draws no in-play HUD (cookies, lives, monkey row, chips, L2 chip) on the pause menu's gadget page: 0x80080EDC
-- skips it in page states 0xA-0xC (docs/gadget_menu.md section 1). Our timers keep running (no pause in GMod: CHOICE),
-- only the drawing stops. Also read by weapons/spike_radar.lua (the L2 chip).
function SpikeGmod.HudHidden()
  local menu = SpikeGmod.GadgetMenu
  return menu ~= nil and menu.IsOpen ~= nil and menu.IsOpen() == true
end

function SpikeGmod.HudDebug()
  local lp = LocalPlayer()
  local n, c = L.counts(IsValid(lp) and lp:GetNWInt("MonkeyCatches", 0) or 0, GetGlobalInt("SpikeFreeMonkeys", 0))
  return {state = slider.state, offset = slider.offset, icons = n, caught = c, sprites = material() and true or false,
          rects = lastRects}
end

hook.Add("HUDPaint", "spikegmod_hud", function()
  local lp = LocalPlayer()
  if not IsValid(lp) then return end
  local now = RealTime()
  local dt = lastT and (now - lastT) or 0
  lastT = now
  local caught = lp:GetNWInt("MonkeyCatches", 0)
  if lastCaught and caught > lastCaught then L.show(slider, false) end   -- after a catch (vanilla: after the catch)
  lastCaught = caught
  local alive = lp:Alive()
  if alive and lastAlive ~= true then L.show(slider, false) end          -- on (re)spawn, like a level start (GUESS)
  lastAlive = alive
  local off = L.run(slider, dt)
  lastRects = nil
  if off == nil or not cv_on:GetBool() or SpikeGmod.HudHidden() then return end
  local n, c = L.counts(caught, GetGlobalInt("SpikeFreeMonkeys", 0))
  if n == 0 then return end   -- vanilla draws nothing in a level without monkeys
  local m = material()
  if not m then
    draw.SimpleText("Monkeys: " .. caught, "DermaLarge", ScrW() - 20, ScrH() - 20, color_white, TEXT_ALIGN_RIGHT,
      TEXT_ALIGN_BOTTOM)
    return
  end
  local rects = L.monkey_row(n, c, ScrW(), ScrH(), off, {anchor = cv_anchor:GetString(),
    scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4), lift = ammo_panel(lp) and ScrH() * L.AMMO_LIFT or 0})
  lastRects = rects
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
end)

-- ============================================================================ cookies, lives, energy chips (helper/health)
-- Vanilla health HUD for a Spike player (docs/health_study.md, core/hud_layout.lua): the cookie stack top left (drawn
-- all the time in play, like vanilla: HUD flag 0x10 stays set), the lives row bottom left (slides in on a respawn and
-- on a new life, with the vanilla old-number blink), the energy-chip counter top centre (after a chip pickup).
-- Sprites: materials/spikegmod/hud/health_icons (builder/hudtex.py, from the player's disc). Without them nothing of
-- this is drawn (GMod's own health number stays).
local HC = SpikeGmod.HealthCore
local hmat
local function health_material()
  if hmat == nil then
    hmat = Material("spikegmod/hud/health_icons")
    if hmat:IsError() then hmat = false end
  end
  return hmat
end

local livesSlider, livesGain, livesShown = L.new_slider(), {gain = 0}, {val = nil, jit = 0}
local chips = L.new_chips()
local hAcc, hLastT, hLastAlive, lastHealthRects = 0, nil, nil, nil
local respawnShowAt

local function managed(lp)
  local H = SpikeGmod.Health
  return IsValid(lp) and H and H.Managed and H.Managed(lp)
end

local function hp_of(lp)
  local hp = lp:GetNWInt("SpikeHP", -1)
  if hp < 0 then hp = HC.hp_from_health(lp:Health()) end
  if not lp:Alive() then hp = 0 end
  return hp
end

-- vanilla: 0x80095600(0, 1) on a new life (1-up, 100th chip); chip pickups: HUD +2 = n, then 0x800958C0(0)
hook.Add("SpikeHealthPickupLocal", "spikegmod_hud", function(name, n, life)
  if n and n > 0 then L.chips_show(chips, n) end
  if life then L.show(livesSlider, false); livesGain.gain = L.LIFE_GAIN end
end)
concommand.Add("spike_hud_lives", function() L.show(livesSlider, false) end)

-- GMod's own health number is replaced by the cookies for a Spike player (CHOICE: two health displays would clash)
hook.Add("HUDShouldDraw", "spikegmod_health_hud", function(name)
  if name == "CHudHealth" and cv_on:GetBool() and health_material() and managed(LocalPlayer()) then return false end
end)

-- No GMod red damage flash after a hard landing (user, 2026-12-10; vanilla has no screen flash): for a short while after
-- the local Spike lands fast enough for GMod to count fall damage, CHudDamageIndicator is hidden. The vanilla damage,
-- hurt sound and hard-landing animation stay. OnPlayerHitGround must return nil (true would cancel the fall damage).
SpikeGmod.FALL_FLASH_SPEED = 500     -- GMod's fall damage starts above ~526 u/s (mp_falldamage threshold)
SpikeGmod.FALL_FLASH_HIDE = 1.5      -- seconds (CHOICE: longer than GMod's indicator fade)
local fallHideUntil = 0
hook.Add("OnPlayerHitGround", "spikegmod_fall_noflash", function(ply, inWater, onFloater, speed)
  if ply == LocalPlayer() and (speed or 0) >= SpikeGmod.FALL_FLASH_SPEED and SpikeGmod.IsSpike(ply) then
    fallHideUntil = RealTime() + SpikeGmod.FALL_FLASH_HIDE
  end
end)
hook.Add("HUDShouldDraw", "spikegmod_fall_noflash", function(name)
  if name == "CHudDamageIndicator" and RealTime() < fallHideUntil then return false end
end)

-- Name tags (NOT VANILLA, user 2026-12-10): every other living player's name floats over their head, fading with
-- distance, hidden behind walls. Our vanilla camera has no crosshair, so GMod's look-at name (HUDDrawTargetID)
-- is replaced while the tags are on. spike_nametags 0 = off (GMod's own behaviour back).
local cv_tags = CreateClientConVar("spike_nametags", "1", true, false,
  "Show other players' names over their heads (1 = on, 0 = off; NOT VANILLA)")
SpikeGmod.NAMETAG_LIFT = 30          -- units above the top of the player's hull (CHOICE; user asked higher, was 12)
hook.Add("HUDDrawTargetID", "spikegmod_nametags", function() if cv_tags:GetBool() then return true end end)
hook.Add("HUDPaint", "spikegmod_nametags", function()
  if not cv_tags:GetBool() then return end
  local lp = LocalPlayer()
  if not IsValid(lp) then return end
  local eye = EyePos()
  for _, ply in ipairs(player.GetAll()) do
    if ply ~= lp and IsValid(ply) and ply:Alive() and not ply:IsDormant() and ply:GetObserverMode() == OBS_MODE_NONE then
      local top = ply:GetPos() + Vector(0, 0, ply:OBBMaxs().z + SpikeGmod.NAMETAG_LIFT)
      local a = L.nametag_alpha(eye:Distance(top))
      if a > 0 then
        local tr = util.TraceLine({start = eye, endpos = top, filter = {lp, ply, lp:GetViewEntity()}, mask = MASK_VISIBLE})
        if not tr.Hit then
          local sp = top:ToScreen()
          if sp.visible then
            local c = team.GetColor(ply:Team())
            draw.SimpleTextOutlined(ply:Nick(), "DermaDefaultBold", sp.x, sp.y, Color(c.r, c.g, c.b, a),
              TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, Color(0, 0, 0, math.floor(a * 0.8)))
          end
        end
      end
    end
  end
end)

local function draw_rects(rects)
  for _, r in ipairs(rects) do
    local u0, v0, u1, v1 = L.health_uv(r.what, r.glyph)
    surface.DrawTexturedRectUV(r.x, r.y, r.w, r.h, u0, v0, u1, v1)
  end
end

function SpikeGmod.HealthHudDebug()
  return {chips = {timer = chips.timer, pending = chips.pending}, lives = {state = livesSlider.state, offset = livesSlider.offset,
          gain = livesGain.gain}, sprites = health_material() and true or false, rects = lastHealthRects}
end

-- [s12] user: the cookie (health / lives / chips), sling and gadget HUDs hide while your own victory runs (from its start
-- until Spike comes back: respawn, spike_victory's return) and reappear with him. CHOICE: the monkey counter stays.
local function victoryHidden(lp)
  local V = SpikeGmod.Victory
  return V ~= nil and V.Start0 ~= nil and V.Phase ~= nil and V.Start0(lp) > 0 and V.Phase(lp) ~= nil
end
SpikeGmod.HudVictoryHidden = victoryHidden

hook.Add("HUDPaint", "spikegmod_health_hud", function()
  local lp = LocalPlayer()
  lastHealthRects = nil
  if not managed(lp) then hLastAlive = nil return end
  if victoryHidden(lp) then hLastT = nil return end
  local now = RealTime()
  local dt = hLastT and math.max(0, math.min(now - hLastT, 1)) or 0
  hLastT = now
  local alive = lp:Alive()
  if alive and hLastAlive == false then respawnShowAt = now + HC.LIVES_SHOW_TICKS * HC.TICK end   -- MEASURED delay
  hLastAlive = alive
  if respawnShowAt and now >= respawnShowAt then respawnShowAt = nil; L.show(livesSlider, false) end
  -- 30 Hz ticks: lives slide + gain counter, chip counter (its pending chips click with sound 122, 0x8005FDE8)
  hAcc = hAcc + dt
  while hAcc >= L.TICK do
    hAcc = hAcc - L.TICK
    livesSlider.offset = L.tick(livesSlider)
    if livesSlider.offset ~= nil then
      livesShown.val, livesShown.jit = L.lives_tick(livesGain, lp:GetNWInt("SpikeLives", HC.LIVES_START))
    else
      livesGain.gain = 0
    end
    local c = L.chips_tick(chips, lp:GetNWInt("SpikeChips", 0))
    chips.last = c
    if c and c.sound and SpikeGmod.SoundEvents then SpikeGmod.SoundEvents.Play("pickup_generic", {ent = lp, self2d = true}) end
  end
  if not cv_on:GetBool() or SpikeGmod.HudHidden() then return end
  local m = health_material()
  if not m then return end
  local opts = {anchor = cv_anchor:GetString(), scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4)}
  local W, Hh = ScrW(), ScrH()
  local rects = L.cookies(hp_of(lp), W, Hh, opts)
  if livesSlider.offset ~= nil then
    for _, r in ipairs(L.lives_row(livesShown.val, livesShown.jit or 0, livesSlider.offset, W, Hh, opts)) do
      rects[#rects + 1] = r
    end
  end
  if chips.last then
    for _, r in ipairs(L.chips_rects(chips.last, W, Hh, opts)) do rects[#rects + 1] = r end
  end
  lastHealthRects = rects
  surface.SetMaterial(m)
  surface.SetDrawColor(255, 255, 255, 255)
  render.PushFilterMag(TEXFILTER.POINT)
  render.PushFilterMin(TEXFILTER.POINT)
  draw_rects(rects)
  render.PopFilterMin()
  render.PopFilterMag()
end)

-- ============================================================================ slingback ammo panel (helper/ammohud)
-- Vanilla panel on the right (docs/slingback.md "Ammo panel", core/hud_layout.lua sling_*): three rows (normal with
-- infinity, explosive and homing with two-digit counts), the selected type under a bar. Drawn while the slingback is the
-- active weapon (vanilla: while it is the held gadget); slides in from the right each time it is picked (the server
-- resets the type to normal then, input_sv.lua IN.SlingSelect). Reads the NW ints SpikeSlingType / SpikeSlingAmmo1 / 2
-- (input_sv.lua ammoNW). CHOICE: any player holding the slingback gets it (the counts work for non-Spike models too).
-- Sprites: materials/spikegmod/hud/sling_ammo (builder/hudtex.py sling_atlas); without them a text line is drawn.
local slingSlide, slingHeld, lastSlingRects = L.sling_new(), false, nil
local smat
local function sling_material()
  if smat == nil then
    smat = Material("spikegmod/hud/sling_ammo")
    if smat:IsError() then smat = false end
  end
  return smat
end

local function holding_sling(lp)
  if not lp:Alive() then return false end
  local w = lp:GetActiveWeapon()
  return IsValid(w) and w:GetClass() == "spike_slingback"
end

function SpikeGmod.SlingHudDebug()
  return {x = slingSlide.x, draw = slingSlide.draw, held = slingHeld, sprites = sling_material() and true or false,
          rects = lastSlingRects}
end

local SUB_BLEND = function()   -- PS1 semi mode 2 (destination minus texel), as gadget_menu.lua
  render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT, BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD)
end

hook.Add("HUDPaint", "spikegmod_sling_hud", function()
  local lp = LocalPlayer()
  lastSlingRects = nil
  if not IsValid(lp) then return end
  if victoryHidden(lp) then return end
  local now = RealTime()
  local held = holding_sling(lp)
  if held and not slingHeld then L.sling_select(slingSlide); slingSlide.lastT = now end   -- vanilla 0x8007ADB4
  slingHeld = held
  local dt = slingSlide.lastT and (now - slingSlide.lastT) or 0
  slingSlide.lastT = now
  if not held then return end              -- vanilla: the drawer runs only with the slingback held (0x800816EC)
  local x = L.sling_run(slingSlide, dt)
  if x == nil or not cv_on:GetBool() or SpikeGmod.HudHidden() then return end
  local t, n1, n2 = lp:GetNWInt("SpikeSlingType", 0), lp:GetNWInt("SpikeSlingAmmo1", 0), lp:GetNWInt("SpikeSlingAmmo2", 0)
  local m = sling_material()
  if not m then
    local names = {[0] = "Normal", "Explosive " .. n1, "Homing " .. n2}
    draw.SimpleText("Slingback: " .. (names[t] or "?"), "DermaDefaultBold", ScrW() - 20, ScrH() * 0.4, color_white,
      TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM)
    return
  end
  local rects = L.sling_rects(t, n1, n2, x, ScrW(), ScrH(),
    {anchor = cv_anchor:GetString(), scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4)})
  lastSlingRects = rects
  surface.SetMaterial(m)
  surface.SetDrawColor(255, 255, 255, 255)
  render.PushFilterMag(TEXFILTER.POINT)
  render.PushFilterMin(TEXFILTER.POINT)
  for _, r in ipairs(rects) do
    local u0, v0, u1, v1 = L.sling_uv(r.what, r.glyph)
    if r.blend == "sub" then SUB_BLEND() end
    surface.DrawTexturedRectUV(r.x, r.y, r.w, r.h, u0, v0, u1, v1)
    if r.blend == "sub" then render.OverrideBlend(false) end
  end
  render.PopFilterMin()
  render.PopFilterMag()
end)

-- ============================================================================ gadget cross / air meter (helper/gadgethud)
-- Vanilla top-right element (core/hud_layout.lua cross_*, air_*; EXE 0x80081664, docs/HUD.md "Gadget cross"): the four
-- face buttons with the gadget on each slot (spike_gadget_slots), the held one's button lit and its icon 3 px lower,
-- the orange halo easing to it; always drawn in play (no slide, no fade). While swimming the air meter (0x80081180)
-- takes its place. Vanilla draws nothing with no gadget in hand (held 9): here, while the active weapon is not one of
-- Spike's gadgets (CHOICE: a GMod weapon / tool counts as "no gadget"). Hidden while the gadget menu is open (the page
-- draws the same cross itself). A dead Spike keeps the last cross (vanilla keeps drawing during the death anim; GMod
-- strips the weapons at death). Spike players only (the slots are Spike's). Keyboard players see the vanilla PS
-- symbols too (CHOICE: the number keys 1-4 map to triangle, square, circle, cross in that order).
-- Sprites: materials/spikegmod/hud/gadget_menu (builder/hudtex.py export_menu: the menu's icons, buttons and halo,
-- plus the air dial); without them nothing is drawn.
local cross = {acc = 0, lastT = nil, alive = nil, held = nil, swim = false, air = 0, mode = nil, rects = nil, polys = 0}
local cmat, ownHalo
local function cross_material()
  if cmat == nil then
    cmat = Material("spikegmod/hud/gadget_menu")
    if cmat:IsError() then cmat = false end
  end
  return cmat
end

local function gadget_index(cls)
  local G = SpikeGmod.Controls and SpikeGmod.Controls.MENU_GADGETS
  if not G or cls == nil then return nil end
  for k = 0, 7 do if G[k] == cls then return k end end
  return nil
end

local function cross_slots()
  local Src = SpikeGmod.InputSrc
  local cv = GetConVar and GetConVar("spike_gadget_slots")
  return Src.parseSlots(cv and cv:GetString() or Src.DEFAULT_SLOTS)
end

-- One halo position shared with the gadget menu page (vanilla 0x800F51B4).
local function get_halo()
  local menu = SpikeGmod.GadgetMenu
  if menu and menu.GetHalo then return menu.GetHalo() end
  return ownHalo
end
local function set_halo(p)
  local menu = SpikeGmod.GadgetMenu
  if menu and menu.SetHalo then menu.SetHalo(p) else ownHalo = p end
end

local ADD_BLEND = function()   -- PS1 semi mode 1 (destination plus texel), as gadget_menu.lua
  render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD, BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD)
end

function SpikeGmod.GadgetHudDebug()
  return {mode = cross.mode, held = cross.held, swim = cross.swim, air = cross.air, halo = get_halo(),
          sprites = cross_material() and true or false, rects = cross.rects, polys = cross.polys}
end

hook.Add("HUDPaint", "spikegmod_gadget_hud", function()
  local lp = LocalPlayer()
  cross.rects, cross.polys, cross.mode = nil, 0, nil
  if not IsValid(lp) or not (SpikeGmod.IsSpike and SpikeGmod.IsSpike(lp)) or not SpikeGmod.InputSrc then
    cross.alive = nil
    return
  end
  if victoryHidden(lp) then cross.lastT = nil return end
  local now = RealTime()
  local dt = cross.lastT and math.max(0, math.min(now - cross.lastT, 1)) or 0
  cross.lastT = now
  local alive = lp:Alive()
  if alive and cross.alive ~= true then set_halo(nil) end   -- (re)spawn = level init: the halo snaps (0x8008197C)
  cross.alive = alive
  if alive then
    local w = lp:GetActiveWeapon()
    local cls = IsValid(w) and w:GetClass() or nil
    cross.held = gadget_index(cls) and cls or nil
    local Mv = SpikeGmod.Movement
    local air = Mv and Mv.Air and Mv.Air(lp) or nil
    cross.swim, cross.air = air ~= nil, air or 0
  end                                                       -- dead: the last held gadget / swim state stay
  local menuOpen = SpikeGmod.HudHidden()
  local mode = L.cross_mode({swimming = cross.swim, held = cross.held})
  local slots = cross_slots()
  -- 30 Hz ticks: the halo eases while the in-play drawer runs (the menu page eases it while it is open)
  cross.acc = cross.acc + dt
  while cross.acc >= L.TICK do
    cross.acc = cross.acc - L.TICK
    if mode == "cross" and not menuOpen then
      local tgt = L.halo_target(slots, cross.held)
      if tgt then
        local h = get_halo()
        if h == nil then set_halo({tgt[1], tgt[2]}) else L.halo_step(h, tgt) end
      end
    end
  end
  if get_halo() == nil and mode == "cross" then        -- first frame: snapped
    local tgt = L.halo_target(slots, cross.held)
    if tgt then set_halo({tgt[1], tgt[2]}) end
  end
  if mode == nil or not cv_on:GetBool() or menuOpen then return end
  local m = cross_material()
  if not m then return end
  cross.mode = mode
  local items
  if mode == "cross" then
    items = L.cross_items(slots, cross.held, L.halo_target(slots, cross.held) and get_halo() or nil, gadget_index)
  else
    items = L.air_items(cross.air)
  end
  local rectOf, pointOf = L.cross_mapper(ScrW(), ScrH(), {anchor = cv_anchor:GetString(),
    scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4)})
  local rects = {}
  for _, it in ipairs(items) do
    if it.poly then                                      -- air ring segment: flat, opaque (POLY_F4)
      local verts = {}
      for i, p in ipairs(it.poly) do local x, y = pointOf(p); verts[i] = {x = x, y = y} end
      draw.NoTexture()
      surface.SetDrawColor(it.colour[1], it.colour[2], it.colour[3], 255)
      surface.DrawPoly(verts)
      cross.polys = cross.polys + 1
    else
      local x, y, w, h = rectOf(it)
      rects[#rects + 1] = {what = it.what, slot = it.slot, x = x, y = y, w = w, h = h, ax = it.ax, ay = it.ay}
      surface.SetMaterial(m)
      surface.SetDrawColor(255, 255, 255, 255)
      render.PushFilterMag(TEXFILTER.POINT)
      render.PushFilterMin(TEXFILTER.POINT)
      if it.kind == "add" then ADD_BLEND() end
      local W, H = L.MENU_ATLAS_W, L.MENU_ATLAS_H
      surface.DrawTexturedRectUV(x, y, w, h, it.ax / W, it.ay / H, (it.ax + it.w) / W, (it.ay + it.h) / H)
      if it.kind == "add" then render.OverrideBlend(false) end
      render.PopFilterMin()
      render.PopFilterMag()
    end
  end
  cross.rects = rects
end)

-- Screen rects the vanilla top-right elements may cover for the local player (helper/racehud), for the gamemode HUDs
-- to lay their text around (core/hud_layout.lua corner_block / centre_clear). Fixed extents, not this frame's sprites,
-- so the gamemode text does not jump when the held gadget changes: the whole cross / air dial for a Spike player
-- (drawn while he holds a gadget), the slingback panel while the player owns a slingback. {} when nothing applies.
function SpikeGmod.HudAvoidRects()
  local out = {}
  local lp = LocalPlayer()
  if not IsValid(lp) or not cv_on:GetBool() then return out end
  local W, H = ScrW(), ScrH()
  local opts = {anchor = cv_anchor:GetString(), scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4)}
  if SpikeGmod.IsSpike and SpikeGmod.IsSpike(lp) and SpikeGmod.InputSrc and cross_material() then
    out[#out + 1] = L.cross_bounds(W, H, opts)
  end
  if sling_material() and lp.HasWeapon and lp:HasWeapon("spike_slingback") then
    out[#out + 1] = L.sling_bounds(W, H, opts)
  end
  return out
end

-- [helper/racelist] Rects the top-LEFT vanilla HUD can cover (the cookie stack and flame plate, while drawn), for the
-- gamemodes' left-side lists.
function SpikeGmod.HudAvoidRectsLeft()
  local out = {}
  if not cv_on:GetBool() or SpikeGmod.HudHidden() or not health_material() or not managed(LocalPlayer()) then return out end
  local opts = {anchor = cv_anchor:GetString(), scale = math.Clamp(cv_scale:GetFloat(), 0.25, 4)}
  out[1] = L.health_bounds(ScrW(), ScrH(), opts)
  return out
end

-- User decision 2026-12-10: GMod's kill feed (top right, base gamemode y = 0.04) would overlap the vanilla gadget
-- cross, so while the cross or air dial is drawn the feed starts just below it (CHOICE: 8 px gap).
local inFeed = false
hook.Add("DrawDeathNotice", "spikegmod_killfeed_below_cross", function(x, y)
  if inFeed or not cross.mode or not cross.rects or #cross.rects == 0 then return end
  local gm = GAMEMODE
  if not (gm and gm.DrawDeathNotice) then return end
  local y2 = L.killfeed_y(cross.rects, ScrH(), y)
  if y2 == y then return end
  inFeed = true
  gm:DrawDeathNotice(x, y2)
  inFeed = false
  return true
end)
