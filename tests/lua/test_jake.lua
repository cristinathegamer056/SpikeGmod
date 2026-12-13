-- helper/jake: Jake (NOT VANILLA, user 2026-12-10) is a Spike-type character. Every gameplay system asks
-- SpikeGmod.IsSpike, so both player models must pass it; the model picker lists Jake only when his model was built;
-- his model keeps Spike's bone names, so the hand / hips / shadow code finds the same bones.
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end

local SPIKE, JAKE = "models/spikegmod/spike.mdl", "models/spikegmod/jake.mdl"

-- Load the whole addon init (as test_init.lua) with the GMod stubs; `exists` answers file.Exists.
local function boot(exists)
  SpikeGmod = nil
  SERVER, CLIENT = true, false
  local reg = {models = {}, list = {}}
  AddCSLuaFile = function() end
  file = {Exists = function(p) return exists(p) end}
  player_manager = {AddValidModel = function(name, path) reg.models[#reg.models + 1] = {name, path} end}
  list = {Set = function(l, name, path) reg.list[#reg.list + 1] = {l, name, path} end}
  hook = {Add = function() end}
  Vector = function() return {} end
  CreateConVar = function() end
  util = util or {}
  util.AddNetworkString = function() end
  net = net or {}
  net.Receive = function() end
  timer = {Create = function() end}
  concommand = {Add = function() end}
  include = function(f) return dofile("addon/spikegmod/lua/" .. f) end
  dofile("addon/spikegmod/lua/autorun/spikegmod_init.lua")
  return reg
end

local function fakePly(model)
  local p = {model = model, weps = {}, given = {}}
  function p:GetModel() return self.model end
  function p:Alive() return true end
  function p:HasWeapon(c) return self.weps[c] == true end
  function p:Give(c) self.weps[c] = true; self.given[#self.given + 1] = c end
  function p:SelectWeapon(c) self.held = c end
  return p
end

local function withValid(fn)
  local old = IsValid
  IsValid = function(x) return x ~= nil end
  local ok, err = pcall(fn)
  IsValid = old
  if not ok then error(err, 0) end
end

function T.character_of_both_models()
  boot(function() return true end)
  withValid(function()
    eq(SpikeGmod.CharacterOf(fakePly(SPIKE)), "spike")
    eq(SpikeGmod.CharacterOf(fakePly(JAKE)), "jake")
    eq(SpikeGmod.CharacterOf(fakePly("Models/SpikeGmod/Jake.mdl")), "jake", "GetModel case does not matter")
    eq(SpikeGmod.CharacterOf(fakePly("models/player/kleiner.mdl")), nil)
    eq(SpikeGmod.CharacterOf(nil), nil)
    eq(SpikeGmod.IsSpike(fakePly(SPIKE)), true)
    eq(SpikeGmod.IsSpike(fakePly(JAKE)), true, "Jake is a Spike-type character")
    eq(SpikeGmod.IsSpike(fakePly("models/player/kleiner.mdl")), false)
    eq(SpikeGmod.UsesGestures(fakePly(JAKE)), true, "vanilla gadget controls for Jake too")
  end)
end

function T.jake_registered_only_when_built()
  local reg = boot(function() return true end)
  eq(#reg.models, 2); eq(reg.models[1][1], "Spike (Ape Escape)"); eq(reg.models[2][1], "Jake (Ape Escape)")
  eq(reg.models[2][2], JAKE); eq(reg.list[2][1], "PlayerOptionsModel"); eq(reg.list[2][2], "Jake (Ape Escape)")
  reg = boot(function(p) return p ~= JAKE end)
  eq(#reg.models, 1, "no jake.mdl: Spike only"); eq(reg.models[1][2], SPIKE)
  eq(SpikeGmod.ContentOK, true, "a build without Jake is still complete")
end

function T.jake_is_optional_content()
  boot(function() return true end)
  local ok, missing = SpikeGmod.HasContent(function(p) return p ~= JAKE end)
  eq(ok, true); eq(#missing, 0)
  eq(SpikeGmod.MODELS.jake, JAKE)
end

function T.jake_gets_the_start_gadgets()
  boot(function() return true end)
  withValid(function()
    local jake = fakePly(JAKE)
    eq(SpikeGmod.GiveStartGadgets(jake), true)
    eq(#jake.given, #SpikeGmod.START_GADGETS); eq(jake.held, "spike_club")
  end)
end

-- Smoke: the code that finds bones by name gets the same names for Jake (his model keeps spike_bNN, builder test
-- test_jake.test_bone_names_are_spikes_plus_hair), and the shadow plan gives him a body copy like Spike.
function T.jake_hand_shadow_and_hit_body_like_spike()
  boot(function() return true end)
  withValid(function()
    local jake = fakePly(JAKE)
    local D = dofile("addon/spikegmod/lua/spikegmod/gadget_draw.lua")
    eq(D.HandBoneName(SpikeGmod.IsSpike(jake)), "spike_b14")
    local asked
    function jake:LookupBone(n) asked = n; return 14 end
    function jake:GetBoneMatrix() return nil end
    eq(D.HandFrame(jake, SpikeGmod.IsSpike(jake)), nil); eq(asked, "spike_b14")
    local C = dofile("addon/spikegmod/lua/spikegmod/core/shadow_proxy.lua")
    local p = C.plan({proxyOn = true, vanillaOn = false, isSpike = SpikeGmod.IsSpike(jake), drawn = true, mode = 1})
    eq(p.body, true, "Jake gets the hidden body copy"); eq(p.ownShadow, false)
    -- catch.lua: a Jake player is hit like Spike (posture body, not the GMod AABB)
    function jake:GetPos() return {x = 1, y = 2, z = 3} end
    function jake:IsPlayer() return true end
    local oldState = SpikeGmod.Movement.State
    SpikeGmod.Movement.State = function(p) return p == jake and {class = 0} or nil end   -- the posture read
    local tg = SpikeGmod.HitTarget(jake)
    SpikeGmod.Movement.State = oldState
    eq(tg.body, nil, "Spike-type target: posture, no AABB body"); eq(tg.posture, 0); eq(tg.x, 1)
  end)
end

-- Voice: Jake uses Spike's voice lines, except his own jump grunt on the double jump ([helper/jakegrunt], user
-- 2026-12-13; test_sound_events.lua / test_sound_logic.lua). The ONLY per-character swap is that one.
function T.jake_uses_spikes_voice_except_the_double_jump_grunt()
  local L = dofile("addon/spikegmod/lua/spikegmod/core/sound_logic.lua")
  local n = 0
  for k, v in pairs(L.CHARACTER_SOUNDS.jake) do n = n + 1; eq(k, "spike_voice_double_jump"); eq(v, "jake_voice_jump") end
  eq(n, 1, "one swap")
  eq(L.CHARACTER_SOUNDS.spike, nil, "Spike unchanged")
end
return T
