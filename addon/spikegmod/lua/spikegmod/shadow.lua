-- Vanilla blob shadow for Spike players, dead Spikes (spike_corpse) and Pipo Monkeys (core/shadow.lua, docs/shadow.md).
-- GMod's render-to-texture shadow is built from the entity's own angles (a player's eye yaw), not the draw-time body
-- yaw Spike is drawn with (camera.lua PrePlayerDraw), and the held gadgets (client-side copies) cast none: it did not
-- match him when turning. Vanilla has a round blob on the ground instead: that one is drawn here, GMod's is turned
-- off for these entities. Other player models keep GMod's shadow.
local Core = (SpikeGmod and SpikeGmod.ShadowCore) or include("spikegmod/core/shadow.lua")
local M = {Core = Core}

M.MATERIAL = "spikegmod/shadow/blob"   -- builder/shadowtex.py (from the player's disc)
M.CVAR = "spike_vanilla_shadow"
-- Ape Escape level maps (ae_*, the dev level notes (private; players: README.md "Levels")): the level is static props, and Source projects no dynamic (RTT)
-- shadow onto static props (MEASURED in game 2026-12-11, levels Task 7: no shadow of Spike on Fossil Field, also with
-- the props' disableshadows 0). There the blob is used unless this is 0. Vanilla Ape Escape draws the blob anyway.
M.LEVEL_CVAR = "spike_level_shadow"
-- OUR level maps only (the names builder/levels/export.py NAMES writes; builder/tests/test_levels_build.py keeps the
-- lists equal): a third-party map that happens to start with ae_ keeps Garry's Mod's normal shadow behaviour.
M.LEVEL_MAPS = {ae_fossil_field = true, ae_time_station = true, ae_stadium_attack = true}

if CreateConVar then
  CreateConVar(M.CVAR, "0", bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY),
    "Spike / monkey shadow: 1 = Ape Escape's blob shadow, 0 = Garry's Mod's own shadow (default; see spike_shadow_proxy).")
  CreateConVar(M.LEVEL_CVAR, "1", bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY),
    "On the Ape Escape level maps (ae_*): 1 = Ape Escape's blob shadow (default: Garry's Mod draws no shadow on these "
    .. "maps' props), 0 = follow spike_vanilla_shadow.")
end

local onLevel
function M.OnLevel()
  if onLevel == nil then
    onLevel = game ~= nil and game.GetMap ~= nil and M.LEVEL_MAPS[game.GetMap() or ""] == true
  end
  return onLevel
end

-- On when the ConVar says so AND the texture was built (no texture: GMod's shadow stays).
local hasTex
function M.On()
  if hasTex == nil then hasTex = file.Exists("materials/" .. M.MATERIAL .. ".vtf", "GAME") end
  if not hasTex then return false end
  local cv = GetConVar and GetConVar(M.CVAR)
  if cv == nil or cv:GetBool() then return true end
  if not M.OnLevel() then return false end
  local lv = GetConVar(M.LEVEL_CVAR)
  return lv == nil or lv:GetBool()
end

local function isSpike(ply) return SpikeGmod and SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply) or false end

-- Entities that get the vanilla shadow (and lose GMod's): Spike players, dead Spikes, monkeys.
function M.HalfPsx(ent)
  if not IsValid(ent) then return nil end
  if ent.SpikeMonkey then return Core.MONKEY_HALF end
  if ent.SpikeCorpse then return Core.SPIKE_HALF end
  if ent.IsPlayer and ent:IsPlayer() and isSpike(ent) then return Core.SPIKE_HALF end
  return nil
end

-- GMod shadow on / off, only when it changes (other addons may set it too). Client: also off while a shadow copy
-- casts Spike's shadow (spikegmod/shadow_proxy.lua), and re-applied when a network update of the entity's effects
-- brought EF_NOSHADOW back to the server's value.
local function proxyOff(ent)
  local P = CLIENT and SpikeGmod and SpikeGmod.ShadowProxy
  return P and P.OwnShadowOff and P.OwnShadowOff(ent) or false
end
function M.Sync(ent)
  local want = Core.gmodShadow(M.HalfPsx(ent) ~= nil, M.On(), proxyOff(ent))
  if ent.spikeGmodShadow == nil and want then return end   -- never turned off by us: leave it alone
  local drift = CLIENT and ent.IsEffectActive and EF_NOSHADOW and ent:IsEffectActive(EF_NOSHADOW) == want
  if ent.spikeGmodShadow ~= want or drift then
    ent.spikeGmodShadow = want
    ent:DrawShadow(want)
  end
end

local nextSync = 0
function M.Think(now)
  if now < nextSync then return end
  nextSync = now + 0.5
  for _, p in ipairs(player.GetAll()) do M.Sync(p) end
  for _, cls in ipairs({"spike_corpse", "spike_monkey*"}) do
    for _, e in ipairs(ents.FindByClass(cls)) do M.Sync(e) end
  end
end

-- ------------------------------------------------------------------------------------------- probe + draw (client)
local function traceFilter(e)
  if e:IsPlayer() or e:IsNPC() or (e.IsNextBot and e:IsNextBot()) then return false end
  if e.SpikeMonkey or e.SpikeCorpse or e:IsWeapon() then return false end
  return true
end

-- {pos, normal, half} for one entity, or nil. Ground = first solid (world or prop) or water surface straight below.
function M.Probe(ent, halfPsx)
  local pos = ent:GetPos()
  if ent:IsPlayer() then
    local seq = ent:GetSequenceName(ent:GetSequence())
    local view = SpikeGmod and SpikeGmod.CameraView
    local yaw = (view and view.FacingYaw) and view.FacingYaw(ent) or ent:GetAngles().y
    local dx, dy = Core.offset(seq, yaw)
    pos = pos + Vector(dx, dy, 0)
  end
  local start = pos + Vector(0, 0, Core.TOLERANCE)
  if bit.band(util.PointContents(start), MASK_WATER) ~= 0 then return nil end   -- in the water: vanilla none
  local tr = util.TraceLine({start = start, endpos = pos - Vector(0, 0, Core.reach(halfPsx)),
                             mask = bit.bor(MASK_PLAYERSOLID, MASK_WATER), filter = traceFilter})
  if not tr.Hit or tr.StartSolid then return nil end
  local hit = {z = tr.HitPos.z, water = bit.band(tr.Contents or 0, MASK_WATER) ~= 0}
  local half = Core.solve(halfPsx, pos.z, hit)
  if not half then return nil end
  return {pos = tr.HitPos + tr.HitNormal * Core.LIFT, normal = tr.HitNormal, half = half}
end

-- Is this entity drawn this frame (so its shadow should be)?
function M.Drawn(ent, lp)
  if ent:IsDormant() or ent:GetNoDraw() then return false end
  if ent:IsPlayer() then
    if not ent:Alive() then return false end                       -- the corpse is his body (death.lua)
    local SF = SpikeGmod and SpikeGmod.SpawnFx                    -- [helper/spawnfx] not drawn in the warp's first
    if SF and SF.Hidden and SF.Hidden(ent) then return false end   -- 22 ticks (EXE 0x80068A14)
    local VI = SpikeGmod and SpikeGmod.Victory                    -- [helper/victory-warp] hidden after the warp-out
    if VI and VI.Hidden and VI.Hidden(ent) then return false end
    if ent == lp and not ent:ShouldDrawLocalPlayer() then return false end   -- vanilla: none in the look views
  end
  return true
end

function M.Collect()
  local out, lp = {}, LocalPlayer()
  local function add(e)
    local h = M.HalfPsx(e)
    if h and M.Drawn(e, lp) then
      local s = M.Probe(e, h)
      if s then out[#out + 1] = s end
    end
  end
  for _, p in ipairs(player.GetAll()) do add(p) end
  for _, cls in ipairs({"spike_corpse", "spike_monkey*"}) do
    for _, e in ipairs(ents.FindByClass(cls)) do add(e) end
  end
  return out
end

local mat
-- post: true when called after the translucent renderables. Ape Escape level maps draw the blob THEN: their
-- see-through floors (the Time Station's mirror floor) are translucent props drawn over a blob drawn before them
-- (levels Task 9, MEASURED: no shadow on the screen room floor). Other maps keep the pre-translucent pass.
function M.Draw(depth, sky, post)
  if depth or sky or not M.On() then return end
  if (post or false) ~= (M.OnLevel() or false) then return end
  mat = mat or Material(M.MATERIAL)
  if mat:IsError() then return end
  local list = M.Collect()
  if #list == 0 then return end
  render.SetMaterial(mat)
  -- vanilla semi-transparency mode 2: screen - texel (raw texture)
  render.OverrideBlend(true, BLEND_ONE, BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT)
  for _, s in ipairs(list) do
    render.DrawQuadEasy(s.pos, s.normal, s.half * 2, s.half * 2, color_white, 0)
  end
  render.OverrideBlend(false)
end

if hook and hook.Add then
  hook.Add("Think", "spikegmod_shadow_sync", function() M.Think(CurTime()) end)
  if CLIENT then
    -- after every opaque model (so they hide it where they stand in front), before the translucent ones
    hook.Add("PreDrawTranslucentRenderables", "spikegmod_shadow", function(depth, sky) M.Draw(depth, sky, false) end)
    -- ae_* maps: after the translucent ones (see M.Draw)
    hook.Add("PostDrawTranslucentRenderables", "spikegmod_shadow", function(depth, sky) M.Draw(depth, sky, true) end)
  end
end

return M
