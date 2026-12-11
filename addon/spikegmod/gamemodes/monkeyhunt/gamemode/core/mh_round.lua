-- Monkey Hunt (NOT VANILLA, user 2026-12-10, docs/MONKEYHUNT.md): the round logic, pure Lua (no GMod globals).
-- State machine lobby -> countdown -> playing -> results -> lobby, settings checks, scoring for the three modes,
-- team balance, the co-op best record. The server (gamemode/init.lua) owns one state table and asks this module
-- every decision; clients only draw what the server sends.
-- Every number here is a CHOICE (no vanilla mode works like this: vanilla Time Attack is a solo run of a fixed
-- stage against a stored time, see docs/MONKEYHUNT.md).
local M = {}

-- Monkey classes the addon ships (addon/spikegmod/lua/entities/spike_monkey*.lua), menu order.
M.TYPES = {
  {cls = "spike_monkey",         name = "Pipo Monkey"},
  {cls = "spike_monkey_snow",    name = "Pipo Monkey (Snow)"},
  {cls = "spike_monkey_suit",    name = "Pipo Monkey (Suit)"},
  {cls = "spike_monkey_gunner",  name = "Gunner (fights back)"},
  {cls = "spike_monkey_bomber",  name = "Missiles (fights back)"},
  {cls = "spike_monkey_brawler", name = "Machine gun (fights back)"},
  {cls = "spike_monkey_pistol",  name = "Blaster (fights back)"},
  {cls = "spike_monkey_thrower", name = "Rock thrower (fights back)"},
}
local KNOWN = {}
for i, t in ipairs(M.TYPES) do KNOWN[t.cls] = i end
M.KNOWN = KNOWN

M.MODES = {"ffa", "teams", "coop"}
M.MODE_NAMES = {ffa = "Each player for themselves", teams = "Teams (two teams)", coop = "Co-op total"}
local MODE_OK = {ffa = true, teams = true, coop = true}

M.TIME_PRESETS = {60, 180, 300, 600, 900}   -- user: 1 / 3 / 5 / 10 / 15 min
M.TIME_MIN, M.TIME_MAX = 30, 3600          -- CHOICE: custom time 0.5 .. 60 min
M.UNLIMITED = 0                            -- user 2026-12-10: time 0 = no time limit, no timer shown; the round
                                           -- ends when every monkey is caught or the host ends it
M.TEST_TIME_MIN = 5                        -- CHOICE: shortest time the server console may force (test aid, mh_start <s>)
M.COUNT_MIN, M.COUNT_MAX = 1, 100          -- CHOICE: 100 NextBots is already heavy for a listen server
M.DEFAULTS = {time = 300, count = 20, types = {"spike_monkey"}, random = true, mode = "ffa",  -- count 20: user
              dispensers = 4}   -- [helper/dispenser] CHOICE: 4 cookie dispensers a round, a fixed number
M.DISP_MIN, M.DISP_MAX = 0, 100            -- [helper/dispenser] CHOICE: 0 = none; vanilla levels have one each
                                            -- [helper/disp100] max 20 -> 100 (user request)
M.COUNTDOWN = 3                            -- user: 3-2-1
M.RESULTS_TIME = 12                        -- CHOICE: seconds the results screen stays before the lobby
M.RESPAWN = 2                              -- CHOICE: respawn delay in a round (vanilla death takes 4.1 s)
M.TEAM_A, M.TEAM_B = 1, 2

local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

-- "a,b,c" -> list of known classes in menu order, no duplicates. Unknown names are dropped.
function M.parse_types(s)
  local seen = {}
  for w in tostring(s or ""):gmatch("[%w_]+") do if KNOWN[w] then seen[w] = true end end
  local out = {}
  for _, t in ipairs(M.TYPES) do if seen[t.cls] then out[#out + 1] = t.cls end end
  return out
end
function M.format_types(list)
  return table.concat(M.parse_types(table.concat(list or {}, ",")), ",")
end

-- Any table (menu, ConVars, net) -> a clean settings table. Never errors.
function M.sanitize(s, opts)
  s = type(s) == "table" and s or {}
  local d = M.DEFAULTS
  local tmin = (opts and opts.console) and M.TEST_TIME_MIN or M.TIME_MIN
  local time = tonumber(s.time); if not time or time ~= time then time = d.time end
  local count = tonumber(s.count); if not count or count ~= count then count = d.count end
  local disp = tonumber(s.dispensers); if not disp or disp ~= disp then disp = d.dispensers end
  local types = type(s.types) == "table" and M.parse_types(table.concat(s.types, ",")) or M.parse_types(s.types)
  local random = s.random
  if type(random) == "string" then random = random ~= "0" and random ~= "" and random ~= "false"
  elseif type(random) == "number" then random = random ~= 0
  elseif type(random) ~= "boolean" then random = d.random end
  if #types == 0 then random = true end   -- nothing ticked: the mix (never a round without monkeys)
  local mode = MODE_OK[s.mode] and s.mode or d.mode
  time = (time == M.UNLIMITED) and M.UNLIMITED or math.floor(clamp(time, tmin, M.TIME_MAX))
  return {time = time, count = math.floor(clamp(count, M.COUNT_MIN, M.COUNT_MAX)),
          types = types, random = random, mode = mode,
          dispensers = math.floor(clamp(disp, M.DISP_MIN, M.DISP_MAX))}
end

-- [helper/aggression] The menu's aggression value (spike_monkey_aggression, 0-3, 1 = vanilla) or nil when absent / bad.
M.AGGR_MIN, M.AGGR_MAX = 0, 3
function M.sanitize_aggression(v)
  v = tonumber(v)
  if not v or v ~= v then return nil end
  return math.floor(clamp(v, M.AGGR_MIN, M.AGGR_MAX) * 10 + 0.5) / 10
end

-- n monkey classes for a round. rand(k) -> integer 1..k (math.random).
function M.pick_classes(s, n, rand)
  local pool = {}
  if s.random or #(s.types or {}) == 0 then
    for _, t in ipairs(M.TYPES) do pool[#pool + 1] = t.cls end
  else
    for _, c in ipairs(s.types) do pool[#pool + 1] = c end
  end
  local out = {}
  for i = 1, n do out[i] = pool[rand(#pool)] end
  return out
end

-- Who may change settings and start rounds: the server console, the listen-server host, a superadmin. Never a bot.
-- info = {console = bool, bot = bool, listen_host = bool, superadmin = bool}
function M.is_host(info)
  if info.console then return true end
  if info.bot then return false end
  return info.listen_host == true or info.superadmin == true
end

-- ------------------------------------------------------------------------------------------------ state machine
function M.new()
  return {state = "lobby", round = 0, t_end = 0, scores = {}, names = {}, teams = {}, team_scores = {0, 0},
          total = 0, placed = 0, left = 0, settings = nil, reason = nil, result = nil, time_left = 0}
end

function M.in_round(st) return st.state == "countdown" or st.state == "playing" end

-- Start from the lobby. players = list of {id, name, team}. Returns true, or false + why.
function M.start(st, now, settings, players)
  if st.state ~= "lobby" then return false, "a round is already running" end
  st.round = st.round + 1
  st.settings = settings
  st.state, st.t_end = "countdown", now + M.COUNTDOWN
  st.scores, st.names, st.teams, st.team_scores = {}, {}, {}, {0, 0}
  st.total, st.placed, st.left, st.reason, st.result, st.time_left = 0, 0, 0, nil, nil, 0
  for _, p in ipairs(players or {}) do M.join(st, p.id, p.name, p.team) end
  if settings.mode == "teams" then M.balance(st, players) end
  return true
end

-- A player in the round (start, late join, name change). team only matters in team mode.
function M.join(st, id, name, team)
  st.names[id] = name or st.names[id] or id
  if st.scores[id] == nil then st.scores[id] = 0 end
  if team == M.TEAM_A or team == M.TEAM_B then st.teams[id] = team end
end

local function team_counts(st, only)
  local a, b = 0, 0
  for id, t in pairs(st.teams) do
    if not only or only[id] then
      if t == M.TEAM_A then a = a + 1 elseif t == M.TEAM_B then b = b + 1 end
    end
  end
  return a, b
end

-- The team a new player goes to: the smaller one (A on a tie).
function M.smaller_team(st, only)
  local a, b = team_counts(st, only)
  return b < a and M.TEAM_B or M.TEAM_A
end

-- Team mode: players who picked keep their team (never moved: user "players pick or are auto-balanced"); the rest
-- fill the smaller team, in the given order. players = list of {id} (who is here now). Returns the teams table.
function M.balance(st, players)
  local here = {}
  for _, p in ipairs(players or {}) do here[p.id] = true end
  for _, p in ipairs(players or {}) do
    if st.teams[p.id] ~= M.TEAM_A and st.teams[p.id] ~= M.TEAM_B then
      st.teams[p.id] = M.smaller_team(st, here)
    end
  end
  return st.teams
end

-- The countdown is over: the server places the monkeys, then calls M.placed.
function M.placed(st, n)
  st.placed, st.left = n, n
end

-- Advance. left = hunt monkeys still on the map (server count). Returns an event:
--   "begin"  countdown over: place the monkeys now (then M.placed)
--   "end"    the round just ended (st.reason = "all" / "time" / "none"); remove the monkeys, save a co-op best
--   "lobby"  results over
function M.tick(st, now, left)
  if st.state == "countdown" then
    if now >= st.t_end then
      st.state = "playing"
      st.t_end = (st.settings.time == M.UNLIMITED) and -1 or now + st.settings.time   -- -1: no limit
      return "begin"
    end
  elseif st.state == "playing" then
    if left ~= nil then st.left = left end
    if st.placed <= 0 then M.finish(st, now, "none") return "end" end
    if st.left <= 0 then M.finish(st, now, "all") return "end" end
    if st.settings.time ~= M.UNLIMITED and now >= st.t_end then M.finish(st, now, "time") return "end" end
  elseif st.state == "results" then
    if now >= st.t_end then
      st.state = "lobby"
      return "lobby"
    end
  end
end

function M.finish(st, now, reason)
  st.time_left = (st.state == "playing" and st.settings and st.settings.time ~= M.UNLIMITED)
    and math.max(0, st.t_end - now) or 0
  st.state, st.reason, st.t_end = "results", reason, now + M.RESULTS_TIME
  st.left = math.max(0, st.left)
  st.result = M.results(st)
  return st.result
end

-- The host ends the round at once (no results).
function M.abort(st)
  st.state, st.t_end, st.reason = "lobby", 0, "abort"
end

-- A hunt monkey of this round was caught by player id. Counted only while playing. Returns true when counted.
function M.catch(st, id, name)
  if st.state ~= "playing" then return false end
  if st.scores[id] == nil then M.join(st, id, name) end
  st.scores[id] = st.scores[id] + 1
  st.total = st.total + 1
  local t = st.teams[id]
  if st.settings and st.settings.mode == "teams" and (t == M.TEAM_A or t == M.TEAM_B) then
    st.team_scores[t] = st.team_scores[t] + 1
  end
  return true
end

-- ------------------------------------------------------------------------------------------------ results
-- Rows sorted by catches (most first), then name. winners = every player with the top score (a tie shares it);
-- nobody wins with 0.
function M.results(st)
  local rows = {}
  for id, n in pairs(st.scores) do
    rows[#rows + 1] = {id = id, name = tostring(st.names[id] or id), n = n, team = st.teams[id]}
  end
  table.sort(rows, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.name < b.name end)
  local mode = st.settings and st.settings.mode or "ffa"
  local r = {mode = mode, rows = rows, total = st.total, placed = st.placed, reason = st.reason,
             time_left = st.time_left, winners = {}}
  if mode == "teams" then
    local a, b = st.team_scores[1], st.team_scores[2]
    r.team_scores = {a, b}
    r.win_team = (a > b) and M.TEAM_A or (b > a) and M.TEAM_B or 0   -- 0 = draw
  elseif mode == "coop" then
    r.win_team = nil
  end
  local top = rows[1] and rows[1].n or 0
  if top > 0 then
    for _, row in ipairs(rows) do if row.n == top then r.winners[#r.winners + 1] = row.name end end
  end
  return r
end

-- [helper/victory] Who plays the stage-clear victory (vanilla: the last monkey of a level, docs/victory.md) at the end
-- of a round, from the results r (after the co-op best is known: r.new_best). Returns a list of player ids (maybe empty).
-- CHOICE values (NOT VANILLA: vanilla has one player):
--   ffa    every player with the top score (a tie shares it; nobody with 0), like r.winners
--   teams  every player of the winning team, catches or not; a draw: nobody
--   coop   everyone in the round when all monkeys were caught (reason "all") or the round set a new best; else nobody
function M.victors(r)
  local ids = {}
  if type(r) ~= "table" or type(r.rows) ~= "table" then return ids end
  if r.mode == "teams" then
    if r.win_team and r.win_team ~= 0 then
      for _, row in ipairs(r.rows) do if row.team == r.win_team then ids[#ids + 1] = row.id end end
    end
  elseif r.mode == "coop" then
    if r.reason == "all" or r.new_best then
      for _, row in ipairs(r.rows) do ids[#ids + 1] = row.id end
    end
  else
    local top = r.rows[1] and r.rows[1].n or 0
    if top > 0 then
      for _, row in ipairs(r.rows) do if row.n == top then ids[#ids + 1] = row.id end end
    end
  end
  return ids
end

-- [helper/victory] A victory plays for sec seconds: the results stay that much longer (the HUD shows them after it).
function M.hold_results(st, sec)
  sec = tonumber(sec) or 0
  if st.state == "results" and sec > 0 then st.t_end = st.t_end + sec end
end

-- Co-op record, one per map and monkey count (CHOICE: a 40-monkey round cannot be compared with a 10-monkey one).
function M.best_key(map, count) return tostring(map) .. "|" .. tostring(count) end

-- Is a co-op result better than the record? More monkeys wins; the same number with more time left wins.
function M.is_better(new, old)
  if type(old) ~= "table" or tonumber(old.total) == nil then return (new.total or 0) > 0 end
  if new.total ~= old.total then return new.total > old.total end
  return (new.time_left or 0) > (tonumber(old.time_left) or 0) + 0.5
end

-- Round time for menus and messages: "m:ss" or "no time limit".
function M.time_label(t) if t == M.UNLIMITED then return "no time limit" end return M.clock(t) end

-- [helper/navconfirm] Navmesh generation (GMod's own generator, heavy on big maps; user decision: warn + confirm).
-- GMod's navmesh library has no progress getter (BeginGeneration / IsGenerating only), so the HUD shows elapsed time.
M.NAVGEN_CONFIRM = "Building a navmesh can freeze Garry's Mod for several minutes on big maps. The map reloads when "
  .. "it's done, and this only has to happen once per map. Continue?"
M.NAVGEN_CHAT = "The host is building a navmesh for this map. The game may freeze for several minutes; the map "
  .. "reloads when it's done."
function M.navgen_label(elapsed)
  return "Building navmesh... " .. M.clock(math.floor(math.max(0, elapsed or 0))) .. " (the game may freeze; the map "
    .. "reloads when it's done)"
end

-- "m:ss" for the HUD timer (whole seconds, rounded up so 0:00 shows only at the end).
function M.clock(sec)
  sec = math.max(0, math.ceil((sec or 0) - 1e-6))
  return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- Vanilla-style monkey row for the round: one icon per monkey of the round, a glass dome per monkey gone (caught or
-- removed), like a vanilla level goal. More monkeys than max_icons: the row is scaled (CHOICE), the domes rounded down
-- so the row is only full when every monkey is gone. Returns icons, domes.
function M.row_icons(placed, left, max_icons)
  placed, left = math.max(0, placed or 0), math.max(0, left or 0)
  local gone = math.max(0, placed - left)
  if placed <= max_icons then return placed, gone end
  local domes = math.floor(gone * max_icons / placed)
  if left == 0 then domes = max_icons end
  return max_icons, domes
end

-- One-line winner announcement for the chat / results title.
function M.announce(r, teamName)
  teamName = teamName or function(t) return t == M.TEAM_A and "Blue" or "Red" end
  local why = r.reason == "all" and "All monkeys caught!" or r.reason == "time" and "Time's up!"
    or r.reason == "none" and "No monkey could be placed." or "Round over."
  if r.mode == "coop" then
    return string.format("%s Together you caught %d of %d.", why, r.total, r.placed)
  elseif r.mode == "teams" then
    local s = r.team_scores or {0, 0}
    if r.win_team == 0 then return string.format("%s Draw, %d to %d.", why, s[1], s[2]) end
    return string.format("%s %s team wins, %d to %d.", why, teamName(r.win_team), s[r.win_team], s[3 - r.win_team])
  end
  if #r.winners == 0 then return why .. " Nobody caught a monkey." end
  if #r.winners == 1 then return string.format("%s %s wins with %d.", why, r.winners[1], r.rows[1].n) end
  return string.format("%s Tie: %s with %d each.", why, table.concat(r.winners, ", "), r.rows[1].n)
end

return M
