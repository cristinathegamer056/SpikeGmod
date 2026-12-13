-- Spike Race server (docs/RACE.md). Every decision is made here; clients only draw what this file sends:
--   net "sr_state"  the race state, settings, course (gates, rings), results, records (JSON, on change)
--   net "sr_live"   positions while racing (JSON, 5 times a second)
-- Pure logic: core/sr_race.lua (race, positions, results, records, gadget rule), core/sr_course.lua (course).
-- Shared with Monkey Hunt: spikegmod/gm/spots_sv.lua (spots, navmesh generator), place.lua, countdown.lua; and the
-- ring boost spikegmod/gm/boost.lua (the movement code reads it).
AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_hud.lua")
AddCSLuaFile("cl_menu.lua")
AddCSLuaFile("cl_world.lua")
AddCSLuaFile("core/sr_race.lua")
AddCSLuaFile("core/sr_course.lua")
AddCSLuaFile("core/sr_arrow.lua")
AddCSLuaFile("spikegmod/gm/countdown.lua")
AddCSLuaFile("spikegmod/gm/countdown_cl.lua")
AddCSLuaFile("spikegmod/gm/boost.lua")
AddCSLuaFile("spikegmod/gm/place.lua")
include("shared.lua")
local Spots = include("spikegmod/gm/spots_sv.lua") or (SpikeGmod and SpikeGmod.GMSpots)   -- include can return nil live
assert(Spots, "spikegmod/gm/spots_sv.lua did not load")

local BaseClass = baseclass.Get("gamemode_sandbox")
local R, C, B = SR.Race, SR.Course, SR.Boost

util.AddNetworkString("sr_state")
util.AddNetworkString("sr_live")
util.AddNetworkString("sr_settings")
util.AddNetworkString("sr_cmd")
util.AddNetworkString("sr_menu")
util.AddNetworkString("sr_boost")     -- server -> one client: you went through a ring (sound / effect)

local ST = R.new()
SR.State = ST
SR.Notice = ""
SR.Course_ = nil          -- the built course: {g, course, points, rings, fields, nearNav, nav, start_dir}
SR.Building = nil         -- the build job {co, by, settings} while a course is made
SR.NavGenerating = false
SR.Session = {}           -- best times of this server session (key -> record)
SR.Last = {}              -- player -> last position seen (gate / ring crossing by segment)
SR.BoostSt = {}           -- player -> boost state (spikegmod/gm/boost.lua)

local function log(msg) print("spikerace: " .. msg) end
local function tell(msg) PrintMessage(HUD_PRINTTALK, "[Spike Race] " .. msg) log(msg) end
local function reply(ply, msg) if IsValid(ply) then ply:ChatPrint("[Spike Race] " .. msg) else log(msg) end end
local navLoaded = Spots.navLoaded
local PLAYER_MINS, PLAYER_MAXS = Vector(-16, -16, 0), Vector(16, 16, 72)   -- the player hull (gates, start line)
local SPOT_OPT = {mins = PLAYER_MINS, maxs = PLAYER_MAXS}
local function V(p) return Vector(p.x, p.y, p.z) end
local function T3(v) return {x = v.x, y = v.y, z = v.z} end

-- ---------------------------------------------------------------------------------------------- records
local BEST_FILE = "spikerace/best.json"
local function loadBest()
  local t = util.JSONToTable(file.Read(BEST_FILE, "DATA") or "") or {}
  return type(t) == "table" and t or {}
end
local function saveBest(t)
  file.CreateDir("spikerace")
  file.Write(BEST_FILE, util.TableToJSON(t, true))
end

-- ---------------------------------------------------------------------------------------------- state to clients
local function round1(v) return math.floor(v + 0.5) end
local function courseNet()
  local c = SR.Course_
  if not c then return nil end
  local gates, rings = {}, {}
  for i, p in ipairs(c.points) do gates[i] = {round1(p.x), round1(p.y), round1(p.z)} end
  for i, r in ipairs(c.rings) do
    rings[i] = {round1(r.pos.x), round1(r.pos.y), round1(r.pos.z), math.floor(r.dir.x * 1000) / 1000,
                math.floor(r.dir.y * 1000) / 1000}
  end
  return {g = gates, r = rings, len = round1(c.course.length), nav = c.nav}
end

local function snapshot()
  local cur = SR.ConVarSettings()
  local rs = ST.settings or cur
  local names, racers = {}, {}
  for id, r in pairs(ST.racers) do names[id] = r.name racers[#racers + 1] = id end
  local key = R.best_key(game.GetMap(), rs)
  local t = {s = ST.state, n = ST.race, te = ST.t_end, ts = ST.t_start, set = cur, rs = rs, ncp = ST.ncp,
             names = names, res = ST.result, nav = navLoaded(), gen = SR.NavGenerating,
             gent = SR.NavGenerating and SR.NavGenStart or nil, msg = SR.Notice, building = SR.Building ~= nil,
             course = courseNet(), best = loadBest()[key], sbest = SR.Session[key],
             content = SpikeGmod ~= nil and SpikeGmod.ContentOK == true}
  return util.TableToJSON(t)
end

local dirty, lastSig = true, ""
function SR.Dirty() dirty = true end
local function sendJSON(msg, js, ply)
  local data = util.Compress(js)
  net.Start(msg)
  net.WriteUInt(#data, 32)
  net.WriteData(data, #data)
  if ply then net.Send(ply) else net.Broadcast() end
end
local function broadcast(force)
  local js = snapshot()
  if not force and js == lastSig then return end
  lastSig = js
  sendJSON("sr_state", js)
end

local function liveNet()
  local rows = {}
  for i, id in ipairs(ST.order) do
    local r = ST.racers[id]
    rows[i] = {id, r.cp, r.dist == math.huge and -1 or round1(r.dist), r.fin and (math.floor(r.fin * 100) / 100) or -1,
               (r.left or r.dnf) and 1 or 0}
  end
  return util.TableToJSON({n = ST.race, o = rows})
end

-- ---------------------------------------------------------------------------------------------- the map's graph
-- With a navmesh: a node per nav area (its centre), the area's connections as edges; gate spots = a sample of areas
-- checked with the player hull (ground, dry, room). Without: the traced hops out of the spawn points.
-- Yields (inside the build coroutine) every few hundred traces / Dijkstra steps.
local TRACES_PER_TICK = 200     -- CHOICE
local GATE_SAMPLES = 500        -- CHOICE: nav areas checked as possible gate spots
local HOPS_WANT = 400           -- CHOICE: traced hop points without a navmesh
local spent = 0
local function spend(n)
  spent = spent + n
  if spent >= TRACES_PER_TICK and coroutine.running() then spent = 0 coroutine.yield() end
end
SPOT_OPT.spend = spend

local function navGraph()
  local g = C.new_graph()
  local nodeOf, areaOf = {}, {}
  local all = navmesh.GetAllNavAreas()
  for _, a in ipairs(all) do
    if IsValid(a) then
      local n = C.add_node(g, T3(a:GetCenter()))
      nodeOf[a:GetID()] = n
      areaOf[n] = a
    end
  end
  for n, a in pairs(areaOf) do
    for _, b in ipairs(a:GetAdjacentAreas() or {}) do
      local m = IsValid(b) and nodeOf[b:GetID()]
      if m then C.add_edge(g, n, m) end
    end
  end
  -- gate spots: a size-weighted sample of the areas that can hold a player, each checked with traces
  local areas, weights, total = Spots.navAreas()
  local ok = {}
  for _ = 1, math.min(GATE_SAMPLES, #areas * 2) do
    if total <= 0 then break end
    local a = areas[Spots.Place.weighted_index(weights, total, math.random() * total)]
    local n = nodeOf[a:GetID()]
    if n and not ok[n] then
      local c = a:GetCenter()
      local gp = Spots.groundAt(c.x, c.y, c.z, SPOT_OPT)
      if gp then ok[n] = true g.nodes[n] = T3(gp) end
    end
  end
  return g, ok, nodeOf
end

local function hopGraph()
  local origins = Spots.spawnOrigins()
  local pts, _, links = Spots.traceCandidates(HOPS_WANT, {spend = spend, mins = PLAYER_MINS, maxs = PLAYER_MAXS,
                                                           budget = HOPS_WANT * 6}, origins)
  local plain = {}
  for i, p in ipairs(pts) do plain[i] = T3(p) end
  local orig = {}
  for i, o in ipairs(origins) do orig[i] = T3(o) end
  local g, pointNode = C.graph_from_hops(plain, links, orig)
  local ok = {}
  for _, n in ipairs(pointNode) do ok[n] = true end
  return g, ok
end

-- Is there room for a standing player at p (ground under it, no water, hull clear)? Returns the ground point or nil.
local function playerSpot(p)
  return Spots.groundAt(p.x, p.y, p.z + 16, SPOT_OPT)
end

-- Rings: on the ground under the course path (dropped when no ground / water / wall), centre RING_UP above it.
local function placeRings(g, course, count)
  local out = {}
  for _, r in ipairs(C.rings(g, course, count)) do
    local gp = Spots.groundAt(r.pos.x, r.pos.y, r.pos.z + 48, SPOT_OPT)
    if gp then out[#out + 1] = {pos = {x = gp.x, y = gp.y, z = gp.z + B.RING_UP}, dir = r.dir} end
  end
  return out
end

-- Build a course for settings s (in a coroutine). Returns the course record or nil + why.
local function buildCourse(s)
  local nav = navLoaded()
  local g, ok, nodeOf
  if nav then g, ok, nodeOf = navGraph() end
  local okCount = 0
  for _ in pairs(ok or {}) do okCount = okCount + 1 end
  if not nav or okCount < 3 then g, ok = hopGraph() nav = false nodeOf = nil end
  C.work = function() if coroutine.running() then coroutine.yield() end end
  local course = C.build(g, ok, s.checkpoints, s.length, math.random)
  if not course then C.work = nil return nil, "no course fits on this map (no free ground found)" end
  local points = C.points(g, course)
  -- path-distance fields to each gate (navmesh only): reverse Dijkstra from the gate's node
  local fields
  if nav then
    local rev = C.reverse(g)
    fields = {}
    for k = 2, #course.nodes do fields[k - 1] = C.dijkstra(rev, course.nodes[k]) end
  end
  C.work = nil
  local rings = s.rings and placeRings(g, course, s.ring_count) or {}
  local first = points[2] or points[1]
  local dir = {x = first.x - points[1].x, y = first.y - points[1].y}
  local legDir = course.legs[1] and #course.legs[1] >= 2 and g.nodes[course.legs[1][2]]
  if legDir then dir = {x = legDir.x - points[1].x, y = legDir.y - points[1].y} end
  return {g = g, course = course, points = points, rings = rings, fields = fields, nodeOf = nodeOf, nav = nav,
          start_dir = dir}
end

-- [helper/stadium-map] The map's vanilla race course (levels/hazards data, autorun/spikegmod_levels.lua), or nil.
function SR.VanillaCourse()
  local d = SpikeGmod and SpikeGmod.LevelData
  local c = d and d.course
  if c and c.start and c.goal then return c end
  return nil
end

-- The node nearest to p (navmesh: its area; else none: straight distance is used).
local function nearNode(p)
  local c = SR.Course_
  if not (c and c.nav and c.nodeOf and navmesh.GetNearestNavArea) then return nil end
  local a = navmesh.GetNearestNavArea(p, false, 512, false, true)
  return IsValid(a) and c.nodeOf[a:GetID()] or nil
end

-- ---------------------------------------------------------------------------------------------- racers
local function racerOf(ply) return IsValid(ply) and ST.racers[SR.PlayerId(ply)] end

-- Give the race loadout (gadget rule) and take away everything else.
local function applyLoadout(ply)
  if not IsValid(ply) or not ST.settings then return end
  ply:StripWeapons()
  for _, cls in ipairs(R.loadout(ST.settings.gadgets)) do ply:Give(cls) end
end

-- Put the racers on the start line (slots behind the start, facing the first leg; slots in walls are skipped).
local function toStartLine(plys)
  local c = SR.Course_
  local start = c.points[1]
  local slots = C.start_slots(start, c.start_dir, #plys)
  local yaw = math.deg(math.atan2(c.start_dir.y, c.start_dir.x))
  local k = 1
  for _, ply in ipairs(plys) do
    local spot
    while k <= #slots and not spot do spot = playerSpot(slots[k]) k = k + 1 end
    spot = spot or V(start)                              -- CHOICE: out of room: on the start point itself
    ply:SetPos(spot + Vector(0, 0, 2))
    ply:SetEyeAngles(Angle(0, yaw, 0))
    ply:SetVelocity(-ply:GetVelocity())
    SR.Last[ply] = ply:GetPos()
  end
end

-- Where a racer comes back after a death: the last gate he passed (the start before the first).
local function respawnPoint(ply)
  local r, c = racerOf(ply), SR.Course_
  if not (r and c) then return nil end
  local p = c.points[(r.cp or 0) + 1] or c.points[1]
  return V(p) + Vector(0, 0, 4)
end

-- ---------------------------------------------------------------------------------------------- race control
local function roster()
  local out = {}
  for _, ply in ipairs(player.GetAll()) do out[#out + 1] = {id = SR.PlayerId(ply), name = ply:Nick(), ply = ply} end
  return out
end

-- No monkeys in a race (user 2026-12-10): every Spike monkey (and its shots) goes at the start; spawning them (NPCs,
-- SENTs) is blocked while racing (below).
local function clearMonkeys()
  for _, e in ipairs(ents.GetAll()) do
    if IsValid(e) and (e.SpikeMonkey == true or e:GetClass() == "spike_attack_shot") then e:Remove() end
  end
end
SR.ClearMonkeys = clearMonkeys

local function stepBuild()
  local job = SR.Building
  if not job then return end
  spent = 0
  local ok, res, why = coroutine.resume(job.co)
  if not ok then
    SR.Building = nil
    C.work = nil
    tell("could not build a course: " .. tostring(res))
    SR.Dirty()
    return
  end
  if coroutine.status(job.co) ~= "dead" then return end
  SR.Building = nil
  if not res then tell(why or "no course") SR.Dirty() return end
  SR.Course_ = res
  local s = job.settings
  local list = roster()
  local started, err = R.start(ST, CurTime(), s, list, res.course.gates)
  if not started then tell(err) SR.Course_ = nil SR.Dirty() return end
  local msgs = {}
  if res.vanilla then
    -- the vanilla course: no navmesh / length notes
  elseif not res.nav then
    msgs[#msgs + 1] = "No navmesh on this map: the course follows traced paths around the spawn points and positions "
      .. "use straight distances. The host can generate a navmesh in the race menu."
  end
  local short = not res.vanilla and C.short_message(res.course, s.checkpoints, s.length, res.nav)
  if short then msgs[#msgs + 1] = short end
  SR.Notice = table.concat(msgs, " ")
  if SR.Notice ~= "" then tell(SR.Notice) end
  SR.BoostSt = {}
  clearMonkeys()   -- user 2026-12-10: no monkeys in the race
  local plys = {}
  for _, p in ipairs(list) do
    local ply = p.ply
    if IsValid(ply) then
      if ply:GetObserverMode() ~= OBS_MODE_NONE then ply:UnSpectate() end
      local V = SpikeGmod and SpikeGmod.Victory
      if not ply:Alive() or (V and V.Hidden(ply)) then ply:Spawn() end   -- [helper/victory-warp] a warped-out winner too
      applyLoadout(ply)
      plys[#plys + 1] = ply
    end
  end
  toStartLine(plys)
  if res.vanilla then
    tell(string.format("Race %d: the vanilla course, start to the goal, %d dash zones, %s. Get ready!", ST.race,
      #res.rings, R.GADGET_NAMES[s.gadgets]))
  else
    tell(string.format("Race %d: %d checkpoints + finish, %d u, %d speed rings, %s. Get ready!", ST.race,
      res.course.gates - 1, round1(res.course.length), #res.rings, R.GADGET_NAMES[s.gadgets]))
  end
  log(string.format("course: %s, %d gates, length %.0f (wanted %d), %d rings", res.nav and "navmesh" or "traces",
    res.course.gates, res.course.length, s.length, #res.rings))
  SR.Dirty()
end
SR.StepBuild = stepBuild
hook.Add("Tick", "spikerace_build", stepBuild)

-- Start a race (host). grace: test aid from the server console (sr_start <seconds>): a shorter finish grace than the
-- fixed 30 s (R.FINISH_GRACE).
function SR.Start(by, grace)
  if not SR.IsHost(by) then reply(by, "only the host can start a race") return false end
  if ST.state ~= "lobby" then reply(by, "a race is already running") return false end
  if SR.Building then reply(by, "the course is being built") return false end
  if SR.NavGenerating then reply(by, "wait: the navmesh is being generated") return false end
  if #player.GetAll() == 0 then reply(by, "nobody to race") return false end
  local s = SR.ConVarSettings()
  if grace and not IsValid(by) then
    local raw = table.Copy and table.Copy(s) or s
    raw.grace = grace
    s = R.sanitize(raw, {console = true})
  end
  SR.Notice = ""
  SR.Course_ = nil
  local vc = SR.VanillaCourse()
  if vc then   -- [helper/stadium-map] the map's vanilla race (Stadium Attack)
    SR.Building = {settings = s, co = coroutine.create(function() return C.vanilla(vc) end)}
    tell("the vanilla course of this map...")
  else
    SR.Building = {settings = s, co = coroutine.create(function() return buildCourse(s) end)}
    tell("building a random course...")
  end
  SR.Dirty()
  stepBuild()   -- a small map is done at once
  return true
end

function SR.Abort(by)
  if not SR.IsHost(by) then return false end
  if SR.Building then SR.Building = nil C.work = nil tell("the host stopped the course build") SR.Dirty() return true end
  if not R.in_race(ST) and ST.state ~= "results" then return false end
  R.abort(ST)
  SR.Course_ = nil
  SR.Notice = ""
  tell("the host ended the race")
  SR.Dirty()
  return true
end

local function endRace()
  local r = ST.result
  if not r then return end
  local key = R.best_key(game.GetMap(), ST.settings)
  local all = loadBest()
  local rec = R.record(all, SR.Session, key, r, os.date("%Y-%m-%d"))
  if rec.new_best then saveBest(all) end
  r.new_best, r.new_session, r.best, r.session_best = rec.new_best, rec.new_session, rec.best, rec.session_best
  tell(R.announce(r) .. (rec.new_best and " New record for this map and course settings!" or
    (rec.new_session and " Best of the session!" or "")))
end

-- Players who are not racers (late joiners) watch until the next race; after a race everyone plays again.
local function freeAll()
  for _, ply in ipairs(player.GetAll()) do
    local V = SpikeGmod and SpikeGmod.Victory
    if ply:GetObserverMode() ~= OBS_MODE_NONE then ply:UnSpectate() ply:Spawn()
    elseif V and V.Hidden(ply) then ply:Spawn() end   -- [helper/victory-warp] (an aborted race's winner)
  end
end

-- ---------------------------------------------------------------------------------------------- the race tick
local function checkRacer(ply, now)
  local id = SR.PlayerId(ply)
  local r = ST.racers[id]
  local c = SR.Course_
  if not (r and c) or r.fin or r.left or not ply:Alive() then SR.Last[ply] = IsValid(ply) and ply:GetPos() or nil return end
  local p1 = ply:GetPos()
  local p0 = SR.Last[ply] or p1
  SR.Last[ply] = p1
  local a, b = T3(p0), T3(p1)
  -- gates in order: only the next one counts
  local k = r.cp + 1
  local gate = c.points[k + 1]
  local passed
  if c.vanilla then   -- [helper/stadium-map] the vanilla goal box (x / y only)
    passed = gate ~= nil and C.segment_hits(function(p) return C.in_goal(c.goal, p) end, a, b)
  else
    passed = gate ~= nil and C.crossed(a, b, gate, SR.GATE_R, SR.GATE_H)
  end
  if passed then
    local ev = R.pass(ST, id, k, now)
    if ev == "finish" then
      tell(string.format("%s finished %s in %s!", ply:Nick(), R.ordinal(r.pos or 1), R.clock(r.fin)))
      if R.is_winner(ST, id) and SpikeGmod and SpikeGmod.Victory then
        SpikeGmod.Victory.Play(ply)   -- [helper/victory] the race win = vanilla's stage clear (pose, jingle, sparkle)
      else
        ply:EmitSound("buttons/bell1.wav", 75, 100)   -- GUESS / CHOICE: stock GMod sound for the later finishers
      end
      SR.Dirty()
      return
    elseif ev == "cp" then
      ply:EmitSound("buttons/blip1.wav", 75, 120)    -- CHOICE: stock GMod sound
      SR.Dirty()
    end
  end
  -- speed rings (every ring, any order)
  local st = SR.BoostSt[ply] or B.new()
  SR.BoostSt[ply] = st
  -- tested at the body's middle (origin = feet; the ring's centre is RING_UP above the ground)
  local am, bm = {x = a.x, y = a.y, z = a.z + B.BODY_MID}, {x = b.x, y = b.y, z = b.z + B.BODY_MID}
  for i, ring in ipairs(c.rings) do
    local hit
    if ring.box then   -- [helper/stadium-map] a vanilla dash zone: its region box, tested at the feet
      hit = C.segment_hits(function(p) return C.in_box(ring.box, p) end, a, b)
    else
      hit = C.through_ring(am, bm, ring.pos, ring.dir, B.RING_R)
    end
    if hit and B.hit(st, i, now) then
      B.applyTo(ply, B.dash_yaw(ring.dir, a, ring.pos))
      net.Start("sr_boost") net.WriteUInt(i, 8) net.Send(ply)
    end
  end
  -- distance to the next gate
  local ng = c.points[r.cp + 2]
  if ng then
    local field = c.fields and c.fields[r.cp + 1]
    R.set_dist(ST, id, C.to_gate(b, ng, field, field and nearNode(p1), c.g))
  end
end

timer.Create("spikerace_tick", 0.1, 0, function()
  local now = CurTime()
  if ST.state == "racing" then
    for _, ply in ipairs(player.GetAll()) do checkRacer(ply, now) end
    R.update_order(ST)
  end
  local ev = R.tick(ST, now, SpikeGmod and SpikeGmod.Victory and SpikeGmod.Victory.Remaining(now) or 0)   -- [helper/victory]
  if ev == "go" then
    SR.Dirty()
  elseif ev == "end" then
    endRace()
    -- [s10] the warped-out winner stays hidden through the results and comes back at the lobby (freeAll: respawn, the
    -- spawn warp-in plays). Not here: a one-racer race ends on the finish tick, and a respawn here cut his victory off
    -- (user, 2026-12-13: "immediately teleported to the beginning")
    SR.Dirty()
  elseif ev == "lobby" then
    SR.Course_ = nil
    freeAll()
    SR.Dirty()
  end
end)

local lastSend = 0
timer.Create("spikerace_net", 0.2, 0, function()
  if dirty then dirty = false broadcast(true) lastSend = CurTime()
  elseif CurTime() - lastSend > 2 then broadcast(false) lastSend = CurTime() end
  if ST.state == "racing" or ST.state == "countdown" then sendJSON("sr_live", liveNet()) end
end)

-- ---------------------------------------------------------------------------------------------- players
function GM:PlayerInitialSpawn(ply, transition)
  BaseClass.PlayerInitialSpawn(self, ply, transition)
  timer.Simple(1, function() if IsValid(ply) then sendJSON("sr_state", snapshot(), ply) end end)
  SR.Dirty()
end

function GM:PlayerSpawn(ply, transition)
  -- late joiners (and anyone who is not a racer) watch the running race
  if R.in_race(ST) and not racerOf(ply) then
    BaseClass.PlayerSpawn(self, ply, transition)
    timer.Simple(0, function()
      if IsValid(ply) and R.in_race(ST) and not racerOf(ply) then
        ply:StripWeapons()
        ply:Spectate(OBS_MODE_ROAMING)
        ply:ChatPrint("[Spike Race] A race is running: you watch until the next one.")
      end
    end)
    return
  end
  BaseClass.PlayerSpawn(self, ply, transition)
  if R.in_race(ST) and racerOf(ply) then
    timer.Simple(0, function()
      if not IsValid(ply) or not R.in_race(ST) then return end
      applyLoadout(ply)
      local p = respawnPoint(ply)
      if p and ST.state == "racing" then ply:SetPos(p) end
      SR.Last[ply] = ply:GetPos()
    end)
  end
end

function GM:PlayerDisconnected(ply)
  BaseClass.PlayerDisconnected(self, ply)
  local id = SR.PlayerId(ply)
  if ST.racers[id] then R.leave(ST, id) end
  SR.Last[ply], SR.BoostSt[ply] = nil, nil
  SR.Dirty()
end

-- Everyone plays Spike or Jake (like Monkey Hunt): the Player Model choice when it is one of them, else Spike.
function GM:PlayerSetModel(ply)
  local SG = SpikeGmod
  if not (SG and SG.ContentOK) then return BaseClass.PlayerSetModel(self, ply) end
  local want = player_manager.TranslatePlayerModel(ply:GetInfo("cl_playermodel") or "")
  if not SG.CharacterOfModel(want) or not file.Exists(want, "GAME") then want = SG.MODELS.spike end
  util.PrecacheModel(want)
  ply:SetModel(want)
end

function GM:PlayerDeath(ply, inflictor, attacker)
  BaseClass.PlayerDeath(self, ply, inflictor, attacker)
  if R.in_race(ST) and racerOf(ply) then ply.NextSpawnTime = CurTime() + R.RESPAWN end
end
function GM:PlayerDeathThink(ply)
  if R.in_race(ST) and racerOf(ply) and ply.NextSpawnTime and CurTime() >= ply.NextSpawnTime then
    ply:Spawn()
    return
  end
  return BaseClass.PlayerDeathThink(self, ply)
end

-- The countdown holds the racers on the start line: no stick, no jump (the Spike movement then stands still).
function GM:SetupMove(ply, mv, cmd)
  if ST.state == "countdown" and racerOf(ply) then
    mv:SetForwardSpeed(0) mv:SetSideSpeed(0) mv:SetUpSpeed(0)
    mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(bit.bor(IN_JUMP, IN_DUCK))))
    mv:SetVelocity(Vector(0, 0, math.min(0, mv:GetVelocity().z)))
  end
  if BaseClass.SetupMove then return BaseClass.SetupMove(self, ply, mv, cmd) end
end

-- No building, no noclip, no other weapons during a race (lobby = plain sandbox).
local function inRace() return R.in_race(ST) or SR.Building ~= nil end
function GM:PlayerNoClip(ply, on)
  if on and inRace() then return false end
  return BaseClass.PlayerNoClip(self, ply, on)
end
function GM:PlayerSpawnObject(ply, m, s) if inRace() then return false end return BaseClass.PlayerSpawnObject(self, ply, m, s) end
function GM:PlayerSpawnNPC(ply, c, w) if inRace() then return false end return BaseClass.PlayerSpawnNPC(self, ply, c, w) end
function GM:PlayerSpawnVehicle(ply, m, n, t) if inRace() then return false end return BaseClass.PlayerSpawnVehicle(self, ply, m, n, t) end
function GM:PlayerSpawnSENT(ply, cls)
  if inRace() and not (tostring(cls):find("^spike_ammo") and ST.settings and ST.settings.gadgets == "all") then return false end
  return BaseClass.PlayerSpawnSENT(self, ply, cls)
end
local function weaponOk(cls)
  if not inRace() then return true end
  return ST.settings ~= nil and R.gadget_allowed(ST.settings.gadgets, cls)
end
function GM:PlayerSpawnSWEP(ply, cls, info) if not weaponOk(cls) then return false end return BaseClass.PlayerSpawnSWEP(self, ply, cls, info) end
function GM:PlayerGiveSWEP(ply, cls, info) if not weaponOk(cls) then return false end return BaseClass.PlayerGiveSWEP(self, ply, cls, info) end
function GM:PlayerCanPickupWeapon(ply, wep)
  if IsValid(wep) and not weaponOk(wep:GetClass()) then return false end
  return BaseClass.PlayerCanPickupWeapon(self, ply, wep)
end
function GM:CanTool(ply, tr, tool) if inRace() then return false end return BaseClass.CanTool(self, ply, tr, tool) end

-- F1 opens the race menu (host: editable; everyone else: read-only).
function GM:ShowHelp(ply) net.Start("sr_menu") net.Send(ply) end
hook.Add("PlayerSay", "spikerace_chat", function(ply, text)
  local t = string.lower(string.Trim(text or ""))
  if t == "!race" or t == "/race" then net.Start("sr_menu") net.Send(ply) return "" end
end)

-- ---------------------------------------------------------------------------------------------- settings / commands
function SR.ApplySettings(ply, raw)
  if not SR.IsHost(ply) then
    if IsValid(ply) then reply(ply, "only the host can change the race settings") end
    return false
  end
  local s = R.sanitize(raw)
  GetConVar("sr_checkpoints"):SetInt(s.checkpoints)
  GetConVar("sr_length"):SetInt(s.length)
  GetConVar("sr_rings"):SetBool(s.rings)
  GetConVar("sr_ring_count"):SetInt(s.ring_count)
  GetConVar("sr_gadgets"):SetString(s.gadgets)
  SR.Dirty()
  return s
end

local lastNet = setmetatable({}, {__mode = "k"})
local function rateOk(ply, kind)   -- CHOICE: one request per kind per 0.25 s per player
  lastNet[ply] = lastNet[ply] or {}
  local t = lastNet[ply][kind] or 0
  if CurTime() - t < 0.25 then return false end
  lastNet[ply][kind] = CurTime()
  return true
end

net.Receive("sr_settings", function(len, ply)
  if not IsValid(ply) or not rateOk(ply, "settings") or len > 8192 * 8 then return end
  local raw = util.JSONToTable(net.ReadString() or "")
  if type(raw) ~= "table" then return end
  SR.ApplySettings(ply, raw)
end)

net.Receive("sr_cmd", function(_, ply)
  if not IsValid(ply) then return end
  local c = net.ReadString()
  if not rateOk(ply, c) then return end
  if c == "start" then SR.Start(ply)
  elseif c == "abort" then SR.Abort(ply)
  elseif c == "navgen" then SR.GenerateNav(ply)
  end
end)

concommand.Add("sr_start", function(ply, _, args) SR.Start(ply, tonumber(args[1])) end, nil,
  "Spike Race: start a race (host). From the server console an optional finish grace in seconds (test aid, 1-30).")
concommand.Add("sr_abort", function(ply) SR.Abort(ply) end, nil, "Spike Race: end the race now (host).")
concommand.Add("sr_navgen", function(ply) SR.GenerateNav(ply) end, nil,
  "Spike Race: generate a navmesh for this map (host; slow; the map reloads; saved as maps/<map>.nav).")

-- Test-bridge / console probe (read only).
function SR.Debug()
  local c = SR.Course_
  local racers = {}
  for id, r in pairs(ST.racers) do
    racers[tostring(r.name)] = {cp = r.cp, dist = r.dist ~= math.huge and r.dist or -1, fin = r.fin, pos = r.pos,
                                dnf = r.dnf, left = r.left}
  end
  local gates, rings = {}, {}
  if c then
    for i, p in ipairs(c.points) do gates[i] = {p.x, p.y, p.z} end
    for i, r in ipairs(c.rings) do rings[i] = {r.pos.x, r.pos.y, r.pos.z} end
  end
  return {state = ST.state, race = ST.race, ncp = ST.ncp, reason = ST.reason, racers = racers, order = ST.order,
          gates = gates, rings = rings, length = c and c.course.length or nil, nav = c and c.nav or navLoaded(),
          building = SR.Building ~= nil, notice = SR.Notice, remaining = ST.t_end - CurTime(),
          winner = ST.result and ST.result.winner or nil, new_best = ST.result and ST.result.new_best or nil}
end

-- ---------------------------------------------------------------------------------------------- navmesh generation
-- The same flow as Monkey Hunt ([helper/navconfirm]: the menu warns and asks first; spikegmod/gm/spots_sv.lua).
local CHEAT_FLAG = "spikerace/navgen_cheats.txt"
function SR.GenerateNav(ply)
  if not SR.IsHost(ply) then reply(ply, "only the host can generate a navmesh") return false end
  if inRace() then reply(ply, "end the race first") return false end
  if SR.NavGenerating or (navmesh.IsGenerating and navmesh.IsGenerating()) then return false end
  SR.NavGenerating = true
  SR.NavGenStart = CurTime()
  tell(R.NAVGEN_CHAT)
  SR.Dirty()
  broadcast(true)
  Spots.startNavGen(CHEAT_FLAG, function()
    SR.NavGenerating, SR.NavGenStart = false, nil
    tell("The navmesh generator did not start (no walkable spot found?). Races still work without one.")
    SR.Dirty()
  end)
  return true
end

function GM:Initialize()
  BaseClass.Initialize(self)
  Spots.navGenAfterReload(CHEAT_FLAG)
end

function GM:InitPostEntity()
  BaseClass.InitPostEntity(self)
  if not navLoaded() then log("no navmesh on " .. game.GetMap() .. ": courses use the traced fallback") end
end
