-- Spike's reactions in Garry's Mod (shared; helper/react). The vanilla rules live in core/movement.lua (M.react,
-- M.trip, the reaction states and the hard landing); this file turns GMod events into them and draws the blink.
-- docs/moves_study.md "Reactions" has the evidence (EXE contact handler 0x80066FC8).
--
-- Server:
--  * a hit (PostEntityTakeDamage, damage taken, not a fall, not drowning) -> a knock code for core react():
--      monkey hit (SpikeGmod.MonkeyHurt: ply.SpikeHitSounds is set around TakeDamageInfo): the shot's knock code
--      (EXE, core/monkey_attack.lua): 0x200 / 0 = speed 0, anim 29 chain; the tantrum blast (inflictor = the monkey
--      itself) = 0x201 (24 PSX/tick at 60 deg). Any other GMod damage: 0x200 (CHOICE: the same knockdown as a monkey
--      shot, no push); blast damage 0x201 (CHOICE).
--      Direction = from Spike toward the attacker (the damage position for world damage).
--  * hook SpikeBumped (tantrum bump, kind 3): knock code 0x102 = anim 27, speed 0 (EXE 0x800676B4 path).
--  * hook SpikeTripped (banana peel, body 0x600): anim 47 (EXE 0x800672B0).
--  The reaction is applied by the Move hook at the next command (spikegmod/movement.lua: ply.SpikeReactPending).
--  While Spike is protected (class D, swim hurt, blinking: EXE 0x80067078) the vanilla health invulnerability is kept
--  running (core/health.lua state, invUntil), so a second hit in that window is blocked as vanilla ignores it.
-- Client: Spike is not drawn on odd blink values (EXE 0x80063A80, core/health.lua blink_visible).
local Core = SpikeGmod.MoveCore
local M = {}

M.CODE_SHOT = 0x200          -- EXE: monkey bullets / blaster / missiles (knock 0x200), rocks (0): table [0]
M.CODE_PULSE = 0x201         -- EXE: tantrum blast kind 4
M.CODE_BUMP = 0x102          -- EXE: tantrum bump kind 3
M.CODE_GENERIC = 0x200       -- CHOICE: any other GMod damage
M.CODE_BLAST = 0x201         -- CHOICE: GMod blast damage

-- Pure: knock code for a hit. info = {monkey = bool (a monkey attack), pulse = bool (inflictor is the monkey),
-- blast = bool}.
function M.CodeFor(info)
  if info.monkey then return info.pulse and M.CODE_PULSE or M.CODE_SHOT end
  if info.blast then return M.CODE_BLAST end
  return M.CODE_GENERIC
end

-- Pure: unit direction (x, y) from Spike at (px, py) toward a source at (sx, sy); nil when on top of him.
function M.DirTo(px, py, sx, sy)
  local dx, dy = sx - px, sy - py
  local l = math.sqrt(dx * dx + dy * dy)
  if l < 1e-3 then return nil end
  return dx / l, dy / l
end

local function isSpikeMoving(ply)
  return IsValid(ply) and ply:IsPlayer() and SpikeGmod.IsSpike(ply) and SpikeGmod.Movement
    and SpikeGmod.Movement.State(ply) ~= nil
end

local function facingDir(ply)
  local y = math.rad(SpikeGmod.Movement.FacingYaw(ply) or ply:EyeAngles().y)
  return math.cos(y), math.sin(y)
end

local function queue(ply, r)
  if ply.SpikeReactPending then return end   -- one contact per tick
  ply.SpikeReactPending = r
end

-- Queue a hit from a source position (a Vector or nil) with a knock code.
function M.Hit(ply, from, code)
  if not isSpikeMoving(ply) then return end
  if SpikeGmod.Victory and SpikeGmod.Victory.Hidden(ply) then return end   -- [helper/victory-warp] warped out
  local p = ply:GetPos()
  local dx, dz
  if from then dx, dz = M.DirTo(p.x, p.y, from.x, from.y) end
  if not dx then dx, dz = facingDir(ply) end
  queue(ply, {dx = dx, dz = dz, code = code})
end

if SERVER then
  hook.Add("PostEntityTakeDamage", "spikegmod_react", function(ent, dmg, took)
    if not took or not IsValid(ent) or not ent:IsPlayer() or not ent:Alive() then return end
    if dmg:IsFallDamage() then return end                              -- the landing is the core's (anim 75)
    if bit.band(dmg:GetDamageType(), DMG_DROWN or 16384) ~= 0 then return end
    if ent.SpikeLavaHit then return end   -- [helper/stadium-map] lava: its own reaction (anim 77, levels/hazards.lua)
    local att, inf = dmg:GetAttacker(), dmg:GetInflictor()
    local monkey = ent.SpikeHitSounds ~= nil                           -- set by SpikeGmod.MonkeyHurt
    -- [helper/stadium-spikes] a level hazard sets its own vanilla knock code around TakeDamageInfo (spike balls 0x203)
    local code = ent.SpikeKnockCode or M.CodeFor({monkey = monkey, pulse = monkey and IsValid(att) and att == inf,
                            blast = bit.band(dmg:GetDamageType(), DMG_BLAST or 64) ~= 0})
    local from
    if IsValid(att) and att ~= ent and not att:IsWorld() then from = att:GetPos()
    elseif IsValid(inf) and inf ~= ent and not inf:IsWorld() then from = inf:GetPos()
    else
      local dp = dmg:GetDamagePosition()
      if dp and dp:LengthSqr() > 0 then from = dp end
    end
    M.Hit(ent, from, code)
  end)

  hook.Add("SpikeBumped", "spikegmod_react", function(ply, monkey)
    M.Hit(ply, IsValid(monkey) and monkey:GetPos() or nil, M.CODE_BUMP)
  end)

  hook.Add("SpikeTripped", "spikegmod_react", function(ply)
    if isSpikeMoving(ply) then queue(ply, {trip = true}) end
  end)

  -- Called by the Move hook after the core ticks: keep health's invulnerability running while Spike is protected.
  function M.Protect(ply, s)
    if not Core.protected(s) then return end
    local H = SpikeGmod.Health
    if not (H and H.Managed and H.State and H.Managed(ply)) then return end
    local st = H.State(ply)
    local untilT = CurTime() + 2 * Core.TICK
    if (st.invUntil or 0) < untilT then st.invUntil = untilT end
  end
end

if CLIENT then
  local HC = SpikeGmod.HealthCore
  -- Blink: hidden on odd counter values (1 frame on / 1 off at 30 Hz). Skipping the player draw also skips the held
  -- gadget (gadget_draw.lua draws in PostPlayerDraw, which the engine does not call for a skipped player).
  hook.Add("PrePlayerDraw", "spikegmod_blink", function(ply)
    local st = SpikeGmod.Movement and SpikeGmod.Movement.State(ply)
    if not st or (st.blink or 0) <= 0 then return end
    local visible = HC and HC.blink_visible(st.blink) or (st.blink % 2 == 0)
    if not visible then return true end
  end)
end

return M
