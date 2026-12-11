-- spikegmod/gadget_menu.lua (vanilla Select menu) on a small client stub: input rules and the vanilla page layout
-- (EXE values, docs/gadget_menu.md).
local T = {}
local L = "addon/spikegmod/lua/spikegmod/"

local function setup()
  local W = {hooks = {}, cmds = {}, played = {}, selected = nil, slots = "spike_club,,,spike_net"}
  CreateClientConVar = function(_, def) return {GetString = function() return def end} end
  GetConVar = function(n) if n == "spike_gadget_slots" then return {GetString = function() return W.slots end} end end
  RunConsoleCommand = function(n, v) W.cmds[#W.cmds + 1] = {n, v}; if n == "spike_gadget_slots" then W.slots = v end end
  hook = {Add = function(ev, _, fn) W.hooks[ev] = fn end}
  input = {SelectWeapon = function(w) W.selected = w.class end, GetKeyCode = function() return nil end,
           IsButtonDown = function() return false end}
  IsValid = function(e) return e ~= nil and e ~= false and (type(e) ~= "table" or e.IsValid == nil or e:IsValid()) end
  local function wep(c) return {class = c, GetClass = function(s) return s.class end} end
  local owned = {spike_club = wep("spike_club"), spike_net = wep("spike_net"), spike_slingback = wep("spike_slingback")}
  local ply = {held = owned.spike_club}
  function ply:GetActiveWeapon() return self.held end
  function ply:GetWeapon(c) return owned[c] end
  LocalPlayer = function() return ply end
  SpikeGmod = {Controls = dofile(L .. "core/controls.lua"), InputSrc = dofile(L .. "core/input_src.lua"),
               HudLayout = dofile(L .. "core/hud_layout.lua"),
               SoundEvents = {Play = function(n) W.played[#W.played + 1] = n end}}
  local M = dofile(L .. "gadget_menu.lua")
  return W, M, ply
end

local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

function T.test_club_glow_in_menu_camera_space()
  -- [helper/clubglow] the menu draws the club's glow with the cell's modelMatrix: the blade line lands on the club
  local _, M = setup()
  local G = dofile(L .. "core/club_glow.lua")
  local m = M.modelMatrix(0, true, 0)
  local f = M.glowToCamera(m)
  local tip, base = G.line(0.5)
  local t, b = f(tip), f(base)
  local mid = f({0, 0, 0})
  for i = 1, 3 do assert(near(mid[i], m[i][4])) end
  assert(t[1] > 0 and b[1] > 0, "in front of the menu camera")
  local p = G.plan(1, 16, false, f, {0, 0, 0}, 0.5, {unit = 1})
  assert(p and #p.tris == 12)
  -- size in PSX camera units: the base half width at the pulse peak = 40 (before the bias pull)
  local tris = G.build(t, b, {0, 0, 0}, 40, {unit = 1, bias = 0})
  local w = 0
  for _, tr in ipairs(tris) do for i = 1, 3 do
    local d = {tr[i][1][1] - b[1], tr[i][1][2] - b[2], tr[i][1][3] - b[3]}
    w = math.max(w, math.sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2))
  end end
  assert(w >= 40 - 1e-6, w)
end

function T.test_select_menu_assigns_and_swaps()
  local W, M, ply = setup()
  M.Toggle()
  assert(M.IsOpen() and M.S.cur == 0 and W.played[1] == "ui_menu", "opens on cell 0 (0x8007FCA0)")
  M.Press(ply, {cam_right = true}); M.Press(ply, {cam_right = true}); M.Press(ply, {cam_right = true})
  assert(M.S.cur == 3, "cursor on the slingback")
  assert(W.played[2] == "ui_move", "D-pad plays sound 0")
  M.Press(ply, {slot0 = true})                         -- triangle: the held club's button -> Spike takes the slingback
  assert(W.slots == "spike_slingback,,,spike_net", W.slots)
  assert(W.selected == "spike_slingback")
  assert(W.played[#W.played] == "spike_gadget_switch")
  M.Press(ply, {cam_left = true})                      -- radar: no weapon -> locked
  M.Press(ply, {slot1 = true})
  assert(W.played[#W.played] == "ui_denied" and W.slots == "spike_slingback,,,spike_net")
  M.Toggle()
  assert(not M.IsOpen() and W.played[#W.played] == "ui_close")
  M.Toggle()
  assert(M.S.cur == 0, "reopens on cell 0")
end

function T.test_menu_button_rules()
  local W, M, ply = setup()
  M.Toggle()
  assert(M.pickSlot({slot3 = true, slot1 = true}) == 1, "first of triangle, square, circle, cross wins")
  assert(M.pickDir({cam_down = true, cam_right = true}) == "right", "left > right > up > down")
  local before = W.slots
  M.Press(ply, {cam_down = true, slot0 = true})        -- D-pad and a face button in one sample: only the move
  assert(M.S.cur == 4 and W.slots == before)
  M.Press(ply, {cam_up = true}); assert(M.S.cur == 0)
  M.Press(ply, {cam_left = true}); assert(M.S.cur == 3, "wraps in the row")
end

function T.test_radar_cell_from_controls()
  local W, M, ply = setup()
  assert(M.CLASSES == nil, "no own fill-in left: core/controls.lua MENU_GADGETS has the radar")
  assert(M.gadgetClass(2) == "spike_radar" and M.indexOf("spike_radar") == 2)
  assert(M.gadgetClass(4) == "spike_hoop" and M.indexOf("spike_hoop") == 4)          -- helper/hoop
  assert(M.gadgetClass(6) == "spike_flyer" and M.indexOf("spike_flyer") == 6)        -- helper/flyer
  assert(M.gadgetClass(5) == "spike_punch" and M.indexOf("spike_punch") == 5)        -- helper/punch
  assert(M.gadgetClass(7) == "spike_rccar" and M.indexOf("spike_rccar") == 7)        -- helper/rccar
  assert(not M.Owned(ply, 2), "radar not owned in the stub: locked")
end

function T.test_pulse_and_cursor()
  local _, M = setup()
  local want = {0, 0, 1, 1, 2, 2, 3, 3, 3, 3, 2, 2, 1, 1, 0, 0}
  for t = 0, 31 do assert(M.pulse(t) == want[t % 16 + 1], "pulse " .. t) end
  local bx, by = M.cellBox(6)
  assert(bx == 144 and by == 112)
  local cx, cy = M.cellCentre(0)
  assert(cx == 64 and cy == 88, cx .. "," .. cy)
  cx, cy = M.cellCentre(7)
  assert(cx == 208 and cy == 136)
end

function T.test_panel_tiles_9slice()
  local _, M = setup()
  local t = M.panelTiles(8, 56, 256, 104)
  assert(#t == 32 * 13, #t)
  assert(t[1].x == 8 and t[1].y == 56 and t[1].ax == 0 and t[1].ay == 0)
  assert(t[2].ax == 8 and t[32].ax == 16, "middle / last column")
  assert(t[#t].ay == 16 and t[#t].x == 8 + 248 and t[#t].y == 56 + 96)
end

function T.test_title_glide_and_halo()
  local _, M = setup()
  local cur = {128, 60}
  local path = {}
  for i = 1, 10 do M.titleStep(cur); path[i] = cur[1] .. "," .. cur[2] end
  assert(path[1] == "125,50" and path[2] == "123,43" and path[3] == "122,38", table.concat(path, " "))
  assert(cur[1] == 120 and cur[2] == 30, "settles on the page-2 target")
  local slots = {[0] = "spike_club", nil, nil, "spike_net"}
  local tgt = M.haloTarget(slots, "spike_net")
  assert(tgt[1] == 288 and tgt[2] == 49)
  local pos = {288, 17}
  M.haloStep(pos, tgt); assert(pos[1] == 288 and pos[2] == 33)
  assert(M.haloTarget(slots, "spike_slingback") == nil)
end

-- The GMod model matrix reproduces the PS1 pipeline: psx p -> v = A p + t -> (192 + vx H / vz, 120 + vy H / vz).
function T.test_model_matrix_matches_gte()
  local _, M = setup()
  for _, case in ipairs({{0, true, 0}, {3, false, 17}, {6, true, 123}}) do
    local cell, sel, tick = case[1], case[2], case[3]
    local m = M.modelMatrix(cell, sel, tick)
    local A = M.cellRotation(cell, sel, tick)
    local col, row = cell % 4, math.floor(cell / 4)
    for _, q in ipairs({{0, 0, 0}, {10, -3, 7}, {-5, 12, 2}}) do
      local p = {4 * q[1], -4 * q[3], 4 * q[2]}                  -- psx = 4 C^T q
      local v = {}
      local t = {96 * col - 256, 96 * row - 64, 656}
      for i = 1, 3 do v[i] = A[i][1] * p[1] + A[i][2] * p[2] + A[i][3] * p[3] + t[i] end
      local wsx, wsy = 192 + v[1] * 328 / v[3], 120 + v[2] * 328 / v[3]
      local w = {}
      for i = 1, 3 do w[i] = m[i][1] * q[1] + m[i][2] * q[2] + m[i][3] * q[3] + m[i][4] end
      local gx, gy = M.project(w)
      assert(near(gx, wsx, 1e-6) and near(gy, wsy, 1e-6), ("cell %d: %f,%f vs %f,%f"):format(cell, gx, gy, wsx, wsy))
    end
  end
  assert(near(M.fov(), 2 * math.deg(math.atan(160 / 328))))
  local a, b = M.cellRotation(1, true, 0), M.cellRotation(1, false, 0)
  assert(near(a[1][1], 2 * b[1][1]) and near(a[3][3], 2 * b[3][3]), "the selected gadget is twice the size")
end

local function st(cur, owned)
  return {cur = cur, tick = 4, title = {120, 30}, halo = {288, 17},
          slots = {[0] = "spike_club", nil, nil, "spike_net"}, held = "spike_club",
          owned = function(k) return owned[k] == true end, hasModel = function(k) return k <= 1 end}
end

function T.test_layout_order_and_content()
  local _, M = setup()
  local items = M.layout(st(1, {[0] = true, [1] = true, [3] = true}))
  assert(items[1].what == "panel" and items[1].y == 162, "panel 2 is drawn first")
  local idx = {}
  for i, it in ipairs(items) do idx[it.what] = idx[it.what] or i end
  assert(idx.panel < idx.title and idx.title < idx.halo and idx.halo < idx.button and idx.button < idx["return"])
  assert(idx["return"] < idx.desc and idx.desc < idx.name and idx.name < idx.cursor and idx.cursor < idx.model)
  local held, other
  for _, it in ipairs(items) do
    if it.what == "slot_icon" and it.slot == 0 then held = it end
    if it.what == "slot_icon" and it.slot == 3 then other = it end
  end
  assert(held.y == 40 - 14 and other.y == 72 - 17, "held icon 3 px lower")
  assert(held.ax == 0 and other.ax == 32, "club / net icons")
  local nm, cursors, models, icons = nil, 0, 0, {}
  for _, it in ipairs(items) do
    if it.what == "name" and it.kind == "normal" then nm = it end
    if it.what == "cursor" then cursors = cursors + 1 end
    if it.what == "model" then models = models + 1 end
    if it.what == "icon" then icons[it.cell] = it end
  end
  assert(nm.x == 96 + 16 - 256 and nm.y == 64 + 32 and nm.ay == 16, "name row 1 centred on the box")
  assert(cursors == 4 and models == 2)
  assert(icons[3] and not icons[3].locked and icons[3].w == 16, "owned gadget without a model: half-size icon")
  assert(icons[4] and icons[4].locked, "no weapon: locked")
  local xs = {}
  for _, it in ipairs(items) do if it.what == "cursor" then xs[#xs + 1] = it.x end end
  table.sort(xs)
  assert(xs[1] == 96 - 2 and xs[4] == 96 - 2 + 20, "corners spread by the pulse: " .. table.concat(xs, ","))
  local items2 = M.layout(st(4, {[0] = true}))
  for _, it in ipairs(items2) do assert(it.what ~= "name" and it.what ~= "desc", "locked: no text") end
end

function T.test_mapper_pixel_crisp()
  local _, M = setup()
  local map = M.mapper(1920, 1080, "edge")
  local x0, y0, w, h = map({x = 0, y = 0, w = 8, h = 8, space = "page"})
  assert(x0 == 240 and y0 == 0 and w == 30 and h == 36, ("%d %d %d %d"):format(x0, y0, w, h))
  local tiles = M.panelTiles(8, 56, 256, 104)
  for i = 1, 31 do
    local a = {map({x = tiles[i].x, y = tiles[i].y, w = 8, h = 8, space = "page"})}
    local b = {map({x = tiles[i + 1].x, y = tiles[i + 1].y, w = 8, h = 8, space = "page"})}
    assert(a[1] + a[3] == b[1], "seam at tile " .. i)
  end
  local cx = map({x = 296, y = 24, w = 32, h = 32, space = "cross"})
  assert(cx == math.floor(1920 - (384 - 296) * 3.75 + 0.5), "cross anchored to the right edge")
  local cx43 = M.mapper(1920, 1080, "43")({x = 296, y = 24, w = 32, h = 32, space = "cross"})
  assert(cx43 == 240 + 1110, "cross inside the 4:3 picture")
  local px, py, pw, ph = M.pictureRect(1920, 1080)
  assert(px == 240 and py == 0 and pw == 1440 and ph == 1080)
end

function T.test_step_title_and_halo()
  local _, M, ply = setup()
  M.Toggle()
  M.Step(ply, 1)
  assert(M.S.title[1] == 125 and M.S.halo[1] == 288 and M.S.halo[2] == 17, "halo snaps to the held club's button")
  M.Step(ply, 20)
  assert(M.S.title[1] == 120 and M.S.title[2] == 30 and M.S.tick == 21)
end

return T
