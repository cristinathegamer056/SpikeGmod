-- [helper/victory] The stage-clear victory for gamemodes (shared): SpikeGmod.Victory.Play(players, opts) on the server.
-- Vanilla sequence (core/victory.lua, docs/victory.md): the warp sounds 9 + 10 and a 24-frame screen afterimage at once;
-- 20 ticks later the victory pose (anim 72), the controls held, the stage-clear jingle; at 23 the gold / blue / pink
-- sparkle (effect list 0x119) and a rumble; at 103 the idle and (CHOICE) the controls come back.
-- NOT VANILLA as used: vanilla plays it for the one Spike when a level's last monkey is caught or he wins a Jake race;
-- here a gamemode names the winners (Spike Race: the first finisher; Monkey Hunt: the round's winners).
--   * The winners' start time is networked (NW float SpikeVictoryStart): both realms hold the controls and pick the
--     pose from it (movement.lua, input_sv.lua, player.lua), like the level-entry warp.
--   * One broadcast net message tells every client: the effect at each winner (sounds 2-D for the winner, 3-D for the
--     others), the jingle (music player: pauses the player's song, then resumes it), the afterimage and the rumble on a
--     winner's own screen, and "<name> wins!" for everyone else (CHOICE: vanilla has no text or sprite here).
--   * Not ported: the two scripted camera cuts ("last_monkey_get", "stage_clear"; docs/victory.md has them).
-- Jake players play the same pose (no Jake win anim exists: docs/victory.md). A model without the "victory" sequence
-- (an older build) keeps its normal anims; everything else still plays.
local Core = SpikeGmod.VictoryCore or include("spikegmod/core/victory.lua")
local M = {Core = Core}
M.NW = "SpikeVictoryStart"       -- CurTime() when the player's victory started (0 = none)
M.NET = "spikegmod_victory"
M.EFFECT = "spikegmod_victory"
M.MAX = 64                       -- winners per message (CHOICE: a 64-slot server at most)

local function t0(ply)
  if not IsValid(ply) or not ply.GetNWFloat then return 0 end
  return ply:GetNWFloat(M.NW, 0) or 0
end
function M.Tick(ply, now) return Core.tick(t0(ply), now or CurTime()) end
-- The phase at this moment (core/victory.lua M.at), nil when none / over / dead.
function M.Phase(ply, now)
  if not IsValid(ply) or (ply.Alive and not ply:Alive()) then return nil end
  return Core.at(M.Tick(ply, now))
end
function M.Locked(ply, now) local p = M.Phase(ply, now) return p ~= nil and p.locked == true end
function M.AnimActive(ply, now) local p = M.Phase(ply, now) return p ~= nil and p.anim == true end

-- movement.lua Move (both realms) while M.Locked: no stick, jump, crouch or gadget buttons, no horizontal speed (EXE
-- event 9 zeroes the velocity; the vertical part stays: CHOICE, so a player who wins in the air lands).
local STRIP = 0
for _, b in ipairs({"IN_FORWARD", "IN_BACK", "IN_MOVELEFT", "IN_MOVERIGHT", "IN_JUMP", "IN_DUCK", "IN_ATTACK",
                    "IN_ATTACK2", "IN_RELOAD", "IN_SPEED", "IN_WALK", "IN_USE"}) do
  if _G[b] then STRIP = bit.bor(STRIP, _G[b]) end
end
function M.LockMove(mv)
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(STRIP)))
  local v = mv:GetVelocity()
  mv:SetVelocity(Vector(0, 0, v.z))
end

if SERVER then
  util.AddNetworkString(M.NET)

  -- Starts the victory for one player or a list. opts.names = the names for the "wins!" line (default: the players'
  -- names; a gamemode can pass e.g. {"Blue team"}). Dead or invalid players get no pose (CHOICE) but stay in the
  -- line. Returns the number of players posing.
  function M.Play(plys, opts)
    opts = opts or {}
    if type(plys) ~= "table" or plys.IsPlayer then plys = {plys} end   -- one player (userdata in GMod)
    local now = CurTime()
    local list, names = {}, {}
    for _, ply in ipairs(plys) do
      if IsValid(ply) and ply:IsPlayer() then
        names[#names + 1] = ply:Nick()
        if ply:Alive() and #list < M.MAX then
          local seed = math.random(0, 65535)
          ply:SetNWFloat(M.NW, now)
          list[#list + 1] = {ply = ply, pos = ply:GetPos(), seed = seed}
          ply.SpikeVictoryLast = {t = now, pos = ply:GetPos(), seed = seed}   -- testplan step "victory"
        end
      end
    end
    if #list == 0 and #names == 0 then return 0 end
    net.Start(M.NET)
    net.WriteUInt(#list, 8)
    for _, w in ipairs(list) do
      net.WriteEntity(w.ply)
      net.WriteVector(w.pos)
      net.WriteUInt(w.seed, 16)
    end
    net.WriteString(Core.label(opts.names or names))
    net.Broadcast()
    M.LastStart = now
    hook.Run("SpikeVictory", list)
    return #list
  end

  -- Seconds until every running victory is over (results screens wait this), 0 = none.
  function M.Remaining(now)
    now = now or CurTime()
    local r = 0
    for _, ply in ipairs(player.GetAll()) do r = math.max(r, Core.remaining(t0(ply), now)) end
    return r
  end

  hook.Add("PlayerSpawn", "spikegmod_victory", function(ply) ply:SetNWFloat(M.NW, 0) end)
  hook.Add("PlayerDeath", "spikegmod_victory", function(ply) ply:SetNWFloat(M.NW, 0) end)

  -- Test aid (host / server console): spike_victory [all] plays it on you (or on every player).
  concommand.Add("spike_victory", function(ply, _, args)
    if IsValid(ply) and not (ply:IsListenServerHost() or ply:IsSuperAdmin()) then return end
    if args[1] == "all" or not IsValid(ply) then M.Play(player.GetAll()) else M.Play(ply) end
  end, nil, "Spike: play the stage-clear victory on yourself (all = every player). Host only.")
  return M
end

-- ============================================================================================ client
local cvJingle = CreateClientConVar("spike_victory_jingle", "1", true, false,
  "1 = play the Ape Escape stage-clear jingle when someone wins (pauses your Spike music)")
M.shows = {}           -- {born = CurTime(), label, mine, jingled, rumbled}

function M.Busy(now)
  now = now or CurTime()
  for _, s in ipairs(M.shows) do if now - s.born < Core.LENGTH * Core.TICK then return true end end
  return false
end

net.Receive(M.NET, function()
  local n = net.ReadUInt(8)
  local me = LocalPlayer and LocalPlayer()
  local show = {born = CurTime(), mine = false}
  for _ = 1, n do
    local ply, pos, seed = net.ReadEntity(), net.ReadVector(), net.ReadUInt(16)
    if IsValid(ply) and ply == me then show.mine = true end
    local ed = EffectData()
    ed:SetOrigin(pos)
    ed:SetMagnitude(seed)
    if IsValid(ply) then ed:SetEntity(ply) end
    util.Effect(M.EFFECT, ed)
  end
  show.label = net.ReadString()
  M.shows[#M.shows + 1] = show
  SpikeGmod.VictoryLast = show      -- testplan step "victory" (read only)
end)

local function jingleFile() return file.Exists(Core.JINGLE, "GAME") end

hook.Add("Think", "spikegmod_victory", function()
  local now = CurTime()
  local keep = {}
  for _, s in ipairs(M.shows) do
    local k = Core.tick(s.born, now) or 0
    if not s.jingled and k >= Core.ANIM_AT then
      s.jingled = true
      local Mu = SpikeGmod.Music
      if cvJingle:GetBool() and Mu and Mu.Jingle and jingleFile() then
        s.jingle = Mu.Jingle(Core.JINGLE, Core.JINGLE_SOUND)
      end
    end
    if s.mine and not s.rumbled and k >= Core.SPARKLE_AT then
      s.rumbled = true
      if SpikeGmod.Rumble and SpikeGmod.Rumble.Fire then SpikeGmod.Rumble.Fire(Core.RUMBLE) end
    end
    if k < Core.LENGTH + 30 then keep[#keep + 1] = s end
  end
  M.shows = keep
end)

-- The 24-frame afterimage on a winner's own screen (EXE: the previous frame over the new one at 50 %, tick by tick).
hook.Add("RenderScreenspaceEffects", "spikegmod_victory", function()
  local now = CurTime()
  for _, s in ipairs(M.shows) do
    local p = s.mine and Core.at(Core.tick(s.born, now))
    if p and p.blur then DrawMotionBlur(Core.BLUR_ALPHA, 1, Core.TICK) return end
  end
end)

surface.CreateFont("SpikeVictory", {font = "Arial Black", size = 44, weight = 900, antialias = true})
-- "<name> wins!" for the players watching (CHOICE), while the pose plays.
hook.Add("HUDPaint", "spikegmod_victory", function()
  local now = CurTime()
  for i = #M.shows, 1, -1 do
    local s = M.shows[i]
    local k = Core.tick(s.born, now)
    if s.label ~= "" and not s.mine and k and k < Core.LENGTH then
      local a = math.min(1, k / 6, (Core.LENGTH - k) / 10) * 255
      draw.SimpleTextOutlined(s.label, "SpikeVictory", ScrW() / 2, ScrH() * 0.22, Color(255, 215, 60, a),
        TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 3, Color(0, 0, 0, a))
      return
    end
  end
end)

return M
