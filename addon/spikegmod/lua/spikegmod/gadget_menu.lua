-- Client: the vanilla gadget menu (Select), drawn like Ape Escape's own gadget page. Study: docs/gadget_menu.md.
-- EXE (SCUS-94423, static disassembly of research/captures/fossil_field_ram1.bin): Select in play 0x8005C31C ->
-- 0x8007F56C(0xA) + sound 2; the pause-menu loop 0x8007FA4C opens straight on its gadget page (state 0xA, handler
-- 0x8008052C) with the cursor on cell 0. Cell rules: core/controls.lua "Select: the gadget menu".
-- Art: materials/spikegmod/hud/gadget_menu + gadget_menu_text (builder/hudtex.py export_menu, decoded from the
-- player's disc; without them the old plain panel is drawn). Positions are PS1 pixels of the 384 x 240 picture.
-- NOT vanilla (CHOICE, docs/gadget_menu.md): the game keeps running (GMod cannot pause a multiplayer game; vanilla
-- freezes the frame and blurs it), no closing animation of the pause ring, the 3-D gadgets are GMod's own models drawn
-- at screen resolution, a gadget without a GMod model shows its vanilla HUD icon, a gadget the player has no weapon
-- for is locked (greyed icon, no text, sound 0x30, as vanilla treats locked gadgets).
local C = SpikeGmod.Controls
local Src = SpikeGmod.InputSrc
local L = SpikeGmod.HudLayout
local M = {}

local cvKey = CreateClientConVar("spike_key_gadget_menu", "B", true, false,
  "Key for Spike's gadget menu (vanilla Select): put gadgets on the four buttons. A GMod key name, \"\" = none.")

-- ------------------------------------------------------------------ constants (EXE unless tagged)
M.TICK = 1 / 30                        -- the menu loop adds 1 to the logic tick 0x800EC350 per frame (0x8007FC08);
                                       -- 30 Hz is a GUESS (loop paced by 0x8002E520(2), read as VSync(2))
M.FRAME_W, M.FRAME_H = 384, 240
M.NAMES = {[0] = "Stun Club", "Time Net", "Monkey Radar", "Slingback Shooter", "Super Hoop", "Magic Punch",
           "Sky Flyer", "RC Car"}      -- plain fallback panel only; the vanilla page uses the disc's text (atlas)
-- cursor 0x800805CC..0x800806C8: box origin (48 col + 48, 48 row + 64); 4 corner sprites 16x16 (tpage 0x1D,
-- u 0x80 / 0x90, v 0x40 / 0x50, additive) at origin - p + (i, j) * (2p + 16), p = pulse
M.CURSOR_X0, M.CURSOR_Y0, M.CURSOR_STEP = 48, 64, 48
M.NAME_DY = 32                         -- 0x80080720: name at y = box y + 0x20, x = box x + 16 - width / 2
M.DESC_X, M.DESC_Y = 16, {168, 184, 200}   -- 0x8008073C..: description lines 1-3 (line 4 of the table unused)
M.RETURN_X, M.RETURN_Y = 276, 138      -- 0x80080A3C: "<Start icon>Return"
M.PANELS = {{8, 56, 256, 104}, {8, 162, 368, 64}}   -- 0x80080CC0 / 0x80080CD4 -> 0x80081F18 (x, y, w, h)
M.TITLE_START, M.TITLE_AT = {128, 60}, {120, 30}    -- table 0x800B264C entry 0 (data) / page-2 target (0x80081C4C)
M.CROSS = {[0] = {312, 40}, {286, 56}, {338, 56}, {312, 72}}  -- table 0x800B2234: triangle, square, circle, cross
-- 3-D cells 0x80080550..: diag(1, 3040/4096, 1) (0x800AF0A0) * RotY((tick + cell) * 32) * RotZ(0x8C8) * scale
-- (1 selected, 0x800/4096 = 0.5 others), translation (96 col - 256, 96 row - 64, 0x290); GTE H = 0x148, offset
-- (192, 120) (restored at 0x800829D8).
M.H, M.OFX, M.OFY, M.SQUASH, M.TILT, M.SPIN = 328, 192, 120, 3040 / 4096, 0x8C8, 32
M.CELL_Z = 0x290
-- texture atlases (builder/hudtex.py MENU_POS / TEXT_ROW / TEXT_NAME_X)
M.ATLAS_W, M.ATLAS_H = 512, 128
M.TEXT_W, M.TEXT_H, M.TEXT_ROW, M.TEXT_NAME_X = 1024, 512, 16, 256
M.A = {icons = {0, 0}, buttons = {0, 32}, cursor = {256, 32}, halo = {288, 32}, panel = {336, 32}, title = {0, 80},
       ret = {128, 80}, ret_sub = {256, 80}}
M.RETURN_W, M.RETURN_H = 128, 17

function M.gadgetClass(k) return C.MENU_GADGETS[k] end   -- core/controls.lua (radar included)
function M.indexOf(cls)
  for k = 0, 7 do if cls ~= nil and M.gadgetClass(k) == cls then return k end end
  return nil
end

-- ------------------------------------------------------------------ pure layout (tests/lua/test_gadget_menu.lua)
-- Cursor pulse 0x800805D8: a = tick & 15; a >= 8 -> (a - 8) xor 7; then a >> 1 (0 0 1 1 2 2 3 3 3 3 2 2 1 1 0 0).
function M.pulse(tick)
  local a = tick % 16
  if a >= 8 then a = 7 - (a - 8) end   -- (a - 8) xor 7 = 7 - (a - 8) for 0..7
  return math.floor(a / 2)
end

function M.cellBox(cell)
  local col, row = cell % 4, math.floor(cell / 4)
  return M.CURSOR_X0 + M.CURSOR_STEP * col, M.CURSOR_Y0 + M.CURSOR_STEP * row
end

-- A cell's origin on the picture (the translation is not squashed): (64 + 48 col, 88 + 48 row).
function M.cellCentre(cell)
  local col, row = cell % 4, math.floor(cell / 4)
  return M.OFX + (96 * col - 256) * M.H / M.CELL_Z, M.OFY + (96 * row - 64) * M.H / M.CELL_Z
end

-- 0x80081F18: 8x8 tiles, u 0x80 first column / 0x90 last (t + 8 >= w) / 0x88 between; v 0xA0 / 0xB0 / 0xA8 alike.
-- Returns {x, y, ax, ay} (ax / ay = offset inside the 24x24 panel piece of the atlas).
function M.panelTiles(px, py, w, h)
  local out = {}
  for ty = 0, h - 1, 8 do
    for tx = 0, w - 1, 8 do
      local au = (tx == 0) and 0 or ((tx + 8 < w) and 8 or 16)
      local av = (ty == 0) and 0 or ((ty + 8 < h) and 8 or 16)
      out[#out + 1] = {x = px + tx, y = py + ty, ax = au, ay = av}
    end
  end
  return out
end

-- Title "GADGET" glide (0x80081D54): cur = trunc((2 cur + target) / 3) per frame (0x55555556 multiply). The position
-- is kept between openings (as the EXE's table): only the first opening glides.
local function trunc(x) return x >= 0 and math.floor(x) or -math.floor(-x) end
function M.titleStep(cur)
  cur[1] = trunc((2 * cur[1] + M.TITLE_AT[1]) / 3)
  cur[2] = trunc((2 * cur[2] + M.TITLE_AT[2]) / 3)
  return cur
end

-- Halo over the held gadget's button (0x800818E0): target (x - 24, y - 23), pos = (pos + target) >> 1 per frame.
-- Same drawer as the in-play cross (core/hud_layout.lua cross_items, helper/gadgethud).
function M.haloTarget(slots, held) return L.halo_target(slots, held) end
function M.haloStep(pos, target) return L.halo_step(pos, target) end

-- 3x4 matrix taking a GMod gadget model's coordinates to the menu camera (cam.Start3D at the origin, angles 0):
-- model q = 0.25 * C * psx (builder/gadgetmodels.py: C = psx (x, y, z) -> (x, z, -y)); camera: forward = psx z,
-- left = -psx x * 320/384 (the PS1 pixel aspect on a 4:3 picture), up = -psx y. Matching fov: M.fov().
local function mul(a, b)
  local o = {}
  for i = 1, 3 do o[i] = {} for j = 1, 3 do o[i][j] = a[i][1] * b[1][j] + a[i][2] * b[2][j] + a[i][3] * b[3][j] end end
  return o
end
M.K = {{0, 0, 1}, {-320 / 384, 0, 0}, {0, -1, 0}}
function M.cellRotation(cell, selected, tick)   -- the PS1 matrix (psx model -> psx camera), without translation
  local s = selected and 1 or 0.5
  local th = (tick + cell) * M.SPIN * 2 * math.pi / 4096
  local ph = M.TILT * 2 * math.pi / 4096
  local cy, sy, cz, sz = math.cos(th), math.sin(th), math.cos(ph), math.sin(ph)
  local A = mul({{1, 0, 0}, {0, M.SQUASH, 0}, {0, 0, 1}}, mul({{cy, 0, sy}, {0, 1, 0}, {-sy, 0, cy}},
    {{cz, -sz, 0}, {sz, cz, 0}, {0, 0, 1}}))
  return mul(A, {{s, 0, 0}, {0, s, 0}, {0, 0, s}})
end
function M.modelMatrix(cell, selected, tick)
  local col, row = cell % 4, math.floor(cell / 4)
  local R = mul(M.K, mul(M.cellRotation(cell, selected, tick), {{4, 0, 0}, {0, 0, -4}, {0, 4, 0}}))
  local t = {96 * col - 256, 96 * row - 64, M.CELL_Z}
  local K = M.K
  local T = {}
  for i = 1, 3 do T[i] = K[i][1] * t[1] + K[i][2] * t[2] + K[i][3] * t[3] end
  return {{R[1][1], R[1][2], R[1][3], T[1]}, {R[2][1], R[2][2], R[2][3], T[2]}, {R[3][1], R[3][2], R[3][3], T[3]}}
end
-- GMod fov (horizontal, 4:3 viewport) with the GTE's vertical extent: tan(v/2) = 120 / H -> tan(h/2) = 160 / H.
function M.fov() return 2 * math.deg(math.atan(160 / M.H)) end
-- A camera-space point (forward, left, up) on the 384 x 240 picture, for that fov (tests / previews).
function M.project(w)
  return M.OFX + 192 * (-w[2] / w[1]) * M.H / 160, M.OFY - (w[3] / w[1]) * M.H
end

-- The page's draw list in vanilla DRAW order. All 2-D prims share one ordering-table slot, so the PS1 draws them in
-- reverse order of adding: panel 2, panel 1, title, button cross (halo, symbol 3, icon 3, ... icon 0), Return, then the
-- selected cell's description, name and cursor; the 3-D gadgets sort in front of that slot (drawn last).
-- Items: {kind, x, y, w, h, ax, ay, atlas, space, what}; kind "sub" (mode 2: background minus texel), "add" (mode 1),
-- "normal" (opaque / 50 % alpha), "model" / "icon" (a gadget cell). space "page" = the centred 4:3 picture, "cross" =
-- the HUD's top-right corner. st: {cur, tick, title = {x, y}, halo = {x, y} or nil, slots = {[0..3] = class},
-- held = class, owned = fn(k), hasModel = fn(k)}
function M.layout(st)
  local out = {}
  local function add(t) out[#out + 1] = t end
  for p = #M.PANELS, 1, -1 do
    local P = M.PANELS[p]
    for _, t in ipairs(M.panelTiles(P[1], P[2], P[3], P[4])) do
      add({kind = "sub", x = t.x, y = t.y, w = 8, h = 8, ax = M.A.panel[1] + t.ax, ay = M.A.panel[2] + t.ay,
           atlas = "menu", space = "page", what = "panel"})
    end
  end
  add({kind = "normal", x = st.title[1], y = st.title[2], w = 128, h = 16, ax = M.A.title[1], ay = M.A.title[2],
       atlas = "menu", space = "page", what = "title"})
  for _, it in ipairs(L.cross_items(st.slots, st.held, st.halo, M.indexOf)) do add(it) end   -- 0x80081664
  for _, k in ipairs({"sub", "normal"}) do
    add({kind = k, x = M.RETURN_X, y = M.RETURN_Y, w = M.RETURN_W, h = M.RETURN_H,
         ax = (k == "sub") and M.A.ret_sub[1] or M.A.ret[1], ay = M.A.ret[2], atlas = "menu", space = "page", what = "return"})
  end
  local cur = st.cur
  local bx, by = M.cellBox(cur)
  if st.owned(cur) then   -- 0x800806E8: name and description only for an unlocked gadget
    for j = 3, 1, -1 do
      for _, k in ipairs({"sub", "normal"}) do
        add({kind = k, x = M.DESC_X, y = M.DESC_Y[j], w = 512, h = 16, ax = (k == "sub") and 512 or 0,
             ay = (8 + 3 * cur + j - 1) * M.TEXT_ROW, atlas = "text", space = "page", what = "desc"})
      end
    end
    for _, k in ipairs({"sub", "normal"}) do
      add({kind = k, x = bx + 16 - M.TEXT_NAME_X, y = by + M.NAME_DY, w = 512, h = 16, ax = (k == "sub") and 512 or 0,
           ay = cur * M.TEXT_ROW, atlas = "text", space = "page", what = "name"})
    end
  end
  local p = M.pulse(st.tick)
  for j = 1, 0, -1 do
    for i = 1, 0, -1 do
      add({kind = "add", x = bx - p + i * (2 * p + 16), y = by - p + j * (2 * p + 16), w = 16, h = 16,
           ax = M.A.cursor[1] + 16 * i, ay = M.A.cursor[2] + 16 * j, atlas = "menu", space = "page", what = "cursor"})
    end
  end
  for k = 7, 0, -1 do
    local own, sel = st.owned(k), (k == cur)
    if own and st.hasModel(k) then
      add({kind = "model", cell = k, selected = sel, space = "page", what = "model"})
    else
      local cx, cy = M.cellCentre(k)
      local s = sel and 32 or 16      -- GUESS / CHOICE: the HUD icon at the cell, sized like the model's scale step
      add({kind = "icon", cell = k, x = cx - s / 2, y = cy - s / 2, w = s, h = s, ax = M.A.icons[1] + 32 * k,
           ay = M.A.icons[2], aw = 32, ah = 32, atlas = "menu", space = "page", what = "icon", locked = not own})
    end
  end
  return out
end

-- PS1 picture -> screen rectangle. The page is the centred 4:3 picture (core/hud_layout.lua frame_tl "43"); the
-- button cross keeps its distance from the screen's right edge with spike_hud_anchor "edge" (as the HUD), or from the
-- picture's right edge with "43". Both edges of a sprite are rounded, so 8x8 tiles meet without seams (pixel-crisp).
function M.mapper(scrw, scrh, anchor)
  local pg = L.frame_tl(scrw, scrh, "43", 1)
  local right = (anchor == "43") and (pg.left + M.FRAME_W * pg.sx) or scrw
  return function(item)
    local ox = (item.space == "cross") and (right - M.FRAME_W * pg.sx) or pg.left
    local x0 = math.floor(ox + item.x * pg.sx + 0.5)
    local y0 = math.floor(pg.top + item.y * pg.sy + 0.5)
    local x1 = math.floor(ox + (item.x + item.w) * pg.sx + 0.5)
    local y1 = math.floor(pg.top + (item.y + item.h) * pg.sy + 0.5)
    return x0, y0, x1 - x0, y1 - y0
  end
end

-- The picture on screen (viewport of the 3-D cells).
function M.pictureRect(scrw, scrh)
  local pg = L.frame_tl(scrw, scrh, "43", 1)
  return math.floor(pg.left + 0.5), math.floor(pg.top + 0.5), math.floor(M.FRAME_W * pg.sx + 0.5),
         math.floor(M.FRAME_H * pg.sy + 0.5)
end

-- Face buttons in the menu (0x80080B10..): triangle, square, circle, cross, the FIRST one pressed wins (in play the
-- last wins, core/controls.lua pickSlot); read only in a sample without a D-pad press.
function M.pickSlot(pressed)
  for i = 0, 3 do if pressed and pressed["slot" .. i] then return i end end
  return nil
end
-- D-pad (0x80080A80..): one direction per sample, left > right > up > down; any D-pad press plays sound 0.
function M.pickDir(pressed)
  for _, d in ipairs({"left", "right", "up", "down"}) do if pressed and pressed["cam_" .. d] then return d end end
  return nil
end

-- ------------------------------------------------------------------ state + input
local S = {open = false, cur = 0, keyWas = false, arrows = {}, title = {M.TITLE_START[1], M.TITLE_START[2]},
           halo = nil, acc = 0, tick = 0, lastT = nil}
M.S = S
-- The halo position is ONE variable in vanilla (0x800F51B4), eased by the cross drawer 0x80081664 on the menu page and
-- in play: hud.lua's in-play cross reads and writes S.halo through these (helper/gadgethud).
function M.GetHalo() return S.halo end
function M.SetHalo(p) S.halo = p end
local function play(name)
  if SpikeGmod.SoundEvents and SpikeGmod.SoundEvents.Play then SpikeGmod.SoundEvents.Play(name, {self2d = true}) end
end

function M.IsOpen() return S.open end
function M.Toggle()
  S.open = not S.open
  if S.open then
    play("ui_menu")            -- sound 2 (0x8005C364)
    S.cur = 0                  -- 0x8007FCA0: the page opens on cell 0 (Stun Club)
    S.lastT = nil              -- the halo keeps its place: one position for the page and the in-play cross
                               -- (0x800F51B4, helper/gadgethud); snapped only when it has none yet
  else
    play("ui_close")           -- sound 1 (0x80080DAC)
  end
end

-- Owned = "unlocked" (vanilla 0x800F51C4 bit k): the player has the gadget's weapon.
local function owned(ply, k)
  local cls = M.gadgetClass(k)
  return cls ~= nil and IsValid(ply) and IsValid(ply:GetWeapon(cls))
end
M.Owned = owned

local function slotsNow()
  local cv = GetConVar("spike_gadget_slots")
  return Src.parseSlots(cv and cv:GetString() or Src.DEFAULT_SLOTS)
end

-- 0x80066F50: no gadget change while swimming (core/controls.lua slotAllowed); refused with sound 0x30.
local function canChange(ply)
  local In = SpikeGmod.Input
  local anim = In and In.SpikeAnim and In.SpikeAnim(ply) or nil
  return C.slotAllowed == nil or C.slotAllowed(anim)
end

-- Called by spikegmod/input.lua with the pad buttons pressed this sample (and from the key hook below).
function M.Press(ply, pressed)
  local d = M.pickDir(pressed)
  if d then
    play("ui_move")             -- sound 0 (0x80080A78)
    S.cur = C.menuMove(S.cur, d)
    return
  end
  local i = M.pickSlot(pressed)
  if not i then return end
  if not canChange(ply) or not owned(ply, S.cur) then play("ui_denied") return end   -- sound 0x30 (0x80080C80)
  play("spike_gadget_switch")   -- sound 0x24
  local slots = slotsNow()
  local w = ply:GetActiveWeapon()
  local take = C.menuAssign(slots, i, M.gadgetClass(S.cur), IsValid(w) and w:GetClass() or nil)
  RunConsoleCommand("spike_gadget_slots", C.slotString(slots))
  if take and IsValid(ply:GetWeapon(take)) then input.SelectWeapon(ply:GetWeapon(take)) end
end

-- One menu frame (30 Hz): title glide and halo ease (per frame in the EXE loop), tick for the pulse / spin.
function M.Step(ply, n)
  for _ = 1, n do
    S.tick = S.tick + 1
    M.titleStep(S.title)
    local w = IsValid(ply) and ply:GetActiveWeapon()
    local tgt = M.haloTarget(slotsNow(), IsValid(w) and w:GetClass() or nil)
    if tgt then
      if S.halo == nil then S.halo = {tgt[1], tgt[2]} else M.haloStep(S.halo, tgt) end
    end
  end
end

local function keyCode(name) if name == "" then return nil end local c = input.GetKeyCode(name) return (c and c > 0) and c or nil end
local function busy()
  return gui.IsGameUIVisible() or gui.IsConsoleVisible() or vgui.GetKeyboardFocus() ~= nil
    or (IsValid(LocalPlayer()) and LocalPlayer():IsTyping())
end

-- Keyboard: the menu key toggles; with the menu open the arrows move and 1-4 assign (slot binds, input.lua).
hook.Add("Think", "spikegmod_gadget_menu", function()
  local ply = LocalPlayer()
  if not IsValid(ply) or not SpikeGmod.IsSpike(ply) then S.open = false return end
  local c = keyCode(cvKey:GetString())
  local down = c ~= nil and not busy() and input.IsButtonDown(c) or false
  if down and not S.keyWas then M.Toggle() end
  S.keyWas = down
  if not S.open then return end
  if gui.IsGameUIVisible() then S.open = false return end
  local pr = {}
  for _, a in ipairs({{"left", "LEFTARROW"}, {"right", "RIGHTARROW"}, {"up", "UPARROW"}, {"down", "DOWNARROW"}}) do
    local k = keyCode(a[2])
    local dn = k ~= nil and input.IsButtonDown(k) or false
    if dn and not S.arrows[a[1]] then pr["cam_" .. a[1]] = true end
    S.arrows[a[1]] = dn
  end
  if next(pr) then M.Press(ply, pr) end
end)

-- ------------------------------------------------------------------ drawing
local mats, models = {}, {}
local function mat(name)
  if mats[name] == nil then
    local m = Material("spikegmod/hud/" .. name)
    mats[name] = (m and not m:IsError()) and m or false
  end
  return mats[name]
end

local function worldModel(k)
  local cls = M.gadgetClass(k)
  local sw = cls and weapons.GetStored(cls)
  local mdl = sw and sw.WorldModel
  if not mdl or mdl == "" or not util.IsValidModel(mdl) then return nil end
  return mdl
end
local function modelEnt(k)
  local mdl = worldModel(k)
  if not mdl then return nil end
  local e = models[k]
  if not IsValid(e) or e:GetModel() ~= mdl then
    if IsValid(e) then e:Remove() end
    e = ClientsideModel(mdl, RENDERGROUP_OTHER)
    if not IsValid(e) then return nil end
    e:SetNoDraw(true)
    models[k] = e
  end
  return e
end

-- PS1 semi-transparency in GMod: mode 2 = destination minus texel, mode 1 = destination plus texel (alpha untouched).
local BLEND = {
  sub = function() render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT, BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD) end,
  add = function() render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_ADD, BLEND_ZERO, BLEND_ONE, BLENDFUNC_ADD) end,
}

-- [helper/clubglow] model point -> menu camera point through a modelMatrix (3 x 4 rows).
function M.glowToCamera(m)
  return function(p)
    local o = {}
    for i = 1, 3 do o[i] = m[i][1] * p[1] + m[i][2] * p[2] + m[i][3] * p[3] + m[i][4] end
    return o
  end
end

local function drawModels(items)
  local glows = {}
  local x, y, w, h = M.pictureRect(ScrW(), ScrH())
  cam.Start3D(vector_origin, angle_zero, M.fov(), x, y, w, h, 1, 4000)
  render.ClearDepth()
  render.SuppressEngineLighting(true)      -- PS1 gadgets are unlit (vertex / texture colours)
  render.ResetModelLighting(1, 1, 1)
  render.SetColorModulation(1, 1, 1)
  for _, it in ipairs(items) do
    local e = modelEnt(it.cell)
    if e then
      local m = M.modelMatrix(it.cell, it.selected, S.tick)
      e:SetPos(vector_origin); e:SetAngles(angle_zero)
      e:EnableMatrix("RenderMultiply", Matrix({{m[1][1], m[1][2], m[1][3], m[1][4]}, {m[2][1], m[2][2], m[2][3], m[2][4]},
        {m[3][1], m[3][2], m[3][3], m[3][4]}, {0, 0, 0, 1}}))
      e:SetupBones()
      e:DrawModel()
      if M.gadgetClass(it.cell) == "spike_club" then glows[#glows + 1] = m end
    end
  end
  -- [helper/clubglow] the club's glow band: the menu draws the club with the held club's routine 0x8009ABF4 at
  -- blade scale 0x800 / 4096 = 0.5 (EXE 0x8008085C), glow included. Menu camera units are PSX (unit 1), eye = origin.
  local D = SpikeGmod and SpikeGmod.GadgetDraw
  for _, m in ipairs(glows) do
    if D and D.DrawGlowWith then D.DrawGlowWith(M.glowToCamera(m), {0, 0, 0}, false, 0.5, {unit = 1}) end
  end
  render.SuppressEngineLighting(false)
  cam.End3D()
end

local function drawVanilla(ply)
  local mMenu, mText = mat("gadget_menu"), mat("gadget_menu_text")
  local cv = GetConVar("spike_hud_anchor")
  local map = M.mapper(ScrW(), ScrH(), cv and cv:GetString() or "edge")
  local w = ply:GetActiveWeapon()
  local items = M.layout({cur = S.cur, tick = S.tick, title = S.title, halo = S.halo, slots = slotsNow(),
    held = IsValid(w) and w:GetClass() or nil, owned = function(k) return owned(ply, k) end,
    hasModel = function(k) return worldModel(k) ~= nil end})
  M.lastItems = items
  render.PushFilterMag(TEXFILTER.POINT)
  render.PushFilterMin(TEXFILTER.POINT)
  local cells = {}
  for _, it in ipairs(items) do
    if it.kind == "model" then
      cells[#cells + 1] = it
    else
      local text = it.atlas == "text"
      local W, H = text and M.TEXT_W or M.ATLAS_W, text and M.TEXT_H or M.ATLAS_H
      local sx, sy, sw, sh = map(it)
      local aw, ah = it.aw or it.w, it.ah or it.h
      surface.SetMaterial(text and mText or mMenu)
      local g = it.locked and 80 or 255     -- GUESS / CHOICE: locked icons greyed
      surface.SetDrawColor(g, g, g, 255)
      if BLEND[it.kind] then BLEND[it.kind]() end
      surface.DrawTexturedRectUV(sx, sy, sw, sh, it.ax / W, it.ay / H, (it.ax + aw) / W, (it.ay + ah) / H)
      if BLEND[it.kind] then render.OverrideBlend(false) end
    end
  end
  render.PopFilterMin()
  render.PopFilterMag()
  if #cells > 0 then drawModels(cells) end
end

-- Without the decoded art (no build from a disc): the old plain panel.
local function drawPlain(ply)
  local slots = slotsNow()
  local cw, ch = 220, 60
  local x0 = ScrW() / 2 - cw * C.MENU_COLS / 2
  local y0 = ScrH() / 2 - ch - 40
  draw.SimpleText("Gadgets (Select / " .. cvKey:GetString() .. " to close)", "DermaDefaultBold", ScrW() / 2, y0 - 24,
    color_white, TEXT_ALIGN_CENTER)
  local BUTTON = {[0] = "Triangle (1)", "Square (2)", "Circle (3)", "Cross (4)"}
  for k = 0, C.MENU_CELLS - 1 do
    local x = x0 + (k % C.MENU_COLS) * cw
    local y = y0 + math.floor(k / C.MENU_COLS) * ch
    local have = owned(ply, k)
    surface.SetDrawColor(k == S.cur and 255 or 40, k == S.cur and 200 or 40, 40, 200)
    surface.DrawRect(x + 2, y + 2, cw - 4, ch - 4)
    local label = M.NAMES[k]
    for i = 0, 3 do if have and slots[i] == M.gadgetClass(k) then label = label .. "  [" .. BUTTON[i] .. "]" end end
    draw.SimpleText(label, "DermaDefault", x + cw / 2, y + ch / 2, have and color_white or Color(110, 110, 110),
      TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
  end
end

hook.Add("HUDPaint", "spikegmod_gadget_menu", function()
  if not S.open then return end
  local ply = LocalPlayer()
  if not IsValid(ply) then return end
  local now = RealTime()
  local dt = S.lastT and math.max(0, math.min(now - S.lastT, 1)) or M.TICK
  S.lastT = now
  S.acc = S.acc + dt
  local n = math.floor(S.acc / M.TICK)
  S.acc = S.acc - n * M.TICK
  M.Step(ply, n)
  if mat("gadget_menu") and mat("gadget_menu_text") then drawVanilla(ply) else drawPlain(ply) end
end)

-- Debug snapshot (test bridge `lua`, client realm).
function M.Debug()
  return {open = S.open, cur = S.cur, tick = S.tick, title = {S.title[1], S.title[2]}, halo = S.halo,
          art = (mat("gadget_menu") and mat("gadget_menu_text")) and true or false, items = M.lastItems and #M.lastItems}
end

return M
