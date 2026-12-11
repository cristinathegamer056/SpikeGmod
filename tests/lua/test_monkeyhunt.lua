-- Monkey Hunt gamemode (NOT VANILLA, docs/MONKEYHUNT.md): the pure round logic and placement picking.
local GM_DIR = "addon/spikegmod/gamemodes/monkeyhunt/"
local R = dofile(GM_DIR .. "gamemode/core/mh_round.lua")
local P = dofile(GM_DIR .. "gamemode/core/mh_place.lua")
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

-- deterministic random sources
local function lcg(seed)
  local s = seed or 12345
  local function f() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
  return f, function(k) return math.floor(f() * k) + 1 end
end

-- ---------------------------------------------------------------------------------------------- settings
function T.types_match_the_entity_files()
  -- every monkey entity file the addon ships is a type, and nothing else
  local p = io.popen('dir /b "addon\\spikegmod\\lua\\entities\\spike_monkey*.lua" 2>nul')
  local files = {}
  for line in p:lines() do files[line:gsub("%.lua$", "")] = true end
  p:close()
  local n = 0
  for cls in pairs(files) do n = n + 1; assert(R.KNOWN[cls], cls .. " missing from MH TYPES") end
  eq(#R.TYPES, n, "type count")
end

function T.sanitize_clamps_and_defaults()
  local s = R.sanitize(nil)
  eq(s.time, 300); eq(s.count, 20); eq(s.mode, "ffa"); eq(s.random, true)
  s = R.sanitize({time = 5, count = 1000, mode = "bogus", types = "spike_monkey_snow,nope,spike_monkey", random = "0"})
  eq(s.time, R.TIME_MIN); eq(s.count, R.COUNT_MAX); eq(s.mode, "ffa"); eq(s.random, false)
  eq(table.concat(s.types, ","), "spike_monkey,spike_monkey_snow", "menu order, unknown dropped")
  s = R.sanitize({time = 0 / 0, count = -3, types = {}, random = false})
  eq(s.time, 300, "NaN -> default"); eq(s.count, 1); eq(s.random, true, "no type ticked -> mix")
  eq(R.sanitize({time = 7}, {console = true}).time, 7, "console test aid")
  eq(R.sanitize({time = 2}, {console = true}).time, R.TEST_TIME_MIN)
  eq(R.sanitize({time = 99999}).time, R.TIME_MAX)
  for _, m in ipairs(R.MODES) do eq(R.sanitize({mode = m}).mode, m) end
end

function T.types_round_trip()
  eq(R.format_types({"spike_monkey_thrower", "spike_monkey", "spike_monkey"}), "spike_monkey,spike_monkey_thrower")
  eq(#R.parse_types(""), 0)
end

function T.pick_classes_uses_only_ticked_types_or_all()
  local _, ri = lcg(7)
  local s = R.sanitize({types = "spike_monkey_suit,spike_monkey_pistol", random = 0})
  local seen = {}
  for _, c in ipairs(R.pick_classes(s, 200, ri)) do seen[c] = true end
  assert(seen.spike_monkey_suit and seen.spike_monkey_pistol)
  for c in pairs(seen) do assert(c == "spike_monkey_suit" or c == "spike_monkey_pistol", c) end
  seen = {}
  for _, c in ipairs(R.pick_classes(R.sanitize({random = 1}), 400, ri)) do seen[c] = true end
  for _, t in ipairs(R.TYPES) do assert(seen[t.cls], "mix includes " .. t.cls) end
  eq(#R.pick_classes(s, 20, ri), 20)
end

function T.host_rule()
  assert(R.is_host({console = true}))
  assert(R.is_host({listen_host = true}))
  assert(R.is_host({superadmin = true}))
  assert(not R.is_host({}))
  assert(not R.is_host({bot = true, superadmin = true}), "a bot is never the host")
end

-- ---------------------------------------------------------------------------------------------- state machine
local function players(...) local out = {} for i, n in ipairs({...}) do out[i] = {id = n, name = n} end return out end

function T.full_round_ends_early_when_all_caught()
  local st = R.new()
  local s = R.sanitize({time = 60, count = 3, mode = "ffa"})
  assert(R.start(st, 100, s, players("a", "b")))
  eq(st.state, "countdown")
  assert(not R.start(st, 100, s, {}), "no second start")
  eq(R.tick(st, 101, 0), nil, "countdown runs")
  assert(not R.catch(st, "a"), "no catch before playing")
  eq(R.tick(st, 103, 0), "begin")
  eq(st.state, "playing"); eq(st.t_end, 163)
  R.placed(st, 3)
  eq(R.tick(st, 104, 3), nil)
  assert(R.catch(st, "a")); assert(R.catch(st, "b")); assert(R.catch(st, "b"))
  eq(R.tick(st, 110, 0), "end")
  eq(st.state, "results"); eq(st.reason, "all"); eq(st.time_left, 53)
  local r = st.result
  eq(r.rows[1].name, "b"); eq(r.rows[1].n, 2); eq(#r.winners, 1); eq(r.winners[1], "b")
  assert(not R.catch(st, "a"), "no catch in results")
  eq(R.tick(st, 110 + R.RESULTS_TIME - 1, 0), nil)
  eq(R.tick(st, 110 + R.RESULTS_TIME, 0), "lobby")
  eq(st.state, "lobby")
  assert(R.start(st, 200, s, players("a")), "next round")
  eq(st.round, 2); eq(st.scores.a, 0); eq(st.scores.b, nil, "fresh scores")
end

function T.round_ends_on_time()
  local st = R.new()
  R.start(st, 0, R.sanitize({time = 30, count = 5}), players("a"))
  R.tick(st, 3, nil); R.placed(st, 5)
  eq(R.tick(st, 32.9, 5), nil)
  eq(R.tick(st, 33, 4), "end")
  eq(st.reason, "time"); eq(st.left, 4); eq(st.time_left, 0)
end

-- Unlimited time (user 2026-12-10): no time end, the round ends only when every monkey is gone (or the host ends it).
function T.unlimited_round_never_ends_on_time()
  eq(R.sanitize({time = 0}).time, R.UNLIMITED)
  eq(R.sanitize({time = 10}).time, R.TIME_MIN)          -- small non-zero values still clamp
  eq(R.time_label(0), "no time limit"); eq(R.time_label(90), "1:30")
  local st = R.new()
  R.start(st, 0, R.sanitize({time = 0, count = 3}), players("a"))
  R.tick(st, 3, nil); R.placed(st, 3)
  eq(R.tick(st, 100000, 3), nil, "still playing after a long time")
  R.catch(st, "a", "a")
  eq(R.tick(st, 100001, 2), nil)
  eq(R.tick(st, 100002, 0), "end"); eq(st.reason, "all"); eq(st.time_left, 0)
  local st2 = R.new()
  R.start(st2, 0, R.sanitize({time = 0, count = 3}), players("a"))
  R.tick(st2, 3, nil); R.placed(st2, 3)
  R.abort(st2); eq(st2.state, "lobby")
end

function T.removed_monkeys_lower_left_but_score_nothing()
  local st = R.new()
  R.start(st, 0, R.sanitize({time = 60, count = 2}), players("a"))
  R.tick(st, 3); R.placed(st, 2)
  eq(R.tick(st, 4, 1), nil)       -- one removed by other means: left 1, nobody scored
  eq(st.total, 0); eq(st.left, 1)
  eq(R.tick(st, 5, 0), "end"); eq(st.reason, "all")
  eq(#st.result.winners, 0)
end

function T.no_monkeys_placed_ends_at_once()
  local st = R.new()
  R.start(st, 0, R.sanitize({}), players("a"))
  R.tick(st, 3); R.placed(st, 0)
  eq(R.tick(st, 3.1, 0), "end"); eq(st.reason, "none")
end

function T.abort_goes_to_lobby()
  local st = R.new()
  R.start(st, 0, R.sanitize({}), players("a"))
  R.abort(st)
  eq(st.state, "lobby"); assert(not R.in_round(st))
end

function T.late_joiner_scores()
  local st = R.new()
  R.start(st, 0, R.sanitize({}), players("a"))
  R.tick(st, 3); R.placed(st, 4)
  R.join(st, "late", "Late")
  assert(R.catch(st, "late"))
  assert(R.catch(st, "ghost", "Ghost"), "an unknown id joins on its first catch")
  eq(st.scores.late, 1); eq(st.names.ghost, "Ghost")
end

function T.ffa_tie_and_zero()
  local st = R.new()
  R.start(st, 0, R.sanitize({}), players("a", "b", "c"))
  R.tick(st, 3); R.placed(st, 9)
  R.catch(st, "a"); R.catch(st, "b")
  R.finish(st, 10, "time")
  eq(#st.result.winners, 2)
  assert(R.announce(st.result):find("Tie"))
end

function T.teams_balance_keeps_picks_and_fills_smaller()
  local st = R.new()
  local ps = {{id = "a", name = "a", team = R.TEAM_B}, {id = "b", name = "b", team = R.TEAM_B},
              {id = "c", name = "c"}, {id = "d", name = "d"}, {id = "e", name = "e"}}
  R.start(st, 0, R.sanitize({mode = "teams"}), ps)
  eq(st.teams.a, R.TEAM_B); eq(st.teams.b, R.TEAM_B, "picks kept")
  eq(st.teams.c, R.TEAM_A); eq(st.teams.d, R.TEAM_A); eq(st.teams.e, R.TEAM_A)
  -- a late joiner goes to the smaller team
  eq(R.smaller_team(st), R.TEAM_B)
end

function T.teams_scoring_and_draw()
  local st = R.new()
  R.start(st, 0, R.sanitize({mode = "teams"}), players("a", "b"))
  R.tick(st, 3); R.placed(st, 5)
  local ta, tb = st.teams.a, st.teams.b
  assert(ta ~= tb, "two players, two teams")
  R.catch(st, "a"); R.catch(st, "a"); R.catch(st, "b")
  R.finish(st, 10, "time")
  eq(st.result.team_scores[ta], 2); eq(st.result.win_team, ta)
  assert(R.announce(st.result):find("team wins"))
  local st2 = R.new()
  R.start(st2, 0, R.sanitize({mode = "teams"}), players("a", "b"))
  R.tick(st2, 3); R.placed(st2, 5)
  R.catch(st2, "a"); R.catch(st2, "b")
  R.finish(st2, 10, "time")
  eq(st2.result.win_team, 0); assert(R.announce(st2.result):find("Draw"))
end

function T.team_scores_only_in_team_mode()
  local st = R.new()
  R.start(st, 0, R.sanitize({mode = "ffa"}), {{id = "a", name = "a", team = R.TEAM_A}})
  R.tick(st, 3); R.placed(st, 5)
  R.catch(st, "a")
  eq(st.team_scores[1], 0)
end

function T.coop_total_and_best()
  local st = R.new()
  R.start(st, 0, R.sanitize({mode = "coop", count = 4, time = 60}), players("a", "b"))
  R.tick(st, 3); R.placed(st, 4)
  R.catch(st, "a"); R.catch(st, "b"); R.catch(st, "b")
  R.finish(st, 13, "time")
  eq(st.result.total, 3)
  assert(R.announce(st.result):find("3 of 4"))
  assert(R.is_better({total = 3, time_left = 0}, nil))
  assert(not R.is_better({total = 0}, nil), "0 is never a record")
  assert(R.is_better({total = 4, time_left = 0}, {total = 3, time_left = 50}))
  assert(not R.is_better({total = 3, time_left = 10}, {total = 4, time_left = 0}))
  assert(R.is_better({total = 4, time_left = 20}, {total = 4, time_left = 10}), "same total, faster")
  assert(not R.is_better({total = 4, time_left = 10.2}, {total = 4, time_left = 10}))
  eq(R.best_key("gm_flatgrass", 20), "gm_flatgrass|20")
end

function T.row_icons()
  local n, c = R.row_icons(5, 3, 20); eq(n, 5); eq(c, 2)
  n, c = R.row_icons(100, 1, 20); eq(n, 20); eq(c, 19, "not full while a monkey is left")
  n, c = R.row_icons(100, 0, 20); eq(c, 20)
  n, c = R.row_icons(0, 0, 20); eq(n, 0); eq(c, 0)
end

function T.clock_format()
  eq(R.clock(0), "0:00"); eq(R.clock(59.2), "1:00"); eq(R.clock(61), "1:01"); eq(R.clock(900), "15:00")
  eq(R.clock(-4), "0:00")
end

-- ---------------------------------------------------------------------------------------------- placement
local function grid(n, step, z)
  local out = {}
  for i = 0, n - 1 do for j = 0, n - 1 do out[#out + 1] = {x = i * step, y = j * step, z = z or 0} end end
  return out
end

function T.pick_spreads_and_avoids_players()
  local _, ri = lcg(3)
  local cands = grid(30, 100)                     -- 3000 x 3000 open map
  local ply = {{x = 0, y = 0, z = 0}}
  local sp = P.spacing_for(20, P.bbox_area(cands))
  local got, pass = P.pick(cands, ply, 20, {spacing = sp, rand = ri})
  eq(#got, 20); eq(pass, 1, "big open map: nothing relaxed")
  for i, a in ipairs(got) do
    assert(P.d2(a, ply[1]) >= P.MIN_PLAYER ^ 2, "away from the player")
    for j = i + 1, #got do assert(P.d2(a, got[j]) >= sp * sp - 1e-6, "spread") end
  end
end

function T.pick_on_a_tiny_map_places_what_fits()
  local _, ri = lcg(5)
  local cands = grid(3, 100)                      -- 9 points in a 200 x 200 room, player in the middle
  local ply = {{x = 100, y = 100, z = 0}}
  local got = P.pick(cands, ply, 20, {spacing = 500, rand = ri})
  eq(#got, 8, "all but the player's own spot")
  for _, a in ipairs(got) do assert(P.d2(a, ply[1]) >= P.MIN_PLAYER_HARD ^ 2) end
  for i, a in ipairs(got) do for j = i + 1, #got do assert(P.d2(a, got[j]) >= 24 * 24, "never the same spot") end end
  assert(P.shortfall_message(#got, 20, false):find("navmesh"))
  eq(P.shortfall_message(20, 20, true), nil)
end

function T.pick_relaxes_spacing_before_player_distance()
  local _, ri = lcg(9)
  local cands = {}
  for i = 1, 10 do cands[i] = {x = 1000 + i * 30, y = 0, z = 0} end  -- one corridor far from the player
  for i = 1, 10 do cands[#cands + 1] = {x = 400 + i, y = 0, z = 0} end -- close to the player
  local got, pass = P.pick(cands, {{x = 0, y = 0, z = 0}}, 10, {spacing = 1000, rand = ri})
  eq(#got, 10)
  for _, a in ipairs(got) do assert(a.x > 1000, "far points used first") end
  eq(pass, 4, "spacing relaxed to 0, player distance kept")
end

function T.pick_counts_height()
  -- a floor 400 u above the player counts as 800 u away (z doubled)
  local got = P.pick({{x = 0, y = 0, z = 400}}, {{x = 0, y = 0, z = 0}}, 1, {rand = function() return 1 end})
  eq(#got, 1)
end

function T.spacing_scales_with_area()
  eq(P.spacing_for(20, 0), P.SPACING_MIN)
  assert(P.spacing_for(20, 4000 * 4000) > P.spacing_for(20, 1000 * 1000))
  eq(P.spacing_for(1, 1e12), P.SPACING_MAX)
end

function T.filters()
  assert(P.nav_area_ok({sx = 100, sy = 50}))
  assert(not P.nav_area_ok({sx = 100, sy = 50, underwater = true}), "water-heavy maps: underwater areas skipped")
  assert(not P.nav_area_ok({sx = 10, sy = 50}))
  assert(P.ground_ok({hit = true, normal_z = 1}))
  assert(not P.ground_ok({hit = true, normal_z = 1, water = true}), "landing in water")
  assert(not P.ground_ok({hit = true, normal_z = 1, liquid = true}))
  assert(not P.ground_ok({hit = true, normal_z = 0.5}), "steep")
  assert(not P.ground_ok({hit = true, normal_z = 1, sky = true}))
  assert(not P.ground_ok({hit = false}))
  assert(not P.ground_ok({hit = true, normal_z = 1, hull_clear = false}), "inside a wall")
end

function T.hops_stop_before_walls()
  local f = lcg(11)
  for _ = 1, 50 do
    local t, dir = P.hop_target({x = 0, y = 0, z = 0}, f)
    local r = math.sqrt(t.x ^ 2 + t.y ^ 2)
    assert(r >= P.RING_MIN - 1e-6 and r <= P.RING_MAX + 1e-6)
    eq(math.floor(dir.x ^ 2 + dir.y ^ 2 + 0.5), 1)
  end
  local s = P.hop_stop({x = 0, y = 0, z = 0}, {x = 1000, y = 0, z = 0}, {x = 1, y = 0}, 0.5)
  eq(s.x, 500 - P.BACKOFF, "closed room: the hop stops before the wall")
  eq(P.hop_stop({x = 0, y = 0, z = 0}, {x = 1000, y = 0, z = 0}, {x = 1, y = 0}, 0.01), nil)
  eq(P.hop_stop({x = 0, y = 0, z = 0}, {x = 1000, y = 0, z = 0}, {x = 1, y = 0}, 1).x, 1000)
end

function T.weighted_index()
  eq(P.weighted_index({1, 3}, 4, 0.5), 1); eq(P.weighted_index({1, 3}, 4, 1.5), 2); eq(P.weighted_index({1, 3}, 4, 9), 2)
end

-- ---------------------------------------------------------------------------------------------- files
function T.gamemode_files_parse_and_name()
  for _, f in ipairs({"gamemode/init.lua", "gamemode/cl_init.lua", "gamemode/shared.lua", "gamemode/cl_hud.lua",
                      "gamemode/cl_menu.lua"}) do
    local chunk, err = loadfile(GM_DIR .. f)
    assert(chunk, f .. ": " .. tostring(err))
  end
  local fh = assert(io.open(GM_DIR .. "monkeyhunt.txt"))
  local txt = fh:read("*a"); fh:close()
  assert(txt:find('"title"%s+"Monkey Hunt %(Ape Escape%)"'), "display name")
  assert(txt:find('"base"%s+"sandbox"'), "derived from sandbox")
end

return T
