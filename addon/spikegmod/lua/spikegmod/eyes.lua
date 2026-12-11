-- Spike's eyes in GMod (client): the vanilla blink / dead look (core/eyes.lua) on the face plates.
-- The builder gives the plates' material (spike_p000f_c3fbf, used by the 3 eye/mouth plates only) a "SpikeEyes"
-- proxy; on every draw it moves that material's texture u to the entity's frame, like the vanilla VRAM copy
-- (builder/apeexport.py EYES). CHOICE: a per-entity material proxy (no networking, no submaterial, each Spike its own
-- frame; the frames all follow one shared tick, as vanilla's one logic counter).
local Core = SpikeGmod.Eyes or include("spikegmod/core/eyes.lua")
local M = {}

local states = setmetatable({}, {__mode = "k"})
local none = Core.new()                       -- draws without an entity (spawn icons, previews)

-- What the vanilla test reads for this entity: HP (Spike +0xE8) for a player; a dead player's ragdoll or Spike's
-- corpse (spike_corpse, the vanilla death body) counts as HP 0.
function M.Opts(ent)
  if not IsValid(ent) then return {} end
  if ent.IsPlayer and ent:IsPlayer() then
    if not ent:Alive() then return {hp = 0} end
    local hp = ent.GetNWInt and ent:GetNWInt("SpikeHP", -1) or -1   -- health.lua (vanilla HP); -1 = not managed
    if hp >= 0 then return {hp = hp} end
    return {}
  end
  if ent.SpikeCorpse then return {hp = 0} end              -- entities/spike_corpse.lua: a dead Spike (death.lua)
  local owner = ent.GetRagdollOwner and ent:GetRagdollOwner()
  if IsValid(owner) and owner.IsPlayer and owner:IsPlayer() then return {hp = 0} end
  return {}
end

function M.FrameFor(ent, t)
  local c = Core.tick_at(t or CurTime())
  local st = none
  if IsValid(ent) then
    st = states[ent]
    if not st then st = Core.new(); states[ent] = st end
  end
  return Core.update(st, c, M.Opts(ent))
end

local mats = {}
local function transform(frame)
  if not mats[frame] then
    local m = Matrix()
    m:SetTranslation(Vector(Core.u_offset(frame), 0, 0))
    mats[frame] = m
  end
  return mats[frame]
end
M.Transform = transform

function M.Bind(mat, ent)
  mat:SetMatrix("$basetexturetransform", transform(M.FrameFor(ent)))
end

if CLIENT and matproxy then
  matproxy.Add({
    name = "SpikeEyes",
    init = function(self, mat, values) end,
    bind = function(self, mat, ent) M.Bind(mat, ent) end,
  })
end

return M
