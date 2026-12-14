-- Spike vs monkey bodies in Garry's Mod (helper/monkeyhead; rules and EXE evidence in core/monkey_push.lua).
-- User: "you can stand on top of monkeys' heads; vanilla doesn't". Vanilla bodies are not floor: a monkey pushes Spike
-- out sideways (never the other way) while their flat cylinders overlap.
--  * The NextBot is COLLISION_GROUP_DEBRIS_TRIGGER (entities/spike_monkey.lua): player movement (PLAYER_MOVEMENT traces) goes
--    through it, so nobody can land or stand on it; ordinary traces (gadgets, bullets, the RC car, the monkey's own
--    world traces) use COLLISION_GROUP_NONE and still hit it.
--  * Here, after each player move (shared, predicted): the vanilla push-out, horizontal only, monkey unmoved.
--    For every player in the walk move type (CHOICE: also non-Spike characters, all with Spike's body size).
local P = SpikeGmod.MonkeyPush
local MP = {}

local cvPush = CreateConVar("spike_monkey_push", "1", {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY},
  "1 = monkeys push players out sideways as in Ape Escape (nobody stands on a monkey). 0 = no push "
  .. "(players still pass through monkeys).")

local cache, cacheTick = {}, -1
function MP.Bodies()
  local t = engine.TickCount()
  if t ~= cacheTick then
    cacheTick, cache = t, {}
    -- [helper/monkeyhit] every monkey class: the variants (gunner, brawler, pistol, thrower, bomber, snow, suit) derive
    -- from spike_monkey and are DEBRIS_TRIGGER too, but FindByClass("spike_monkey") missed them, so players walked
    -- straight through them (user 2026-12-14: "monkeys should block Spike")
    for _, e in ipairs(ents.FindByClass("spike_monkey*")) do
      if IsValid(e) and e.SpikeMonkey == true and not (e.GetCaught and e:GetCaught()) then cache[#cache + 1] = e:GetPos() end
    end
  end
  return cache
end

function MP.Apply(ply, mv)
  if not cvPush:GetBool() or not ply:Alive() or ply:GetMoveType() ~= MOVETYPE_WALK then return false end
  local bodies = MP.Bodies()
  if #bodies == 0 then return false end
  local o = mv:GetOrigin()
  local x, y, moved = P.push_all(o, bodies)
  if not moved then return false end
  -- vanilla moves Spike without a wall test (his own wall collision runs next tick); GMod would leave him stuck in
  -- the wall, so the push stops at walls and props (CHOICE)
  -- [helper/monkeyhit] the movement hull (standing / ducked), as the engine's own move uses (CHOICE: was OBBMins)
  local mins, maxs
  if ply.Crouching and ply:Crouching() and ply.GetHullDuck then mins, maxs = ply:GetHullDuck()
  elseif ply.GetHull then mins, maxs = ply:GetHull() end
  if not mins then mins, maxs = ply:OBBMins(), ply:OBBMaxs() end
  local tr = util.TraceHull({start = o, endpos = Vector(x, y, o.z), mins = mins, maxs = maxs,
                             mask = MASK_PLAYERSOLID, filter = ply, collisiongroup = COLLISION_GROUP_PLAYER_MOVEMENT})
  if tr.StartSolid then return false end
  mv:SetOrigin(tr.HitPos)
  return true
end

hook.Add("FinishMove", "spikegmod_monkey_push", function(ply, mv) MP.Apply(ply, mv) end)

return MP
