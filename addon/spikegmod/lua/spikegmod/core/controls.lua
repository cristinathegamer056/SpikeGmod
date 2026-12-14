-- Vanilla Ape Escape control rules that are not the gesture engine or a movement/camera core, pure Lua (no GMod
-- API): which button wins, which Spike state lets a gadget start, when L1 / L2 work, the look mode's D-pad, the
-- pad's own bind swallowing. Master table: docs/controls_study.md. EXE = static disassembly of the boot EXE in
-- research/captures/fossil_field_ram1.bin (helper/controls, 2026-12-10). Tests: tests/lua/test_controls.lua.
--
-- Spike states use the movement core's names (core/movement.lua M.ANIMS); the vanilla anim numbers are in the
-- comments (main set ranges 0x8012A45C, transition rows 0x8012A6CC).
local M = {}

-- ------------------------------------------------------------------ face buttons (gadget slots)
-- EXE 0x80067974 (called every Spike tick): pressed = held & changed (0x1F800054 & 0x1F800058, i.e. a new press),
-- tested triangle (0x10), square (0x80), circle (0x20), cross (0x40) in that order, the LAST one pressed wins; an
-- empty slot (0xFF) does nothing; then SetGadget 0x8007AC64(slot content, held gadget).
-- pressed: set {slot0 = true, ...}. Returns the slot index 0..3 or nil.
function M.pickSlot(pressed)
  local pick
  for i = 0, 3 do if pressed and pressed["slot" .. i] then pick = i end end
  return pick
end

-- EXE 0x80066F50 -> 0x80068B7C: no gadget change while Spike's anim is 70 / 71 (swimming), 73 / 74 (drowning) or
-- 76 (hit in the water); also not in game modes 1-3, 9, 11 (cutscenes / menus: GMod has none).
M.NO_SLOT_STATE = {swim_idle = true, swim = true, swim_hurt = true}
function M.slotAllowed(anim) return not M.NO_SLOT_STATE[anim or ""] end

-- ------------------------------------------------------------------ gadget start per Spike state
-- The held gadget's transition rows (EXE: set table 0x800F4DE0 + 16 * (gadget + 1), rows read from RAM):
--   club  0x8012C134: from 0 idle, 3 jog, 5 run, 8 jump start, 9 jump, 10 fall loop, 36 ledge fall, 54 double jump
--                     with cond -8 (right stick not idle) -> 133 (the swing); from 17 crouch / 19 crawl -> 52 (main
--                     set crawl swing, 20 frames, then 19)
--   net   0x8012D110: from 0 and 54 with cond -8, from 3 / 5 / 8 / 9 / 10 / 36 with cond 43 (a push this sample)
--                     -> 128; from 17 / 19 -> 52
--   sling 0x8012EBF4: from 0 / 3 / 5 with cond -8, 8 / 9 / 10 / 54 with cond 43 -> 128; 17 / 19 cond 33 -> 133
-- NOT listed (so no gadget use): 2 walk (stick m 1-70), 53 / 55 double-jump start / land, 37 ledge-fall landing,
-- 16 / 18 crouch start / end, swimming 70 / 71 / 76, climbing, every hurt / knockdown / trip / hard landing anim.
-- Movement core names: jump_start = 8, jump = 9 / 10 (the core keeps 10 inside "jump"), fall = 36, djump = 54,
-- crawl = 17 / 19 (the core merges crouch and crawl), swing = a gadget anim already running.
M.GADGET_FROM = {idle = "swing", jog = "swing", run = "swing", jump_start = "swing", jump = "swing",
                 fall = "swing", djump = "swing", swing = "swing", crawl = "crawl"}
-- [helper/monkeyhit] A reaction ends the gadget anim that is running. MEASURED (research copy slot 7, write trace t3,
-- docs/monkeyhit.md): Spike's +0x5E went 5 -> 128 (net swing start) -> 27 (tantrum bump) inside one tick, and while
-- the bumps kept him in 27 the held stick and the right-stick flicks did nothing (no swing, no move, no catch);
-- the waiting push started the swing on the tick anim 0 came back. Vanilla has one anim slot (SetAnim 0x80064208),
-- so every reaction state (the contact handler 0x80066FC8, the landing 0x80066770, the lava row) replaces a club /
-- net / slingback anim the same way. Names = core/movement.lua M.REACT plus swim_hurt (test_monkeyhit checks).
M.REACTION = {hurt = true, hurt_2 = true, knock = true, knock_air = true, knock_land = true, knock_lie = true,
              knock_getup = true, launch = true, trip = true, trip_end = true, hard_land = true, lava = true,
              swim_hurt = true}
function M.reacting(anim) return anim ~= nil and M.REACTION[anim] == true end
-- kind: "club" / "net" / "sling"; anim: the movement core's state (nil = movement core off: no gate).
-- Returns "swing" (normal start), "crawl" (vanilla crawl swing, anim 52), or nil (no gadget use in this state).
function M.gadgetStart(kind, anim)
  if anim == nil then return "swing" end
  local r = M.GADGET_FROM[anim]
  if kind == "sling" then
    if anim == "fall" then return nil end                 -- 36 is not in the slingback rows
    if r == "crawl" then return "crawl" end               -- 133 (crouch pull), the back push is checked by the swing
  end
  return r
end

-- ------------------------------------------------------------------ L2 / L1 (camera rig 0x80048454)
-- L2 pressed (EXE 0x800484C8..0x80048630), not in look mode:
--   slingback (gadget 3): targeting from anims 0, 3, 5, 8, 9, 10, 16, 17, 19, 128-135 (0x8004B4B8, sound 4);
--     any other anim: nothing (silent).
--   radar (gadget 2): nothing.
--   other gadgets: plain look only from anims 0 / 1 (standing) or 70 (treading water) (0x80048398, sound 4);
--     any other anim: refused, sound 0x30 with a 12-tick cooldown (0x8004898C).
-- Movement core names for 3 / 5 / 8 / 9 / 10 / 16 / 17 / 19: jog / run / jump_start / jump / crawl; 128-135 = swing.
M.SLING_TARGET_FROM = {idle = true, jog = true, run = true, jump_start = true, jump = true, crawl = true, swing = true}
M.LOOK_FROM = {idle = true, swim_idle = true}
M.DENY_COOLDOWN = 12   -- EXE 0x800489CC: control +0x2F = 12 ticks between two refusal sounds
-- Returns "target", "look", "deny" or nil (nothing happens).
function M.lookEntry(gadget, anim)
  anim = anim or "idle"   -- movement core off: GMod's own movement has no vanilla state (GUESS: allow)
  if gadget == "sling" then return M.SLING_TARGET_FROM[anim] and "target" or nil end
  if gadget == "radar" then return nil end
  return M.LOOK_FROM[anim] and "look" or "deny"
end

-- In look mode (EXE 0x80048470: plain look, L1 or L2 pressed -> leave, sound 5; 0x80048660: targeting, L1 pressed
-- -> leave (0x8004B510, sound 5); L2 in targeting -> leave (0x8004854C)). Outside look mode L1 recenters (below).
-- mode: nil (normal view), "look", "target". button: "L1" / "L2". Returns "exit", "recenter" or nil.
function M.shoulder(mode, button, recenterCount)
  if mode == "look" or mode == "target" then return "exit" end
  if button == "L1" then return M.recenterAllowed(recenterCount) and "recenter" or nil end
  return nil
end
-- L1 recenter only while the rig's recenter countdown (+0x32, set to 24 by a recenter) is below 15 (EXE
-- 0x80048700): a second L1 within the first 9 ticks of a recenter does nothing. Each recenter plays sound 4.
M.RECENTER_GATE = 15
function M.recenterAllowed(count) return (count or 0) < M.RECENTER_GATE end

-- R1 / R2 in plain look mode: Spike's input mask there is 0xFA (EXE 0x80060AF0: L1 / L2 dropped, R1 / R2 and the
-- face buttons kept), so the jump row fires and the jump action 0x80065C20 leaves look mode (0x80065C74). In the
-- slingback's targeting the mask is 0x2F0 (0x80060B2C: face buttons and L3 only): no jump.
function M.lookJump(mode) return mode == "look" end

-- Look-mode D-pad (EXE 0x8004AD60..0x8004AE2C, raw held pad word 0x800E5478): left -0x18 / right +0x18 added to
-- the yaw step trunc(stick x / 4) (4096 units; the look camera's yaw steps the other way round: see core/camera.lua
-- lookStep), up +0x100 / down -0x100 added to the desired target y (y down: up looks DOWN, like the stick).
M.LOOK_DPAD_YAW = 0x18
M.LOOK_DPAD_PITCH = 0x100
function M.lookDpad(left, right, up, down)
  local yaw, pitch = 0, 0
  if left then yaw = yaw - M.LOOK_DPAD_YAW end
  if right then yaw = yaw + M.LOOK_DPAD_YAW end
  if up then pitch = pitch + M.LOOK_DPAD_PITCH end
  if down then pitch = pitch - M.LOOK_DPAD_PITCH end
  return yaw, pitch
end

-- ------------------------------------------------------------------ crouch (L3) on the pad
-- Rows 0:11 -> 16 (no left stick and L3 held), 17:-12 -> 19 (stick out: crawl), 19:12 -> 17 (stick back),
-- 17:-11 -> 18 (L3 let go with the stick centred: stand up). While crawling L3 does not have to be held. GMod's
-- crouch hull follows IN_DUCK, so the input keeps IN_DUCK down while Spike crawls with the stick out.
function M.holdDuck(anim, stickOut) return anim == "crawl" and stickOut == true end

-- ------------------------------------------------------------------ Select: the gadget menu
-- EXE 0x8005C31C: Select pressed in play -> menu 0x8007292C(0xA) (sound 2); its input loop 0x80080A54: the cursor
-- moves over 8 cells, 4 per row (gadget index = menu order: 0 club, 1 net, 2 radar, 3 slingback, 4 hoop, 5 punch,
-- 6 flyer, 7 RC car): D-pad left / right step inside the row and wrap (0x80080A80..), up / down jump a row (+-4,
-- wrapping); each D-pad press plays sound 0. A face button (pressed) assigns the cell's gadget to that button
-- (0x80080AF8): only if it is unlocked (bit k of 0x800F51C4, else sound 0x30); if the held gadget is the one in that
-- slot, Spike takes the new one (SetGadget); any slot that already had the gadget gets the slot's old content
-- (0x80081144, a swap); sound 0x24.
M.MENU_CELLS, M.MENU_COLS = 8, 4
-- GMod weapons by vanilla menu index (0 club, 1 net, 2 radar, 3 slingback, 4 hoop, 6 flyer); 5 punch, 7 RC car have no
-- weapon: locked cells (greyed, sound 0x30; user decision 2026-12-10)
M.MENU_GADGETS = {[0] = "spike_club", "spike_net", "spike_radar", "spike_slingback"}
M.MENU_GADGETS[4] = "spike_hoop"   -- helper/hoop: Super Hoop cell (vanilla index 4)
M.MENU_GADGETS[6] = "spike_flyer"  -- helper/flyer: Sky Flyer cell (vanilla index 6)
M.MENU_GADGETS[5] = "spike_punch"  -- helper/punch: Magic Punch cell (vanilla index 5)
M.MENU_GADGETS[7] = "spike_rccar"  -- helper/rccar: RC Car cell (vanilla index 7)
function M.menuMove(cur, dir)
  local col, row = cur % M.MENU_COLS, math.floor(cur / M.MENU_COLS)
  local rows = M.MENU_CELLS / M.MENU_COLS
  if dir == "left" then col = (col - 1) % M.MENU_COLS
  elseif dir == "right" then col = (col + 1) % M.MENU_COLS
  elseif dir == "up" then row = (row - 1) % rows
  elseif dir == "down" then row = (row + 1) % rows end
  return row * M.MENU_COLS + col
end
-- slots: {[0] = class or nil, ...} (changed in place); i: slot 0..3; cls: the cell's gadget class; held: the class
-- Spike holds. Returns the class Spike should hold now (nil = unchanged).
function M.menuAssign(slots, i, cls, held)
  local old = slots[i]
  local take = (held ~= nil and held == old) and cls or nil
  for j = 0, 3 do if slots[j] == cls then slots[j] = old end end
  slots[i] = cls
  return take
end
function M.slotString(slots)
  local t = {}
  for j = 0, 3 do t[#t + 1] = slots[j] or "" end
  return table.concat(t, ",")
end

-- ------------------------------------------------------------------ GMod's own pad binds
-- With `joystick 1` GMod's 360controller.cfg binds the pad too (A +jump, B +reload, X +use, Y impulse 100, LB
-- invprev, RB invnext, Back +showscores, Start pause, L3 +duck, R3 +speed, D-pad undo / voice / noclip / +menu,
-- triggers +attack / +attack2; read from garrysmod/cfg/360controller.cfg). For a Spike player these would add
-- non-vanilla actions on top of the vanilla map, so pad-button binds are swallowed (CHOICE). code = the button code
-- PlayerBindPress passes; first / last = JOYSTICK_FIRST / JOYSTICK_LAST.
function M.swallowPadBind(code, first, last)
  return code ~= nil and first ~= nil and last ~= nil and code >= first and code <= last
end

return M
