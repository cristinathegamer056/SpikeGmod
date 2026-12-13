-- Vanilla health for Spike players (both realms): 5 HP like Ape Escape instead of GMod's 100, lives and energy chips.
-- Pure rules: core/health.lua (EXE / MEASURED values, docs/health_study.md). The HUD (cookies, lives, chips) is
-- spikegmod/hud.lua. Non-Spike players keep GMod health untouched.
--
-- Server: GMod damage to a Spike player is converted in EntityTakeDamage: the GMod amount is replaced by what takes
-- ply:Health() to HP * 20 after vanilla Damage(n) (CHOICE, core/health.lua HEALTH_PER_HP), so the engine, the kill
-- feed and other addons still see a sane health value and a 0 still kills (existing PostEntityTakeDamage /
-- PlayerDeath hooks: hurt sounds, rumble, death sounds keep firing). Hits during the 60-tick invulnerability are
-- blocked (EntityTakeDamage returns true: no hurt, no rumble). Fall damage (DMG_FALL, from spikegmod/movement.lua's
-- GetFallDamage) always costs 1 HP (vanilla ignores the invulnerability for falls).
-- NW ints on the player: SpikeHP, SpikeLives, SpikeChips (the HUD reads them).
local H = SpikeGmod.HealthCore or include("spikegmod/core/health.lua")
local M = {Core = H}
M.NET = "spikegmod_health"
M.NAMES = {"cookie", "life", "chip", "chip_big"}   -- net ids (index)

local function isSpike(ply)
  return IsValid(ply) and ply:IsPlayer() and SpikeGmod.IsSpike ~= nil and SpikeGmod.IsSpike(ply)
end

local cvOn = CreateConVar and CreateConVar("spike_health", "1", (FCVAR_ARCHIVE or 128) + (FCVAR_REPLICATED or 8192),
  "1 = Spike players have vanilla Ape Escape health (5 HP, shown as cookies); 0 = GMod health")
function M.On() return cvOn == nil or cvOn:GetBool() end
function M.Managed(ply) return M.On() and isSpike(ply) end

if SERVER then
  if util and util.AddNetworkString then util.AddNetworkString(M.NET) end
  local cvRespawn = CreateConVar and CreateConVar("spike_health_respawn", "1", FCVAR_ARCHIVE or 128,
    "1 = a dead Spike respawns by itself after the vanilla 4.1 s (123 ticks, MEASURED); 0 = GMod's own respawn")
  local states = setmetatable({}, {__mode = "k"})

  function M.State(ply)
    local st = states[ply]
    if not st then st = H.new(); states[ply] = st end
    return st
  end

  local function publish(ply, st)
    if ply:GetNWInt("SpikeHP", -1) ~= st.hp then ply:SetNWInt("SpikeHP", st.hp) end
    if ply:GetNWInt("SpikeLives", -1) ~= st.lives then ply:SetNWInt("SpikeLives", st.lives) end
    if ply:GetNWInt("SpikeChips", -1) ~= st.chips then ply:SetNWInt("SpikeChips", st.chips) end
  end

  -- Health set by anything else (health kits, admin tools) is followed (core/health.lua sync).
  local function sync(ply)
    local st = M.State(ply)
    if ply:Alive() then H.sync(st, ply:Health()) end
    publish(ply, st)
    return st
  end
  M.Sync = sync

  hook.Add("PlayerSpawn", "spikegmod_health", function(ply)
    if not M.On() then return end
    -- model choice is applied during PlayerSpawn (player_manager): decide a tick later
    timer.Simple(0, function()
      if not IsValid(ply) or not ply:Alive() then return end
      local st = M.State(ply)
      if not isSpike(ply) then return end
      H.on_spawn(st)
      ply:SetMaxHealth(H.health_for(H.MAX_HP))
      ply:SetHealth(H.health_for(st.hp))
      publish(ply, st)
    end)
  end)

  hook.Add("EntityTakeDamage", "spikegmod_health", function(ent, dmg)
    if not M.Managed(ent) or not ent:Alive() then return end
    if SpikeGmod.Victory and SpikeGmod.Victory.Hidden(ent) then return true end   -- [helper/victory-warp] warped out
    if ent.HasGodMode and ent:HasGodMode() then return end
    if dmg:GetDamage() <= 0 then return end          -- e.g. a landing GetFallDamage turned into 0: no hit
    local st = sync(ent)
    local n = H.damage(st, CurTime(), {fall = dmg:IsFallDamage(), amount = dmg:GetDamage()})
    if n == 0 then return true end                                    -- invulnerable: blocked
    ent.SpikeRawDamage = dmg:GetDamage()        -- the GMod amount before the vanilla rewrite (hurt sound strength)
    dmg:SetDamage(math.max(1, ent:Health() - H.health_for(st.hp)))   -- the engine lands on HP * 20
    ent.SpikeHealthHit = true
  end)

  hook.Add("PostEntityTakeDamage", "spikegmod_health", function(ent, dmg, took)
    if not ent.SpikeHealthHit then return end
    ent.SpikeHealthHit = nil
    if not IsValid(ent) or not ent:Alive() then return end
    local st = M.State(ent)
    -- armour or another addon changed the amount: put health back on the vanilla value
    if st.hp <= 0 then ent:Kill() return end
    if ent:Health() ~= H.health_for(st.hp) then ent:SetHealth(H.health_for(st.hp)) end
    publish(ent, st)
  end)

  hook.Add("PlayerDeath", "spikegmod_health", function(ply)
    if not M.Managed(ply) then return end
    local st = M.State(ply)
    st.hp = 0
    H.on_death(st)
    publish(ply, st)
    if cvRespawn == nil or cvRespawn:GetBool() then
      timer.Create("spikegmod_respawn_" .. ply:EntIndex(), H.RESPAWN_TICKS * H.TICK, 1, function()
        if IsValid(ply) and not ply:Alive() then ply:Spawn() end
      end)
    end
  end)

  timer.Create("spikegmod_health_sync", 0.2, 0, function()
    if not M.On() then return end
    for _, ply in ipairs(player.GetAll()) do if isSpike(ply) then sync(ply) end end
  end)

  -- A pickup touched by ply. Returns true when taken (only Spike players take pickups: CHOICE).
  function M.Pickup(ply, name)
    if not M.Managed(ply) or not ply:Alive() then return false end
    local st = sync(ply)
    local r = H.pickup(st, name)
    if not r then return false end
    ply:SetHealth(H.health_for(st.hp))
    publish(ply, st)
    local id
    for i, n in ipairs(M.NAMES) do if n == name then id = i end end
    net.Start(M.NET)
    net.WriteEntity(ply)
    net.WriteUInt(id, 3)
    net.WriteBool(r.life)
    net.Broadcast()
    hook.Run("SpikeHealthPickup", ply, name, r)
    return true
  end

  function M.Debug(ply)
    if not IsValid(ply) then return nil end
    local st = M.State(ply)
    return {managed = M.Managed(ply), hp = st.hp, health = ply:Health(), lives = st.lives, chips = st.chips,
            invulnerable = H.invulnerable(st, CurTime()), invLeft = math.max(0, st.invUntil - CurTime())}
  end
  return M
end

-- ============================================================================================ client
-- Pickup sounds: vanilla plays them as Spike's own 2D sounds (EXE Pickup 0x80078A18 -> 0x800877F8); other players'
-- pickups get the 3D fade like their other Spike sounds (spikegmod/sound_events.lua).
net.Receive(M.NET, function()
  local ply = net.ReadEntity()
  local name = M.NAMES[net.ReadUInt(3)]
  local life = net.ReadBool()
  if not name or not IsValid(ply) then return end
  local p = H.PICKUP[name]
  local snd = SpikeGmod.SoundEvents
  local me = ply == LocalPlayer()
  if snd and snd.Play then
    snd.Play(p.sound, {ent = ply, self2d = me})
    if life and name ~= "life" then snd.Play("pickup_extra_life", {ent = ply, self2d = me}) end
  end
  if me then hook.Run("SpikeHealthPickupLocal", name, p.chips or 0, life) end
end)

return M
