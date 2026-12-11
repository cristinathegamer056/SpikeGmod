-- Monkey Hunt client (NOT VANILLA, docs/MONKEYHUNT.md): receives the server's state and draws it. Decides nothing.
include("shared.lua")
include("cl_hud.lua")
include("cl_menu.lua")
local BaseClass = baseclass.Get("gamemode_sandbox")

MH.CL = MH.CL or {s = "lobby", set = MH.Round.DEFAULTS, rs = MH.Round.DEFAULTS, scores = {}, names = {}, teams = {},
                  ts = {0, 0}, picks = {}, placed = 0, left = 0, total = 0, nav = true, msg = ""}

local lastState
net.Receive("mh_state", function()
  local n = net.ReadUInt(32)
  local js = util.Decompress(net.ReadData(n) or "")
  local t = js and util.JSONToTable(js)
  if type(t) ~= "table" then return end
  MH.CL = t
  if t.s ~= lastState then
    if t.s == "playing" then MH.PlayingSince = RealTime() end
    lastState = t.s
  end
  if MH.MenuRefresh then MH.MenuRefresh() end
end)

-- [helper/mhsound] The 3-2-1 plays vanilla Time Attack's countdown sounds (core/mh_count.lua): a beep at 3, 2 and 1,
-- the start sound at 0, on every client from the networked countdown end (cl.te, server CurTime). 2-D, through the
-- addon's sound backend (spikegmod/sound_events.lua): a build without the sounds plays nothing.
MH.CountSt = MH.CountSt or {}
local countKey, countEnd
function MH.CountdownSounds(cl, now)
  local names = {}
  if cl.s == "countdown" and cl.te then
    countKey, countEnd = tostring(cl.r) .. ":" .. tostring(cl.te), cl.te
    MH.CountEnd = cl.te   -- cl_hud.lua draws the START! sprite's tail into the playing state
    names = MH.Count.step(MH.CountSt, countKey, cl.te - now)
  elseif countKey then
    -- the server can switch to "playing" before this client's clock reached the end: finish the last countdown
    if cl.s == "playing" then names = MH.Count.step(MH.CountSt, countKey, math.min(0, countEnd - now)) end
    countKey, countEnd = nil, nil
  end
  local SE = SpikeGmod and SpikeGmod.SoundEvents
  for _, name in ipairs(names) do
    if SE and SE.Play then SE.Play(name, {self2d = true}) end
  end
  return names
end
hook.Add("Think", "monkeyhunt_countdown_sounds", function() MH.CountdownSounds(MH.CL, CurTime()) end)

net.Receive("mh_menu", function() MH.OpenMenu() end)
concommand.Add("mh_menu", function() MH.OpenMenu() end, nil, "Monkey Hunt: open the round menu.")

-- The host sees the round menu once when he arrives in the lobby.
hook.Add("InitPostEntity", "monkeyhunt_menu_first", function()
  timer.Simple(3, function()
    local lp = LocalPlayer()
    if IsValid(lp) and MH.IsHost(lp) and MH.CL.s == "lobby" then MH.OpenMenu() end
  end)
end)

-- The addon's sandbox monkey row (lua/spikegmod/hud.lua) counts every free monkey on the map against your own total;
-- the hunt draws its own row (cl_hud.lua: one icon per monkey of the round, like a vanilla level goal) instead.
function GM:Initialize()
  if BaseClass.Initialize then BaseClass.Initialize(self) end
  timer.Simple(0, function() hook.Remove("HUDPaint", "spikegmod_hud") end)
end
