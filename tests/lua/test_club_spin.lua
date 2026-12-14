-- core/club_spin.lua (the Stun Club spin's trail ring and sound rule, vanilla EXE 0x8001F8B0 / 0x8001F954 /
-- 0x80066744 / 0x8009A9C8) and the trail glue in gadget_draw.lua. The sound glue is tested in test_sound_events.lua.
local CS = dofile("addon/spikegmod/lua/spikegmod/core/club_spin.lua")
local G = dofile("addon/spikegmod/lua/spikegmod/core/club_glow.lua")
local T = {}

local function eq(a, b, m) if a ~= b then error((m or "") .. " expected [" .. tostring(b) .. "] got [" .. tostring(a) .. "]", 2) end end

-- MEASURED (research copy, write trace of the ring 0x800B8AB0, helper/clubspin 2026-12-14): per 30 Hz tick, the club
-- anim and the ring's head and 12 lives after that tick's draw. Spin 138 from tick 1288, spin end 140 from 1335,
-- club:1 (129) at 1340, then 130 / 0. Measured RAM values only (no disc data).
local LIVES = {
  {1288, 138, 1, {0,255,0,0,0,0,0,0,0,0,0,0}},
  {1289, 138, 2, {0,255,223,0,0,0,0,0,0,0,0,0}},
  {1290, 138, 3, {0,255,191,223,0,0,0,0,0,0,0,0}},
  {1291, 138, 4, {0,255,159,191,223,0,0,0,0,0,0,0}},
  {1292, 138, 5, {0,255,127,159,191,223,0,0,0,0,0,0}},
  {1293, 138, 6, {0,255,95,127,159,191,223,0,0,0,0,0}},
  {1294, 138, 7, {0,255,63,95,127,159,191,223,0,0,0,0}},
  {1295, 138, 8, {0,255,31,63,95,127,159,191,223,0,0,0}},
  {1296, 138, 9, {0,255,0,31,63,95,127,159,191,223,0,0}},
  {1297, 138, 10, {0,255,0,0,31,63,95,127,159,191,223,0}},
  {1298, 138, 11, {0,255,0,0,0,31,63,95,127,159,191,223}},
  {1299, 138, 0, {223,255,0,0,0,0,31,63,95,127,159,191}},
  {1300, 138, 1, {191,223,0,0,0,0,0,31,63,95,127,159}},
  {1301, 138, 2, {159,191,223,0,0,0,0,0,31,63,95,127}},
  {1302, 138, 3, {127,159,191,223,0,0,0,0,0,31,63,95}},
  {1303, 138, 4, {95,127,159,191,223,0,0,0,0,0,31,63}},
  {1304, 138, 5, {63,95,127,159,191,223,0,0,0,0,0,31}},
  {1305, 138, 6, {31,63,95,127,159,191,223,0,0,0,0,0}},
  {1306, 138, 7, {0,31,63,95,127,159,191,223,0,0,0,0}},
  {1307, 138, 8, {0,0,31,63,95,127,159,191,223,0,0,0}},
  {1308, 138, 9, {0,0,0,31,63,95,127,159,191,223,0,0}},
  {1309, 138, 10, {0,0,0,0,31,63,95,127,159,191,223,0}},
  {1310, 138, 11, {0,0,0,0,0,31,63,95,127,159,191,223}},
  {1311, 138, 0, {223,0,0,0,0,0,31,63,95,127,159,191}},
  {1312, 138, 1, {191,223,0,0,0,0,0,31,63,95,127,159}},
  {1313, 138, 2, {159,191,223,0,0,0,0,0,31,63,95,127}},
  {1314, 138, 3, {127,159,191,223,0,0,0,0,0,31,63,95}},
  {1315, 138, 4, {95,127,159,191,223,0,0,0,0,0,31,63}},
  {1316, 138, 5, {63,95,127,159,191,223,0,0,0,0,0,31}},
  {1317, 138, 6, {31,63,95,127,159,191,223,0,0,0,0,0}},
  {1318, 138, 7, {0,31,63,95,127,159,191,223,0,0,0,0}},
  {1319, 138, 8, {0,0,31,63,95,127,159,191,223,0,0,0}},
  {1320, 138, 9, {0,0,0,31,63,95,127,159,191,223,0,0}},
  {1321, 138, 10, {0,0,0,0,31,63,95,127,159,191,223,0}},
  {1322, 138, 11, {0,0,0,0,0,31,63,95,127,159,191,223}},
  {1323, 138, 0, {223,0,0,0,0,0,31,63,95,127,159,191}},
  {1324, 138, 1, {191,223,0,0,0,0,0,31,63,95,127,159}},
  {1325, 138, 2, {159,191,223,0,0,0,0,0,31,63,95,127}},
  {1326, 138, 3, {127,159,191,223,0,0,0,0,0,31,63,95}},
  {1327, 138, 4, {95,127,159,191,223,0,0,0,0,0,31,63}},
  {1328, 138, 5, {63,95,127,159,191,223,0,0,0,0,0,31}},
  {1329, 138, 6, {31,63,95,127,159,191,223,0,0,0,0,0}},
  {1330, 138, 7, {0,31,63,95,127,159,191,223,0,0,0,0}},
  {1331, 138, 8, {0,0,31,63,95,127,159,191,223,0,0,0}},
  {1332, 138, 9, {0,0,0,31,63,95,127,159,191,223,0,0}},
  {1333, 138, 10, {0,0,0,0,31,63,95,127,159,191,223,0}},
  {1334, 138, 11, {0,0,0,0,0,31,63,95,127,159,191,223}},
  {1335, 140, 0, {223,0,0,0,0,0,31,63,95,127,159,191}},
  {1336, 140, 1, {191,223,0,0,0,0,0,31,63,95,127,159}},
  {1337, 140, 2, {159,191,223,0,0,0,0,0,31,63,95,127}},
  {1338, 140, 3, {127,159,191,223,0,0,0,0,0,31,63,95}},
  {1339, 140, 4, {95,127,159,191,223,0,0,0,0,0,31,63}},
  {1340, 129, 4, {63,95,127,159,191,0,0,0,0,0,0,31}},
  {1341, 130, 4, {31,63,95,127,159,0,0,0,0,0,0,0}},
  {1342, 130, 4, {0,31,63,95,127,0,0,0,0,0,0,0}},
  {1343, 130, 4, {0,0,31,63,95,0,0,0,0,0,0,0}},
  {1344, 130, 4, {0,0,0,31,63,0,0,0,0,0,0,0}},
  {1345, 0, 4, {0,0,0,0,31,0,0,0,0,0,0,0}},
  {1346, 0, 4, {0,0,0,0,0,0,0,0,0,0,0,0}},
}

function T.test_ring_replays_the_measured_spin_exactly()
  local r = CS.newRing()
  for _, row in ipairs(LIVES) do
    local tick, anim, head, lives = row[1], row[2], row[3], row[4]
    local spinning = anim >= 138 and anim <= 141                 -- EXE 0x8009A9A4: anims 138..141 push
    CS.tick(r, spinning, {tick, 0, 0}, {tick, 1, 0})
    eq(r.head, head, "head at tick " .. tick)
    for i = 0, 11 do eq(r.recs[i].life, lives[i + 1], "life of slot " .. i .. " at tick " .. tick) end
  end
end

function T.test_quads_vertex_order_colours_and_ageing()
  local r = CS.newRing()
  CS.tick(r, true, {1, 0, 0}, {1, 0, -1})
  local q = CS.tick(r, true, {2, 0, 0}, {2, 0, -1})
  eq(#q, 1, "two records: one quad")
  eq(q[1].pts[1][1], 2); eq(q[1].pts[2][3], -1); eq(q[1].pts[3][1], 1); eq(q[1].pts[4][1], 1)   -- cur tip, cur base, prev tip, prev base
  local c = q[1].col
  eq(c[1], 255); eq(c[2], 239); eq(c[3], 223); eq(c[4], 207)                 -- life, -16, -32, -48
  local cc = CS.colours(40)
  eq(cc[1], 40); eq(cc[2], 24); eq(cc[3], 8); eq(cc[4], 0)                    -- 0 when not above 48
  cc = CS.colours(16); eq(cc[2], 0, "16 is not above 16")
  -- steady spin: 7 lit quads, lives 255 .. 63 at draw time (the 8th record has 31 left and ends the chain next tick)
  for k = 3, 30 do q = CS.tick(r, true, {k, 0, 0}, {k, 0, -1}) end
  eq(#q, 7)
  for i = 1, 7 do eq(q[i].col[1], 255 - 32 * (i - 1)) end
  local tris = CS.triangles(q)
  eq(#tris, 14, "two triangles per quad")
  eq(tris[1][1][1], q[1].pts[1]); eq(tris[1][3][1], q[1].pts[3])             -- (v0, v1, v2)
  eq(tris[2][1][1], q[1].pts[2]); eq(tris[2][3][1], q[1].pts[4])             -- (v1, v2, v3)
end

function T.test_trail_fades_out_after_the_spin()
  local r = CS.newRing()
  for k = 1, 20 do CS.tick(r, true, {k, 0, 0}, {k, 0, -1}) end
  local n = {}
  for k = 1, 9 do n[k] = #CS.tick(r, false) end
  -- MEASURED (LIVES ticks 1340..1346): 6, 5, 4, 3, 2, 1 quads, then nothing
  eq(table.concat(n, ","), "6,5,4,3,2,1,0,0,0")
  CS.reset(r)
  eq(#CS.tick(r, false), 0)
end

function T.test_tip_and_base_are_the_glow_line_207_s_apart()
  -- MEASURED: |tip - base| = 207 x s PSX (the blade scale of that tick); the trail uses the glow's tip / base line
  for _, s in ipairs({0.5, 0.75, 1.0}) do
    local a, b = G.line(s)
    local d = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
    assert(math.abs(d - 207 * s * 0.25) < 1e-9, "s " .. s)
  end
end

function T.test_sound_rule()
  local s = CS.newSound()
  local seqs = {"", "club_swing_1", "club_swing_2", "club_spin_cw", "club_spin_cw", "club_spin_ccw", "club_spin_end_ccw",
                "club_swing_4", "club_spin_ccw", "club_spin_end_ccw", "club_spin_cw", "club_swing_5", ""}
  local v, h = {}, {}
  for i, q in ipairs(seqs) do
    local voice, hum = CS.soundStep(s, q)
    v[i] = voice and "V" or "."; h[i] = hum and "H" or "."
  end
  -- grunt on entering 138 / 139 (from club:6, club:1 and, if club:1 was missed on the wire, from a spin end)
  eq(table.concat(v), "...V....V.V..")
  eq(table.concat(h), "...HHHH.HHH..")
  eq(CS.VOICE, "spike_voice_132"); eq(CS.HUM, "club_spin")
end

-- ------------------------------------------------------------------ between ticks (spike_smooth)
local function spun(n)
  local st = CS.newState()
  for k = 1, n do CS.advance(st, k, true, {k, 0, 0}, {k, 0, -1}) end
  return st
end

function T.test_advance_runs_one_tick_per_counter_step_and_restarts_after_a_gap()
  local st = spun(10)
  eq(st.k, 10); eq(#st.quads, 7)
  CS.advance(st, 10, true, {99, 0, 0}, {99, 0, -1})
  eq(st.ring.recs[st.ring.head].tip[1], 10, "same tick: nothing pushed")
  CS.advance(st, 13, true, {13, 0, 0}, {13, 0, -1})         -- three ticks in one frame: spread on the line
  eq(st.ring.recs[st.ring.head].tip[1], 13)
  eq(st.ring.recs[(st.ring.head + 11) % 12].tip[1], 12); eq(st.ring.recs[(st.ring.head + 10) % 12].tip[1], 11)
  CS.advance(st, 13 + CS.MAX_GAP + 1, false, {0, 0, 0}, {0, 0, 0})
  eq(#st.quads, 0, "not drawn for too long: empty ring")
  CS.advance(st, 5, true, {5, 0, 0}, {5, 0, -1})
  eq(#st.quads, 0, "time went back: empty ring, first record has no quad")
end

function T.test_plan_unsmoothed_is_the_tick_draw()
  local st = spun(10)
  local p = CS.plan(st, 0.5, false, true, {10.5, 0, 0}, {10.5, 0, -1})
  eq(p, st.quads)
end

function T.test_plan_smoothed_meets_the_next_tick_at_frac_1()
  local st = spun(10)
  local p0 = CS.plan(st, 0, true, true, {10, 0, 0}, {10, 0, -1})
  local p1 = CS.plan(st, 1, true, true, {11, 0, 0}, {11, 0, -1})
  local nxt = CS.advance(spun(10), 11, true, {11, 0, 0}, {11, 0, -1})
  local function sig(q)
    local t = {}
    for _, x in ipairs(q) do if x.col[1] > 0 then t[#t + 1] = string.format("%d:%g:%g", x.slot, x.pts[1][1], x.col[1]) end end
    table.sort(t); return table.concat(t, " ")
  end
  eq(sig(p1), sig(nxt), "frac 1 = next tick's vanilla draw")
  -- frac 0: the tick's own colours, plus the new head quad (degenerate: live blade = last record)
  local old = {}
  for _, q in ipairs(st.quads) do old[q.slot] = q.col[1] end
  local fresh = 0
  for _, q in ipairs(p0) do
    if q.live then fresh = fresh + 1; eq(q.pts[1][1], 10); eq(q.col[1], 255)
    else eq(q.col[1], old[q.slot], "slot " .. q.slot) end
  end
  eq(fresh, 1)
  -- the quad that ends next tick fades to 0 in between
  local ph = CS.plan(st, 0.5, true, false, {10, 0, 0}, {10, 0, -1})
  local last = st.quads[#st.quads]
  for _, q in ipairs(ph) do if q.slot == last.slot then eq(q.col[1], last.col[1] / 2) end end
end

-- ------------------------------------------------------------------ glue (gadget_draw.lua) on stubs
local function glue(fn)
  local names = {"Vector", "IsValid", "SpikeGmod", "LocalToWorld", "CreateMaterial", "render", "mesh", "angle_zero",
                 "CurTime", "MATERIAL_TRIANGLES"}
  local old = {}
  for _, k in ipairs(names) do old[k] = _G[k] end
  local VM = {}
  local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VM) end
  Vector = vec; angle_zero = {p = 0, y = 0, r = 0}
  IsValid = function(e) return e ~= nil end
  LocalToWorld = function(p, a, pos) return vec(p.x + pos.x, p.y + pos.y, p.z + pos.z) end
  local log = {mats = {}, colours = {}, verts = 0}
  CreateMaterial = function(name, shader, kv) log.mats[#log.mats + 1] = {name, shader, kv}; return {kv = kv} end
  render = {SetMaterial = function(m) log.mat = m end}
  mesh = {Begin = function(_, n) log.begin = n end, End = function() end, Position = function() end,
          TexCoord = function() end, Color = function(r, g, b, a) log.colours[#log.colours + 1] = {r, g, b, a} end,
          AdvanceVertex = function() log.verts = log.verts + 1 end}
  local now = 0
  CurTime = function() return now end
  SpikeGmod = {ClubGlow = G, ClubSpin = CS, Smooth = {on = function() return log.smooth end, now = function() return now end}}
  local D = dofile("addon/spikegmod/lua/spikegmod/gadget_draw.lua")
  local ok, err = pcall(fn, D, log, function(t) now = t end)
  for _, k in ipairs(names) do _G[k] = old[k] end
  if not ok then error(err, 0) end
end

local function owner(seq)
  local o = {seq = seq}
  function o:GetNWString(k, d) if k == "SpikeSwingSeq" then return o.seq end return d end
  return o
end

function T.test_glue_every_drawn_player_gets_a_blue_trail_in_the_translucent_pass()
  glue(function(D, log, setTime)
    local a, b, c = owner("club_spin_cw"), owner("club_spin_ccw"), owner("club_swing_4")   -- 3 players
    local yaw = 0
    for k = 0, 9 do
      setTime((k + 0.01) / 30)
      D.queue = {}
      yaw = yaw + 30
      local ang = {p = 0, y = yaw, r = 0}
      local n1 = D.DrawTrail(a, Vector(k * 3, 0, 0), ang, 1.0)
      local n2 = D.DrawTrail(b, Vector(0, k * 3, 50), ang, 0.75)
      local n3 = D.DrawTrail(c, Vector(0, 0, 0), ang, 0.5)
      eq(n3, 0, "not spinning: no trail")
      if k >= 3 then assert(n1 > 0 and n2 > 0, "both spinners have a trail") end
      eq(#D.queue, (n1 > 0 and 1 or 0) + (n2 > 0 and 1 or 0), "queued, not drawn in the opaque pass")
      eq(log.verts, 0)
    end
    D.RunQueue(false, false)
    assert(log.verts > 0 and log.verts % 3 == 0)
    local m = log.mats[1]
    eq(m[1], D.TRAIL_MAT); eq(m[2], "UnlitGeneric"); eq(m[3]["$additive"], 1); eq(m[3]["$nocull"], 1)
    for _, col in ipairs(log.colours) do eq(col[1], 0); eq(col[2], 0); assert(col[3] >= 0 and col[3] <= 255) end
    local maxb = 0
    for _, col in ipairs(log.colours) do maxb = math.max(maxb, col[3]) end
    eq(maxb, 255, "the newest end is full blue")
    -- not holding the club: the state is dropped (vanilla: ring reset on taking the club out)
    D.TrailForget(a)
    eq(D.trailState[a], nil)
  end)
end

function T.test_glue_smooth_off_draws_the_tick_and_smooth_on_reaches_the_live_blade()
  glue(function(D, log, setTime)
    local a = owner("club_spin_cw")
    for k = 0, 5 do setTime((k + 0.01) / 30); D.queue = {}; D.DrawTrail(a, Vector(k * 10, 0, 0), angle_zero, 1.0) end
    local st = D.trailState[a]
    local n0 = #st.quads
    log.smooth = false
    setTime(5.6 / 30); D.queue = {}
    eq(D.DrawTrail(a, Vector(56, 0, 0), angle_zero, 1.0), 2 * n0, "spike_smooth 0: the tick's quads only")
    log.smooth = true
    D.queue = {}
    eq(D.DrawTrail(a, Vector(56, 0, 0), angle_zero, 1.0), 2 * (n0 + 1), "spike_smooth 1: plus the quad to the live blade")
  end)
end

return T
