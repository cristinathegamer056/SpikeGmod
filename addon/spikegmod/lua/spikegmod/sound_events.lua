-- Vanilla sounds in game (both realms). The pure logic is core/sound_logic.lua; the WAVs and the data table
-- (lua/spikegmod/sound_data.lua) are written by the builder from the player's own disc (builder/soundexport.py).
-- Without that table (a build without sounds) nothing plays and nothing errors.
--
-- Client: every client plays every sound itself, nothing is networked except monkey stun/catch moments:
--   * Spike / club / net: the vanilla animation-frame events, read from the sequence and cycle actually playing on
--     each Spike player (so it follows whatever the animation code picks).
--   * Landing and gadget switch: from ground contact and the active weapon (vanilla: game code, not anim events).
--   * Monkeys: from the monkey's playing sequence (alert, laugh, flee) and the server's stun / flinch / catch moments;
--     the voice follows the monkey's type (sound_logic pickA / pickB).
--   * Spike hurt / death: the server sees GMod damage and deaths of Spike players and sends the vanilla sounds
--     (sound_logic.hurtSounds: fall = vanilla, other damage types = CHOICE mapping; 60-frame invulnerability).
-- Mixing (EXE 0x80087C8C, docs/sounds_study.md section 3): the local player's own Spike sounds are 2D at full
-- volume (vanilla Spike's sounds are 2D). Everything else gets the vanilla 3D fade from the listener = the local
-- player (vanilla: Spike) and the pan from the camera's view yaw (our vanilla camera when it is on).
-- Other players' Spike sounds have no vanilla equivalent (one Spike); the 3D fade is the closest option.
-- No random pitch or volume (vanilla passes pitch 0x1000 and fixed volumes).
local L = SpikeGmod.SoundLogic
local M = {}

-- No GMod footsteps for Spike (both realms: the engine asks each realm): vanilla Spike's steps are his own animation
-- events, so GMod's surface footstep, ladder and wading sounds are muted for Spike players (user, 2026-12-10).
-- Other models keep GMod's footsteps.
function M.MuteFootstep(ply)
  return SpikeGmod.IsSpike and SpikeGmod.IsSpike(ply) and true or nil
end
if hook and hook.Add then
  hook.Add("PlayerFootstep", "spikegmod_sound_nofootsteps", function(ply) return M.MuteFootstep(ply) end)
end
-- No GMod fall crunch for Spike (both realms): GMod's hard-landing sound (player/pl_fallpain*.wav) is muted for Spike
-- players; vanilla's own hurt sounds for the landing still play (HurtKind "fall" below) (user, 2026-12-10).
M.FALL_DEATH_SOUNDS = {"pl_fallpain", "player.falldamage", "player.fallgib", "player.death", "player/death",
                        "flatline"}
function M.MuteFallCrunch(data)
  local ent = data and data.Entity
  local snd = data and ((type(data.SoundName) == "string" and data.SoundName or "") .. "|" ..
                        (type(data.OriginalSoundName) == "string" and data.OriginalSoundName or "")):lower()
  -- the wav (player/pl_fallpain1/3.wav) or its sound script (Player.FallDamage); a FATAL fall also plays the
  -- engine's Player.FallGib and the death sound (Player.Death / player/death*.wav / the HEV flatline): the user heard
  -- those over the vanilla death sound (2026-12-10), so they go too for Spike players.
  if not snd then return nil end
  local hit = false
  for _, k in ipairs(M.FALL_DEATH_SOUNDS) do if snd:find(k, 1, true) then hit = true break end end
  if not hit then return nil end
  if not (SpikeGmod.IsSpike and ent and ent.IsPlayer and ent:IsPlayer() and SpikeGmod.IsSpike(ent)) then return nil end
  return false
end
if hook and hook.Add then
  hook.Add("EntityEmitSound", "spikegmod_sound_nofallcrunch", function(data) return M.MuteFallCrunch(data) end)
  -- GMod's own death sound (GM:PlayerDeathSound: true = play none) for Spike players; the vanilla one stays.
  hook.Add("PlayerDeathSound", "spikegmod_sound_nodeathsound", function(ply)
    if SpikeGmod.IsSpike and IsValid(ply) and SpikeGmod.IsSpike(ply) then return true end
  end)
end
M.DATA_FILE = "spikegmod/sound_data.lua"
M.NET = "spikegmod_sound"
M.EV_STUN, M.EV_CATCH, M.EV_SOUNDS, M.EV_ALERT = 1, 2, 3, 4
M.EV_CATCH_NPC = 5   -- helper/npccatch: the net caught a GMod NPC / NextBot (capture sounds, no monkey voice)
M.MAX_NAMES = 4

-- GMod damage -> vanilla hurt kind ("fall" | "hazard" | "hit"). dmgType = CTakeDamageInfo:GetDamageType() bits.
-- CHOICE (vanilla has damaging floors and attacks, no bullets or fire): see sound_logic.hurtSounds.
function M.HurtKind(dmgType)
  local b = bit.band
  if b(dmgType, DMG_FALL or 32) ~= 0 then return "fall" end
  local hazard = bit.bor(DMG_BURN or 8, DMG_SLOWBURN or 2097152, DMG_ACID or 1048576, DMG_SHOCK or 256,
                         DMG_POISON or 131072, DMG_RADIATION or 262144, DMG_DROWN or 16384, DMG_NERVEGAS or 65536,
                         DMG_PARALYZE or 32768)
  if b(dmgType, hazard) ~= 0 then return "hazard" end
  return "hit"
end

if SERVER then
  if util and util.AddNetworkString then util.AddNetworkString(M.NET) end
  local function send(kind, ent, pos, who, list)
    net.Start(M.NET)
    net.WriteUInt(kind, 3)
    net.WriteVector(pos)
    net.WriteEntity(ent)
    net.WriteEntity(IsValid(who) and who or NULL)
    if kind == M.EV_SOUNDS then
      net.WriteUInt(math.min(#list, M.MAX_NAMES), 3)
      for i = 1, math.min(#list, M.MAX_NAMES) do net.WriteString(list[i]) end
    end
    net.Broadcast()
  end
  -- Spike players: hurt (not on the killing blow: PlayerDeath plays the death sounds) and death.
  local hurt = setmetatable({}, {__mode = "k"})
  hook.Add("PostEntityTakeDamage", "spikegmod_sound", function(ent, dmg, took)
    if not took or not IsValid(ent) or not ent:IsPlayer() or not SpikeGmod.IsSpike(ent) then return end
    if ent:Health() <= 0 or not ent:Alive() then return end
    local kind = M.HurtKind(dmg:GetDamageType())
    local list
    if SpikeGmod.Health and SpikeGmod.Health.Managed and SpikeGmod.Health.Managed(ent) then
      -- vanilla health already applies the 60-tick invulnerability (blocked hits never get here; falls ignore it,
      -- as vanilla): no second cooldown; strength from the amount before health's rewrite to HP * 20
      list = L.hurtSounds(kind, ent.SpikeRawDamage or dmg:GetDamage())
      -- a monkey attack carries its own vanilla sounds (knockback 95 + voice 137, EXE 0x80066FC8: monkey bodies have
      -- no strength byte, so no 52 / 51 / 53); set by SpikeGmod.MonkeyHurt around TakeDamageInfo
      if ent.SpikeHitSounds then list = ent.SpikeHitSounds end
    else
      local h = hurt[ent]; if not h then h = L.newHurt(); hurt[ent] = h end
      list = L.hurtStep(h, CurTime(), kind, dmg:GetDamage())
    end
    ent.SpikeRawDamage = nil
    if #list > 0 then send(M.EV_SOUNDS, ent, ent:GetPos(), ent, list) end
  end)
  -- Monkey attacks (entities/spike_monkey.lua, spike_attack_shot.lua): named sounds at pos, 3D for everyone;
  -- who = a player who hears them 2D (his own trip / bump sounds).
  function M.SendSounds(ent, pos, list, who)
    if list and #list > 0 then send(M.EV_SOUNDS, IsValid(ent) and ent or NULL, pos, who, list) end
  end
  hook.Add("PlayerDeath", "spikegmod_sound", function(ply)
    if not IsValid(ply) or not SpikeGmod.IsSpike(ply) then return end
    hurt[ply] = nil
    send(M.EV_SOUNDS, ply, ply:GetPos(), ply, L.DEATH)
  end)
  -- Fired by lua/entities/spike_monkey.lua (Stun / Catch).
  hook.Add("SpikeMonkeyStunned", "spikegmod_sound", function(ent)
    if IsValid(ent) then send(M.EV_STUN, ent, ent:GetPos()) end
  end)
  -- The spin's flinch plays the same pair (EXE 0x80035BD0 is shared by every club attack type).
  hook.Add("SpikeMonkeyFlinched", "spikegmod_sound", function(ent)
    if IsValid(ent) then send(M.EV_STUN, ent, ent:GetPos()) end
  end)
  -- [helper/monkeys3] now only the tantrum's pickA voice (g7, EXE 0x80037348; idle spotting plays the alert anim). Was: a
  -- monkey that spots Spike while idle runs without the alert pose but still gives its alert voice (NOTES "Monkey
  -- AI"; the client cannot see it from the sequence, so the server says it). Fired by lua/entities/spike_monkey.lua.
  hook.Add("SpikeMonkeyAlerted", "spikegmod_sound", function(ent)
    if IsValid(ent) then send(M.EV_ALERT, ent, ent:GetPos()) end
  end)
  hook.Add("SpikeMonkeyCaught", "spikegmod_sound", function(ent, by)
    if IsValid(ent) then send(M.EV_CATCH, ent, ent:GetPos(), by) end
  end)
  -- helper/npccatch: fired by spikegmod/npc_damage.lua NetCatch
  hook.Add("SpikeNpcCaught", "spikegmod_sound", function(ent, by)
    if IsValid(ent) then send(M.EV_CATCH_NPC, ent, ent:GetPos(), by) end
  end)
  return M
end

-- ============================================================================================ client
local cvOn = CreateClientConVar("spike_sound", "1", true, false, "1 = Spike, gadget and monkey sounds from the disc (vanilla). 0 = off.")
local cvBackend = CreateClientConVar("spike_sound_backend", "bass", true, false,
  "bass = vanilla volume and pan computed exactly (sound.PlayFile). source = Source's own sound system " ..
  "(EmitSound, level 0, our volume; Source pans by itself). For a test if bass sounds wrong.")

M.data = file.Exists(M.DATA_FILE, "LUA") and include(M.DATA_FILE) or nil
M.registered = {}
M.LOG_MAX = 128
M.log = {}

local CHAN = {CHAN_BODY = CHAN_BODY, CHAN_VOICE = CHAN_VOICE, CHAN_WEAPON = CHAN_WEAPON, CHAN_ITEM = CHAN_ITEM,
              CHAN_STATIC = CHAN_STATIC, CHAN_AUTO = CHAN_AUTO}

-- sound.Add per sound (name "spikegmod.<name>"): the 'source' backend plays these; the test plan checks them.
if M.data then
  for name, s in pairs(M.data.sounds or {}) do
    sound.Add({name = "spikegmod." .. name, channel = CHAN[s.channel] or CHAN_AUTO, volume = s.volume,
               level = 75, pitch = 100, sound = s.file})   -- level 75: GUESS, unused (we play at level 0, own fade)
    M.registered[#M.registered + 1] = name
  end
  table.sort(M.registered)
else
  SpikeGmod.Log("no sound data (built without sounds?): sounds off")
end

function M.Registered() return M.registered end
function M.ClearLog() M.log = {} end
-- Names logged for one entity index (nil = all), oldest first. For the test plan.
function M.LogNames(entIndex)
  local out = {}
  for _, e in ipairs(M.log) do if entIndex == nil or e.ent == entIndex then out[#out + 1] = e.name end end
  return out
end

local function camYaw()
  local cv = SpikeGmod.CameraView
  local v = cv and cv.S and cv.S.active and cv.S.view
  if v then return (v.tgt - v.eye):Angle().y end
  local lp = LocalPlayer()
  return IsValid(lp) and lp:EyeAngles().y or 0     -- not Spike / camera off: GMod's own view (closest option)
end

-- One instance per (entity, sound): a new one stops the previous. GUESS: vanilla keeps a "last handle" per sound
-- id (EXE table 0x800B2D08) but what it does with it was not traced.
local playing = {}

local function playBass(key, s, vol, pan)
  sound.PlayFile("sound/" .. s.file, "noplay", function(ch)
    if not IsValid(ch) then return end
    local old = playing[key]
    if IsValid(old) then old:Stop() end
    playing[key] = ch            -- also keeps the channel from being garbage collected while it plays
    ch:SetVolume(vol)
    ch:SetPan(pan)
    ch:Play()
  end)
end

-- Play `name`. o.ent = source entity (may be NULL), o.pos = source position, o.self2d = the local player's Spike.
function M.Play(name, o)
  -- [helper/jakegrunt] the emitter's own sound when it has one (Jake: double-jump grunt); every client runs this for
  -- every player's anim events, so all hear it, 3-D at that player like Spike's line.
  if SpikeGmod.CharacterOf and IsValid(o.ent) then
    name = L.characterSound(name, SpikeGmod.CharacterOf(o.ent), M.data and M.data.sounds)
  end
  local s = M.data and M.data.sounds and M.data.sounds[name]
  if not s then return end
  local lp = LocalPlayer()
  local pos = o.pos or (IsValid(o.ent) and o.ent:GetPos()) or vector_origin
  local lpos = IsValid(lp) and lp:GetPos() or pos
  local yaw = camYaw()
  local g, pan = L.mix(o.self2d, {x = lpos.x, y = lpos.y, z = lpos.z}, yaw, {x = pos.x, y = pos.y, z = pos.z})
  local entIndex = IsValid(o.ent) and o.ent:EntIndex() or 0
  local played = cvOn:GetBool() and g > 0
  M.log[#M.log + 1] = {t = CurTime(), name = name, ent = entIndex, gain = g, pan = pan, played = played}
  if #M.log > M.LOG_MAX then table.remove(M.log, 1) end
  hook.Run("SpikeGmodSound", name, entIndex, g, pan, played)
  if not played then return end
  local vol = s.volume * g
  if cvBackend:GetString() == "source" then
    if IsValid(o.ent) then o.ent:EmitSound("spikegmod." .. name, 0, 100, vol, CHAN[s.channel] or CHAN_AUTO)
    else sound.Play("spikegmod." .. name, pos, 0, 100, vol) end
  else
    playBass(entIndex .. ":" .. name, s, vol, pan)
  end
end

-- --------------------------------------------------------------------------------------------- looped sounds
-- [helper/sounds2] Looped sounds (radar 37 / 38, hoop 44 / 45, flyer 29 / 30, RC motor 22, swim 115 / 63) go
-- through the SAME backend as every one-shot (sound.PlayFile, BASS) with looping on. Before, the gadgets started them
-- with CreateSound (Source's sound system, soundscript "spikegmod.<name>", level 0): that path was never heard in game
-- (the test plan only checked the registration), and the user reported exactly those gadgets silent (2026-12-10:
-- RC Car, Super Hoop, Sky Flyer, Radar). One-shots through PlayFile were heard (club, net, catch...).
-- BASS loops a whole file, so a looped raw sample plays its loop body (builder/soundexport.py writes <file>_loop.wav
-- = the samples from the cue point on; CHOICE: the 28-112 samples before the cue point, under 10 ms, are skipped).
-- Volume = the sound's vanilla volume x k (the caller's vanilla volume factor, e.g. the hoop's charge) x the vanilla 3-D
-- fade (L.mix; the owner's own loops are 2-D at full gain, as vanilla 0x800878E0). rate = playback rate (1 = native;
-- vanilla pitch word / 0x1000). spike_sound_backend source keeps a Source CSoundPatch (old path, for a test).
-- h = M.LoopStart(name, {ent =, self2d =, k =, rate =}); h:Update(k, rate) every frame (re-mixes); h:Stop().
M.loops = setmetatable({}, {__mode = "k"})
local Loop = {}
Loop.__index = Loop

local function loopMix(h)
  local lp = LocalPlayer()
  local pos = IsValid(h.ent) and h.ent:GetPos() or h.pos or vector_origin
  local lpos = IsValid(lp) and lp:GetPos() or pos
  return L.mix(h.self2d, {x = lpos.x, y = lpos.y, z = lpos.z}, camYaw(), {x = pos.x, y = pos.y, z = pos.z})
end

function Loop:Apply()
  local g, pan = loopMix(self)
  self.gain, self.pan = g, pan
  local vol = self.s.volume * (self.k or 1) * g
  if not cvOn:GetBool() then vol = 0 end
  self.vol = vol
  if self.ch and IsValid(self.ch) then
    self.ch:SetVolume(vol); self.ch:SetPan(pan); self.ch:SetPlaybackRate(self.rate or 1)
  elseif self.patch then
    self.patch:ChangeVolume(vol, 0); self.patch:ChangePitch(math.min(255, math.max(1, 100 * (self.rate or 1))), 0)
  end
end

function Loop:Update(k, rate)
  if self.stopped then return end
  if k ~= nil then self.k = k end
  if rate ~= nil then self.rate = rate end
  self:Apply()
end

function Loop:Stop()
  if self.stopped then return end
  self.stopped = true
  if self.ch and IsValid(self.ch) then self.ch:Stop() end
  if self.patch then self.patch:Stop() end
  self.ch, self.patch = nil, nil
  M.loops[self] = nil
end
function Loop:IsPlaying() return not self.stopped end

function M.LoopStart(name, o)
  local s = M.data and M.data.sounds and M.data.sounds[name]
  if not s then return nil end
  o = o or {}
  local h = setmetatable({name = name, s = s, ent = o.ent, pos = o.pos, self2d = o.self2d, k = o.k or 1,
                          rate = o.rate or 1}, Loop)
  local g, pan = loopMix(h)
  local entIndex = IsValid(o.ent) and o.ent:EntIndex() or 0
  M.log[#M.log + 1] = {t = CurTime(), name = name, ent = entIndex, gain = g, pan = pan, played = cvOn:GetBool(), loop = true}
  if #M.log > M.LOG_MAX then table.remove(M.log, 1) end
  hook.Run("SpikeGmodSound", name, entIndex, g, pan, cvOn:GetBool(), true)
  M.loops[h] = true
  if cvBackend:GetString() == "source" and IsValid(o.ent) and CreateSound then
    local p = CreateSound(o.ent, "spikegmod." .. name)
    p:SetSoundLevel(0)
    p:PlayEx(s.volume * h.k * g, math.min(255, math.max(1, 100 * h.rate)))
    h.patch = p
    return h
  end
  sound.PlayFile("sound/" .. (s.loop_file or s.file), "noplay noblock", function(ch)
    if not IsValid(ch) then return end
    if h.stopped then ch:Stop() return end
    h.ch = ch                    -- the handle keeps the channel from being garbage collected while it plays
    ch:EnableLooping(true)
    h:Apply()
    ch:Play()
  end)
  return h
end

-- Live loops (test plan): name -> count.
function M.LoopNames()
  local out = {}
  for h in pairs(M.loops) do if not h.stopped then out[h.name] = (out[h.name] or 0) + 1 end end
  return out
end

-- --------------------------------------------------------------------------------------------- Spike players
local GADGET ={spike_club = "club", spike_net = "net", spike_slingback = "slingback", spike_radar = "radar"}
-- helper/gadgetfix: the newer gadgets too, so a switch to / from them plays sound 36 as between the first four (CHOICE:
-- the menu assign 0x80080B60 plays it for any gadget; only club / net / radar / slingback were measured). Their anim
-- sounds are in the main list (punch) or their own files (hoop, flyer, radar): anim_events has no list for these keys.
GADGET.spike_hoop, GADGET.spike_flyer, GADGET.spike_punch, GADGET.spike_rccar = "hoop", "flyer", "punch", "rccar"
local tracks = setmetatable({}, {__mode = "k"})
local loopCache = {}

local function seqLoops(ent, seq)
  local key = ent:GetModel() .. "#" .. seq
  local v = loopCache[key]
  if v == nil then
    local info = ent:GetSequenceInfo(seq)
    v = info and info.flags and bit.band(info.flags, 1) ~= 0 or false     -- STUDIO_LOOPING
    loopCache[key] = v
  end
  return v
end

M.LAND_MIN_AIR = 0.1   -- GUESS: seconds off the ground before a landing sound (no sound on stairs/bumps)

local function stopSpin(tr)
  if tr and tr.spinHum then tr.spinHum:Stop(); tr.spinHum = nil end
end
M.StopSpin = stopSpin
function M.ClubSpinThink(ply, tr, opts, muted)
  local CS = SpikeGmod.ClubSpin
  if not (CS and ply.GetNWString) then return end
  tr.spin = tr.spin or CS.newSound()
  local voice, hum = CS.soundStep(tr.spin, ply:GetNWString("SpikeSwingSeq", ""))
  if voice and not muted then M.Play(CS.VOICE, opts) end
  if hum and not muted then
    if tr.spinHum and tr.spinHum.self2d ~= opts.self2d then stopSpin(tr) end
    if not tr.spinHum then tr.spinHum = M.LoopStart(CS.HUM, {ent = ply, self2d = opts.self2d}) end
    if tr.spinHum then tr.spinHum:Update() end
  else
    stopSpin(tr)
  end
end

local function spikeThink(ply, now)
  local tr = tracks[ply]
  if not tr then tr = {anim = L.newTrack(), onGround = true, airSince = nil, wep = nil}; tracks[ply] = tr end
  local me = ply == LocalPlayer()
  local opts = {ent = ply, self2d = me}
  -- animation-frame events
  local seq = ply:GetSequence()
  local name = ply:GetSequenceName(seq)
  local w = ply:GetActiveWeapon()
  local cls = IsValid(w) and w:GetClass() or nil
  local evs = L.eventsFor(M.data.anim_events, name, GADGET[cls])
  local fired = L.step(tr.anim, name, ply:GetCycle(), ply:SequenceDuration(seq), evs, seqLoops(ply, seq))
  -- Stage-clear exit (idle, jump, double jump, warp): vanilla plays no jump sound or voice there (user, vanilla
  -- observation 2026-12-14; the exit sets the anims from 0x80061250, not the jump action). The track still steps,
  -- so nothing fires late.
  local VI = SpikeGmod.Victory
  local muted = VI and VI.Holding and VI.Holding(ply)
  if not muted then for _, snd in ipairs(fired) do M.Play(snd, opts) end end
  -- [helper/clubspin] the club spin (core/club_spin.lua, docs/clubspin.md): Spike's grunt 132 once per spin start
  -- (EXE 0x80066744, action 18 of the rows into club anims 138 / 139) and SE 61 looped while the club anim is 138..141
  -- (EXE 0x8009A9C8 / 0x8009A9FC). Both MEASURED. From the swing sequence every client sees (SpikeSwingSeq): every
  -- player's spin is heard by all, 2-D for the spinner himself, 3-D for the others (as Spike's other sounds).
  M.ClubSpinThink(ply, tr, opts, muted)
  -- gadget to gadget switch (MEASURED: 36; the first take-out is silent)
  if cls ~= tr.wep then
    if tr.wep and GADGET[tr.wep] and GADGET[cls] then M.Play("spike_gadget_switch", opts) end
    tr.wep = cls
  end
  -- landing (MEASURED: 19 after every jump)
  -- soft (18) or normal (19) by the fall speed of the last airborne tick (EXE 0x80066770)
  local onGround = ply:OnGround()
  if not onGround and tr.onGround then tr.airSince = now end
  if onGround and not tr.onGround and tr.airSince and now - tr.airSince >= M.LAND_MIN_AIR
     and ply:GetMoveType() ~= MOVETYPE_NOCLIP and ply:WaterLevel() < 2 then
    M.Play(L.landSound(tr.fallSpeed), opts)
  end
  if not onGround then tr.fallSpeed = -ply:GetVelocity().z end
  tr.onGround = onGround
end

-- --------------------------------------------------------------------------------------------- monkeys
local mtracks = setmetatable({}, {__mode = "k"})

-- Monkey type: the entity's networked type (spike_monkey GetMonkeyType, from its profile's record +0x00), else an
-- entity field (SpikeMonkeyType), else sound_logic.monkeyType (CHOICE).
function M.MonkeyType(ent)
  if not IsValid(ent) then return L.monkeyType(0) end
  if ent.SpikeMonkeyType then return ent.SpikeMonkeyType end
  if ent.GetMonkeyType then
    local ty = ent:GetMonkeyType()
    if ty and ty >= 0 then return ty end
  end
  return L.monkeyType(ent:EntIndex())
end

local function monkeyThink(ent)
  local t = mtracks[ent]
  if not t then t = L.newMonkey(M.MonkeyType(ent)); mtracks[ent] = t end
  for _, snd in ipairs(L.monkeyStep(t, ent:GetSequenceName(ent:GetSequence()), CurTime())) do M.Play(snd, {ent = ent}) end
end

hook.Add("Think", "spikegmod_sound_events", function()
  if not M.data then return end
  local now = CurTime()
  for _, ply in ipairs(player.GetAll()) do
    if ply:Alive() and SpikeGmod.IsSpike(ply) then spikeThink(ply, now) else stopSpin(tracks[ply]); tracks[ply] = nil end
  end
  for ply, tr in pairs(tracks) do   -- [helper/clubspin] a player gone mid-spin: his hum stops
    if not IsValid(ply) then stopSpin(tr); tracks[ply] = nil end
  end
  for _, ent in ipairs(ents.FindByClass("spike_monkey*")) do
    if not (ent.GetCaught and ent:GetCaught()) then monkeyThink(ent) end
  end
end)

-- The capture sounds of a catch (L.CAPTURE, EXE 0x8006C6D4): 2D for the catcher, 3D at the catch for everyone else.
local function playCapture(pos, who)
  local mine = IsValid(who) and who == LocalPlayer()
  for _, step in ipairs(L.CAPTURE) do
    timer.Simple(step.t, function()
      for _, snd in ipairs(step.sounds) do M.Play(snd, {pos = pos, self2d = mine}) end
      if step.voice and IsValid(who) then M.Play(step.voice, {ent = who, self2d = mine}) end
    end)
  end
end

net.Receive(M.NET, function()
  local kind, pos, ent, who = net.ReadUInt(3), net.ReadVector(), net.ReadEntity(), net.ReadEntity()
  if not M.data then return end
  if kind == M.EV_SOUNDS then
    -- Spike hurt / death: 2D for that player himself, 3D for everyone else (as Spike's other sounds)
    local mine = IsValid(who) and who == LocalPlayer()
    for _ = 1, net.ReadUInt(3) do M.Play(net.ReadString(), {ent = ent, pos = pos, self2d = mine}) end
  elseif kind == M.EV_ALERT then
    M.Play(L.pickA(M.MonkeyType(ent)), {ent = ent, pos = pos})             -- 3D at the monkey (monkey sounds are 3D)
  elseif kind == M.EV_STUN then
    -- [helper/monkeys3] 78 now, the cry 71 three ticks later (L.STUN_DELAY, EXE 0x80035BD0)
    for _, snd in ipairs(L.STUN) do
      local d = L.STUN_DELAY and L.STUN_DELAY[snd] or 0
      if d > 0 then
        timer.Simple(d, function() if M.data then M.Play(snd, {ent = IsValid(ent) and ent or nil, pos = pos}) end end)
      else M.Play(snd, {ent = ent, pos = pos}) end
    end
  elseif kind == M.EV_CATCH then
    -- vanilla capture sounds are 2D (Spike's own catch): 2D for the catcher, 3D at the catch for everyone else
    M.Play(L.catchVoice(M.MonkeyType(ent)), {ent = ent, pos = pos})      -- the monkey's own voice, 3D at the monkey
    playCapture(pos, who)
  elseif kind == M.EV_CATCH_NPC then
    -- helper/npccatch: the same capture as a monkey's (jingle + Spike's voice 132). CHOICE: no monkey voice (an NPC
    -- is not a monkey) and no voice of the NPC's own.
    playCapture(pos, who)
  end
end)

return M
