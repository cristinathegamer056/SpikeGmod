-- [helper/racehud] Gamemode HUD text vs the vanilla top-right elements (core/hud_layout.lua cross_bounds, sling_bounds,
-- corner_block, centre_clear). Bug 2026-12-10: Spike Race's "2nd / of 2 / Gates 0 / 4" sat under the gadget cross at
-- 1280x720. Text sizes here are estimates of the real fonts (SRHuge 96 px, SRMid 28 px, MHBig 64 px; GUESS, wide
-- enough for "22nd" and "Gates 12 / 12").
local L = dofile("addon/spikegmod/lua/spikegmod/core/hud_layout.lua")
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

local SCREENS = {
  {1280, 720}, {1366, 768}, {1600, 900}, {1920, 1080}, {2560, 1440}, {3840, 2160},   -- 16:9
  {1280, 800}, {1440, 900}, {1680, 1050}, {1920, 1200}, {2560, 1600},                -- 16:10
  {800, 600}, {1024, 768}, {1280, 960}, {1600, 1200},                                -- 4:3
  {1280, 1024}, {2560, 1080}, {3440, 1440},                                          -- 5:4, 21:9
}
local SCALES = {0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4}
local ANCHORS = {"edge", "43"}
local RACE = {{180, 113}, {90, 34}, {190, 34}}    -- "22nd" SRHuge, "of 12" SRMid, "Gates 12 / 12" SRMid (GUESS sizes)
local MH_W, MH_H = 330, 66 + 32 + 32 + 32 + 26    -- MHBig clock + 3 MHMid lines + MHSmall (GUESS sizes)

local function tag(s, k, a) return string.format("%dx%d scale %s %s", s[1], s[2], tostring(k), a) end
local function block_rect(b) return {x = b.x - b.w, y = b.y, w = b.w, h = b.h} end

function T.cross_bounds_cover_every_drawn_sprite()
  local slots = {[0] = "a", "b", "c", "d"}
  local idx = {a = 0, b = 1, c = 2, d = 3}
  for _, s in ipairs({{1280, 720}, {1024, 768}, {2560, 1080}}) do
    for _, k in ipairs({0.5, 1, 2}) do
      local opts = {scale = k}
      local B = L.cross_bounds(s[1], s[2], opts)
      local rectOf = L.cross_mapper(s[1], s[2], opts)
      local items = {}
      for _, held in ipairs({"a", "b", "c", "d"}) do
        for _, it in ipairs(L.cross_items(slots, held, L.halo_target(slots, held), function(c) return idx[c] end)) do
          items[#items + 1] = it
        end
      end
      for _, it in ipairs(L.air_items(600)) do if not it.poly then items[#items + 1] = it end end
      for _, it in ipairs(items) do
        local x, y, w, h = rectOf(it)
        assert(x >= B.x and y >= B.y and x + w <= B.x + B.w and y + h <= B.y + B.h,
          tag(s, k, "edge") .. " " .. tostring(it.what) .. " outside the cross bounds")
      end
    end
  end
end

function T.cross_bounds_vanilla_psx()
  local b = L.cross_bounds_psx()
  -- halo at the left slot (286 - 24) .. right slot (338 - 24 + 48); top slot halo y 40 - 23 .. bottom slot 72 + 25
  eq(b.x, 262); eq(b.x + b.w, 362); eq(b.y, 17); eq(b.y + b.h, 97)
end

function T.cross_at_720p_is_where_the_bug_was()
  local B = L.cross_bounds(1280, 720)
  eq(B.x, 975); eq(B.y, 51); eq(B.x + B.w, 1225); eq(B.y + B.h, 291)
  -- the old race block: right edge 1240, top 0.04 * 720 = 28.8, "of 2" at +100, "Gates" at +134: under the cross
  local old = {x = 1240 - 190, y = 29, w = 190, h = 134 + 34}
  assert(L.rects_overlap(old, B), "the old layout overlapped the cross")
end

function T.sling_bounds_cover_the_panel()
  for _, s in ipairs({{1280, 720}, {1920, 1080}, {1024, 768}}) do
    local B = L.sling_bounds(s[1], s[2])
    for t = 0, 2 do
      for _, r in ipairs(L.sling_rects(t, 99, 99, L.SLING_X_IN, s[1], s[2])) do
        assert(r.x >= B.x and r.y >= B.y and r.x + r.w <= B.x + B.w and r.y + r.h <= B.y + B.h,
          tag(s, 1, "edge") .. " sling " .. r.what .. " outside")
      end
    end
  end
end

-- The race block never overlaps the cross or the slingback panel, and stays on screen, whenever it fits.
function T.race_block_clear_at_every_screen_and_scale()
  local unfit = {}
  for _, s in ipairs(SCREENS) do
    for _, k in ipairs(SCALES) do
      for _, a in ipairs(ANCHORS) do
        local opts = {anchor = a, scale = k}
        for _, avoid in ipairs({{L.cross_bounds(s[1], s[2], opts)},
                                {L.cross_bounds(s[1], s[2], opts), L.sling_bounds(s[1], s[2], opts)}}) do
          local b = L.corner_block(RACE, s[1], s[2], avoid)
          local r = block_rect(b)
          if b.fits then
            for _, av in ipairs(avoid) do assert(not L.rects_overlap(r, av), tag(s, k, a) .. " overlaps") end
            assert(r.x >= 0 and r.y >= 0 and r.x + r.w <= s[1] and r.y + r.h <= s[2], tag(s, k, a) .. " off screen")
          else
            unfit[#unfit + 1] = tag(s, k, a)
            assert(k >= 3, tag(s, k, a) .. ": no clear spot below scale 3")
          end
          eq(#b.lines, 3)
          eq(b.lines[2][2], b.lines[1][2] + RACE[1][2], "lines stacked")
          eq(b.lines[3][2], b.lines[2][2] + RACE[2][2], "lines stacked")
        end
      end
    end
  end
  print("    race block, no clear spot (fallback left of the cross): " .. table.concat(unfit, ", "))
end

function T.race_block_at_common_screens_scale_1()
  -- 1280x720, cross only: straight below the cross, right-aligned at the old 40 px margin
  local b = L.corner_block(RACE, 1280, 720, {L.cross_bounds(1280, 720)})
  assert(b.fits); eq(b.x, 1240); eq(b.y, 291 + 8)
  -- with the slingback panel too: below the panel
  local S = L.sling_bounds(1280, 720)
  b = L.corner_block(RACE, 1280, 720, {L.cross_bounds(1280, 720), S})
  assert(b.fits); eq(b.y, S.y + S.h + 8)
  -- nothing to avoid (not a Spike player, HUD off): the old spot
  b = L.corner_block(RACE, 1920, 1080, {})
  eq(b.x, 1880); eq(b.y, 43)
end

function T.corner_block_goes_left_when_below_does_not_fit()
  -- 720p at scale 3: the cross reaches far down, the block goes left of it at the wanted top
  local C = L.cross_bounds(1280, 720, {scale = 3})
  local b = L.corner_block(RACE, 1280, 720, {C})
  assert(b.fits)
  eq(b.y, 29); assert(b.x <= C.x - 8, "left of the cross")
end

function T.monkey_hunt_info_clear()
  for _, s in ipairs(SCREENS) do
    for _, k in ipairs(SCALES) do
      for _, a in ipairs(ANCHORS) do
        local opts = {anchor = a, scale = k}
        local avoid = {L.cross_bounds(s[1], s[2], opts), L.sling_bounds(s[1], s[2], opts)}
        local y = s[2] * 0.10
        local cx = L.centre_clear(s[1] / 2, y, MH_W, MH_H, avoid)
        local r = {x = cx - MH_W / 2, y = y, w = MH_W, h = MH_H}
        assert(r.x >= 0, tag(s, k, a) .. " off screen left")
        local room = s[1]
        for _, av in ipairs(avoid) do
          if av.y < y + MH_H and y < av.y + av.h then room = math.min(room, av.x - 8) end
        end
        if room >= MH_W then   -- room left of the cross: then it must be clear
          for _, av in ipairs(avoid) do assert(not L.rects_overlap(r, av), tag(s, k, a) .. " overlaps") end
        else
          assert(k >= 2, tag(s, k, a) .. ": no room below scale 2")
        end
        if k <= 1 and s[1] >= 1024 then eq(cx, s[1] / 2, tag(s, k, a) .. " stays centred at vanilla scale") end
      end
    end
  end
end

-- [helper/racelist] Spike Race's positions list (x 24, w 260, 22 px per row, wanted at 30% of the height) starts below
-- the cookie stack + flame plate at every screen, scale and anchor (bug 2026-12-11: drawn over the cookies).
function T.race_positions_list_clears_the_cookies()
  for _, s in ipairs(SCREENS) do
    for _, k in ipairs(SCALES) do
      for _, a in ipairs(ANCHORS) do
        local opts = {anchor = a, scale = k}
        local hb = L.health_bounds(s[1], s[2], opts)
        for _, c in ipairs(L.cookies(5, s[1], s[2], opts)) do
          assert(c.x >= hb.x and c.y >= hb.y and c.x + c.w <= hb.x + hb.w and c.y + c.h <= hb.y + hb.h,
            tag(s, k, a) .. " health bounds miss a sprite")
        end
        for _, n in ipairs({1, 4, 13}) do
          local want = s[2] * 0.30
          local y = L.below_avoid(24, want, 260, n * 22, {hb})
          assert(not L.rects_overlap({x = 24, y = y, w = 260, h = n * 22}, hb), tag(s, k, a) .. " list overlaps cookies")
          assert(y >= math.floor(want + 0.5), tag(s, k, a) .. " list moved up")
          if not L.rects_overlap({x = 24, y = want, w = 260, h = n * 22}, hb) then
            eq(y, math.floor(want + 0.5), tag(s, k, a) .. " list stays put when clear")
          end
        end
      end
    end
  end
  -- 1920x1080 default: the list really had to move (the bug case)
  local hb = L.health_bounds(1920, 1080, {anchor = "edge", scale = 1})
  assert(L.rects_overlap({x = 24, y = 324, w = 260, h = 66}, hb), "1080p default overlapped before the fix")
end

return T
