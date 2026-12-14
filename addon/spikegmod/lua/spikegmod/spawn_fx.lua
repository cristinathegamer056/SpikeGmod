-- [helper/spawnfx] Spike warps in on every spawn, like at the start of an Ape Escape stage (shared).
-- NOT VANILLA as used: vanilla runs the warp (game mode 12) once, when a stage starts; here it runs on every spawn of
-- a Spike-type player (Spike or Jake): the first spawn, every respawn, and switching to the model while alive. The
-- warp itself is vanilla (core/spawn_fx.lua, research/NOTES.md "Level-entry warp"):
--   * he is lifted 512 PSX (128 u, EXE 0x8007B868) and held there for 30 ticks (1.0 s) in anim 36 (the fall): no
--     input, no gravity, no gadget (movement.lua, input_sv.lua); then the normal fall and landing;
--   * he is not drawn for the first 22 ticks, then stretched thin and tall back to normal (EXE 0x800689F0);
--   * the bolts / rings / spheres / sparks and sounds 8-12 (effects/spikegmod_spawn.lua).
-- The lift stops under a ceiling (CHOICE: GMod spawn points can be under one; vanilla stages always had room).
-- No camera move (vanilla has none in mode 12) and nobody else is frozen. ConVar spike_spawn_fx (server, replicated).
local Core = SpikeGmod.SpawnFxCore or include("spikegmod/core/spawn_fx.lua")
local M = {Core = Core}
M.NW = "SpikeWarpStart"          -- CurTime() when the warp started (0 = none)
M.EFFECT = "spikegmod_spawn"
M.TICK = 1 / 30
M.READY = "spikegmod_spawnfx_ready"   -- client -> server once its game has loaded (InitPostEntity)

local cvOn = CreateConVar and CreateConVar("spike_spawn_fx", "1",
  (FCVAR_ARCHIVE or 128) + (FCVAR_REPLICATED or 8192) + (FCVAR_NOTIFY or 256),
  "1 = a Spike player warps in (Ape Escape's stage-start teleport, NOT VANILLA on every spawn); 0 = off")
function M.On() return cvOn == nil or cvOn:GetBool() end

-- Ticks since the warp started (0-based), or nil.
function M.Tick(ply, now)
  if not IsValid(ply) or not ply.GetNWFloat then return nil end
  local t0 = ply:GetNWFloat(M.NW, 0)
  if not t0 or t0 <= 0 then return nil end
  return math.floor(((now or CurTime()) - t0) / M.TICK + 1e-6)
end

local function alive(ply) return IsValid(ply) and ply:Alive() end
function M.Holding(ply)
  return alive(ply) and Core.holding(M.Tick(ply)) or false
end
-- [s12] With spike_smooth on the stretch blends between ticks (Core.drawSmooth); spike_smooth 0 = the tick value.
function M.DrawState(ply)
  if not alive(ply) then return nil end
  local k = M.Tick(ply)
  local Sm = SpikeGmod and SpikeGmod.Smooth
  if Core.drawSmooth and k and not (Sm and Sm.on and not Sm.on()) then
    local x = (CurTime() - ply:GetNWFloat(M.NW, 0)) / M.TICK + 1e-6      -- the same count M.Tick floors
    return Core.drawSmooth(k, x - math.floor(x))
  end
  return Core.draw(k)
end
function M.Hidden(ply)
  local d = M.DrawState(ply)
  return d ~= nil and d.hidden == true
end

-- movement.lua Move, both realms, while M.Holding: the move is done here (Move returns true: no engine move, so no
-- gravity). s = the vanilla movement state (spike_move 1) or nil: anim 36, no speed, no fall count, a held jump
-- button stays "held" (no jump when the warp ends).
function M.HoldMove(ply, mv, s)
  if s then
    s.anim, s.t = Core.ANIM, 0
    s.vx, s.vz, s.vy = 0, 0, 0
    s.fallCap, s.acc, s.djYaw, s.jumpPending = 0, 0, nil, false
    s.jumpDown = mv:KeyDown(IN_JUMP)
  end
  ply.SpikeMoveWant = nil
  mv:SetVelocity(Vector(0, 0, 0))
  mv:SetForwardSpeed(0); mv:SetSideSpeed(0); mv:SetUpSpeed(0)
  mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(IN_JUMP)))
  return true
end

if SERVER then
  -- Starts the warp for ply (a living Spike-type player). Returns true when it started.
  function M.Start(ply)
    if not M.On() or not alive(ply) or not SpikeGmod.IsSpike(ply) then return false end
    local pos = ply:GetPos()
    local mins, maxs = ply:GetHull()
    local tr = util.TraceHull({start = pos, endpos = pos + Vector(0, 0, Core.LIFT * Core.SCALE), mins = mins,
                               maxs = maxs, mask = MASK_PLAYERSOLID, filter = ply})
    local at = (tr.StartSolid or not tr.HitPos) and pos or tr.HitPos
    ply:SetPos(at)
    ply:SetLocalVelocity(Vector(0, 0, 0))
    if ply.SetGroundEntity then ply:SetGroundEntity(NULL) end
    ply:SetNWFloat(M.NW, CurTime())
    local seed = math.random(0, 65535)
    local ed = EffectData()
    ed:SetOrigin(at)
    ed:SetMagnitude(seed)
    ed:SetEntity(ply)
    util.Effect(M.EFFECT, ed, true, true)
    ply.SpikeWarpLast = {t = CurTime(), pos = at, lift = at.z - pos.z, seed = seed}   -- testplan step "spawnfx"
    hook.Run("SpikeSpawnFx", ply, at, seed)
    return true
  end

  -- A model switch while alive (not a spawn): to a Spike-type character, or Spike <-> Jake, starts the warp.
  function M.ModelCheck(ply)
    if ply.SpikeWarpPending or not ply:Alive() then return end
    local ch = SpikeGmod.CharacterOf(ply) or false
    if ply.SpikeWarpChar == nil then ply.SpikeWarpChar = ch return end   -- already here when the addon loaded
    if ch ~= ply.SpikeWarpChar then
      ply.SpikeWarpChar = ch
      if ch then M.Start(ply) end
    end
  end

  -- The first spawn after joining happens while the player's own game is still on the loading screen: a warp then
  -- plays unseen (user, s10: never saw it when a map loaded). So a human player's warp waits until his client says it
  -- has loaded (M.READY); bots have no loading screen. Other players see him stand at the spawn point until then.
  local function ready(ply) return ply.SpikeWarpReady == true or (ply.IsBot ~= nil and ply:IsBot()) end
  function M.ClientReady(ply)
    if not IsValid(ply) or ply.SpikeWarpReady then return end
    ply.SpikeWarpReady = true
    if ply.SpikeWarpWaiting then
      ply.SpikeWarpWaiting = nil
      if alive(ply) and SpikeGmod.CharacterOf(ply) then M.Start(ply) end
    end
  end
  if util.AddNetworkString then util.AddNetworkString(M.READY) end
  if net and net.Receive then net.Receive(M.READY, function(_, ply) M.ClientReady(ply) end) end

  hook.Add("PlayerSpawn", "spikegmod_spawnfx", function(ply)
    ply.SpikeWarpPending = true
    ply:SetNWFloat(M.NW, 0)
    -- next tick: the model (PlayerSetModel) and the spawn point are set by then (as player.lua's start gadgets)
    timer.Simple(0, function()
      if not IsValid(ply) then return end
      ply.SpikeWarpPending = nil
      local ch = SpikeGmod.CharacterOf(ply) or false
      ply.SpikeWarpChar = ch
      if ch then
        if ready(ply) then M.Start(ply) else ply.SpikeWarpWaiting = true end
      end
    end)
  end)
  hook.Add("PlayerDeath", "spikegmod_spawnfx", function(ply) ply:SetNWFloat(M.NW, 0); ply.SpikeWarpWaiting = nil end)
  hook.Add("Think", "spikegmod_spawnfx_model", function()
    for _, ply in ipairs(player.GetAll()) do M.ModelCheck(ply) end
  end)
  return M
end

-- ============================================================================================ client
hook.Add("InitPostEntity", "spikegmod_spawnfx_ready", function()   -- loaded: the server may warp us in now
  if net and net.Start then net.Start(M.READY); net.SendToServer() end
end)

-- Spike hidden, then stretched (x / z 1 - t/8, height 1 + t/2, about his feet: GUESS, vanilla also shifts the model
-- by 32 t PSX, not ported), per 30 Hz tick as vanilla.
local function unscale(ply)
  if ply.SpikeWarpScaled then
    ply.SpikeWarpScaled = nil
    ply:DisableMatrix("RenderMultiply")
  end
end
M.Unscale = unscale

hook.Add("PrePlayerDraw", "spikegmod_spawnfx", function(ply)
  if not SpikeGmod.IsSpike(ply) then return end
  local d = M.DrawState(ply)
  if d and d.hidden then unscale(ply) return true end
  if d and d.sxz then
    local mx = Matrix()
    mx:Scale(Vector(d.sxz, d.sxz, d.sy))
    ply:EnableMatrix("RenderMultiply", mx)
    ply.SpikeWarpScaled = true
  else
    unscale(ply)
  end
end)
hook.Add("PostPlayerDraw", "spikegmod_spawnfx", function(ply) unscale(ply) end)

return M
