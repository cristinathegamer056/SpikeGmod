-- core/controls.lua: vanilla control rules read from the EXE (helper/controls, docs/controls_study.md).
local C = dofile("addon/spikegmod/lua/spikegmod/core/controls.lua")
local T = {}

local function eq(a, b, msg) assert(a == b, (msg or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_last_face_button_wins()
  -- EXE 0x80067974 tests triangle, square, circle, cross in that order; the last pressed overrides
  eq(C.pickSlot({slot0 = true, slot3 = true}), 3)
  eq(C.pickSlot({slot1 = true, slot2 = true}), 2)
  eq(C.pickSlot({slot0 = true}), 0)
  eq(C.pickSlot({}), nil)
  eq(C.pickSlot(nil), nil)
end

function T.test_no_gadget_change_while_swimming()
  for _, a in ipairs({"swim_idle", "swim", "swim_hurt"}) do assert(not C.slotAllowed(a), a) end
  for _, a in ipairs({"idle", "run", "jump", "crawl", "swing", "knock"}) do assert(C.slotAllowed(a), a) end
  assert(C.slotAllowed(nil))
end

function T.test_gadget_start_per_state()
  -- club rows: 0, 3, 5, 8, 9, 10, 36, 54 -> swing; 17 / 19 -> crawl swing 52; walk (2) and the rest: none
  for _, a in ipairs({"idle", "jog", "run", "jump_start", "jump", "fall", "djump", "swing"}) do
    eq(C.gadgetStart("club", a), "swing", a)
    eq(C.gadgetStart("net", a), "swing", a)
  end
  eq(C.gadgetStart("club", "crawl"), "crawl")
  eq(C.gadgetStart("net", "crawl"), "crawl")
  for _, a in ipairs({"walk", "djump_start", "djump_land", "fall_land", "swim_idle", "swim", "swim_hurt", "hurt",
                      "hurt_2", "knock", "knock_air", "knock_land", "knock_lie", "knock_getup", "launch", "trip",
                      "trip_end", "hard_land"}) do
    eq(C.gadgetStart("club", a), nil, a)
    eq(C.gadgetStart("sling", a), nil, a)
  end
  eq(C.gadgetStart("sling", "fall"), nil, "36 is not in the slingback rows")
  eq(C.gadgetStart("sling", "crawl"), "crawl")
  eq(C.gadgetStart("sling", "run"), "swing")
  eq(C.gadgetStart("club", nil), "swing", "movement core off: no gate")
end

function T.test_l2_entry_rules()
  eq(C.lookEntry("club", "idle"), "look")
  eq(C.lookEntry("net", "swim_idle"), "look", "treading water (70)")
  eq(C.lookEntry("club", "run"), "deny")
  eq(C.lookEntry("net", "walk"), "deny")
  eq(C.lookEntry("club", "jump"), "deny")
  eq(C.lookEntry("club", "swim"), "deny", "71 is not 70")
  for _, a in ipairs({"idle", "jog", "run", "jump_start", "jump", "crawl", "swing"}) do
    eq(C.lookEntry("sling", a), "target", a)
  end
  eq(C.lookEntry("sling", "walk"), nil, "anim 2 is skipped (silent)")
  eq(C.lookEntry("sling", "fall"), nil)
  eq(C.lookEntry("radar", "idle"), nil)
end

function T.test_shoulder_buttons()
  eq(C.shoulder("look", "L1"), "exit", "plain look: L1 leaves")
  eq(C.shoulder("look", "L2"), "exit")
  eq(C.shoulder("target", "L1"), "exit", "targeting: L1 leaves")
  eq(C.shoulder("target", "L2"), "exit")
  eq(C.shoulder(nil, "L1", 0), "recenter")
  eq(C.shoulder(nil, "L1", 14), "recenter")
  eq(C.shoulder(nil, "L1", 15), nil, "a recenter less than 10 ticks old blocks L1")
  eq(C.shoulder(nil, "L2"), nil, "L2 outside look mode: lookEntry decides")
  assert(C.lookJump("look") and not C.lookJump("target") and not C.lookJump(nil))
end

function T.test_look_dpad()
  local y, p = C.lookDpad(true, false, false, false)
  eq(y, -0x18); eq(p, 0)
  y, p = C.lookDpad(false, true, true, false)
  eq(y, 0x18); eq(p, 0x100, "up looks down, like the stick")
  y, p = C.lookDpad(true, true, true, true)
  eq(y, 0); eq(p, 0)
end

function T.test_gadget_menu_cursor_and_swap()
  eq(C.menuMove(0, "left"), 3, "wraps in the row")
  eq(C.menuMove(3, "right"), 0)
  eq(C.menuMove(1, "down"), 5)
  eq(C.menuMove(5, "down"), 1, "wraps rows")
  eq(C.menuMove(6, "up"), 2)
  -- slingback onto square; then onto cross: the net goes where the slingback was (swap)
  local slots = {[0] = "spike_club", [3] = "spike_net"}
  eq(C.menuAssign(slots, 1, "spike_slingback", "spike_club"), nil)
  eq(C.slotString(slots), "spike_club,spike_slingback,,spike_net")
  eq(C.menuAssign(slots, 3, "spike_slingback", "spike_net"), "spike_slingback", "held gadget's slot replaced")
  eq(C.slotString(slots), "spike_club,spike_net,,spike_slingback")
end

function T.test_menu_gadgets_radar_and_locked_cells()
  eq(C.MENU_GADGETS[0], "spike_club"); eq(C.MENU_GADGETS[1], "spike_net")
  eq(C.MENU_GADGETS[2], "spike_radar", "the radar weapon (helper/radar)")
  eq(C.MENU_GADGETS[3], "spike_slingback")
  eq(C.MENU_GADGETS[4], "spike_hoop", "the Super Hoop (helper/hoop)")
  eq(C.MENU_GADGETS[6], "spike_flyer", "the Sky Flyer (helper/flyer)")
  eq(C.MENU_GADGETS[5], "spike_punch", "the Magic Punch (helper/punch)")
  eq(C.MENU_GADGETS[7], "spike_rccar", "the RC Car (helper/rccar)")
end

function T.test_crawl_keeps_duck_and_pad_binds()
  assert(C.holdDuck("crawl", true))
  assert(not C.holdDuck("crawl", false))
  assert(not C.holdDuck("idle", true))
  assert(C.swallowPadBind(120, 114, 161))
  assert(not C.swallowPadBind(107, 114, 161), "mouse buttons are not pad buttons")
  assert(not C.swallowPadBind(nil, 114, 161))
end

return T
