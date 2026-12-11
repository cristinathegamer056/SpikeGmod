-- Spike Race gamemode (NOT VANILLA as a mode, docs/RACE.md): the pure race logic and course building.
local GM_DIR = "addon/spikegmod/gamemodes/spikerace/gamemode/"
local R = dofile(GM_DIR .. "core/sr_race.lua")
local C = dofile(GM_DIR .. "core/sr_course.lua")
local T = {}

local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, tol, msg) if math.abs(a - b) > (tol or 1e-6) then error((msg or "") .. " expected ~" .. tostring(b) .. " got " .. tostring(a), 2) end end
local function lcg(seed)
  local s = seed or 12345
  local function f() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
  return f, function(k) return math.floor(f() * k) + 1 end
end

-- ---------------------------------------------------------------------------------------------- settings
function T.sanitize_defaults_and_clamps()
  local s = R.sanitize(nil)
  eq(s.checkpoints, 5); eq(s.length, 8000); eq(s.rings, true); eq(s.ring_count, 12); eq(s.gadgets, "move")
  eq(s.grace, nil, "the finish grace is fixed (30 s), not a setting")
  s = R.sanitize({checkpoints = 99, length = 10, rings = "0", ring_count = -4, gadgets = "lasers", grace = 3})
  eq(s.checkpoints, 20); eq(s.length, 1500); eq(s.rings, false); eq(s.ring_count, 0); eq(s.gadgets, "move")
  eq(s.grace, nil, "a host cannot send a grace")
  eq(R.FINISH_GRACE, 30, "user 2026-12-10")
  eq(R.sanitize({grace = 6}, {console = true}).grace, 6, "console test aid")
  eq(R.sanitize({grace = 600}, {console = true}).grace, 30, "never longer than 30")
  eq(R.sanitize({checkpoints = 0 / 0}).checkpoints, 5, "NaN")
  eq(R.sanitize({gadgets = "none"}).gadgets, "none")
end

function T.host_rule_matches_monkey_hunt()
  eq(R.is_host({console = true}), true)
  eq(R.is_host({bot = true, superadmin = true}), false)
  eq(R.is_host({listen_host = true}), true)
  eq(R.is_host({superadmin = true}), true)
  eq(R.is_host({}), false)
end

-- ---------------------------------------------------------------------------------------------- gadgets
function T.gadget_list_matches_the_weapon_files()
  local p = io.popen('dir /b "addon\\spikegmod\\lua\\weapons\\spike_*.lua" 2>nul')
  local n = 0
  for line in p:lines() do n = n + 1; assert(R.is_gadget((line:gsub("%.lua$", ""))), line .. " missing from GADGETS") end
  p:close()
  eq(#R.GADGETS, n)
end

function T.gadget_rule()
  for _, c in ipairs(R.GADGETS) do
    eq(R.gadget_allowed("all", c), true, c)
    eq(R.gadget_allowed("none", c), false, c)
  end
  eq(R.gadget_allowed("move", "spike_hoop"), true)
  eq(R.gadget_allowed("move", "spike_flyer"), true)
  for _, c in ipairs({"spike_club", "spike_net", "spike_radar", "spike_slingback", "spike_punch", "spike_rccar"}) do
    eq(R.gadget_allowed("move", c), false, c)
  end
  eq(R.gadget_allowed("all", "weapon_physgun"), false, "no other weapons in a race")
  eq(#R.loadout("all"), 8); eq(#R.loadout("move"), 2); eq(#R.loadout("none"), 0)
  local l = R.loadout("all"); l[1] = "x"; eq(R.GADGETS[1], "spike_club", "loadout is a copy")
end

-- ---------------------------------------------------------------------------------------------- race flow
local function race(n)
  local st = R.new()
  local ps = {}
  for i = 1, n do ps[i] = {id = "u" .. i, name = "P" .. i} end
  assert(R.start(st, 100, R.sanitize({}), ps, 3))
  return st
end

function T.start_needs_lobby_players_and_a_course()
  local st = R.new()
  local ok, why = R.start(st, 0, R.sanitize({}), {}, 3)
  eq(ok, false); assert(why:find("nobody"))
  ok, why = R.start(st, 0, R.sanitize({}), {{id = "a"}}, 0)
  eq(ok, false); assert(why:find("course"))
  st = race(2)
  ok = R.start(st, 0, R.sanitize({}), {{id = "a"}}, 3)
  eq(ok, false, "already running")
end

function T.countdown_then_gates_in_order_then_finish()
  local st = race(2)
  eq(st.state, "countdown")
  eq(R.pass(st, "u1", 1, 101), nil, "no gates during the countdown")
  eq(R.tick(st, 102.9), nil)
  eq(R.tick(st, 103), "go")
  eq(st.state, "racing"); eq(st.t_start, 103); eq(st.t_end, -1, "no clock before the first finish")
  eq(R.pass(st, "u1", 2, 104), nil, "gate 2 before gate 1 does not count")
  eq(R.pass(st, "u1", 1, 104), "cp")
  eq(R.pass(st, "u1", 1, 104.5), nil, "the same gate twice")
  eq(R.next_gate(st, "u1"), 2)
  eq(R.pass(st, "u1", 2, 105), "cp")
  eq(R.pass(st, "u1", 3, 110.25), "finish")
  near(st.racers.u1.fin, 7.25)
  near(st.t_end, 110.25 + 30, 1e-9, "the others get 30 s")
  eq(R.next_gate(st, "u1"), nil)
  eq(R.pass(st, "u1", 4, 111), nil, "nothing after the finish")
  eq(R.tick(st, 111), nil, "u2 still racing")
  R.pass(st, "u2", 1, 112); R.pass(st, "u2", 2, 113); R.pass(st, "u2", 3, 114)
  eq(R.tick(st, 114.1), "end")
  eq(st.reason, "all")
  local r = st.result
  eq(r.rows[1].name, "P1"); eq(r.rows[2].name, "P2"); near(r.rows[2].time, 11); eq(r.winner, "P1")
  eq(R.tick(st, 114.1 + R.RESULTS_TIME), "lobby")
end

function T.positions_by_gates_then_distance()
  local st = race(3)
  R.tick(st, 103)
  R.pass(st, "u2", 1, 104)
  R.set_dist(st, "u1", 500); R.set_dist(st, "u3", 200); R.set_dist(st, "u2", 900)
  R.update_order(st)
  eq(st.order[1], "u2", "more gates leads"); eq(st.order[2], "u3", "then nearer"); eq(st.order[3], "u1")
  eq(R.position(st, "u3"), 2)
  R.pass(st, "u3", 1, 105); R.set_dist(st, "u3", 100)
  R.update_order(st)
  eq(st.order[1], "u3")
  R.pass(st, "u1", 1, 106); R.pass(st, "u1", 2, 106); R.pass(st, "u1", 3, 107)
  eq(st.order[1], "u1", "a finisher is first")
  R.leave(st, "u3")
  eq(st.order[3], "u3", "a leaver drops to the back")
end

function T.thirty_seconds_after_the_winner_then_dnf()
  local st = race(3)
  R.tick(st, 103)
  eq(R.tick(st, 9999), nil, "nobody finished: no time limit")
  R.pass(st, "u2", 1, 110); R.pass(st, "u2", 2, 111); R.pass(st, "u2", 3, 120)
  R.pass(st, "u1", 1, 121); R.set_dist(st, "u1", 50); R.set_dist(st, "u3", 10)
  eq(R.tick(st, 149.9), nil)
  eq(R.tick(st, 150), "end")
  eq(st.reason, "time")
  local r = st.result
  eq(r.rows[1].name, "P2"); eq(r.rows[1].dnf, false); near(r.rows[1].time, 17)
  eq(r.rows[2].name, "P1"); eq(r.rows[2].dnf, true); eq(r.rows[2].cp, 1)
  eq(r.rows[3].name, "P3"); eq(r.rows[3].dnf, true)
  assert(R.announce(r):find("Time's up %(30 s after the winner%)! P2 wins in 0:17.00"), R.announce(r))
end

function T.everyone_leaving_ends_the_race()
  local st = R.new()
  R.start(st, 0, R.sanitize({}), {{id = "a", name = "A"}}, 2)
  R.tick(st, 3)
  eq(st.t_end, -1)
  eq(R.tick(st, 99999), nil, "no clock before a finish")
  R.leave(st, "a")
  eq(R.tick(st, 100000), "end")
  eq(st.reason, "empty")
  eq(st.result.winner, nil)
  assert(R.announce(st.result):find("Nobody"))
end

function T.abort_goes_to_the_lobby()
  local st = race(1)
  R.abort(st)
  eq(st.state, "lobby")
  eq(R.in_race(st), false)
end

function T.ordinals_and_clock()
  local want = {[1] = "1st", [2] = "2nd", [3] = "3rd", [4] = "4th", [11] = "11th", [12] = "12th", [13] = "13th",
                [21] = "21st", [22] = "22nd", [101] = "101st", [111] = "111th"}
  for n, s in pairs(want) do eq(R.ordinal(n), s) end
  eq(R.clock(0), "0:00.00"); eq(R.clock(61.234), "1:01.23"); eq(R.clock(nil), "--:--.--")
  eq(R.clock(59.999), "1:00.00")
end

-- ---------------------------------------------------------------------------------------------- best times
function T.best_times_per_map_and_settings_plus_session()
  local s = R.sanitize({})
  local key = R.best_key("gm_test", s)
  eq(key, "gm_test|cp5|len8000|r12|move")
  eq(R.best_key("gm_test", R.sanitize({rings = false})), "gm_test|cp5|len8000|r0|move")
  local all, session = {}, {}
  local res = {rows = {{name = "A", time = 40}}}
  local o = R.record(all, session, key, res, "2026-12-10")
  eq(o.new_best, true); eq(o.new_session, true); eq(all[key].time, 40); eq(session[key].name, "A")
  o = R.record(all, session, key, {rows = {{name = "B", time = 41}}}, "d")
  eq(o.new_best, nil); eq(o.best.name, "A")
  session = {}                                         -- a new session: its first finish is the session best
  o = R.record(all, session, key, {rows = {{name = "B", time = 45}}}, "d")
  eq(o.new_best, nil); eq(o.new_session, true); eq(o.session_best.time, 45); eq(o.best.time, 40)
  o = R.record(all, session, key, {rows = {{name = "C", dnf = true}}}, "d")
  eq(o.new_best, nil); eq(o.new_session, nil)
  eq(R.is_better(39.99, {time = 40}), true); eq(R.is_better(40, {time = 40}), false)
  eq(R.is_better(10, {time = "bad"}), true)
end

function T.music_plays_in_the_race_and_stops_after()
  eq(R.music_action("lobby", "countdown"), "play")
  eq(R.music_action("countdown", "racing"), nil)
  eq(R.music_action("racing", "results"), "stop")
  eq(R.music_action("racing", "lobby"), "stop")
  eq(R.music_action(nil, "racing"), "play", "late joiner seeing a race")
  eq(R.music_action("results", "lobby"), nil)
end

-- ---------------------------------------------------------------------------------------------- course
-- A grid map: w x h nodes `step` apart, 4-neighbour edges both ways. holes = set of "x,y" without a node.
local function grid(w, h, step, holes)
  local g = C.new_graph()
  local id = {}
  for y = 0, h - 1 do for x = 0, w - 1 do
    if not (holes and holes[x .. "," .. y]) then id[x .. "," .. y] = C.add_node(g, {x = x * step, y = y * step, z = 0}) end
  end end
  for y = 0, h - 1 do for x = 0, w - 1 do
    local a = id[x .. "," .. y]
    if a then
      for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
        local b = id[(x + d[1]) .. "," .. (y + d[2])]
        if b then C.add_edge(g, a, b) end
      end
    end
  end end
  return g, id
end
local function allOk(g) local ok = {} for i = 1, #g.nodes do ok[i] = true end return ok end

function T.dijkstra_and_paths()
  local g, id = grid(5, 5, 100)
  local d, prev = C.dijkstra(g, id["0,0"])
  eq(d[id["4,4"]], 800)
  local p = C.path_to(prev, id["0,0"], id["4,4"])
  eq(#p, 9); eq(p[1], id["0,0"]); eq(p[9], id["4,4"])
  -- a wall with one gap: the path goes round
  local holes = {}
  for y = 0, 3 do holes["2," .. y] = true end
  g, id = grid(5, 5, 100, holes)
  d = C.dijkstra(g, id["0,0"])
  eq(d[id["4,0"]], 400 + 800, "around the wall through the gap at y = 4")
  local r = C.reverse(g)
  local dr = C.dijkstra(r, id["4,0"])
  eq(dr[id["0,0"]], 1200, "reverse field = distance TO the gate")
end

function T.course_chain_hits_the_wanted_length_and_moves_on()
  local g = grid(30, 30, 100)
  local _, rand = lcg(7)
  local c = C.build(g, allOk(g), 5, 6000, rand)
  assert(c, "course")
  eq(c.gates, 6, "5 checkpoints + finish")
  eq(#c.legs, 6); eq(c.short, false)
  near(c.length, 6000, 0.25 * 6000, "total length")
  for i, len in ipairs(c.leg_len) do
    assert(len >= 1000 * 0.75 - 1e-6 and len <= 1000 * 1.35 + 1e-6, "leg " .. i .. " length " .. len)
    eq(c.legs[i][1], c.nodes[i]); eq(c.legs[i][#c.legs[i]], c.nodes[i + 1])
  end
  -- every gate keeps away from every earlier one (no doubling back onto a gate)
  local pts = C.points(g, c)
  for i = 2, #pts do
    for j = 1, i - 1 do assert(C.dist(pts[i], pts[j]) >= 1000 * 0.25 - 1e-6, "gate " .. i .. " near " .. j) end
  end
end

function T.course_is_random_per_seed_and_repeatable()
  local g = grid(20, 20, 100)
  local _, r1 = lcg(1)
  local _, r1b = lcg(1)
  local _, r2 = lcg(99)
  local a, b, c = C.build(g, allOk(g), 3, 3000, r1), C.build(g, allOk(g), 3, 3000, r1b), C.build(g, allOk(g), 3, 3000, r2)
  eq(table.concat(a.nodes, ","), table.concat(b.nodes, ","), "same seed, same course")
  assert(table.concat(a.nodes, ",") ~= table.concat(c.nodes, ","), "another seed, another course")
end

function T.course_uses_only_checked_spots_and_reachable_ones()
  local g, id = grid(10, 10, 100)
  -- an island: unreachable nodes far away
  local island = {}
  for i = 1, 5 do island[i] = C.add_node(g, {x = 50000 + i * 100, y = 0, z = 0}) end
  for i = 1, 4 do C.add_edge(g, island[i], island[i + 1]); C.add_edge(g, island[i + 1], island[i]) end
  local ok = {}
  for k, n in pairs(id) do if not k:find("^0,") then ok[n] = true end end   -- column x = 0 is "in water"
  local _, rand = lcg(3)
  local c = C.build(g, ok, 3, 2400, rand, {start = id["5,5"]})
  for _, n in ipairs(c.nodes) do
    assert(n == id["5,5"] or ok[n], "gate on an unchecked node")
    for _, isl in ipairs(island) do assert(n ~= isl, "gate on the unreachable island") end
  end
end

function T.tiny_map_gives_a_short_course_and_a_message()
  local g = grid(3, 3, 100)
  local _, rand = lcg(5)
  local c = C.build(g, allOk(g), 5, 8000, rand)
  assert(c, "something fits")
  eq(c.short, true)
  local m = C.short_message(c, 5, 8000, false)
  assert(m:find("only fits") and m:find("navmesh"), m)
  eq(C.short_message({short = false}, 5, 8000, true), nil)
  local one = C.new_graph(); C.add_node(one, {x = 0, y = 0, z = 0})
  eq(C.build(one, {true}, 3, 1000, rand), nil, "a single spot: no course")
end

function T.directed_edges_are_respected()
  -- a one-way drop: from the ledge (z 200) down to the floor, never back up
  local g = C.new_graph()
  local top = C.add_node(g, {x = 0, y = 0, z = 200})
  local f1 = C.add_node(g, {x = 1000, y = 0, z = 0})
  C.add_edge(g, top, f1)
  local d = C.dijkstra(g, f1)
  eq(d[top], nil, "cannot climb back")
end

function T.hop_graph_links_and_climbs()
  local origins = {{x = 0, y = 0, z = 0}}
  local pts = {{x = 500, y = 0, z = 0}, {x = 900, y = 0, z = -200}, {x = 900, y = 400, z = 40}}
  local links = {-1, 1, 1}
  local g, pn, on = C.graph_from_hops(pts, links, origins)
  eq(#g.nodes, 4)
  local d = C.dijkstra(g, on[1])
  near(d[pn[2]], 500 + math.sqrt(400 ^ 2 + 200 ^ 2), 1e-6)
  local back = C.dijkstra(g, pn[2])
  eq(back[pn[1]], nil, "a 200 u drop is not walked back up")
  back = C.dijkstra(g, pn[3])
  assert(back[on[1]], "a 40 u step is walked back")
end

-- ---------------------------------------------------------------------------------------------- rings / gates
function T.rings_spread_along_the_legs_away_from_gates()
  local g = grid(40, 3, 100)
  local _, rand = lcg(11)
  local c = C.build(g, allOk(g), 2, 3000, rand)
  local rings = C.rings(g, c, 9)
  eq(#rings, 9)
  local pts = C.points(g, c)
  for _, r in ipairs(rings) do
    for _, p in ipairs(pts) do assert(C.dist(r.pos, p) >= C.RING_GATE_GAP - 1, "ring too near a gate") end
    near(r.dir.x ^ 2 + r.dir.y ^ 2, 1, 1e-6, "unit direction")
  end
  eq(#C.rings(g, c, 0), 0)
end

function T.along_a_polyline()
  local pts = {{x = 0, y = 0, z = 0}, {x = 100, y = 0, z = 0}, {x = 100, y = 100, z = 0}}
  local p, d = C.along(pts, 150)
  eq(p.x, 100); eq(p.y, 50); eq(d.y, 1)
  p = C.along(pts, 999)
  eq(p.y, 100, "clamped to the end")
  eq(C.poly_len(pts), 200)
end

function T.start_line_slots()
  local s = C.start_slots({x = 0, y = 0, z = 10}, {x = 1, y = 0}, 4)
  eq(#s, 14)
  eq(s[1].x, 0); eq(s[1].y, 0); eq(s[1].z, 10)
  eq(s[2].y, C.SLOT_GAP); eq(s[3].y, -C.SLOT_GAP)
  eq(s[C.SLOTS_PER_ROW + 1].x, -C.ROW_GAP, "the second row is behind")
  for i = 1, #s do for j = i + 1, #s do assert(C.dist(s[i], s[j]) >= 32, "slots overlap") end end
end

function T.gate_crossing_by_segment()
  local c = {x = 0, y = 0, z = 0}
  eq(C.crossed({x = -500, y = 50, z = 10}, {x = 500, y = 50, z = 10}, c, 100, 200), true, "ran straight through")
  eq(C.crossed({x = -500, y = 150, z = 10}, {x = 500, y = 150, z = 10}, c, 100, 200), false, "passed beside")
  eq(C.crossed({x = 0, y = 0, z = 400}, {x = 1, y = 0, z = 400}, c, 100, 200), false, "flew over")
  eq(C.crossed({x = 10, y = 0, z = 0}, {x = 10, y = 0, z = 0}, c, 100, 200), true, "standing in it")
end

function T.ring_crossing()
  local c, dir = {x = 0, y = 0, z = 60}, {x = 1, y = 0, z = 0}
  eq(C.through_ring({x = -100, y = 0, z = 60}, {x = 100, y = 0, z = 60}, c, dir, 64), true)
  eq(C.through_ring({x = 100, y = 0, z = 60}, {x = -100, y = 0, z = 60}, c, dir, 64), true, "either way")
  eq(C.through_ring({x = -100, y = 100, z = 60}, {x = 100, y = 100, z = 60}, c, dir, 64), false, "beside")
  eq(C.through_ring({x = -100, y = 0, z = 60}, {x = -50, y = 0, z = 60}, c, dir, 64), false, "not there yet")
end

function T.distance_to_gate_path_or_straight()
  local g, id = grid(5, 1, 100)
  local field = C.dijkstra(C.reverse(g), id["4,0"])
  near(C.to_gate({x = 0, y = 30, z = 0}, g.nodes[id["4,0"]], field, id["0,0"], g), 400 + 30)
  near(C.to_gate({x = 0, y = 30, z = 0}, g.nodes[id["4,0"]], nil, nil, g), math.sqrt(400 ^ 2 + 30 ^ 2))
  near(C.yaw_to({x = 0, y = 0}, {x = 0, y = 10}), 90)
end

function T.big_graph_builds_with_work_callbacks()
  local g = grid(60, 60, 64)
  local calls = 0
  C.work = function() calls = calls + 1 end
  local _, rand = lcg(2)
  local c = C.build(g, allOk(g), 8, 12000, rand)
  C.work = nil
  assert(c and c.gates == 9, "course")
  assert(calls > 0, "the server can spread the build over ticks")
end

return T
