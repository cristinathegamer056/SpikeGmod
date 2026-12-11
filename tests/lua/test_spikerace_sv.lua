-- Spike Race server glue (gamemodes/spikerace/gamemode/init.lua) against a stubbed GMod: whole races with the traced
-- course (no navmesh) and with a fake navmesh, gates in order, positions, results, records, the 30 s finish grace, host-only
-- settings, late joiners, leavers, the gadget rule, speed rings (the dash). Says nothing about the real engine.
local GM_DIR = "addon/spikegmod/gamemodes/spikerace/gamemode/"
local T = {}
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local function env(opts)
  opts = opts or {}
  local W = {now = 100, timers = {}, hooks = {}, cmds = {}, nets = {}, ents = {}, chat = {}, files = {}, cvars = {},
             sent = {}, nav = opts.nav, idx = 0, players = {}, active = true}
  local saved = {}
  local function set(k, v) saved[k] = saved[k] == nil and {rawget(_G, k)} or saved[k]; rawset(_G, k, v) end
  W.restore = function() for k, v in pairs(saved) do rawset(_G, k, v[1]) end end

  local VEC = {}
  VEC.__index = VEC
  local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VEC) end
  VEC.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
  VEC.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
  VEC.__unm = function(a) return vec(-a.x, -a.y, -a.z) end
  VEC.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return vec(a.x * b, a.y * b, a.z * b) end
  set("Vector", vec)
  set("Angle", function(p, y, r) return {p = p, y = y, r = r} end)
  set("Color", function(r, g, b, a) return {r = r, g = g, b = b, a = a} end)
  set("bit", require("bit"))
  set("SERVER", true); set("CLIENT", false)
  for k, v in pairs({FCVAR_ARCHIVE = 128, FCVAR_REPLICATED = 8192, FCVAR_NOTIFY = 256, CONTENTS_WATER = 32,
                     CONTENTS_SLIME = 16, MASK_NPCSOLID = 1, MASK_NPCSOLID_BRUSHONLY = 2, MASK_WATER = 16432,
                     HUD_PRINTTALK = 3, OBS_MODE_NONE = 0, OBS_MODE_ROAMING = 6, IN_JUMP = 2, IN_DUCK = 4}) do set(k, v) end

  local ENT = {}
  ENT.__index = ENT
  function ENT:IsValid() return not self.removed end
  function ENT:Remove() self.removed = true end
  function ENT:GetPos() return self.pos end
  function ENT:SetPos(p) self.pos = vec(p.x, p.y, p.z) end
  function ENT:GetClass() return self.class end
  function ENT:UserID() return self.idx end
  function ENT:Nick() return self.name end
  function ENT:IsBot() return self.bot == true end
  function ENT:IsSuperAdmin() return self.sa == true end
  function ENT:IsListenServerHost() return self.lsh == true end
  function ENT:IsPlayer() return true end
  function ENT:Alive() return not self.dead end
  function ENT:Spawn() self.spawned = (self.spawned or 0) + 1 self.dead = false
    if W.GM.PlayerSpawn then W.GM:PlayerSpawn(self) end end
  function ENT:ChatPrint(m) W.chat[#W.chat + 1] = self.name .. ": " .. m end
  function ENT:GetInfo() return self.pm end
  function ENT:SetModel(m) self.model = m end
  function ENT:StripWeapons() self.weps = {} end
  function ENT:Give(c) self.weps = self.weps or {}; self.weps[#self.weps + 1] = c end
  function ENT:SetEyeAngles(a) self.eye = a end
  function ENT:GetVelocity() return self.vel or vec(0, 0, 0) end
  function ENT:SetVelocity(v) self.vel = (self.vel or vec(0, 0, 0)) + v end
  function ENT:GetObserverMode() return self.obs or 0 end
  function ENT:Spectate(m) self.obs = m end
  function ENT:UnSpectate() self.obs = 0 end
  function ENT:EmitSound(s) self.sounds = self.sounds or {}; self.sounds[#self.sounds + 1] = s end
  local function newEnt(t)
    W.idx = W.idx + 1
    t.idx = W.idx
    setmetatable(t, ENT)
    W.ents[#W.ents + 1] = t
    return t
  end
  W.newPlayer = function(name, o)
    local p = newEnt({name = name, pos = vec(0, 0, 0), class = "player"})
    for k, v in pairs(o or {}) do p[k] = v end
    W.players[#W.players + 1] = p
    return p
  end
  W.spawnPoint = newEnt({class = "info_player_start", pos = vec(0, 0, 0)})

  -- fake navmesh: a grid of 64 x 64 areas (n x n), 4-neighbour connections
  local areas, byId = {}, {}
  if opts.nav then
    local n = opts.nav
    local AREA = {}
    AREA.__index = AREA
    function AREA:IsValid() return true end
    function AREA:GetCenter() return vec(self.cx, self.cy, 0) end
    function AREA:GetID() return self.id end
    function AREA:GetSizeX() return 64 end
    function AREA:GetSizeY() return 64 end
    function AREA:IsUnderwater() return false end
    function AREA:GetRandomPoint() return vec(self.cx, self.cy, 0) end
    function AREA:GetAdjacentAreas() return self.adj end
    for y = 0, n - 1 do for x = 0, n - 1 do
      local a = setmetatable({id = #areas + 1, cx = x * 64, cy = y * 64, gx = x, gy = y, adj = {}}, AREA)
      areas[#areas + 1] = a
      byId[x .. "," .. y] = a
    end end
    for _, a in ipairs(areas) do
      for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
        local b = byId[(a.gx + d[1]) .. "," .. (a.gy + d[2])]
        if b then a.adj[#a.adj + 1] = b end
      end
    end
  end
  set("navmesh", {
    IsLoaded = function() return opts.nav ~= nil end,
    GetNavAreaCount = function() return #areas end,
    GetAllNavAreas = function() return areas end,
    GetNearestNavArea = function(p)
      local best, bd
      for _, a in ipairs(areas) do
        local d = (a.cx - p.x) ^ 2 + (a.cy - p.y) ^ 2
        if not bd or d < bd then best, bd = a, d end
      end
      return best
    end,
  })

  set("IsValid", function(e) return type(e) == "table" and e.IsValid ~= nil and e:IsValid() end)
  set("CurTime", function() return W.now end)
  set("DeriveGamemode", function() end)
  set("GM", {})
  set("include", function(f)
    if f:find("^spikegmod/") then return dofile("addon/spikegmod/lua/" .. f) end
    return dofile(GM_DIR .. f)
  end)
  set("AddCSLuaFile", function() end)
  set("print", function() end)
  set("baseclass", {Get = function() return setmetatable({}, {__index = function() return function() end end}) end})
  local REG = {}
  set("util", {
    AddNetworkString = function() end,
    TableToJSON = function(t) REG[#REG + 1] = t W.lastTable = t return "#" .. #REG end,
    JSONToTable = function(s) return REG[tonumber(tostring(s):match("^#(%d+)$") or 0)] end,
    Compress = function(s) return s end,
    PrecacheModel = function() end,
    PointContents = function() return 0 end,
    TraceHull = function() return {Hit = false, StartSolid = false, Fraction = 1} end,
    TraceLine = function(t)
      return {Hit = true, HitPos = vec(t.start.x, t.start.y, 0), HitNormal = vec(0, 0, 1), Contents = 1}
    end,
  })
  set("CreateConVar", function(n, v) W.cvars[n] = tostring(v) return true end)
  set("GetConVar", function(n)
    return {GetInt = function() return math.floor(tonumber(W.cvars[n]) or 0) end,
            GetString = function() return W.cvars[n] end, GetBool = function() return tonumber(W.cvars[n]) ~= 0 end,
            SetInt = function(_, v) W.cvars[n] = tostring(v) end, SetString = function(_, v) W.cvars[n] = v end,
            SetBool = function(_, v) W.cvars[n] = v and "1" or "0" end}
  end)
  local cur
  set("net", {Start = function(m) cur = m end, WriteUInt = function() end, WriteData = function() end,
              WriteString = function() end,
              Broadcast = function() W.sent[cur] = (W.sent[cur] or 0) + 1 end,
              Send = function(p) W.sent[cur] = (W.sent[cur] or 0) + 1
                if cur == "sr_boost" then p.boosts = (p.boosts or 0) + 1 end end,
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
  set("file", {Read = function(p) return W.files[p] end, Write = function(p, s) W.files[p] = s end,
               CreateDir = function() end, Exists = function(p) return W.files[p] ~= nil end, Delete = function() end})
  set("game", {GetMap = function() return "gm_test" end, ConsoleCommand = function() end})
  set("PrintMessage", function(_, m) W.chat[#W.chat + 1] = "ALL: " .. m end)
  set("player_manager", {TranslatePlayerModel = function() return "models/player/kleiner.mdl" end})
  set("SpikeGmod", {ContentOK = true, MODELS = {spike = "models/spikegmod/spike.mdl"},
                    CharacterOfModel = function() return nil end,
                    Movement = {Active = function() return W.active end}})
  set("SR", nil)
  math.randomseed(4242)   -- deterministic courses
  dofile(GM_DIR .. "init.lua")
  W.SR, W.GM = SR, GM
  W.tick = function(dt)
    W.now = W.now + (dt or 0.1)
    for _, f in pairs(W.hooks.Tick or {}) do f() end
    W.timers.spikerace_tick()
    W.timers.spikerace_net()
  end
  W.buildDone = function()
    for _ = 1, 500 do if not W.SR.Building then return end W.tick(0.015) end
    error("course build did not finish")
  end
  -- walk a player in straight steps to p (each step is seen by the 0.1 s race tick)
  W.walk = function(ply, p, steps)
    local a = ply:GetPos()
    steps = steps or 8
    for i = 1, steps do
      ply.pos = vec(a.x + (p.x - a.x) * i / steps, a.y + (p.y - a.y) * i / steps, p.z)
      W.tick(0.1)
    end
  end
  return W
end

local function with(opts, fn)
  local W = env(opts)
  local ok, err = pcall(fn, W)
  W.restore()
  if not ok then error(err, 0) end
end

local function gate(W, k) local g = W.SR.Debug().gates[k + 1] return {x = g[1], y = g[2], z = g[3]} end

function T.traced_course_race_gates_in_order_results_and_record()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local bot = W.newPlayer("Bot01", {bot = true})
    W.cvars.sr_checkpoints = "2"; W.cvars.sr_length = "3000"; W.cvars.sr_ring_count = "4"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    local d = W.SR.Debug()
    eq(d.state, "countdown"); eq(d.ncp, 3, "2 checkpoints + finish"); eq(#d.gates, 4); eq(d.nav, false)
    assert(d.notice:find("No navmesh"), "no-navmesh notice")
    assert(d.length > 0)
    -- everyone on the start line, given the movement-only gadgets
    local st = gate(W, 0)
    for _, p in ipairs({host, bot}) do
      local dd = math.sqrt((p.pos.x - st.x) ^ 2 + (p.pos.y - st.y) ^ 2)
      assert(dd < 300, "on the start line: " .. dd)
      eq(#p.weps, 2); eq(p.weps[1], "spike_hoop"); eq(p.weps[2], "spike_flyer")
    end
    assert(host.pos.x ~= bot.pos.x or host.pos.y ~= bot.pos.y, "two slots")
    -- frozen during the countdown
    local mv = {fs = 1, ss = 1, b = 2 + 4 + 1, v = Vector(100, 0, -5)}
    function mv:SetForwardSpeed(v) self.fs = v end function mv:SetSideSpeed(v) self.ss = v end function mv:SetUpSpeed() end
    function mv:GetButtons() return self.b end function mv:SetButtons(b) self.b = b end
    function mv:GetVelocity() return self.v end function mv:SetVelocity(v) self.v = v end
    W.GM:SetupMove(host, mv)
    eq(mv.fs, 0); eq(mv.ss, 0); eq(mv.b, 1, "jump and duck removed"); eq(mv.v.x, 0)
    for _ = 1, 31 do W.tick(0.1) end
    eq(W.SR.Debug().state, "racing")
    -- gate 2 first does not count; then 1, 2, finish
    W.walk(host, gate(W, 2))
    eq(W.SR.Debug().racers.Host.cp, 0, "out of order")
    W.walk(host, gate(W, 1)); eq(W.SR.Debug().racers.Host.cp, 1)
    W.walk(host, gate(W, 2)); eq(W.SR.Debug().racers.Host.cp, 2)
    eq(W.SR.Debug().order[1], "u" .. host.idx, "leading")
    W.walk(host, gate(W, 3))
    d = W.SR.Debug()
    assert(d.racers.Host.fin, "finished")
    eq(d.state, "racing", "the bot still runs")
    W.walk(bot, gate(W, 1)); W.walk(bot, gate(W, 2)); W.walk(bot, gate(W, 3))
    d = W.SR.Debug()
    eq(d.state, "results"); eq(d.winner, "Host"); eq(d.new_best, true)
    assert(W.files["spikerace/best.json"], "record saved")
    assert(W.SR.Session["gm_test|cp2|len3000|r4|move"], "session best")
    for _ = 1, 160 do W.tick(0.1) end
    eq(W.SR.Debug().state, "lobby")
  end)
end

function T.navmesh_course_uses_path_distance_for_positions()
  with({nav = 40}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local b = W.newPlayer("B")
    W.cvars.sr_checkpoints = "3"; W.cvars.sr_length = "4000"; W.cvars.sr_rings = "0"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    local d = W.SR.Debug()
    eq(d.nav, true); eq(d.ncp, 4); eq(#d.rings, 0, "rings off")
    assert(math.abs(d.length - 4000) < 4000 * 0.5, "length near the wanted one: " .. d.length)
    assert(W.SR.Course_.fields and #W.SR.Course_.fields == 4, "a path field per gate")
    for _ = 1, 31 do W.tick(0.1) end
    local g1 = gate(W, 1)
    host.pos = Vector(g1.x - 64, g1.y, 0)    -- next to gate 1 but not in it... (radius 128: it is in it)
    W.tick(0.1)
    d = W.SR.Debug()
    eq(d.racers.Host.cp, 1, "inside the gate radius counts")
    eq(d.order[1], "u" .. host.idx)
    assert(d.racers.B.dist > 0)
  end)
end

function T.thirty_seconds_after_the_winner_then_dnf()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local slow = W.newPlayer("Slow")
    W.cvars.sr_checkpoints = "1"; W.cvars.sr_length = "2000"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    for _ = 1, 31 do W.tick(0.1) end
    for _ = 1, 600 do W.tick(0.1) end
    eq(W.SR.Debug().state, "racing", "no clock before anyone finishes")
    W.walk(host, gate(W, 1)); W.walk(host, gate(W, 2))
    assert(W.SR.Debug().racers.Host.fin)
    local rem = W.SR.Debug().remaining
    assert(rem > 29 and rem <= 30, "30 s for the others: " .. rem)
    for _ = 1, 295 do W.tick(0.1) end
    eq(W.SR.Debug().state, "racing")
    for _ = 1, 10 do W.tick(0.1) end
    local d = W.SR.Debug()
    eq(d.state, "results"); eq(d.reason, "time"); eq(d.racers.Slow.dnf, true); eq(d.winner, "Host")
  end)
end

function T.console_test_aid_shortens_the_grace()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.newPlayer("Slow")
    W.cvars.sr_checkpoints = "1"; W.cvars.sr_length = "2000"
    W.cmds.sr_start(nil, nil, {"3"})
    W.buildDone()
    for _ = 1, 31 do W.tick(0.1) end
    W.walk(host, gate(W, 1)); W.walk(host, gate(W, 2))
    for _ = 1, 31 do W.tick(0.1) end
    eq(W.SR.Debug().state, "results")
  end)
end

function T.no_monkeys_in_the_race()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local m = ents.Create("spike_monkey")
    local shot = ents.Create("spike_attack_shot"); shot.SpikeMonkey = nil
    local prop = ents.Create("prop_physics"); prop.SpikeMonkey = nil
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    eq(m.removed, true, "lobby monkeys go"); eq(shot.removed, true); eq(prop.removed, nil, "other things stay")
    eq(W.GM:PlayerSpawnNPC(host, "npc_x"), false)
    eq(W.GM:PlayerSpawnSENT(host, "spike_monkey"), false, "no monkeys spawned during the race")
  end)
end

function T.host_only_settings_and_start()
  with({}, function(W)
    local guest = W.newPlayer("Guest")
    local bot = W.newPlayer("Bot", {bot = true, sa = true})
    eq(W.SR.ApplySettings(guest, {checkpoints = 9}), false)
    eq(W.SR.ApplySettings(bot, {checkpoints = 9}), false, "bots are never the host")
    eq(W.cvars.sr_checkpoints, "5")
    eq(W.SR.Start(guest), false)
    local host = W.newPlayer("Host", {sa = true})
    local s = W.SR.ApplySettings(host, {checkpoints = 9, gadgets = "none", length = 99999, grace = 1})
    eq(s.checkpoints, 9); eq(W.cvars.sr_gadgets, "none"); eq(W.cvars.sr_length, "40000"); eq(s.grace, nil)
    eq(W.SR.Start(host), true)
    eq(W.SR.Start(host), false, "not twice")
  end)
end

function T.late_joiner_watches_and_leaver_drops_out()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    local other = W.newPlayer("Other")
    W.cvars.sr_checkpoints = "1"; W.cvars.sr_length = "2000"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    for _ = 1, 31 do W.tick(0.1) end
    local late = W.newPlayer("Late")
    W.GM:PlayerInitialSpawn(late)
    late:Spawn()
    eq(late.obs, 6, "spectates"); eq(#late.weps, 0)
    eq(W.SR.Debug().racers.Late, nil, "not a racer")
    W.GM:PlayerDisconnected(other)
    other:Remove()
    eq(W.SR.Debug().racers.Other.left, true)
    W.walk(host, gate(W, 1)); W.walk(host, gate(W, 2))
    local d = W.SR.Debug()
    eq(d.state, "results", "the leaver does not hold the race"); eq(d.winner, "Host")
    for _ = 1, 160 do W.tick(0.1) end
    eq(late.obs, 0, "back to playing after the race")
  end)
end

function T.gadget_rule_blocks_other_weapons_in_a_race()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.cvars.sr_gadgets = "all"
    eq(W.GM:PlayerGiveSWEP(host, "weapon_physgun") ~= false, true, "lobby = sandbox")
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    eq(#host.weps, 8, "all gadgets")
    eq(W.GM:PlayerGiveSWEP(host, "weapon_physgun"), false)
    eq(W.GM:PlayerGiveSWEP(host, "spike_club") ~= false, true)
    W.SR.Abort(host)
    W.cvars.sr_gadgets = "none"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    eq(#host.weps, 0, "no gadgets")
    eq(W.GM:PlayerGiveSWEP(host, "spike_hoop"), false)
    eq(W.GM:PlayerNoClip(host, true), false, "no noclip in a race")
  end)
end

function T.speed_ring_starts_the_vanilla_dash_and_rearms()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.cvars.sr_checkpoints = "2"; W.cvars.sr_length = "4000"; W.cvars.sr_ring_count = "3"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    for _ = 1, 31 do W.tick(0.1) end
    local c = W.SR.Course_
    assert(#c.rings >= 1, "rings placed")
    local r = c.rings[1]
    local B = W.SR.Boost
    -- run through the ring along its axis
    local function through(sign)
      host.pos = Vector(r.pos.x - sign * r.dir.x * 60, r.pos.y - sign * r.dir.y * 60, r.pos.z - B.RING_UP)
      W.SR.Last[host] = nil   -- a teleport, not a run
      W.tick(0.1)
      host.pos = Vector(r.pos.x + sign * r.dir.x * 60, r.pos.y + sign * r.dir.y * 60, r.pos.z - B.RING_UP)
      W.tick(0.1)
    end
    through(1)
    assert(host.SpikeDashPending, "dash started")
    local want = math.deg(math.atan2(r.dir.y, r.dir.x))
    assert(math.abs(((host.SpikeDashPending.yaw - want + 180) % 360) - 180) < 1e-6, "along the ring, the way he went")
    eq(host.boosts, 1, "the client is told (sound)")
    host.SpikeDashPending = nil
    through(-1)
    eq(host.SpikeDashPending, nil, "re-arms only after 31 ticks")
    W.now = W.now + 1.1
    through(-1)
    assert(host.SpikeDashPending, "again after the re-arm")
    assert(math.abs(((host.SpikeDashPending.yaw - want) % 360) - 180) < 1e-6, "the other way")
    -- without the Spike movement: a push
    W.active = false
    host.SpikeDashPending = nil
    W.now = W.now + 1.1
    through(1)
    eq(host.SpikeDashPending, nil)
    assert(host.vel and math.abs(math.sqrt(host.vel.x ^ 2 + host.vel.y ^ 2) - B.FALLBACK_SPEED) < 1e-6, "pushed")
  end)
end

function T.respawn_at_the_last_gate()
  with({}, function(W)
    local host = W.newPlayer("Host", {lsh = true})
    W.newPlayer("B")
    W.cvars.sr_checkpoints = "2"; W.cvars.sr_length = "3000"
    W.cmds.sr_start(host, nil, {})
    W.buildDone()
    for _ = 1, 31 do W.tick(0.1) end
    W.walk(host, gate(W, 1))
    host.dead = true
    W.GM:PlayerDeath(host)
    W.now = W.now + 3
    W.GM:PlayerDeathThink(host)
    local g = gate(W, 1)
    eq(host.pos.x, g.x); eq(host.pos.y, g.y)
    eq(#host.weps, 2, "loadout again")
  end)
end

return T
