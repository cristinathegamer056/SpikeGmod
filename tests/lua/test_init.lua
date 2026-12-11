local T = {}
function T.init_exposes_core_modules()
  SpikeGmod = nil
  SERVER, CLIENT = true, false
  local sent = {}
  AddCSLuaFile = function(f) sent[f] = true end
  -- stubs for the GMod API touched when player.lua loads
  file = {Exists = function() return false end}
  player_manager = {AddValidModel = function() end}
  list = {Set = function() end}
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
  assert(type(SpikeGmod.AnimPick.pick) == "function")
  assert(type(SpikeGmod.AnimState.pick) == "function" and sent["spikegmod/core/anim_state.lua"])
  assert(type(SpikeGmod.HasContent) == "function")
  assert(type(SpikeGmod.PlayerState.update) == "function" and type(SpikeGmod.IsSpike) == "function")
  assert(type(SpikeGmod.MonkeyBrain.step) == "function" and sent["spikegmod/core/monkey_brain.lua"])
  assert(type(SpikeGmod.MonkeyAttack.pick) == "function" and sent["spikegmod/core/monkey_attack.lua"])
  assert(SpikeGmod.MonkeyBrain.Attack == SpikeGmod.MonkeyAttack)          -- the brain uses the loaded module
  assert(type(SpikeGmod.GadgetRules.can_affect) == "function" and sent["spikegmod/hud.lua"])
  assert(type(SpikeGmod.Catch.StartSwing) == "function")
  assert(sent["spikegmod/player.lua"] and sent["spikegmod/gadget_draw.lua"])
  assert(sent["spikegmod/shared.lua"] and sent["spikegmod/core/anim_pick.lua"])
  assert(type(SpikeGmod.Camera.step) == "function" and sent["spikegmod/core/camera.lua"])
  assert(type(SpikeGmod.CamCtl.ticks) == "function" and sent["spikegmod/core/cam_ctl.lua"])
  assert(sent["spikegmod/camera.lua"] and SpikeGmod.CameraView == nil)   -- client only
  assert(type(SpikeGmod.SoundLogic.gain) == "function" and sent["spikegmod/core/sound_logic.lua"])
  assert(sent["spikegmod/sound_events.lua"] and type(SpikeGmod.SoundEvents) == "table")
  assert(not sent["spikegmod/sound_data.lua"])   -- not built here: not sent
  -- vanilla gadget input (helper/input)
  assert(type(SpikeGmod.Gesture.sample) == "function" and sent["spikegmod/core/gesture.lua"])
  assert(type(SpikeGmod.Swing.step) == "function" and sent["spikegmod/core/swing.lua"])
  assert(type(SpikeGmod.MouseFlick.sample) == "function" and sent["spikegmod/core/mouse_flick.lua"])
  assert(type(SpikeGmod.InputSrc.poll) == "function" and sent["spikegmod/core/input_src.lua"])
  assert(type(SpikeGmod.InputSV.Inject) == "function" and not sent["spikegmod/input_sv.lua"])  -- server only
  assert(sent["spikegmod/input.lua"] and SpikeGmod.Input == nil)          -- client only
  assert(SpikeGmod.GestureOn() == true)                                    -- no ConVar object in the stub: on
  assert(type(SpikeGmod.HudLayout.monkey_row) == "function" and sent["spikegmod/core/hud_layout.lua"])
  assert(type(SpikeGmod.Scenarios.place) == "function" and sent["spikegmod/core/scenarios.lua"])
  assert(sent["spikegmod/scenario.lua"] and type(SpikeGmod.SpawnScenario) == "function")
  assert(type(SpikeGmod.MoveCore.tick) == "function" and sent["spikegmod/core/movement.lua"])
  assert(type(SpikeGmod.Movement.State) == "function" and sent["spikegmod/movement.lua"])
  -- vanilla health (helper/health)
  assert(type(SpikeGmod.HealthCore.damage) == "function" and sent["spikegmod/core/health.lua"])
  assert(type(SpikeGmod.Health.Pickup) == "function" and sent["spikegmod/health.lua"])

  -- start gadgets: a Spike player gets club + net on spawn and holds the club; others get nothing
  local function fakePly(model)
    local p = {model = model, weps = {sandbox = true}, given = {}}
    function p:GetModel() return self.model end
    function p:Alive() return true end
    function p:HasWeapon(c) return self.weps[c] == true end
    function p:Give(c) self.weps[c] = true; self.given[#self.given + 1] = c end
    function p:SelectWeapon(c) self.held = c end
    return p
  end
  local oldValid = IsValid
  IsValid = function(x) return x ~= nil end
  local spike = fakePly(SpikeGmod.MODELS.spike)
  assert(SpikeGmod.GiveStartGadgets(spike) == true)
  assert(spike.weps.spike_club and spike.weps.spike_net and spike.weps.spike_radar and spike.weps.spike_slingback
    and spike.weps.spike_hoop and spike.weps.spike_flyer and spike.weps.spike_punch and spike.weps.sandbox
    and spike.weps.spike_rccar and spike.held == "spike_club")   -- helper/rccar
  assert(#spike.given == 8)
  for i, cls in ipairs(spike.given) do assert(cls == SpikeGmod.START_GADGETS[i], "vanilla menu order") end
  SpikeGmod.GiveStartGadgets(spike)
  assert(#spike.given == 8, "no duplicates on a second call")
  local other = fakePly("models/player/kleiner.mdl")
  assert(SpikeGmod.GiveStartGadgets(other) == false and #other.given == 0 and other.held == nil)
  IsValid = oldValid
end
return T
