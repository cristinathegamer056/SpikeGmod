-- [helper/victory] The stage-clear victory for gamemodes (shared): SpikeGmod.Victory.Play(players, opts) on the server.
-- Vanilla sequence (core/victory.lua, docs/victory.md): the warp sounds 9 + 10 and a 24-frame screen afterimage at once;
-- 20 ticks later the victory pose (anim 72), the controls held, the stage-clear jingle; at 23 the gold / blue / pink
-- sparkle (effect list 0x119) and a rumble; at 103 the idle, then (helper/victory-warp, vanilla) the exit: a jump, a
-- double jump and the warp-out (mode 13): frozen in the air, stretched, hidden, rings / sparks / sounds 12 + 10.
-- After it (USER CHOICE, 2026-12-13) the winner stays hidden, frozen, not solid and not hittable until the gamemode
-- brings him back (a respawn: the next round's spawn warp-in), he dies or leaves. spike_victory keeps him gone until
-- he presses triangle, circle, square or cross (keys 1-4), then brings him back with the spawn warp-in (user, s12).
-- NOT VANILLA as used: vanilla plays it for the one Spike when a level's last monkey is caught or he wins a Jake race;
-- here a gamemode names the winners (Spike Race: the first finisher; Monkey Hunt: the round's winners).
--   * The winners' start time is networked (NW float SpikeVictoryStart): both realms hold the controls and pick the
--     pose from it (movement.lua, input_sv.lua, player.lua), like the level-entry warp.
--   * One broadcast net message tells every client: the effect at each winner (sounds 2-D for the winner, 3-D for the
--     others), the jingle (music player: pauses the player's song, then resumes it; a winner's own song stops at
--     his victory and starts again from the top when he is back, user s12), the afterimage and the rumble on a
--     winner's own screen, and "<name> wins!" for everyone else (CHOICE: vanilla has no text or sprite here).
--   * [helper/victorycam] The two scripted cameras ("last_monkey_get", then "stage_clear" at the pose) run on the
--     winner's own view only (camera.lua VictoryTick, core/capture.lua's camera-script interpreter); spike_capture_cam
--     0 turns them off with the capture camera.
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
M.Start0 = t0                    -- [helper/victorycam] camera.lua VictoryTick
M.NW_TEST = "SpikeVictoryTest"   -- [s12] NW bool: a spike_victory test, waiting for a face button to come back
function M.Tick(ply, now) return Core.tick(t0(ply), now or CurTime()) end
-- [s12] True once a spike_victory test's warp-out is over (USER CHOICE: he stays gone until a face button).
function M.WaitingBack(ply, now)
  if not (IsValid(ply) and ply.GetNWBool and ply:GetNWBool(M.NW_TEST, false)) or t0(ply) <= 0 then return false end
  local k = M.Tick(ply, now)
  return k ~= nil and k >= Core.LENGTH
end
-- The phase at this moment (core/victory.lua M.at), nil when none / dead.
function M.Phase(ply, now)
  if not IsValid(ply) or (ply.Alive and not ply:Alive()) then return nil end
  return Core.at(M.Tick(ply, now))
end
local function flag(name) return function(ply, now) local p = M.Phase(ply, now) return p ~= nil and p[name] == true end end
M.Locked = flag("locked")        -- no input (from the pose on; never given back: the gamemode respawns him)
M.AnimActive = flag("anim")      -- the victory pose (anim 72)
M.Holding = flag("hold")         -- the position is the exit path (from the idle at 103)
M.Hidden = flag("hidden")        -- not drawn, not solid, not hittable (from HIDE_AT)
M.Gone = flag("gone")            -- the warp-out is over (from LENGTH)
-- The sequence from the idle on (idle, jump_start, jump, double_jump_start, double_jump), else nil.
function M.Seq(ply, now) local p = M.Phase(ply, now) return p and p.seq or nil end
-- From the warp on (mode 13): the gadget is not drawn (vanilla draws Spike alone, EXE 0x800689F0).
function M.Warping(ply, now) local p = M.Phase(ply, now) return p ~= nil and p.warp ~= nil end
-- [s12] The exit stretch blends between ticks when spike_smooth is on (core/spawn_fx.lua exitDrawSmooth; user: the
-- 30 Hz steps looked jerky). spike_smooth 0 = the tick value, as vanilla.
function M.DrawState(ply, now)
  local p = M.Phase(ply, now)
  local d = p and p.draw or nil
  if not (d and d.sxz) then return d end
  local Sm, S = SpikeGmod and SpikeGmod.Smooth, SpikeGmod and SpikeGmod.SpawnFxCore
  if not (S and S.exitDrawSmooth) or (Sm and Sm.on and not Sm.on()) then return d end
  local x = ((now or CurTime()) - t0(ply)) / Core.TICK + 1e-6      -- the same count Core.tick floors
  return S.exitDrawSmooth(p.warp, x - math.floor(x)) or d
end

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

-- The highest the exit may lift him from base (GMod units): the vanilla rise, or less under a ceiling (CHOICE).
local function maxRise(ply, base)
  local want = Core.EXIT_RISE * Core.SCALE
  if not (util and util.TraceHull and ply.GetHull) then return want end
  local mins, maxs = ply:GetHull()
  local tr = util.TraceHull({start = base, endpos = Vector(base.x, base.y, base.z + want), mins = mins, maxs = maxs,
                             mask = MASK_PLAYERSOLID, filter = ply})
  if tr.StartSolid or not tr.HitPos then return 0 end
  return math.max(0, tr.HitPos.z - base.z)
end

-- movement.lua Move (both realms) while M.Holding: the move is done here (Move returns true: no engine move). The
-- start point is where he stands at the idle (each realm takes it on its first held move; they agree: no input and
-- no horizontal speed for 83 ticks). s = the vanilla movement state (spike_move 1) or nil.
function M.HoldMove(ply, mv, s)
  local start = t0(ply)
  if ply.SpikeVictoryBaseT0 ~= start then
    ply.SpikeVictoryBaseT0 = start
    ply.SpikeVictoryBase = mv:GetOrigin()
    ply.SpikeVictoryMax = maxRise(ply, ply.SpikeVictoryBase)
  end
  local kf = (CurTime() - start) / Core.TICK
  local up = math.min(Core.riseAt(kf) * Core.SCALE, ply.SpikeVictoryMax or 0)
  local b = ply.SpikeVictoryBase
  mv:SetOrigin(Vector(b.x, b.y, b.z + up))
  mv:SetVelocity(Vector(0, 0, 0))
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(STRIP)))
  if s then
    s.vx, s.vz, s.vy = 0, 0, 0
    s.fallCap, s.acc, s.djYaw, s.jumpPending = 0, 0, nil, false
    s.jumpDown = true                     -- a held jump does not fire when he comes back
  end
  ply.SpikeMoveWant = nil
  return true
end

if SERVER then
  util.AddNetworkString(M.NET)
  M.active = {}                  -- players with a victory running or gone (server)

  -- Hidden: not drawn (everyone), no shadow, no weapon model, not solid and no traces (COLLISION_GROUP_IN_VEHICLE),
  -- no damage (EntityTakeDamage below). CHOICE: vanilla has nobody else in the level.
  local function ghost(ply)
    if ply.SpikeVictoryGhost then return end
    ply.SpikeVictoryGhost = {group = ply.GetCollisionGroup and ply:GetCollisionGroup() or nil}
    if ply.SetCollisionGroup and COLLISION_GROUP_IN_VEHICLE then ply:SetCollisionGroup(COLLISION_GROUP_IN_VEHICLE) end
    if ply.SetNoDraw then ply:SetNoDraw(true) end
    if ply.DrawShadow then ply:DrawShadow(false) end
    if ply.DrawWorldModel then ply:DrawWorldModel(false) end
    hook.Run("SpikeVictoryGone", ply)
  end
  local function unghost(ply)
    local g = ply.SpikeVictoryGhost
    if not g then return end
    ply.SpikeVictoryGhost = nil
    if ply.SetCollisionGroup then ply:SetCollisionGroup(g.group or COLLISION_GROUP_PLAYER) end
    if ply.SetNoDraw then ply:SetNoDraw(false) end
    if ply.DrawShadow then ply:DrawShadow(true) end
    if ply.DrawWorldModel then ply:DrawWorldModel(true) end
  end
  M.Ghost, M.Unghost = ghost, unghost

  -- Ends a player's victory (running or gone): visible, solid and free again where he is. Gamemodes call it through
  -- a respawn (PlayerSpawn below); M.Clear is for code that wants him back in place.
  function M.Clear(ply)
    if not IsValid(ply) then return end
    unghost(ply)
    if ply.SetNWFloat then ply:SetNWFloat(M.NW, 0) end
    M.active[ply] = nil
    ply.SpikeVictoryTest, ply.SpikeVictoryBaseT0 = nil, nil
    if ply.SetNWBool then ply:SetNWBool(M.NW_TEST, false) end
  end

  -- The players with a victory now (running or gone).
  function M.Players()
    local out = {}
    for ply in pairs(M.active) do if IsValid(ply) and t0(ply) > 0 then out[#out + 1] = ply end end
    return out
  end

  -- Starts the victory for one player or a list. opts.names = the names for the "wins!" line (default: the players'
  -- names; a gamemode can pass e.g. {"Blue team"}). Dead or invalid players get no pose (CHOICE) but stay in the
  -- line. Returns the number of players posing.
  -- [s12] Seconds left of ply's capture (spikegmod/capture.lua: the 38-tick freeze), 0 = none.
  local function captureLeft(ply, now)
    local CA = SpikeGmod.Capture
    if not (CA and CA.Locked and CA.Core and CA.Locked(ply, now)) then return 0 end
    return math.max(0, CA.Start0(ply) + CA.Core.TICKS * CA.Core.TICK - now)
  end
  function M.Play(plys, opts)
    opts = opts or {}
    if type(plys) ~= "table" or plys.IsPlayer then plys = {plys} end   -- one player (userdata in GMod)
    local now = CurTime()
    -- [s12] the stage clear comes after the capture (vanilla: mode 8 runs out first; user: the jingle played during
    -- the last monkey's capture in Monkey Hunt). Deferred as a whole; Remaining counts the wait.
    local wait, n = 0, 0
    for _, ply in ipairs(plys) do
      if IsValid(ply) and ply:IsPlayer() then
        wait = math.max(wait, captureLeft(ply, now))
        if ply:Alive() then n = n + 1 end
      end
    end
    -- [helper/victorycam] MEASURED (two real last catches): 0x8004BBF0 runs on capture tick 37 (C = 0) and
    -- last_monkey_get's first step on 38, the pose on 58; the port's tick 0 is lined up on the camera and the pose
    -- (core/capture.lua victoryTick: v = V - 1), so it starts on capture tick 38 = the first unfrozen tick (was 39).
    if wait > 0 and timer and timer.Simple then
      -- [s12] the catchers stay frozen from the capture's end to the pose (capture.lua Frozen; vanilla mode 8)
      local CA = SpikeGmod.Capture
      for _, ply in ipairs(plys) do
        if CA and CA.NW_HOLD and IsValid(ply) and ply.SetNWBool and captureLeft(ply, now) > 0 then
          ply:SetNWBool(CA.NW_HOLD, true)
        end
      end
      M.pendingUntil = math.max(M.pendingUntil or 0, now + wait)
      timer.Simple(wait, function() M.Play(plys, opts) end)
      return math.min(n, M.MAX)
    end
    local list, names = {}, {}
    for _, ply in ipairs(plys) do
      if IsValid(ply) and ply:IsPlayer() then
        names[#names + 1] = ply:Nick()
        if ply:Alive() and #list < M.MAX then
          M.Clear(ply)                     -- a second win while gone: back first, then the new one
          local seed = math.random(0, 65535)
          ply:SetNWFloat(M.NW, now)
          M.active[ply] = true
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

  -- Seconds until every running victory's warp-out is over (results screens wait this), 0 = none.
  function M.Remaining(now)
    now = now or CurTime()
    local r = 0
    for _, ply in ipairs(player.GetAll()) do r = math.max(r, Core.remaining(t0(ply), now)) end
    if M.pendingUntil and now < M.pendingUntil then             -- [s12] a victory waiting for a capture
      r = math.max(r, M.pendingUntil - now + Core.LENGTH * Core.TICK)
    end
    return r
  end

  -- spike_victory: back on the ground where he stood, with the spawn warp-in (or just there when it is off).
  function M.TestReturn(ply)
    local base = ply.SpikeVictoryBase
    M.Clear(ply)
    if base and ply.SetPos then ply:SetPos(base) end
    local SF = SpikeGmod.SpawnFx
    if SF and SF.Start then SF.Start(ply) end
  end

  -- Per server tick: hide the winners at HIDE_AT; forget the dead and the gone-away.
  function M.ServerTick(now)
    now = now or CurTime()
    for ply in pairs(M.active) do
      if not IsValid(ply) or t0(ply) <= 0 then
        M.active[ply] = nil
      elseif ply.Alive and not ply:Alive() then
        M.Clear(ply)
      else
        local k = M.Tick(ply, now)
        if k and k >= Core.HIDE_AT then ghost(ply) end
      end
    end
  end
  hook.Add("Think", "spikegmod_victory", function() M.ServerTick(CurTime()) end)

  hook.Add("PlayerSpawn", "spikegmod_victory", function(ply) M.Clear(ply) end)
  hook.Add("PlayerDeath", "spikegmod_victory", function(ply) M.Clear(ply) end)
  hook.Add("PlayerDisconnected", "spikegmod_victory", function(ply) M.active[ply] = nil end)
  -- Hidden winners take no damage (monkey shots, pvp, falls, anything else).
  hook.Add("EntityTakeDamage", "spikegmod_victory", function(ent)
    if IsValid(ent) and ent.IsPlayer and ent:IsPlayer() and (ent.SpikeVictoryGhost or M.Hidden(ent)) then return true end
  end)

  -- Test aid (host / server console): spike_victory [all] plays it on you (or on every player); the warp-out then
  -- keeps you gone until a face button (spike_victory_back, sent by input.lua), then the spawn warp-in (user, s12;
  -- gamemodes keep the winners hidden until their respawn).
  concommand.Add("spike_victory", function(ply, _, args)
    if IsValid(ply) and not (ply:IsListenServerHost() or ply:IsSuperAdmin()) then return end
    local who = (args[1] == "all" or not IsValid(ply)) and player.GetAll() or {ply}
    M.Play(who)
    for _, p in ipairs(who) do
      if M.active[p] then p.SpikeVictoryTest = true; p:SetNWBool(M.NW_TEST, true) end
    end
  end, nil, "Spike: play the stage-clear victory on yourself (all = every player); a face button brings you back. Host only.")
  -- [s12] Sent by the client's face-button press (input.lua): only a test winner whose warp-out is over comes back.
  concommand.Add("spike_victory_back", function(ply)
    if IsValid(ply) and ply.SpikeVictoryTest and M.WaitingBack(ply) then M.TestReturn(ply) end
  end, nil, "Spike: after spike_victory, come back (the face buttons send this).")
  return M
end

-- ============================================================================================ client
local cvJingle = CreateClientConVar("spike_victory_jingle", "1", true, false,
  "1 = play the Ape Escape stage-clear jingle when someone wins (pauses your Spike music)")
M.shows = {}           -- {born = CurTime(), label, mine, jingled, rumbled}

-- [s12] Also busy while any player's capture runs and CAPTURE_GRACE s after it (the victory waits for the capture,
-- Play above; the grace covers its message's way to the client). User: Monkey Hunt's results popped up at the last
-- catch, before the victory.
M.CAPTURE_GRACE = 0.5   -- CHOICE
function M.Busy(now)
  now = now or CurTime()
  for _, s in ipairs(M.shows or {}) do if now - s.born < Core.LENGTH * Core.TICK then return true end end
  local CA = SpikeGmod and SpikeGmod.Capture
  if CA and CA.Start0 and CA.Core and player and player.GetAll then
    local len = CA.Core.TICKS * CA.Core.TICK
    for _, p in ipairs(player.GetAll()) do
      local s = CA.Start0(p)
      if s and s > 0 and now >= s and now < s + len + M.CAPTURE_GRACE then return true end
    end
  end
  return false
end

net.Receive(M.NET, function()
  local n = net.ReadUInt(8)
  local me = LocalPlayer and LocalPlayer()
  local show = {born = CurTime(), mine = false, winners = {}}
  for _ = 1, n do
    local ply, pos, seed = net.ReadEntity(), net.ReadVector(), net.ReadUInt(16)
    if IsValid(ply) and ply == me then show.mine = true end
    show.winners[#show.winners + 1] = {ply = ply, seed = seed}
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

-- The exit warp effect at a winner when his own (networked) clock reaches WARP_AT: every client from the same start
-- time and the same seed (the server's, stepped once by the vanilla LCG so it differs from the sparkle's).
M.WARP_EFFECT = "spikegmod_warpout"
function M.WarpCheck(w, now)
  if w.warped or not IsValid(w.ply) then return end
  local k = M.Tick(w.ply, now)
  if not k or k < Core.WARP_AT then return end
  w.warped = true
  if k >= Core.LENGTH or (w.ply.Alive and not w.ply:Alive()) then return end   -- joined late / dead: no effect
  local ed = EffectData()
  ed:SetOrigin(w.ply:GetPos())
  ed:SetMagnitude((w.seed * 5 + 1) % 65536)
  ed:SetEntity(w.ply)
  util.Effect(M.WARP_EFFECT, ed)
end

-- The exit stretch (x / z 1 - t/8, height 1 + t/2, about his feet: GUESS, as the spawn warp) and the hiding.
local function unscale(ply)
  if ply.SpikeVictoryScaled then
    ply.SpikeVictoryScaled = nil
    ply:DisableMatrix("RenderMultiply")
  end
end
hook.Add("PrePlayerDraw", "spikegmod_victory", function(ply)
  local d = M.DrawState(ply)
  if not d then unscale(ply) return end
  if d.hidden then unscale(ply) return true end
  local mx = Matrix()
  mx:Scale(Vector(d.sxz, d.sxz, d.sy))
  ply:EnableMatrix("RenderMultiply", mx)
  ply.SpikeVictoryScaled = true
end)
hook.Add("PostPlayerDraw", "spikegmod_victory", function(ply) unscale(ply) end)

local function jingleFile() return file.Exists(Core.JINGLE, "GAME") end

-- [s12] user: your own victory stops your music (the jingle still plays); it starts again from the top once Spike is
-- back (his victory cleared: respawn, spike_victory's return; dead = wait for the respawn). Sandbox and gamemodes.
function M.MusicHold(lp)
  local Mu = SpikeGmod.Music
  if not (Mu and Mu.Hold and IsValid(lp)) then return end
  local alive = not lp.Alive or lp:Alive()
  if t0(lp) > 0 and alive then Mu.Hold()
  elseif Mu.held and alive then Mu.Release() end
end

hook.Add("Think", "spikegmod_victory", function()
  local now = CurTime()
  M.MusicHold(LocalPlayer and LocalPlayer())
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
    for _, w in ipairs(s.winners or {}) do M.WarpCheck(w, now) end
    if k < Core.LENGTH + 30 then keep[#keep + 1] = s end
  end
  M.shows = keep
end)

-- The 24-frame afterimage on a winner's own screen (EXE: the previous frame over the new one at 50 %, tick by tick).
-- [s12] With spike_smooth on a frame goes in every frame at the same fade (Core.blurAddAlpha): the old 1/30 s
-- snapshots were drawn opaque, so the whole view stepped at 30 Hz under the blur. spike_smooth 0 = the tick snapshots.
hook.Add("RenderScreenspaceEffects", "spikegmod_victory", function()
  local now = CurTime()
  for _, s in ipairs(M.shows) do
    local p = s.mine and Core.at(Core.tick(s.born, now))
    if p and p.blur then
      local Sm = SpikeGmod.Smooth
      if Core.blurAddAlpha and not (Sm and Sm.on and not Sm.on()) then
        DrawMotionBlur(Core.blurAddAlpha(FrameTime()), 1, 0)
      else
        DrawMotionBlur(Core.BLUR_ALPHA, 1, Core.TICK)
      end
      return
    end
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
