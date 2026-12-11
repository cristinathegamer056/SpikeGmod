-- Input sources for Spike's gadget controls, pure Lua (no GMod API). A source turns some device into one pad
-- sample every 1/60 s; the client glue (spikegmod/input.lua) feeds the chosen source's right stick into the gesture
-- engine (core/gesture.lua), reads its face buttons (gadget slots) and R1/R2 (jump), and passes its left stick on
-- (to the movement core).
--
-- Source interface (a plain table):
--   name       string, unique ("module", "pad", "mouse")
--   priority   number, higher wins when several are active at once
--   available  function() -> bool       the device/API exists right now
--   poll       function(dt) -> sample or nil, called once per 1/60 s sample; sample = {
--                rx, ry, lx, ly   sticks, -128..127, x right, y UP (the game's ring convention)
--                buttons          set of names that are down: slot0 slot1 slot2 slot3 (triangle square circle
--                                 cross), jump (R1 or R2)
--                analogLeft       true if lx/ly are a real analog stick (gaits apply), false/nil for keys
--              }
--   rumble     optional function(low, high, seconds): vibration (vanilla gadget rumble, strengths GUESS)
--
-- Planned: a client binary module (gmcl_spikepad_win64.dll, SDL3/hidapi: native DualSense/DS4 + rumble) registers
-- as source "module" with the highest priority. It is NOT part of this addon: installing it means copying a DLL into
-- garrysmod/lua/bin, outside our addon folder, which needs the user's OK first (docs/input.md).
local M = {}

M.MODES = {auto = true, module = true, pad = true, mouse = true}
M.ACTIVE_FOR = 2.0   -- GUESS: seconds a source stays "the one in use" after its last activity (auto mode)
M.ACTIVE_RADIUS = 40 -- GUESS: a stick counts as used beyond this raw radius (below the vanilla dead zone ~52)

function M.new() return {sources = {}, lastActive = {}, current = nil} end

function M.register(reg, src)
  for i, s in ipairs(reg.sources) do
    if s.name == src.name then reg.sources[i] = src return src end
  end
  reg.sources[#reg.sources + 1] = src
  return src
end

function M.get(reg, name)
  for _, s in ipairs(reg.sources) do if s.name == name then return s end end
end

-- Did this sample show the player using the device?
function M.activity(smp)
  if not smp then return false end
  local r = M.ACTIVE_RADIUS * M.ACTIVE_RADIUS
  if (smp.rx or 0) ^ 2 + (smp.ry or 0) ^ 2 > r then return true end
  if smp.analogLeft and (smp.lx or 0) ^ 2 + (smp.ly or 0) ^ 2 > r then return true end
  return smp.buttons ~= nil and next(smp.buttons) ~= nil
end

-- Poll every available source for this sample and choose one. mode "auto": the source used most recently (within
-- ACTIVE_FOR seconds) wins, ties and idle time go to the highest priority; any other mode forces that source (if
-- available). Returns the chosen source's sample (or nil) and its name.
function M.poll(reg, mode, now, dt)
  local samples, best, bestT, bestP = {}, nil, nil, nil
  for _, s in ipairs(reg.sources) do
    if (mode == "auto" or mode == s.name) and s.available() then
      local smp = s.poll(dt)
      samples[s.name] = smp
      if M.activity(smp) then reg.lastActive[s.name] = now end
      local last = reg.lastActive[s.name]
      local t = (last and now - last <= M.ACTIVE_FOR) and last or -math.huge
      if best == nil or t > bestT or (t == bestT and s.priority > bestP) then
        best, bestT, bestP = s, t, s.priority
      end
    end
  end
  reg.current = best and best.name or nil
  return best and samples[best.name] or nil, reg.current
end

-- ---------------------------------------------------------------- helpers shared by the sources
-- GMod analog axis value -> stick unit (-128..127). input.GetAnalogValue's joystick range is +-32767 (GUESS until
-- checked in game); `invert` flips the sign (Source's Y axes grow DOWN: GUESS).
function M.axis(v, invert)
  local s = math.floor((v or 0) / 256)
  if invert then s = -s - 1 end
  if s < -128 then s = -128 elseif s > 127 then s = 127 end
  return s
end

-- Left stick: no speeds here. The raw stick goes to the vanilla movement core (core/movement.lua, MoveCore.padCmd
-- from spikegmod/input.lua), which alone picks walk / jog / run and their speeds (EXE, research/NOTES.md "Movement").

-- Vanilla gadget slots (MEASURED 0x800F51A8: slot 0 triangle, 1 square, 2 circle, 3 cross). The default content is
-- the research save's slot 9 layout (club on triangle, net on cross). Parses "a,b,c,d" into {[0]=a, ...} ("" = empty).
M.DEFAULT_SLOTS = "spike_club,,,spike_net"
function M.parseSlots(s)
  local out, i = {}, 0
  for part in ((s or "") .. ","):gmatch("([^,]*),") do
    if i > 3 then break end
    part = part:match("^%s*(.-)%s*$")
    out[i] = part ~= "" and part or nil
    i = i + 1
  end
  return out
end

-- Newly pressed buttons between two samples' button sets.
function M.pressed(prev, cur)
  local out = {}
  for k in pairs(cur or {}) do if not (prev and prev[k]) then out[k] = true end end
  return out
end

return M
