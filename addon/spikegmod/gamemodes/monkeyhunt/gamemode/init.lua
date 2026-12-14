-- Monkey Hunt server (NOT VANILLA, docs/MONKEYHUNT.md). Every decision is made here; clients only draw the state
-- this file sends (net "mh_state"). Pure logic: core/mh_round.lua (round, scoring) and core/mh_place.lua (placement).
AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_hud.lua")
AddCSLuaFile("cl_menu.lua")
AddCSLuaFile("core/mh_round.lua")
AddCSLuaFile("core/mh_place.lua")
AddCSLuaFile("core/mh_count.lua")   -- [helper/mhsound]
AddCSLuaFile("spikegmod/gm/countdown.lua")   -- [helper/race] shared with Spike Race (mh_count.lua loads it)
AddCSLuaFile("spikegmod/gm/place.lua")       -- [helper/race] shared placement maths (mh_place.lua loads it)
include("shared.lua")
-- [helper/race] the spot finding (navmesh / traced hops) is shared with Spike Race: spikegmod/gm/spots_sv.lua
local Spots = include("spikegmod/gm/spots_sv.lua") or (SpikeGmod and SpikeGmod.GMSpots)   -- include can return nil live
assert(Spots, "spikegmod/gm/spots_sv.lua did not load")

-- sandbox's functions (not self.BaseClass: that recurses when sandbox's own code calls self.BaseClass)
local BaseClass = baseclass.Get("gamemode_sandbox")
local R, P = MH.Round, MH.Place

util.AddNetworkString("mh_state")     -- server -> clients: the whole state (JSON)
util.AddNetworkString("mh_settings")  -- host -> server: new settings (JSON)
util.AddNetworkString("mh_cmd")       -- client -> server: start / abort / navgen / team <n>
util.AddNetworkString("mh_menu")      -- server -> client: open the round menu

local ST = R.new()
MH.State = ST
MH.Monkeys = {}          -- ent -> true, this round's hunt monkeys
MH.Dispensers = {}       -- [helper/dispenser] ent -> true, this round's cookie dispensers
MH.Notice = ""           -- last message for everyone (placement shortfall, navmesh, ...)
MH.Picks = {}            -- player id -> team picked in the lobby (teams mode)
MH.NavGenerating = false

local function log(msg) print("monkeyhunt: " .. msg) end
-- To everyone (chat + server console).
local function tell(msg)
  PrintMessage(HUD_PRINTTALK, "[Monkey Hunt] " .. msg)
  log(msg)
end
-- To the one who asked (a player's chat, or the server console).
local function reply(ply, msg)
  if IsValid(ply) then ply:ChatPrint("[Monkey Hunt] " .. msg) else log(msg) end
end

local navLoaded = Spots.navLoaded

-- ---------------------------------------------------------------------------------------------- best (co-op)
local BEST_FILE = "monkeyhunt/best.json"
local function loadBest()
  local t = util.JSONToTable(file.Read(BEST_FILE, "DATA") or "") or {}
  return type(t) == "table" and t or {}
end
local function saveBest(t)
  file.CreateDir("monkeyhunt")
  file.Write(BEST_FILE, util.TableToJSON(t, true))
end
local function bestFor(count) return loadBest()[R.best_key(game.GetMap(), count)] end

-- ---------------------------------------------------------------------------------------------- state to clients
local function countLeft()
  local n = 0
  for e in pairs(MH.Monkeys) do
    if IsValid(e) and not (e.GetCaught and e:GetCaught()) then n = n + 1 else MH.Monkeys[e] = nil end
  end
  return n
end

local function snapshot()
  local cur = MH.ConVarSettings()
  local rs = ST.settings or cur
  local t = {s = ST.state, r = ST.round, te = ST.t_end, set = cur, rs = rs, placed = ST.placed, left = ST.left,
             scores = ST.scores, names = ST.names, teams = ST.teams, ts = ST.team_scores, total = ST.total,
             res = ST.result, picks = MH.Picks, nav = navLoaded(), gen = MH.NavGenerating, msg = MH.Notice,
             gent = MH.NavGenerating and MH.NavGenStart or nil,   -- [helper/navconfirm] server CurTime it began
             dp = MH.DispensersPlaced,                            -- [helper/dispenser] this round's dispensers
             content = SpikeGmod ~= nil and SpikeGmod.ContentOK == true}
  if rs.mode == "coop" then t.best = bestFor(rs.count) end
  return util.TableToJSON(t)
end

local dirty, lastSig = true, ""
function MH.Dirty() dirty = true end
local function broadcast(force)
  local js = snapshot()
  if not force and js == lastSig then return end
  lastSig = js
  local data = util.Compress(js)
  net.Start("mh_state")
  net.WriteUInt(#data, 32)
  net.WriteData(data, #data)
  net.Broadcast()
end
local function sendTo(ply)
  local data = util.Compress(snapshot())
  net.Start("mh_state")
  net.WriteUInt(#data, 32)
  net.WriteData(data, #data)
  net.Send(ply)
end

-- ---------------------------------------------------------------------------------------------- monkeys
-- Also this round's cookie dispensers and the cookies they threw ([helper/dispenser]: tagged ent.MonkeyHunt too).
local function clearHuntMonkeys(all)
  for e in pairs(MH.Monkeys) do if IsValid(e) then e:Remove() end end
  MH.Monkeys = {}
  for e in pairs(MH.Dispensers) do if IsValid(e) then e:Remove() end end
  MH.Dispensers = {}
  MH.DispensersPlaced = nil
  MH.DispJob = nil   -- [helper/disp100] a placement still running stops
  for _, e in ipairs(ents.GetAll()) do
    -- [s12] a caught monkey removes itself 0.5 s later (spike_monkey.lua: its clients copy it into the net for the
    -- struggle first); removing it here took the last monkey's struggle away
    local caught = e.SpikeMonkey == true and e.GetCaught ~= nil and e:GetCaught()
    if IsValid(e) and not caught and ((all and e.SpikeMonkey == true) or e.MonkeyHunt ~= nil
        or e:GetClass() == "spike_attack_shot") then
      e:Remove()
    end
  end
end

-- [helper/disp100] Trace budget of the dispenser placement job (MH.DispJob): inside it, every P.TRACES_PER_TICK traces
-- the job yields to the next tick (stepDispJob). Elsewhere (the monkeys' placement) it does nothing.
local spentThisTick = 0
local function spend(n)
  local job = MH.DispJob
  if not job or coroutine.running() ~= job.co then return end
  spentThisTick = spentThisTick + n
  if spentThisTick >= P.TRACES_PER_TICK then coroutine.yield() end
end

-- Candidate spots (spikegmod/gm/spots_sv.lua, [helper/race]): the trace budget above is passed in.
local SPOT_OPT = {spend = spend}
local function navCandidates(want) local out, area = Spots.navCandidates(want, SPOT_OPT) return out, area end
local function traceCandidates(want) local out, area = Spots.traceCandidates(want, SPOT_OPT) return out, area end
local spawnOrigins = Spots.spawnOrigins
local function candidates(n, per) return Spots.candidates(n, per or P.CANDIDATES_PER_MONKEY, SPOT_OPT) end

-- [helper/dispenser] Cookie dispensers (NOT VANILLA placement: vanilla levels have one at a fixed place): the monkeys'
-- candidate spots (navmesh or traces, never in water), spread out and away from players by the same rule
-- (core/mh_place.lua pick), and not on a monkey's spot (P.DISP_FROM_MONKEY). Returns how many were placed.
-- [helper/disp100] Up to 100: the monkeys' unused candidates first (no new traces), topped up with P.DISP_CANDIDATES
-- per dispenser; P.pick relaxes the spacing in steps when the map is small. Runs as a job over ticks (trace and spawn
-- budgets, P.TRACES_PER_TICK / P.DISP_SPAWN_PER_TICK); a small count finishes at once. Short: the host is told
-- "Placed N of M" (P.disp_shortfall_message).
local function toHost(msg)
  for _, ply in ipairs(player.GetAll()) do
    if ply.IsListenServerHost and ply:IsListenServerHost() then reply(ply, msg) return end
  end
  log(msg)   -- dedicated server: the console
end
local function stepDispJob()
  local job = MH.DispJob
  if not job then return end
  if ST.round ~= job.round then MH.DispJob = nil return end
  spentThisTick = 0
  local ok, err = coroutine.resume(job.co)
  if not ok then
    MH.DispJob = nil
    log("cookie dispenser placement failed: " .. tostring(err))
  elseif coroutine.status(job.co) == "dead" then
    MH.DispJob = nil
  end
end
MH.StepDispJob = stepDispJob
hook.Add("Tick", "monkeyhunt_dispplace", stepDispJob)
local function placeDispensers(monkeySpots, monkeyCands, monkeyArea)
  local n = ST.settings.dispensers or 0
  MH.DispensersPlaced = 0
  MH.DispJob = nil
  if n <= 0 then return 0 end
  local job = {round = ST.round}
  job.co = coroutine.create(function()
    local taken = {}
    for _, p in ipairs(monkeySpots or {}) do taken[p] = true end
    local pool = {}
    for _, c in ipairs(monkeyCands or {}) do if not taken[c] then pool[#pool + 1] = c end end
    pool = P.away_from(pool, monkeySpots or {}, P.DISP_FROM_MONKEY)
    local area = monkeyArea or 0
    if #pool < n * P.DISP_CANDIDATES then
      local more, a2 = candidates(n, P.DISP_CANDIDATES)
      for _, c in ipairs(P.away_from(more, monkeySpots or {}, P.DISP_FROM_MONKEY)) do pool[#pool + 1] = c end
      area = math.max(area, a2 or 0)
    end
    local plys = {}
    for _, ply in ipairs(player.GetAll()) do if ply:Alive() then plys[#plys + 1] = ply:GetPos() end end
    local spots = P.pick(pool, plys, n, {spacing = P.spacing_for(n, area), rand = math.random})
    local k, made = 0, 0
    for _, pos in ipairs(spots) do
      if made > 0 and made % P.DISP_SPAWN_PER_TICK == 0 then coroutine.yield() end
      if ST.round ~= job.round or MH.DispJob ~= job then return end
      local ent = ents.Create("spike_cookie_dispenser")
      made = made + 1
      if IsValid(ent) then
        ent:SetPos(pos)
        ent:SetAngles(Angle(0, math.random(0, 359), 0))
        ent.MonkeyHunt = ST.round
        ent:Spawn()
        if IsValid(ent) then MH.Dispensers[ent] = true k = k + 1 end
      end
      MH.DispensersPlaced = k
    end
    MH.DispensersPlaced = k
    if MH.LastPlacement then MH.LastPlacement.dispensers = k end
    dirty = true
    log(string.format("placed %d/%d cookie dispensers (%d candidates)", k, n, #pool))
    local short = P.disp_shortfall_message(k, n)
    if short then toHost(short) end
  end)
  MH.DispJob = job
  stepDispJob()   -- this tick's share now (a small count is done here)
  return MH.DispensersPlaced
end

-- Place the round's monkeys. Returns how many were spawned.
local function placeMonkeys()
  local s = ST.settings
  local want = s.count * P.CANDIDATES_PER_MONKEY
  local nav = navLoaded()
  local cands, area
  if nav then cands, area = navCandidates(want) end
  if not cands or #cands < s.count then
    local more, a2 = traceCandidates(want)
    cands = cands or {}
    for _, c in ipairs(more) do cands[#cands + 1] = c end
    area = math.max(area or 0, a2)
  end
  local plys = {}
  for _, ply in ipairs(player.GetAll()) do if ply:Alive() then plys[#plys + 1] = ply:GetPos() end end
  local spacing = P.spacing_for(s.count, area)
  local spots = P.pick(cands, plys, s.count, {spacing = spacing, rand = math.random})
  local classes = R.pick_classes(s, #spots, math.random)
  local n = 0
  for i, pos in ipairs(spots) do
    local ent = ents.Create(classes[i])
    if IsValid(ent) then
      ent:SetPos(pos)
      ent:SetAngles(Angle(0, math.random(0, 359), 0))
      ent.MonkeyHunt = ST.round
      ent:Spawn()
      if IsValid(ent) then
        MH.Monkeys[ent] = true
        n = n + 1
      end
    end
  end
  local msgs = {}
  if not nav then
    msgs[#msgs + 1] = "This map has no navmesh: monkeys were placed near the spawn points and flee in straight lines. "
      .. "The host can press \"Generate navmesh\" in the round menu (once per map)."
  end
  local short = P.shortfall_message(n, s.count, nav)
  if short then msgs[#msgs + 1] = short end
  MH.Notice = table.concat(msgs, " ")
  if MH.Notice ~= "" then tell(MH.Notice) end
  log(string.format("placed %d/%d monkeys (%s, %d candidates, spacing %.0f)", n, s.count, nav and "navmesh" or "traces",
    #cands, spacing))
  MH.LastPlacement = {placed = n, wanted = s.count, nav = nav, candidates = #cands, spacing = spacing}
  MH.LastPlacement.dispensers = placeDispensers(spots, cands, area)   -- [helper/dispenser] [helper/disp100]
  return n
end

-- ---------------------------------------------------------------------------------------------- round control
local function roster()
  local out = {}
  for _, ply in ipairs(player.GetAll()) do
    local id = MH.PlayerId(ply)
    out[#out + 1] = {id = id, name = ply:Nick(), team = MH.Picks[id]}
  end
  return out
end

local function applyTeams()
  for _, ply in ipairs(player.GetAll()) do
    local t = (ST.settings and ST.settings.mode == "teams") and ST.teams[MH.PlayerId(ply)] or TEAM_UNASSIGNED
    if ply:Team() ~= t then ply:SetTeam(t) end
  end
end

-- Start a round (host). secs: test aid, the server console may force a short time (mh_start <seconds>).
function MH.Start(by, secs)
  if not MH.IsHost(by) then reply(by, "only the host can start a round") return false end
  if ST.state ~= "lobby" then reply(by, "a round is already running") return false end
  if MH.NavGenerating then reply(by, "wait: the navmesh is being generated") return false end
  local s = MH.ConVarSettings()
  if secs and not IsValid(by) then s = R.sanitize({time = secs, count = s.count, types = s.types, random = s.random,
                                                    mode = s.mode, dispensers = s.dispensers}, {console = true}) end
  clearHuntMonkeys(true)   -- CHOICE: lobby monkeys go too, so every monkey on the map is a hunt monkey
  local ok, why = R.start(ST, CurTime(), s, roster())
  if not ok then reply(by, why) return false end
  MH.Notice = ""
  applyTeams()
  for _, ply in ipairs(player.GetAll()) do
    ply:SetNWInt("MonkeyCatches", 0)       -- the addon's own counter (sandbox HUD row) starts at 0 too
    ply:Spawn()                            -- everyone starts from a spawn point (the warp plays: spike_spawn_fx)
  end
  tell(string.format("Round %d: %s, %d monkeys, %s. Get ready!", ST.round, R.MODE_NAMES[s.mode], s.count,
    R.time_label(s.time)))
  MH.Dirty()
  return true
end

function MH.Abort(by)
  if not MH.IsHost(by) then return false end
  if not R.in_round(ST) and ST.state ~= "results" then return false end
  R.abort(ST)
  clearHuntMonkeys(false)
  MH.Notice = ""
  tell("the host ended the round")
  MH.Dirty()
  return true
end

local function endRound()
  clearHuntMonkeys(false)                  -- user: all hunt monkeys are removed at round end
  local r = ST.result
  if r and r.mode == "coop" then
    local all = loadBest()
    local key = R.best_key(game.GetMap(), ST.settings.count)
    local new = {total = r.total, time_left = r.time_left, placed = r.placed, time = ST.settings.time,
                 date = os.date("%Y-%m-%d")}
    if R.is_better(new, all[key]) then
      r.new_best, r.old_best = true, all[key]
      all[key] = new
      saveBest(all)
    else
      r.old_best = all[key]
    end
  end
  if r then tell(R.announce(r, MH.TeamName) .. (r.new_best and " New best for this map!" or "")) end
  -- [helper/victory] the round's winners play vanilla's stage clear (pose, jingle, sparkle); the results wait for it
  local V = SpikeGmod and SpikeGmod.Victory
  local ids = r and V and R.victors(r) or {}
  if #ids > 0 then
    local want, plys = {}, {}
    for _, id in ipairs(ids) do want[id] = true end
    for _, ply in ipairs(player.GetAll()) do if want[MH.PlayerId(ply)] then plys[#plys + 1] = ply end end
    local names = nil
    if r.mode == "teams" then names = {MH.TeamName(r.win_team) .. " team"}
    elseif r.mode == "coop" then names = {"Everyone"} end   -- CHOICE: "Everyone wins!"
    if #plys > 0 and V.Play(plys, {names = names}) > 0 then R.hold_results(ST, V.Remaining(CurTime())) end
  end
end

timer.Create("monkeyhunt_tick", 0.1, 0, function()
  local ev = R.tick(ST, CurTime(), ST.state == "playing" and countLeft() or nil)
  if ev == "begin" then
    R.placed(ST, placeMonkeys())
    MH.Dirty()
  elseif ev == "end" then
    endRound()
    MH.Dirty()
  elseif ev == "lobby" then
    applyTeams()
    MH.Dirty()
  end
  if ST.state == "playing" and ST.left ~= (MH.lastLeft or -1) then MH.lastLeft = ST.left; MH.Dirty() end
end)

-- The state goes out when something changed (and at least every 2 s, for ConVars changed from the console).
local lastSend = 0
timer.Create("monkeyhunt_net", 0.2, 0, function()
  if dirty then dirty = false broadcast(true) lastSend = CurTime() return end
  if CurTime() - lastSend > 2 then broadcast(false) lastSend = CurTime() end
end)

-- ---------------------------------------------------------------------------------------------- catches
-- Counted ONLY through the addon's catch hook (entities/spike_monkey.lua ENT:Catch -> "SpikeMonkeyCaught"), only for
-- this round's monkeys, only while playing, only when a player caught it. A monkey removed any other way (remover,
-- cleanup, falling out of the world) lowers "left" (countLeft) but scores nothing.
hook.Add("SpikeMonkeyCaught", "monkeyhunt_count", function(ent, by)
  if not IsValid(ent) or ent.MonkeyHunt ~= ST.round or ent.MHCounted then return end
  ent.MHCounted = true
  MH.Monkeys[ent] = nil
  if IsValid(by) and by:IsPlayer() and R.catch(ST, MH.PlayerId(by), by:Nick()) then
    MH.Dirty()
  end
end)

-- ---------------------------------------------------------------------------------------------- players
function GM:PlayerInitialSpawn(ply, transition)
  BaseClass.PlayerInitialSpawn(self, ply, transition)
  local id = MH.PlayerId(ply)
  if R.in_round(ST) then                   -- late joiners join the running round
    local team = nil
    if ST.settings.mode == "teams" then team = MH.Picks[id] or R.smaller_team(ST) end
    R.join(ST, id, ply:Nick(), team)
    timer.Simple(0, function() if IsValid(ply) then applyTeams() end end)
  end
  timer.Simple(1, function() if IsValid(ply) then sendTo(ply) end end)
  MH.Dirty()
end

function GM:PlayerDisconnected(ply)
  BaseClass.PlayerDisconnected(self, ply)
  MH.Picks[MH.PlayerId(ply)] = nil         -- scores and names stay for the results
  MH.Dirty()
end

-- Everyone plays Spike or Jake: the player-model menu choice (cl_playermodel) is kept when it is one of them,
-- anything else (and bots) gets Spike.
function GM:PlayerSetModel(ply)
  local SG = SpikeGmod
  if not (SG and SG.ContentOK) then return BaseClass.PlayerSetModel(self, ply) end
  local want = player_manager.TranslatePlayerModel(ply:GetInfo("cl_playermodel") or "")
  if not SG.CharacterOfModel(want) or not file.Exists(want, "GAME") then want = SG.MODELS.spike end
  util.PrecacheModel(want)
  ply:SetModel(want)
end

-- Quick respawn in a round (CHOICE R.RESPAWN s; the addon's vanilla 4.1 s respawn timer then finds him alive).
function GM:PlayerDeath(ply, inflictor, attacker)
  BaseClass.PlayerDeath(self, ply, inflictor, attacker)
  if R.in_round(ST) then ply.NextSpawnTime = CurTime() + R.RESPAWN end
end
function GM:PlayerDeathThink(ply)
  if R.in_round(ST) and ply.NextSpawnTime and CurTime() >= ply.NextSpawnTime then
    ply:Spawn()
    return
  end
  return BaseClass.PlayerDeathThink(self, ply)
end

-- No building, no noclip and no tampering with hunt monkeys during a round (lobby = plain sandbox).
local function inRound() return R.in_round(ST) end
function GM:PlayerNoClip(ply, on)
  if on and inRound() then return false end
  return BaseClass.PlayerNoClip(self, ply, on)
end
function GM:PlayerSpawnObject(ply, model, skin) if inRound() then return false end return BaseClass.PlayerSpawnObject(self, ply, model, skin) end
function GM:PlayerSpawnNPC(ply, cls, wep) if inRound() then return false end return BaseClass.PlayerSpawnNPC(self, ply, cls, wep) end
function GM:PlayerSpawnVehicle(ply, m, n, t) if inRound() then return false end return BaseClass.PlayerSpawnVehicle(self, ply, m, n, t) end
function GM:PlayerSpawnSENT(ply, cls)
  -- slingback ammo from the spawn menu stays allowed (it goes straight to Spike)
  if inRound() and not tostring(cls):find("^spike_ammo") then return false end
  return BaseClass.PlayerSpawnSENT(self, ply, cls)
end
function GM:PlayerSpawnSWEP(ply, cls, info)
  if inRound() and not tostring(cls):find("^spike_") then return false end
  return BaseClass.PlayerSpawnSWEP(self, ply, cls, info)
end
function GM:PlayerGiveSWEP(ply, cls, info)
  if inRound() and not tostring(cls):find("^spike_") then return false end
  return BaseClass.PlayerGiveSWEP(self, ply, cls, info)
end
function GM:PhysgunPickup(ply, ent)
  if MH.IsHuntMonkey(ent) then return false end
  return BaseClass.PhysgunPickup(self, ply, ent)
end
function GM:GravGunPickupAllowed(ply, ent)
  if MH.IsHuntMonkey(ent) then return false end
  return BaseClass.GravGunPickupAllowed(self, ply, ent)
end
function GM:CanTool(ply, tr, tool)
  if inRound() or (tr and MH.IsHuntMonkey(tr.Entity)) then return false end
  return BaseClass.CanTool(self, ply, tr, tool)
end
function GM:CanProperty(ply, prop, ent)
  if MH.IsHuntMonkey(ent) then return false end
  return BaseClass.CanProperty(self, ply, prop, ent)
end

-- F1 opens the round menu (host: editable; everyone else: read-only + team pick).
function GM:ShowHelp(ply) net.Start("mh_menu") net.Send(ply) end

hook.Add("PlayerSay", "monkeyhunt_chat", function(ply, text)
  local t = string.lower(string.Trim(text or ""))
  if t == "!hunt" or t == "/hunt" or t == "!mh" then net.Start("mh_menu") net.Send(ply) return "" end
end)

-- ---------------------------------------------------------------------------------------------- settings / commands
-- Host only, checked here (the client's menu greys out for others, but only this check counts).
function MH.ApplySettings(ply, raw)
  if not MH.IsHost(ply) then
    if IsValid(ply) then reply(ply, "only the host can change the round settings") end
    return false
  end
  local s = R.sanitize(raw)
  GetConVar("mh_time"):SetInt(s.time)
  GetConVar("mh_count"):SetInt(s.count)
  GetConVar("mh_types"):SetString(R.format_types(s.types))
  GetConVar("mh_random"):SetBool(s.random)
  GetConVar("mh_mode"):SetString(s.mode)
  GetConVar("mh_dispensers"):SetInt(s.dispensers)   -- [helper/dispenser]
  -- [helper/aggression] the menu's monkey aggression (spike_monkey_aggression, host only: checked above)
  local aggr = R.sanitize_aggression(raw.aggression)
  local cvA = aggr and GetConVar("spike_monkey_aggression")
  if cvA then cvA:SetFloat(aggr); s.aggression = aggr end
  MH.Dirty()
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

net.Receive("mh_settings", function(len, ply)
  if not IsValid(ply) or not rateOk(ply, "settings") or len > 8192 * 8 then return end
  local raw = util.JSONToTable(net.ReadString() or "")
  if type(raw) ~= "table" then return end
  MH.ApplySettings(ply, raw)
end)

function MH.PickTeam(ply, t)
  if not IsValid(ply) then return false end
  t = tonumber(t)
  local id = MH.PlayerId(ply)
  if t ~= R.TEAM_A and t ~= R.TEAM_B then MH.Picks[id] = nil MH.Dirty() return true end   -- 0 = auto
  if R.in_round(ST) then reply(ply, "teams are fixed during a round") return false end
  MH.Picks[id] = t
  MH.Dirty()
  return true
end

net.Receive("mh_cmd", function(_, ply)
  if not IsValid(ply) then return end
  local c = net.ReadString()
  if not rateOk(ply, c) then return end
  local arg = net.ReadString()
  if c == "start" then MH.Start(ply)
  elseif c == "abort" then MH.Abort(ply)
  elseif c == "navgen" then MH.GenerateNav(ply)
  elseif c == "team" then MH.PickTeam(ply, arg)
  end
end)

concommand.Add("mh_start", function(ply, _, args) MH.Start(ply, tonumber(args[1])) end, nil,
  "Monkey Hunt: start a round (host). From the server console an optional time in seconds (test aid, min 5).")
concommand.Add("mh_abort", function(ply) MH.Abort(ply) end, nil, "Monkey Hunt: end the round now (host).")
concommand.Add("mh_team", function(ply, _, args) MH.PickTeam(ply, args[1]) end, nil,
  "Monkey Hunt: pick a team for team rounds: 1 = Blue, 2 = Red, 0 = auto.")
concommand.Add("mh_navgen", function(ply) MH.GenerateNav(ply) end, nil,
  "Monkey Hunt: generate a navmesh for this map (host; slow; the map reloads; saved as maps/<map>.nav).")

-- Test-bridge / console probe (read only).
function MH.Debug()
  local mons = {}
  for e in pairs(MH.Monkeys) do
    if IsValid(e) then local p = e:GetPos() mons[#mons + 1] = {id = e:EntIndex(), cls = e:GetClass(), pos = {p.x, p.y, p.z}} end
  end
  local disp = {}                                   -- [helper/dispenser]
  for e in pairs(MH.Dispensers) do
    if IsValid(e) then local p = e:GetPos() disp[#disp + 1] = {id = e:EntIndex(), pos = {p.x, p.y, p.z}} end
  end
  local byName, teams = {}, {}
  for id, n in pairs(ST.scores) do byName[tostring(ST.names[id])] = n end
  for id, t in pairs(ST.teams) do teams[tostring(ST.names[id])] = t end
  return {state = ST.state, round = ST.round, placed = ST.placed, left = ST.left, total = ST.total,
          reason = ST.reason, scores = byName, teams = teams, team_scores = ST.team_scores, monkeys = mons,
          remaining = ST.t_end - CurTime(), placement = MH.LastPlacement, nav = navLoaded(), notice = MH.Notice,
          winners = ST.result and ST.result.winners or nil, win_team = ST.result and ST.result.win_team or nil,
          new_best = ST.result and ST.result.new_best or nil, dispensers = disp, dispensers_placed = MH.DispensersPlaced}
end

-- ---------------------------------------------------------------------------------------------- navmesh generation
-- Maps without a navmesh: the host's menu offers "Generate navmesh". GMod's generator (navmesh.BeginGeneration, the
-- Lua face of nav_generate) walks out from seeds (spawn points + players here), saves maps/<map>.nav in the user's
-- own garrysmod folder and reloads the map (GUESS: GMod's own behaviour, not seen here). Without the Lua function
-- we fall back to the console command, which needs sv_cheats 1; a flag file turns sv_cheats back off after the reload.
local CHEAT_FLAG = "monkeyhunt/navgen_cheats.txt"
function MH.GenerateNav(ply)
  if not MH.IsHost(ply) then reply(ply, "only the host can generate a navmesh") return false end
  if R.in_round(ST) then reply(ply, "end the round first") return false end
  if MH.NavGenerating or (navmesh.IsGenerating and navmesh.IsGenerating()) then return false end
  MH.NavGenerating = true
  MH.NavGenStart = CurTime()   -- [helper/navconfirm] the HUD shows the elapsed time (no progress API)
  tell(R.NAVGEN_CHAT)
  MH.Dirty()
  broadcast(true)
  Spots.startNavGen(CHEAT_FLAG, function()   -- [helper/race] shared: spikegmod/gm/spots_sv.lua
    MH.NavGenerating, MH.NavGenStart = false, nil
    tell("The navmesh generator did not start (no walkable spot found?). Rounds still work without one.")
    MH.Dirty()
  end)
  return true
end

function GM:Initialize()
  BaseClass.Initialize(self)
  Spots.navGenAfterReload(CHEAT_FLAG)   -- after a console nav_generate reload: cheats back off
end

function GM:InitPostEntity()
  BaseClass.InitPostEntity(self)
  if not navLoaded() then log("no navmesh on " .. game.GetMap() .. ": rounds use the traced fallback placement") end
end

-- Shutting down / map change: our monkeys go with the map anyway.
function GM:ShutDown()
  clearHuntMonkeys(false)
  if BaseClass.ShutDown then BaseClass.ShutDown(self) end
end
