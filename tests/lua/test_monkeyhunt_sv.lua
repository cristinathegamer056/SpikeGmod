-- Monkey Hunt server glue (gamemodes/monkeyhunt/gamemode/init.lua) against a stubbed GMod: a whole round with the
-- traced fallback placement (no navmesh), counting through the SpikeMonkeyCaught hook only, early end, timer end,
-- cleanup, host-only settings, late joiners, bots. Says nothing about the real engine (traces, navmesh, NextBots).
local GM_DIR = "addon/spikegmod/gamemodes/monkeyhunt/gamemode/"
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function env()
  local W = {now = 100, timers = {}, hooks = {}, cmds = {}, nets = {}, ents = {}, chat = {}, files = {}, cvars = {},
             sent = 0, nav = false, contents = 0, idx = 0, players = {}}
  local saved = {}
  local function set(k, v) saved[k] = saved[k] == nil and {rawget(_G, k)} or saved[k]; rawset(_G, k, v) end
  W.restore = function() for k, v in pairs(saved) do rawset(_G, k, v[1]) end end

  local VEC = {}
  VEC.__index = VEC
  VEC.__add = function(a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}, VEC) end
  set("Vector", function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VEC) end)
  set("Angle", function(p, y, r) return {p = p, y = y, r = r} end)
  set("Color", function(r, g, b, a) return {r = r, g = g, b = b, a = a} end)
  set("bit", require("bit"))
  set("SERVER", true); set("CLIENT", false)
  for k, v in pairs({FCVAR_ARCHIVE = 128, FCVAR_REPLICATED = 8192, FCVAR_NOTIFY = 256, CONTENTS_WATER = 32,
                     CONTENTS_SLIME = 16, MASK_NPCSOLID = 1, MASK_NPCSOLID_BRUSHONLY = 2, MASK_WATER = 16432,
                     HUD_PRINTTALK = 3, TEAM_UNASSIGNED = 1001}) do set(k, v) end

  local ENT = {}
  ENT.__index = ENT
  function ENT:IsValid() return not self.removed end
  function ENT:Remove() self.removed = true end
  function ENT:GetPos() return self.pos end
  function ENT:SetPos(p) self.pos = p end
  function ENT:SetAngles() end
  function ENT:Spawn() self.spawned = (self.spawned or 0) + 1 end
  function ENT:GetClass() return self.class end
  function ENT:EntIndex() return self.idx end
  function ENT:GetCaught() return self.caught == true end
  -- players
  function ENT:UserID() return self.idx end
  function ENT:Nick() return self.name end
  function ENT:IsBot() return self.bot == true end
  function ENT:IsSuperAdmin() return self.sa == true end
  function ENT:IsListenServerHost() return self.lsh == true end
  function ENT:IsPlayer() return self.isPlayer == true end
  function ENT:Alive() return true end
  function ENT:Team() return self.team or 1001 end
  function ENT:SetTeam(t) self.team = t end
  function ENT:SetNWInt() end
  function ENT:ChatPrint(m) W.chat[#W.chat + 1] = self.name .. ": " .. m end
  function ENT:GetInfo() return self.pm end
  function ENT:SetModel(m) self.model = m end
  local function newEnt(t)
    W.idx = W.idx + 1
    t.idx = W.idx
    setmetatable(t, ENT)
    W.ents[#W.ents + 1] = t
    return t
  end
  W.newPlayer = function(name, o)
    local p = newEnt({name = name, isPlayer = true, pos = Vector(0, 0, 0), class = "player"})
    for k, v in pairs(o or {}) do p[k] = v end
    W.players[#W.players + 1] = p
    return p
  end
  W.spawnPoint = newEnt({class = "info_player_start", pos = Vector(0, 0, 0)})

  set("IsValid", function(e) return type(e) == "table" and e.IsValid ~= nil and e:IsValid() end)
  set("CurTime", function() return W.now end)
  set("DeriveGamemode", function() end)
  set("GM", {})
  -- [helper/race] shared gamemode files live in the addon's lua folder (spikegmod/gm/...), as GMod's include finds them
  set("include", function(f)
    if f:find("^spikegmod/") then return dofile("addon/spikegmod/lua/" .. f) end
    return dofile(GM_DIR .. f)
  end)
  set("AddCSLuaFile", function() end)
  set("print", function() end)
  set("baseclass", {Get = function() return setmetatable({}, {__index = function() return function() end end}) end})
  set("team", {SetUp = function() end})
  local REG = {}
  set("util", {
    AddNetworkString = function() end,
    TableToJSON = function(t) REG[#REG + 1] = t W.lastTable = t return "#" .. #REG end,
    JSONToTable = function(s) return REG[tonumber(tostring(s):match("^#(%d+)$") or 0)] end,
    Compress = function(s) return s end,
    PrecacheModel = function() end,
    PointContents = function() return W.contents end,
    TraceHull = function() return {Hit = false, StartSolid = false, Fraction = 1} end,
    TraceLine = function(t)
      return {Hit = true, HitPos = Vector(t.start.x, t.start.y, 0), HitNormal = Vector(0, 0, 1), Contents = 1}
    end,
  })
  set("CreateConVar", function(n, v) W.cvars[n] = tostring(v) return true end)
  set("GetConVar", function(n)
    return {GetInt = function() return math.floor(tonumber(W.cvars[n]) or 0) end,
            GetString = function() return W.cvars[n] end, GetBool = function() return tonumber(W.cvars[n]) ~= 0 end,
            SetInt = function(_, v) W.cvars[n] = tostring(v) end, SetString = function(_, v) W.cvars[n] = v end,
            SetBool = function(_, v) W.cvars[n] = v and "1" or "0" end,
            SetFloat = function(_, v) W.cvars[n] = tostring(v) end, GetFloat = function() return tonumber(W.cvars[n]) or 0 end}
  end)
  set("net", {Start = function() end, WriteUInt = function() end, WriteData = function() end,
              Broadcast = function() W.sent = W.sent + 1 end, Send = function() W.sent = W.sent + 1 end,
              Receive = function(n, f) W.nets[n] = f end, ReadString = function() return W.netString end})
  set("timer", {Create = function(n, _, _, f) W.timers[n] = f end, Simple = function(_, f) f() end})
  set("hook", {Add = function(e, n, f) W.hooks[e] = W.hooks[e] or {}; W.hooks[e][n] = f end})
  set("concommand", {Add = function(n, f) W.cmds[n] = f end})
  set("player", {GetAll = function()
    local out = {}
    for _, p in ipairs(W.players) do if p:IsValid() then out[#out + 1] = p end end
    return out
  end})
  set("ents", {
    Create = function(cls) return newEnt({class = cls, SpikeMonkey = true}) end,
    GetAll = function() local out = {} for _, e in ipairs(W.ents) do if e:IsValid() then out[#out + 1] = e end end return out end,
    FindByClass = function(c) local out = {} for _, e in ipairs(W.ents) do if e.class == c and e:IsValid() then out[#out + 1] = e end end return out end,
  })
  set("navmesh", {IsLoaded = function() return W.nav end, GetAllNavAreas = function() return {} end})
  set("file", {Read = function(p) return W.files[p] end, Write = function(p, s) W.files[p] = s end,
               CreateDir = function() end, Exists = function(p) return W.files[p] ~= nil end, Delete = function() end})
  set("game", {GetMap = function() return "gm_test" end, ConsoleCommand = function() end})
  set("PrintMessage", function(_, m) W.chat[#W.chat + 1] = "ALL: " .. m end)
  set("player_manager", {TranslatePlayerModel = function(s) return s == "jake" and "models/spikegmod/jake.mdl" or "models/player/kleiner.mdl" end})
  set("SpikeGmod", {ContentOK = true, MODELS = {spike = "models/spikegmod/spike.mdl", jake = "models/spikegmod/jake.mdl"},
                    CharacterOfModel = function(p) return ({["models/spikegmod/spike.mdl"] = "spike", ["models/spikegmod/jake.mdl"] = "jake"})[p] end})
  set("MH", nil)
  dofile(GM_DIR .. "init.lua")
  W.MH, W.GM = MH, GM
  W.run = function(dt) W.now = W.now + (dt or 0.1) W.timers.monkeyhunt_tick() W.timers.monkeyhunt_net() end
  W.catch = function(ent, by)
    ent.caught = true
    W.hooks.SpikeMonkeyCaught.monkeyhunt_count(ent, by)
    ent:Remove()
  end
  return W
end

local function with(fn)
  local W = env()
  local ok, err = pcall(fn, W)
  W.restore()
  if not ok then error(err, 0) end
end

function T.round_with_fallback_placement_counts_only_catches_and_ends_early()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local bot = W.newPlayer("Bot01", {bot = true})
    W.cvars.mh_count = "4"
    W.cmds.mh_start(host, nil, {})
    eq(W.MH.State.state, "countdown")
    W.run(3.1)
    local d = W.MH.Debug()
    eq(d.state, "playing"); eq(d.placed, 4, "fallback placement filled"); eq(#d.monkeys, 4)
    assert(d.notice:find("no navmesh"), "no-navmesh notice")
    for _, m in ipairs(d.monkeys) do
      assert(math.sqrt(m.pos[1] ^ 2 + m.pos[2] ^ 2) >= 96, "not on the players")
    end
    local mons = {}
    for e in pairs(W.MH.Monkeys) do mons[#mons + 1] = e end
    W.catch(mons[1], host); W.catch(mons[2], bot)
    W.catch(mons[2], bot)                                 -- the same monkey twice counts once
    mons[3]:Remove()                                      -- removed another way: not counted
    local other = W.newPlayer("x"); other:Remove()
    W.run()
    d = W.MH.Debug()
    eq(d.scores.Host, 1); eq(d.scores.Bot01, 1); eq(d.left, 1); eq(d.total, 2)
    local stray = ents.Create("spike_monkey")           -- not a hunt monkey: ignored
    W.hooks.SpikeMonkeyCaught.monkeyhunt_count(stray, host)
    eq(W.MH.Debug().scores.Host, 1)
    W.catch(mons[4], host)
    W.run()
    d = W.MH.Debug()
    eq(d.state, "results"); eq(d.reason, "all"); eq(d.scores.Host, 2)
    eq(d.winners[1], "Host")
    assert(stray.removed == nil, "a non-hunt monkey spawned during the round stays")  -- only hunt monkeys go
    for e in pairs(W.MH.Monkeys) do assert(false, "monkeys left in the table") end
    W.run(13)
    eq(W.MH.State.state, "lobby")
  end)
end

function T.last_caught_monkey_stays_for_its_struggle()
  -- [s12] user: the last monkey of a round showed no struggle. ENT:Catch keeps a caught monkey 0.5 s (hidden) so each
  -- client can copy it into the net (spike_monkey.lua CATCH_REMOVE_DELAY); the round end removed it at once. Now the
  -- round-end cleanup leaves caught monkeys to remove themselves; the uncaught ones still go.
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.cvars.mh_count = "2"
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    local mons = {}
    for e in pairs(W.MH.Monkeys) do mons[#mons + 1] = e end
    W.catch(mons[1], host)
    local last = mons[2]
    last.caught = true                                    -- as ENT:Catch: caught, not removed yet
    W.hooks.SpikeMonkeyCaught.monkeyhunt_count(last, host)
    W.run()
    eq(W.MH.Debug().state, "results")
    assert(not last.removed, "the caught last monkey is left for its own delayed removal")
  end)
end

function T.timer_end_cleans_up_and_saves_coop_best()
  with(function(W)
    local host = W.newPlayer("Host", {sa = true})
    W.cvars.mh_mode = "coop"; W.cvars.mh_count = "3"
    W.cmds.mh_start(nil, nil, {"6"})                    -- console test aid: 6 s round
    W.run(3.1)
    eq(W.MH.State.settings.time, 6)
    local m = next(W.MH.Monkeys)
    W.catch(m, host)
    W.run(6.1)
    local d = W.MH.Debug()
    eq(d.state, "results"); eq(d.reason, "time"); eq(d.new_best, true)
    for _, e in ipairs(ents.GetAll()) do assert(e.MonkeyHunt == nil, "hunt monkey removed at the end") end
    assert(W.files["monkeyhunt/best.json"], "best saved")
  end)
end

function T.host_only_settings_and_start()
  with(function(W)
    local guest = W.newPlayer("Guest")
    local bot = W.newPlayer("Bot", {bot = true, sa = true})
    eq(W.MH.ApplySettings(guest, {count = 50}), false)
    eq(W.MH.ApplySettings(bot, {count = 50}), false, "bots are never the host")
    eq(W.cvars.mh_count, "20")
    W.cmds.mh_start(guest, nil, {})
    eq(W.MH.State.state, "lobby", "a guest cannot start")
    local host = W.newPlayer("Host", {lsh = true})
    local s = W.MH.ApplySettings(host, {count = 50, time = 600, mode = "teams", types = {"spike_monkey_snow"}, random = false})
    eq(W.cvars.mh_count, "50"); eq(W.cvars.mh_time, "600"); eq(W.cvars.mh_mode, "teams")
    eq(W.cvars.mh_types, "spike_monkey_snow"); eq(W.cvars.mh_random, "0")
    eq(s.count, 50)
    -- [helper/aggression] the menu's aggression: host only, clamped 0-3
    eq(W.MH.ApplySettings(guest, {aggression = 3}), false)
    eq(W.cvars.spike_monkey_aggression, nil, "a guest never sets it")
    W.MH.ApplySettings(host, {aggression = 9})
    eq(W.cvars.spike_monkey_aggression, "3")
    W.MH.ApplySettings(host, {aggression = 0.5})
    eq(W.cvars.spike_monkey_aggression, "0.5")
    W.MH.ApplySettings(host, {count = 20})
    eq(W.cvars.spike_monkey_aggression, "0.5", "a settings message without it leaves it alone")
  end)
end

function T.teams_late_joiner_and_models()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true, pm = "jake"})
    local a = W.newPlayer("A", {pm = "kleiner"})
    W.MH.PickTeam(a, 2)
    W.cvars.mh_mode = "teams"; W.cvars.mh_count = "2"
    W.cmds.mh_start(host, nil, {})
    eq(a.team, 2, "pick kept"); eq(host.team, 1, "auto-balanced")
    eq(W.MH.PickTeam(a, 1), false, "teams fixed in a round")
    W.run(3.1)
    local late = W.newPlayer("Late", {bot = true})
    W.GM:PlayerInitialSpawn(late)
    eq(W.MH.Debug().scores.Late, 0, "late joiner in the round")
    assert(late.team == 1 or late.team == 2)
    W.files["models/spikegmod/jake.mdl"] = "built"
    W.GM:PlayerSetModel(host); eq(host.model, "models/spikegmod/jake.mdl", "Jake kept")
    W.GM:PlayerSetModel(a); eq(a.model, "models/spikegmod/spike.mdl", "other models -> Spike")
    W.GM:PlayerSetModel(late); eq(late.model, "models/spikegmod/spike.mdl", "bots -> Spike")
    W.files["models/spikegmod/jake.mdl"] = nil          -- Jake not built: Spike
    W.GM:PlayerSetModel(host); eq(host.model, "models/spikegmod/spike.mdl")
  end)
end

function T.no_spawn_points_no_monkeys_round_ends()
  with(function(W)
    W.spawnPoint:Remove()
    local host = W.newPlayer("Host", {lsh = true})
    host.Alive = function() return false end            -- nobody alive to trace from
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    W.run()
    eq(W.MH.State.state, "results"); eq(W.MH.State.reason, "none")
  end)
end

function T.water_points_are_refused()
  with(function(W)
    W.contents = 32                                     -- everything is water
    local host = W.newPlayer("Host", {lsh = true})
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    eq(W.MH.State.placed, 0)
  end)
end

function T.in_round_blocks_building_and_noclip()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.cmds.mh_start(host, nil, {})
    eq(W.GM:PlayerNoClip(host, true), false)
    eq(W.GM:PlayerSpawnObject(host, "m"), false)
    eq(W.GM:PlayerSpawnNPC(host, "npc_zombie"), false)
    eq(W.GM:PlayerSpawnSENT(host, "sent_ball"), false)
    eq(W.GM:PlayerSpawnSENT(host, "spike_ammo_homing"), nil, "slingback ammo allowed")
    eq(W.GM:PlayerGiveSWEP(host, "weapon_crowbar"), false)
    eq(W.GM:PlayerGiveSWEP(host, "spike_net"), nil)
    W.cmds.mh_abort(host)
    eq(W.MH.State.state, "lobby")
    eq(W.GM:PlayerSpawnObject(host, "m"), nil, "lobby = sandbox")
  end)
end

-- [helper/navconfirm] navmesh generation: host only, chat warning, elapsed time to the HUD, no round meanwhile
function T.navgen_warns_shows_elapsed_and_blocks_rounds()
  with(function(W)
    local R = W.MH.Round
    local guest = W.newPlayer("Guest")
    local host = W.newPlayer("Host", {lsh = true})
    local last
    local j = util.TableToJSON
    util.TableToJSON = function(t) last = t return j(t) end
    eq(W.MH.GenerateNav(guest), false, "guest")
    eq(W.MH.NavGenerating, false)
    eq(W.MH.GenerateNav(host), true)
    eq(W.MH.NavGenerating, true); eq(W.MH.NavGenStart, W.now)
    local warned = false
    for _, m in ipairs(W.chat) do if m == "ALL: [Monkey Hunt] " .. R.NAVGEN_CHAT then warned = true end end
    assert(warned, "everyone is told in chat")
    assert(last and last.gen == true and last.gent == W.now, "the state carries gen + its start time")
    eq(W.MH.GenerateNav(host), false, "not twice")
    W.cmds.mh_start(host, nil, {})
    eq(W.MH.State.state, "lobby", "no round while the navmesh is built")
  end)
end

function T.navgen_texts()
  local R = dofile(GM_DIR .. "core/mh_round.lua")
  eq(R.NAVGEN_CONFIRM, "Building a navmesh can freeze Garry's Mod for several minutes on big maps. The map reloads "
    .. "when it's done, and this only has to happen once per map. Continue?")
  eq(R.navgen_label(65.7), "Building navmesh... 1:05 (the game may freeze; the map reloads when it's done)")
  eq(R.navgen_label(nil), "Building navmesh... 0:00 (the game may freeze; the map reloads when it's done)")
  local menu = assert(io.open(GM_DIR .. "cl_menu.lua")):read("*a")
  assert(menu:find('Derma_Query%(MH.Round.NAVGEN_CONFIRM, "Build navmesh", "Yes", function%(%) send%("navgen"%) end, "Cancel"%)'))
  assert(menu:find('cl.s == "lobby" and not cl.gen'), "the menu's start button is off while generating")
  local hud = assert(io.open(GM_DIR .. "cl_hud.lua")):read("*a")
  assert(hud:find("R.navgen_label%(cl.gent and"), "HUD message while generating")
end
-- [helper/dispenser] cookie dispensers: the mh_dispensers setting (host only, sanitized), placed at the round's
-- start with the monkeys' placement code (away from monkey spots), in the late-join state, removed at the end.
function T.dispensers_placed_counted_and_removed()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    eq(W.cvars.mh_dispensers, "4", "default CHOICE 4")
    local guest = W.newPlayer("Guest")
    eq(W.MH.ApplySettings(guest, {dispensers = 9}), false, "host only")
    eq(W.cvars.mh_dispensers, "4")
    local s = W.MH.ApplySettings(host, {count = 3, dispensers = 150})
    eq(s.dispensers, 100, "clamped to 100 ([helper/disp100])"); eq(W.cvars.mh_dispensers, "100")
    eq(W.MH.ApplySettings(host, {count = 3, dispensers = 100}).dispensers, 100)
    W.MH.ApplySettings(host, {count = 3, dispensers = 2})
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    local d = W.MH.Debug()
    eq(d.state, "playing"); eq(d.placed, 3); eq(#d.dispensers, 2, "two dispensers"); eq(d.dispensers_placed, 2)
    eq(d.placement.dispensers, 2)
    local made = ents.FindByClass("spike_cookie_dispenser")
    eq(#made, 2)
    for _, e in ipairs(made) do
      eq(e.MonkeyHunt, W.MH.State.round, "tagged with the round")
      assert(W.MH.Monkeys[e] == nil, "a dispenser is not a hunt monkey")
      for m in pairs(W.MH.Monkeys) do
        assert(W.MH.Place.d2(e:GetPos(), m:GetPos()) >= W.MH.Place.DISP_FROM_MONKEY ^ 2, "not on a monkey")
      end
    end
    eq(d.left, 3, "dispensers are not counted as monkeys left")
    W.run(0.3)
    eq(W.lastTable.dp, 2, "late joiners get the dispenser count in the state")
    local cookie = ents.Create("spike_cookie"); cookie.MonkeyHunt = W.MH.State.round   -- one it threw
    W.MH.Abort(host)
    for _, e in ipairs(made) do assert(e.removed, "dispenser removed at the round's end") end
    assert(cookie.removed, "its cookies too")
    eq(#W.MH.Debug().dispensers, 0)
  end)
end

function T.zero_dispensers_places_none()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.MH.ApplySettings(host, {count = 2, dispensers = 0})
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    eq(#ents.FindByClass("spike_cookie_dispenser"), 0)
    eq(W.MH.Debug().dispensers_placed, 0)
  end)
end

function T.place_away_from()
  local P = dofile(GM_DIR .. "core/mh_place.lua")
  local out = P.away_from({{x = 0, y = 0, z = 0}, {x = 500, y = 0, z = 0}, {x = 0, y = 0, z = 70}},
                          {{x = 10, y = 0, z = 0}}, 128)
  eq(#out, 2); eq(out[1].x, 500); eq(out[2].z, 70)   -- 70 up counts double (140 > 128)
end

-- [helper/disp100] up to 100 dispensers: placed over ticks within a trace budget, all 100 on a big map, "Placed N of M"
-- to the host on a small one.
local function countTraces(W)
  local n = {0}
  for _, k in ipairs({"TraceLine", "TraceHull", "PointContents"}) do
    local f = util[k]
    util[k] = function(...) n[1] = n[1] + 1 return f(...) end
  end
  return n
end
local function runPlacement(W, maxTicks)
  local perTick, ticks = {}, 0
  return function(n)
    while W.MH.DispJob and ticks < maxTicks do
      local before = n[1]
      W.hooks.Tick.monkeyhunt_dispplace()
      ticks = ticks + 1
      perTick[#perTick + 1] = n[1] - before
    end
    return perTick, ticks
  end
end
function T.hundred_dispensers_on_a_big_map_within_the_trace_budget()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.MH.ApplySettings(host, {count = 1, dispensers = 100})
    local n = countTraces(W)
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    local start = n[1]
    local perTick, ticks = runPlacement(W, 2000)(n)
    eq(W.MH.DispJob, nil, "placement finished")
    eq(#ents.FindByClass("spike_cookie_dispenser"), 100, "all 100 on a big (unbounded) map")
    eq(W.MH.Debug().dispensers_placed, 100); eq(W.MH.LastPlacement.dispensers, 100)
    assert(ticks >= 2, "spread over ticks: " .. ticks)
    local P = W.MH.Place
    for _, k in ipairs(perTick) do assert(k <= P.TRACES_PER_TICK + 4, "traces in one tick: " .. k) end
    local made = ents.FindByClass("spike_cookie_dispenser")
    for i = 1, #made do for j = i + 1, #made do
      assert(P.d2(made[i]:GetPos(), made[j]:GetPos()) >= 24 * 24, "never two on one spot")
    end end
    for _, c in ipairs(W.chat) do assert(not c:find("cookie dispensers"), "no shortfall message: " .. c) end
    assert(n[1] - start >= 0)
  end)
end
function T.small_map_places_what_fits_and_tells_the_host()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.newPlayer("Guest")
    -- a 800 x 40 corridor through the spawn: walls clip the hops, room for only a few dozen spots 24 u apart
    local RX, RY = 400, 20
    util.TraceHull = function(t)
      local e = t.endpos
      if math.abs(e.x) <= RX and math.abs(e.y) <= RY then return {Hit = false, StartSolid = false, Fraction = 1} end
      local s = t.start
      local f = 1
      for ax, R in pairs({x = RX, y = RY}) do
        local d = e[ax] - s[ax]
        if math.abs(e[ax]) > R and d ~= 0 then f = math.min(f, ((d > 0 and R or -R) - s[ax]) / d) end
      end
      return {Hit = true, StartSolid = false, Fraction = math.max(f, 0)}
    end
    W.MH.ApplySettings(host, {count = 1, dispensers = 100})
    local n = countTraces(W)
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    local perTick = runPlacement(W, 2000)(n)
    eq(W.MH.DispJob, nil)
    local k = #ents.FindByClass("spike_cookie_dispenser")
    assert(k > 0 and k < 100, "some, not all: " .. k)
    eq(W.MH.Debug().dispensers_placed, k)
    local told
    for _, c in ipairs(W.chat) do
      if c:find("^Host: %[Monkey Hunt%] Placed " .. k .. " of 100 cookie dispensers") then told = true end
      assert(not c:find("^Guest:.*cookie dispensers"), "only the host is told")
    end
    assert(told, "the host is told: " .. table.concat(W.chat, " | "))
    for _, t in ipairs(perTick) do assert(t <= W.MH.Place.TRACES_PER_TICK + 4, "traces in one tick: " .. t) end
  end)
end
function T.placement_job_stops_with_the_round()
  with(function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.MH.ApplySettings(host, {count = 1, dispensers = 100})
    W.cmds.mh_start(host, nil, {})
    W.run(3.1)
    assert(W.MH.DispJob, "still placing after the first tick")
    W.MH.Abort(host)
    eq(W.MH.DispJob, nil, "stopped")
    W.hooks.Tick.monkeyhunt_dispplace()
    eq(#ents.FindByClass("spike_cookie_dispenser"), 0, "none placed after the round")
  end)
end

return T
