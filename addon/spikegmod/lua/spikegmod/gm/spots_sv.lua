-- Shared SERVER glue of the Spike gamemodes (Monkey Hunt, Spike Race [helper/race]): spots on the ground of any map.
-- Moved from gamemodes/monkeyhunt/gamemode/init.lua (helper/monkeyhunt, helper/dispenser, helper/disp100) so both
-- gamemodes use one copy. Maths: spikegmod/gm/place.lua (pure). Every value is a CHOICE / GUESS (docs/MONKEYHUNT.md
-- "Placement", docs/RACE.md "Course").
--   S.navLoaded()                       is a navmesh loaded with areas?
--   S.spawnOrigins()                    spawn points of 25 common games + where living players stand
--   S.groundAt(x, y, z, opt)            ground under a point (stops at water), checked; Vector or nil
--   S.navCandidates(want, opt)          random points of nav areas (bigger areas more often): list, walkable area
--   S.traceCandidates(want, opt)        no navmesh: random hops out of the spawn points: list, area guess, links
--   S.candidates(n, per, opt)           the navmesh, topped up by the hops: list, area, nav
-- opt (all optional): spend(n) = a trace-budget callback (Monkey Hunt's dispenser job yields in it); mins / maxs = the
-- hull that must fit (default: the monkey NextBot's bounds). traceCandidates' links[i] = the index of the point the
-- hop to point i started from (0 = a spawn origin, its index in origins: rootOf[i]): Spike Race walks these hops as
-- the reachable graph of a map without a navmesh.
local P
if include then P = include("spikegmod/gm/place.lua") else P = require("spikegmod.gm.place") end
local S = {}
S.Place = P

S.MONKEY_MINS, S.MONKEY_MAXS = Vector(-10, -10, 0), Vector(10, 10, 40)   -- the monkey NextBot's bounds (GUESS there)

local function nospend() end

function S.navLoaded()
  if not (navmesh and navmesh.IsLoaded and navmesh.IsLoaded()) then return false end
  if navmesh.GetNavAreaCount then return navmesh.GetNavAreaCount() > 0 end
  return true
end

-- Is a body standing at p sane? (not in a wall, not in water)
function S.probe(p, opt)
  opt = opt or {}
  local spend = opt.spend or nospend   -- (no leading ";": GMod's LuaJIT is Lua 5.1)
  spend(2)
  local liquid = bit.band(util.PointContents(p + Vector(0, 0, 8)), bit.bor(CONTENTS_WATER, CONTENTS_SLIME)) ~= 0
  local hull = util.TraceHull({start = p + Vector(0, 0, 4), endpos = p + Vector(0, 0, 6),
                               mins = opt.mins or S.MONKEY_MINS, maxs = opt.maxs or S.MONKEY_MAXS,
                               mask = MASK_NPCSOLID})
  return not liquid and not hull.StartSolid and not hull.Hit, liquid
end

-- Ground under a point: trace down through air, stopping at solids AND water.
function S.groundAt(x, y, z, opt)
  local spend = (opt and opt.spend) or nospend
  spend(1)
  local tr = util.TraceLine({start = Vector(x, y, z + 32), endpos = Vector(x, y, z - 1024),
                             mask = bit.bor(MASK_NPCSOLID_BRUSHONLY, MASK_WATER)})
  local water = tr.Hit and bit.band(tr.Contents or 0, MASK_WATER) ~= 0
  local g = {hit = tr.Hit, sky = tr.HitSky, startsolid = tr.StartSolid, water = water,
             normal_z = tr.HitNormal and tr.HitNormal.z or 0}
  if not P.ground_ok(g) then return nil end
  local pos = tr.HitPos
  local clear, liquid = S.probe(pos, opt)
  g.hull_clear, g.liquid = clear, liquid
  if not P.ground_ok(g) then return nil end
  return pos
end

-- Nav areas that can hold a body (not underwater, wide enough, not blocked), with their size as weight.
function S.navAreas()
  local areas, weights, total = {}, {}, 0
  for _, a in ipairs(navmesh.GetAllNavAreas()) do
    if IsValid(a) and P.nav_area_ok({sx = a:GetSizeX(), sy = a:GetSizeY(), underwater = a:IsUnderwater(),
                                     blocked = a.IsBlocked and a:IsBlocked() or false}) then
      local w = a:GetSizeX() * a:GetSizeY()
      areas[#areas + 1], weights[#weights + 1], total = a, w, total + w
    end
  end
  return areas, weights, total
end

-- Candidates from the navmesh: random points of random areas, bigger areas more often. Returns list, walkable area,
-- and the nav area of each point.
function S.navCandidates(want, opt)
  local areas, weights, total = S.navAreas()
  local out, from = {}, {}
  if #areas == 0 then return out, 0, from end
  local tries = want * 4
  for _ = 1, tries do
    if #out >= want then break end
    local a = areas[P.weighted_index(weights, total, math.random() * total)]
    local p = a:GetRandomPoint()
    local g = p and S.groundAt(p.x, p.y, p.z, opt)
    if g then out[#out + 1] = g; from[#out] = a end
  end
  return out, total, from
end

local SPAWN_CLASSES = {"info_player_start", "info_player_deathmatch", "info_player_combine", "info_player_rebel",
  "info_player_counterterrorist", "info_player_terrorist", "info_player_axis", "info_player_allies",
  "gmod_player_start", "info_player_teamspawn", "ins_spawnpoint", "aoc_spawnpoint", "dys_spawn_point",
  "info_player_pirate", "info_player_viking", "info_player_knight", "diprip_start_team_blue",
  "diprip_start_team_red", "info_player_red", "info_player_blue", "info_player_coop", "info_player_human",
  "info_player_zombie", "info_player_zombiemaster", "info_survivor_position"}
S.SPAWN_CLASSES = SPAWN_CLASSES
function S.spawnOrigins(noPlayers)
  local out = {}
  for _, cls in ipairs(SPAWN_CLASSES) do
    for _, e in ipairs(ents.FindByClass(cls)) do out[#out + 1] = e:GetPos() end
  end
  if not noPlayers then
    for _, ply in ipairs(player.GetAll()) do if ply:Alive() then out[#out + 1] = ply:GetPos() end end
  end
  return out
end

-- Fallback without a navmesh: random hops from the spawn points (and from earlier hops), each stopping before the
-- wall it meets, then dropped to the ground. Rooms with doors are left through later hops. Returns list, area guess,
-- links (links[i] = index into the list the hop started from, or -k for origin k) and the origins.
function S.traceCandidates(want, opt, origins)
  opt = opt or {}
  local spend = opt.spend or nospend
  origins = origins or S.spawnOrigins()
  local out, links = {}, {}
  if #origins == 0 then return out, 0, links, origins end
  local frontier, fidx = {}, {}
  for i, o in ipairs(origins) do frontier[i] = o; fidx[i] = -i end
  local budget = opt.budget or math.max(400, want * 40)    -- CHOICE: trace budget (cheap, once per round)
  for _ = 1, P.HOPS do
    local nextF, nextI = {}, {}
    for _ = 1, math.ceil(budget / P.HOPS) do
      if #out >= want then break end
      local k = math.random(#frontier)
      local o = frontier[k]
      local t, dir = P.hop_target({x = o.x, y = o.y, z = o.z}, math.random)
      local from = Vector(o.x, o.y, o.z + 24)
      spend(1)
      local tr = util.TraceHull({start = from, endpos = Vector(t.x, t.y, o.z + 24), mins = opt.mins or S.MONKEY_MINS,
                                 maxs = opt.maxs or S.MONKEY_MAXS, mask = MASK_NPCSOLID})
      if not tr.StartSolid then
        local s = P.hop_stop({x = o.x, y = o.y, z = o.z}, t, dir, tr.Fraction)
        local g = s and S.groundAt(s.x, s.y, o.z + 24, opt)
        if g then
          out[#out + 1] = g
          links[#out] = fidx[k]
          nextF[#nextF + 1] = g
          nextI[#nextI + 1] = #out
        end
      end
    end
    for i, g in ipairs(nextF) do frontier[#frontier + 1] = g; fidx[#fidx + 1] = nextI[i] end
  end
  return out, P.bbox_area(out), links, origins
end

-- Candidate spots for n things (monkeys, dispensers): the navmesh, topped up by the trace walk. Returns list, area, nav.
function S.candidates(n, per, opt)
  local want = n * per
  local nav = S.navLoaded()
  local cands, area
  if nav then cands, area = S.navCandidates(want, opt) end
  if not cands or #cands < n then
    local more, a2 = S.traceCandidates(want, opt)
    cands = cands or {}
    for _, c in ipairs(more) do cands[#cands + 1] = c end
    area = math.max(area or 0, a2)
  end
  return cands, area, nav
end

-- [helper/navconfirm] GMod's navmesh generator (navmesh.BeginGeneration, the Lua face of nav_generate) seeded at the
-- spawn points and players. It saves maps/<map>.nav in the user's own garrysmod folder and reloads the map (GUESS:
-- GMod's own behaviour). Without the Lua function the console command is used, which needs sv_cheats 1; flagFile (a
-- DATA path) turns sv_cheats back off after the reload (S.navGenAfterReload at GM:Initialize). onFail() when the
-- generator did not start. Moved from Monkey Hunt's init.lua ([helper/race]: Spike Race uses it too).
function S.startNavGen(flagFile, onFail)
  timer.Simple(1, function()
    local seeds = S.spawnOrigins()
    if navmesh.ClearWalkableSeeds then navmesh.ClearWalkableSeeds() end
    if navmesh.AddWalkableSeed then for _, p in ipairs(seeds) do navmesh.AddWalkableSeed(p, Vector(0, 0, 1)) end end
    if navmesh.BeginGeneration then
      navmesh.BeginGeneration()
      timer.Simple(2, function()
        if navmesh.IsGenerating and not navmesh.IsGenerating() and not S.navLoaded() then
          if onFail then onFail() end
        end
      end)
    else
      file.CreateDir(string.GetPathFromFilename and string.GetPathFromFilename(flagFile) or "spikegmod")
      file.Write(flagFile, "1")
      game.ConsoleCommand("sv_cheats 1\n")
      timer.Simple(0.5, function() game.ConsoleCommand("nav_generate\n") end)
    end
  end)
end
function S.navGenAfterReload(flagFile)
  if file.Exists(flagFile, "DATA") then
    file.Delete(flagFile)
    timer.Simple(1, function() game.ConsoleCommand("sv_cheats 0\n") end)
  end
end

-- Live GMod (2026-12-10, MEASURED): include() of this file returned nil in game while place.lua / countdown.lua
-- returned their tables, which broke both gamemodes' init.lua at load. Also publish it as a global; callers fall back.
SpikeGmod = SpikeGmod or {}
SpikeGmod.GMSpots = S
return S
