-- Spike Race (NOT VANILLA as a mode, user 2026-12-10, docs/RACE.md): the race logic, pure Lua (no GMod globals).
-- State machine lobby -> countdown -> racing -> results -> lobby, settings checks, checkpoint order, live positions,
-- results with times and DNF, best times, the gadget rule. The server (gamemode/init.lua) owns one state table and
-- asks this module every decision; clients only draw what the server sends.
-- Modelled on vanilla Ape Escape's race against Jake (docs/RACE.md "Vanilla"); the random course, checkpoints on any
-- map, positions for many players and the menu are ours (CHOICE).
local M = {}

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function num(v, d) v = tonumber(v) if not v or v ~= v then return d end return v end

-- ------------------------------------------------------------------------------------------------ settings
M.CP_MIN, M.CP_MAX = 1, 20                  -- CHOICE
M.LEN_MIN, M.LEN_MAX = 1500, 40000          -- CHOICE: course length (path units); Spike runs ~231 u/s (movement core)
M.LEN_PRESETS = {{"Short", 4000}, {"Medium", 8000}, {"Long", 16000}, {"Marathon", 32000}}   -- CHOICE
M.RINGS_MIN, M.RINGS_MAX = 0, 60            -- CHOICE
M.FINISH_GRACE = 30                         -- user 2026-12-10: once the first racer finishes, the others get 30 s,
                                            -- then DNF. Not a host option. (Vanilla: the first into the goal wins.)
M.TEST_GRACE_MIN = 1                        -- CHOICE: shortest grace the server console may force (test aid)
M.GADGET_RULES = {"all", "move", "none"}
M.GADGET_NAMES = {all = "All gadgets", move = "Movement gadgets only (Super Hoop, Sky Flyer)", none = "No gadgets"}
local RULE_OK = {all = true, move = true, none = true}
M.DEFAULTS = {checkpoints = 5,       -- CHOICE
              length = 8000,         -- CHOICE: ~35 s of straight running for Spike, more with turns
              rings = true,          -- user: speed rings like vanilla's, on by default
              ring_count = 12,       -- CHOICE
              gadgets = "move"}      -- CHOICE
M.COUNTDOWN = 3                      -- vanilla: 3-2-1 + START! (spikegmod/gm/countdown.lua)
M.RESULTS_TIME = 15                  -- CHOICE: seconds the results stay before the lobby
M.RESPAWN = 2                        -- CHOICE: respawn delay in a race (at the last checkpoint passed)

local function bool(v, d)
  if type(v) == "string" then return v ~= "0" and v ~= "" and v ~= "false" end
  if type(v) == "number" then return v ~= 0 end
  if type(v) == "boolean" then return v end
  return d
end

-- Any table (menu, ConVars, net) -> clean settings. Never errors. opts.console: the server console may set a shorter
-- finish grace (test aid, s.grace); a host's menu never sends one.
function M.sanitize(s, opts)
  s = type(s) == "table" and s or {}
  local d = M.DEFAULTS
  local grace
  if opts and opts.console and tonumber(s.grace) then
    grace = math.floor(clamp(num(s.grace, M.FINISH_GRACE), M.TEST_GRACE_MIN, M.FINISH_GRACE))
  end
  return {checkpoints = math.floor(clamp(num(s.checkpoints, d.checkpoints), M.CP_MIN, M.CP_MAX)),
          length = math.floor(clamp(num(s.length, d.length), M.LEN_MIN, M.LEN_MAX)),
          rings = bool(s.rings, d.rings),
          ring_count = math.floor(clamp(num(s.ring_count, d.ring_count), M.RINGS_MIN, M.RINGS_MAX)),
          gadgets = RULE_OK[s.gadgets] and s.gadgets or d.gadgets,
          grace = grace}
end

-- Who may change settings and start races: the server console, the listen-server host, a superadmin. Never a bot.
-- (The same rule as Monkey Hunt.)
function M.is_host(info)
  if info.console then return true end
  if info.bot then return false end
  return info.listen_host == true or info.superadmin == true
end

-- ------------------------------------------------------------------------------------------------ gadgets
-- The addon's gadgets (lua/weapons/spike_*.lua). "Movement" = the vanilla gadgets that move Spike himself:
--   spike_hoop   Super Hoop: spin it and keep spinning while running = the fast hoop run (63 PSX/tick, docs/hoop.md)
--   spike_flyer  Sky Flyer: spin it to rise and glide (docs/flyer.md)
-- Not movement: Stun Club, Time Net, Monkey Radar, Slingback Shooter, Magic Punch, RC car (the car moves, not Spike).
-- The Water Net is not a held gadget (it works while swimming, docs/waternet.md) and is never removed.
M.GADGETS = {"spike_club", "spike_net", "spike_radar", "spike_slingback", "spike_hoop", "spike_punch", "spike_flyer",
             "spike_rccar"}
M.MOVE_GADGETS = {"spike_hoop", "spike_flyer"}
local IS_GADGET, IS_MOVE = {}, {}
for _, c in ipairs(M.GADGETS) do IS_GADGET[c] = true end
for _, c in ipairs(M.MOVE_GADGETS) do IS_MOVE[c] = true end
function M.is_gadget(cls) return IS_GADGET[cls] == true end

-- May a player hold weapon class cls during a race under rule? Non-gadget weapons are never allowed in a race
-- (CHOICE: the race is about Spike's own legs and gadgets).
function M.gadget_allowed(rule, cls)
  if not IS_GADGET[cls] then return false end
  if rule == "all" then return true end
  if rule == "move" then return IS_MOVE[cls] == true end
  return false
end

-- What every racer is given at the start line (and on a respawn).
function M.loadout(rule)
  if rule == "all" then return {unpack(M.GADGETS)} end
  if rule == "move" then return {unpack(M.MOVE_GADGETS)} end
  return {}
end

-- ------------------------------------------------------------------------------------------------ state machine
function M.new()
  return {state = "lobby", race = 0, t_end = 0, t_start = 0, racers = {}, order = {}, ncp = 0, settings = nil,
          reason = nil, result = nil}
end

function M.in_race(st) return st.state == "countdown" or st.state == "racing" end

-- Start from the lobby. players = list of {id, name}; ncp = checkpoints of the built course INCLUDING the finish
-- (the course has ncp gates after the start). Returns true, or false + why.
function M.start(st, now, settings, players, ncp)
  if st.state ~= "lobby" then return false, "a race is already running" end
  if not players or #players == 0 then return false, "nobody to race" end
  if not ncp or ncp < 1 then return false, "no course" end
  st.race = st.race + 1
  st.settings = settings
  st.ncp = ncp
  st.state, st.t_end = "countdown", now + M.COUNTDOWN
  st.t_start = st.t_end
  st.racers, st.order, st.reason, st.result, st.winner = {}, {}, nil, nil, nil
  for _, p in ipairs(players) do
    st.racers[p.id] = {id = p.id, name = p.name or p.id, cp = 0, dist = math.huge, fin = nil, dnf = false,
                       left = false}
  end
  M.update_order(st)
  return true
end

function M.is_racer(st, id) return st.racers[id] ~= nil end

-- Advance. Returns an event:
--   "go"     countdown over: unfreeze, the clock runs
--   "end"    the race just ended (st.reason = "all" / "time" (the finish grace ran out) / "empty")
--   "lobby"  results over
-- hold: [helper/victory] seconds a victory still plays (passed to M.finish), default 0.
function M.tick(st, now, hold)
  if st.state == "countdown" then
    if now >= st.t_end then
      st.state = "racing"
      st.t_start = st.t_end
      st.t_end = -1                    -- no clock until the first finish (then FINISH_GRACE, M.pass)
      return "go"
    end
  elseif st.state == "racing" then
    local active = 0
    for _, r in pairs(st.racers) do if not r.fin and not r.dnf and not r.left then active = active + 1 end end
    if active == 0 then
      local any = false
      for _, r in pairs(st.racers) do if r.fin then any = true end end
      M.finish(st, now, any and "all" or "empty", hold)
      return "end"
    end
    if st.t_end > 0 and now >= st.t_end then M.finish(st, now, "time", hold) return "end" end
  elseif st.state == "results" then
    if now >= st.t_end then st.state = "lobby" return "lobby" end
  end
end

-- A racer went through gate k (1-based; gate ncp = the finish). Only the NEXT gate counts (gates in order).
-- Returns "cp", "finish" or nil.
function M.pass(st, id, k, now)
  if st.state ~= "racing" then return nil end
  local r = st.racers[id]
  if not r or r.fin or r.dnf or r.left then return nil end
  if k ~= r.cp + 1 then return nil end
  r.cp = k
  if k >= st.ncp then
    r.fin = now - st.t_start
    r.dist = 0
    if st.t_end < 0 then                                                                             -- the first
      st.t_end = now + (st.settings and st.settings.grace or M.FINISH_GRACE)
      st.winner = id   -- [helper/victory] the first finisher alone plays the stage-clear victory (later ones: nothing)
    end
    M.update_order(st)
    return "finish"
  end
  M.update_order(st)
  return "cp"
end

-- The next gate a racer must pass (1..ncp), or nil when finished / out.
function M.next_gate(st, id)
  local r = st.racers[id]
  if not r or r.fin or r.dnf or r.left then return nil end
  return r.cp + 1
end

-- Distance of a racer to his next gate (path distance with a navmesh, else straight; the server measures it).
function M.set_dist(st, id, d)
  local r = st.racers[id]
  if r and not r.fin then r.dist = d end
end

function M.leave(st, id)
  local r = st.racers[id]
  if r and not r.fin then r.left = true end
  M.update_order(st)
end

-- Order: finished first by time; then gates passed (more first), then distance to the next gate (less first); racers
-- who left or were DNF'd last; then name (stable).
local function before(a, b)
  local af, bf = a.fin ~= nil, b.fin ~= nil
  if af ~= bf then return af end
  if af then if a.fin ~= b.fin then return a.fin < b.fin end return a.name < b.name end
  local ao, bo = a.left or a.dnf, b.left or b.dnf
  if ao ~= bo then return bo end
  if a.cp ~= b.cp then return a.cp > b.cp end
  if a.dist ~= b.dist then return a.dist < b.dist end
  return a.name < b.name
end
M.before = before

function M.update_order(st)
  local list = {}
  for _, r in pairs(st.racers) do list[#list + 1] = r end
  table.sort(list, before)
  st.order = {}
  for i, r in ipairs(list) do st.order[i] = r.id; r.pos = i end
  return st.order
end

function M.position(st, id) local r = st.racers[id] return r and r.pos end

-- "1st", "2nd", "3rd", "4th", ... "11th", "12th", "13th", "21st", ...
function M.ordinal(n)
  n = math.floor(n or 0)
  local t, h = n % 10, n % 100
  local suf = "th"
  if h < 11 or h > 13 then suf = (t == 1 and "st") or (t == 2 and "nd") or (t == 3 and "rd") or "th" end
  return n .. suf
end

-- hold (s, default 0): [helper/victory] a victory still playing: the results stay that much longer (the HUD shows them
-- once it is over), so they are still up for RESULTS_TIME.
function M.finish(st, now, reason, hold)
  for _, r in pairs(st.racers) do if not r.fin then r.dnf = true end end
  M.update_order(st)
  st.state, st.reason, st.t_end = "results", reason, now + M.RESULTS_TIME + math.max(0, tonumber(hold) or 0)
  st.result = M.results(st)
  return st.result
end

-- The host ends the race at once (no results).
function M.abort(st) st.state, st.t_end, st.reason = "lobby", 0, "abort" end

-- [helper/victory] Is this "finish" the race win (the first finisher: vanilla's race win = the stage-clear victory,
-- docs/victory.md)? Later finishers get nothing (CHOICE: vanilla has one racer against Jake; a loss there just ends).
function M.is_winner(st, id) return st.winner ~= nil and st.winner == id end

-- Results: rows in finish order {pos, id, name, time (s) or nil, dnf, left, cp}; winner = the first finisher.
function M.results(st)
  local rows = {}
  for i, id in ipairs(st.order) do
    local r = st.racers[id]
    rows[i] = {pos = i, id = id, name = r.name, time = r.fin, dnf = r.fin == nil, left = r.left, cp = r.cp}
  end
  return {rows = rows, reason = st.reason, ncp = st.ncp, winner = (rows[1] and rows[1].time) and rows[1].name or nil}
end

-- ------------------------------------------------------------------------------------------------ best times
-- One record per map AND course settings (CHOICE: random courses differ every race, so a record compares only races
-- built with the same checkpoints / length / rings / gadget rule on the same map).
function M.best_key(map, s)
  return string.format("%s|cp%d|len%d|%s|%s", tostring(map), s.checkpoints, s.length,
    s.rings and ("r" .. s.ring_count) or "r0", s.gadgets)
end

-- Is a finish time a new record? (lower is better)
function M.is_better(t, old)
  if not t then return false end
  if type(old) ~= "table" or tonumber(old.time) == nil then return true end
  return t < tonumber(old.time) - 1e-6
end

-- After a race: update the saved records (all = table key -> {time, name, date}) and the session ones. Returns
-- {new_best = bool, old_best = record|nil, best = record, session_best = record, new_session = bool}.
function M.record(all, session, key, result, date)
  local out = {old_best = all[key]}
  local first = result.rows[1]
  if first and first.time then
    local rec = {time = first.time, name = first.name, date = date}
    if M.is_better(first.time, all[key]) then all[key] = rec; out.new_best = true end
    if M.is_better(first.time, session[key]) then session[key] = rec; out.new_session = true end
  end
  out.best, out.session_best = all[key], session[key]
  return out
end

-- ------------------------------------------------------------------------------------------------ text
-- "m:ss.cc" race clock.
function M.clock(sec)
  if not sec then return "--:--.--" end
  sec = math.max(0, sec)
  local cs = math.floor(sec * 100 + 0.5)
  return string.format("%d:%02d.%02d", math.floor(cs / 6000), math.floor(cs / 100) % 60, cs % 100)
end

function M.length_label(len)
  for _, p in ipairs(M.LEN_PRESETS) do if p[2] == len then return string.format("%s (%d u)", p[1], len) end end
  return string.format("%d u", len)
end

function M.announce(r)
  local why = r.reason == "time" and string.format("Time's up (%d s after the winner)!", M.FINISH_GRACE) or r.reason == "empty" and "Nobody left in the race." or "Race over!"
  if r.winner then
    return string.format("%s %s wins in %s.", why, r.winner, M.clock(r.rows[1].time))
  end
  return why .. " Nobody reached the finish."
end

-- Music (user 2026-12-10: the race plays the Jake race theme by default). What the client does when the state changes:
-- "play" when the race starts (countdown), "stop" when it leaves the race; nil = nothing.
function M.music_action(prev, cur)
  local was, now = prev == "countdown" or prev == "racing", cur == "countdown" or cur == "racing"
  if now and not was then return "play" end
  if was and not now then return "stop" end
  return nil
end

-- [helper/navconfirm] texts shared with Monkey Hunt's flow (the generator itself is GMod's).
M.NAVGEN_CONFIRM = "Building a navmesh can freeze Garry's Mod for several minutes on big maps. The map reloads when "
  .. "it's done, and this only has to happen once per map. Continue?"
M.NAVGEN_CHAT = "The host is building a navmesh for this map. The game may freeze for several minutes; the map "
  .. "reloads when it's done."
function M.navgen_label(elapsed)
  local s = math.floor(math.max(0, elapsed or 0))
  return string.format("Building navmesh... %d:%02d (the game may freeze; the map reloads when it's done)",
    math.floor(s / 60), s % 60)
end

return M
