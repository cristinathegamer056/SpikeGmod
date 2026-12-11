-- helper/poundnet: the ground pound's gadget body (vanilla: every gadget set's event list has anim 23 frame 0; the
-- Time Net's is a catch body, every other gadget's a long-stun body). Pure rules (core/gadget_rules.lua), the hit test
-- (spikegmod/catch.lua) on small stubs, and the per-tick wiring (spikegmod/input_sv.lua) on tests/lua/tb_stubs.lua.
local T = {}
local L = "addon/spikegmod/lua/spikegmod/"
local G = dofile(L .. "core/gadget_rules.lua")

local function near(a, b) return math.abs(a - b) < 1e-6 end

-- ------------------------------------------------------------------ pure rules
function T.test_pound_volumes_are_the_vanilla_records()
  -- net record 0x8012D15C: (0, -16, 0) x 8 = 128 up, r 0x19 x 8 = 200 PSX; club 0x8012C2C8: feet, r 200, 0x0734
  assert(near(G.POUND_NET.up, 32) and near(G.POUND_NET.r, 50) and G.POUND_NET.fwd == 0)
  assert(near(G.POUND_CLUB.up, 0) and near(G.POUND_CLUB.r, 50) and G.POUND_CLUB.fwd == 0)
  assert(G.ATTACK.pound_club == 0x0734 and G.club_effect("pound_club") == "long_stun")
  assert(G.attack_effect(0x0734) == "long_stun")
  assert(G.VOL.pound_net[1] == G.POUND_NET and G.VOL.pound_club[1] == G.POUND_CLUB)
  assert(near(G.reach("net", "pound_net"), 66) and near(G.reach("club", "pound_club"), 66))
  -- the old effects are unchanged
  assert(G.club_effect("spin") == "flinch" and G.club_effect("club_f5") == "stun" and G.club_effect(nil) == "stun")
end

function T.test_pound_volume_by_gadget()
  local k, v = G.pound_volume("net")
  assert(k == "net" and v == "pound_net")
  for _, g in ipairs({"club", "sling", "radar", "hoop", "flyer", "rccar", "punch"}) do
    k, v = G.pound_volume(g)
    assert(k == "club" and v == "pound_club", g)          -- every other set has the 0x0734 record
  end
  assert(G.pound_volume(nil) == nil, "no gadget: the main set has no anim-23 event")
  assert(G.pound_live("pound_fall"))
  for _, a in ipairs({"pound_start", "pound", "pound_land", "pound_hurt", "jump", "idle"}) do
    assert(not G.pound_live(a), a)                       -- anims 21 / 22 / 69 / 24 carry no hit event
  end
end

local function monkeyTg(x, y, z)
  local b = G.monkey_body({x = x, y = y, z = z})
  return {mins = {x = b.x, y = b.y, z = b.z}, maxs = {x = b.x, y = b.y, z = b.z}, radius = b.r, halfH = b.halfH,
          centerZ = b.z}
end
local function sw(z) return {x = 0, y = 0, eyeZ = (z or 0) + 44, feetZ = z or 0, fx = 1, fy = 0} end

function T.test_net_pound_reach_all_round_and_below()
  local vol = G.VOL.pound_net
  -- horizontal: < 50 + 16 = 66 u, any side (no facing offset)
  for _, p in ipairs({{60, 0}, {-60, 0}, {0, 60}, {0, -60}, {40, 40}}) do
    assert(G.in_reach(sw(0), monkeyTg(p[1], p[2], 0), "net", vol), p[1] .. "," .. p[2])
  end
  assert(not G.in_reach(sw(0), monkeyTg(70, 0, 0), "net", vol), "outside 66 u")
  assert(not G.in_reach(sw(0), monkeyTg(150, 0, 0), "net", vol))
  -- vertical: body centre 32 up vs monkey centre 32 up: gap < 50 + 32 = 82 u (Spike falling onto a monkey)
  assert(G.in_reach(sw(80), monkeyTg(0, 0, 0), "net", vol), "Spike 80 u above, monkey under him")
  assert(not G.in_reach(sw(90), monkeyTg(0, 0, 0), "net", vol), "still too high")
end

function T.test_club_pound_reach_at_the_feet()
  local vol = G.VOL.pound_club
  assert(G.in_reach(sw(0), monkeyTg(60, 0, 0), "club", vol))
  assert(G.in_reach(sw(0), monkeyTg(0, -60, 0), "club", vol), "behind / beside too")
  assert(not G.in_reach(sw(0), monkeyTg(70, 0, 0), "club", vol))
  -- body at the feet (128 PSX below the net's): gap |feet - (monkey feet + 32)| < 82 -> Spike's feet up to 114 u
  -- above the monkey's (the net's: 82 u)
  assert(G.in_reach(sw(110), monkeyTg(0, 0, 0), "club", vol))
  assert(not G.in_reach(sw(120), monkeyTg(0, 0, 0), "club", vol))
  assert(not G.in_reach(sw(110), monkeyTg(0, 0, 0), "net", G.VOL.pound_net), "the net's body is higher")
end

-- ------------------------------------------------------------------ catch.lua on small stubs
local VEC = {}
VEC.__index = VEC
local function V(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VEC) end
VEC.__add = function(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end
VEC.__sub = function(a, b) return V(a.x - b.x, a.y - b.y, a.z - b.z) end
VEC.__div = function(a, b) return V(a.x / b, a.y / b, a.z / b) end
function VEC:Length() return math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2) end
function VEC:Distance(o) return (self - o):Length() end
local E = {}
E.__index = E
function E:IsValid() return not self.removed end
function E:GetPos() return self.pos end
function E:IsPlayer() return self.isPlayer == true end
function E:Alive() return self.alive ~= false end
function E:EyePos() return self.pos + V(0, 0, 44) end
function E:EyeAngles() return {y = 0} end
function E:WorldSpaceAABB() return self.pos + V(-16, -16, 0), self.pos + V(16, 16, 64) end
function E:WorldSpaceCenter() return self.pos + V(0, 0, 32) end
function E:GetCaught() return self.caught == true end
function E:Catch() if self.caught then return false end self.caught = true; self.removed = true; return true end
function E:Stun() self.stuns = (self.stuns or 0) + 1 end
function E:StunLong() self.longs = (self.longs or 0) + 1 end
function E:Flinch() self.flinches = (self.flinches or 0) + 1 end
function E:GetNWInt(k, d) return (self.nw or {})[k] or d end
function E:SetNWInt(k, v) self.nw = self.nw or {}; self.nw[k] = v end

local W
local function setup()
  W = {ents = {}, now = 10}
  Vector = V
  Angle = function(_, y)
    return {Forward = function() local a = math.rad(y) return V(math.cos(a), math.sin(a), 0) end}
  end
  IsValid = function(e) return type(e) == "table" and e.IsValid ~= nil and e:IsValid() end
  CurTime = function() return W.now end
  MASK_SHOT = 1
  GetConVar = function() return {GetBool = function() return false end} end
  hook = {Add = function() end}
  timer = {Create = function() end, Remove = function() end, Simple = function() end}
  EffectData = function() return {SetOrigin = function() end, SetMagnitude = function() end} end
  util = {Effect = function() end, TraceLine = function() return {Hit = false} end}
  ents = {FindInSphere = function(c, r)
    local o = {}
    for _, e in ipairs(W.ents) do if not e.removed and e:GetPos():Distance(c) <= r + 64 then o[#o + 1] = e end end
    return o
  end}
  SpikeGmod = {GadgetRules = G}
  dofile(L .. "catch.lua")
  W.ply = setmetatable({isPlayer = true, pos = V(0, 0, 0)}, E)
  W.ents[#W.ents + 1] = W.ply
  return W
end
local function monkey(x, y, z)
  local m = setmetatable({SpikeMonkey = true, pos = V(x, y, z or 0)}, E)
  W.ents[#W.ents + 1] = m
  return m
end

function T.test_net_pound_catches_through_the_catch_path()
  setup()
  local inside, outside = monkey(40, 0), monkey(150, 0)
  W.ply.pos = V(0, 0, 60)                                 -- falling: 60 u above the monkey's feet
  local done = {}
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "pound_net", done = done})
  assert(inside.caught == true, "caught (ENT:Catch: capture effect, scoring, Monkey Hunt counting)")
  assert(not outside.caught, "150 u away: missed")
  assert(W.ply:GetNWInt("MonkeyCatches", 0) == 1, "the catch counter")
  assert(inside.stuns == nil and inside.longs == nil, "the net never stuns")
  SpikeGmod.Catch.HitTest(W.ply, "net", {yaw = 0, vol = "pound_net", done = done})
  assert(W.ply:GetNWInt("MonkeyCatches", 0) == 1, "counted once")
end

function T.test_club_pound_long_stuns()
  setup()
  local m, far = monkey(0, 50), monkey(90, 0)
  SpikeGmod.Catch.HitTest(W.ply, "club", {yaw = 0, vol = "pound_club", done = {}})
  assert(m.longs == 1 and m.stuns == nil and not m.caught, "long stun (0x0734), not the swing stun")
  assert(far.longs == nil and far.stuns == nil)
end

-- ------------------------------------------------------------------ input_sv.lua: every tick of the fall
local Stubs = dofile("tests/lua/tb_stubs.lua")

local function setupIn(anim)
  local Wd = Stubs.install("sv")
  SpikeGmod.Gesture = dofile(L .. "core/gesture.lua")
  SpikeGmod.Swing = dofile(L .. "core/swing.lua")
  SpikeGmod.Controls = dofile(L .. "core/controls.lua")
  SpikeGmod.CamCtl = dofile(L .. "core/cam_ctl.lua")
  SpikeGmod.GadgetRules = G
  SpikeGmod.GestureOn = function() return true end
  local state = {anim = anim}
  SpikeGmod.Movement = {State = function() return {anim = state.anim, class = 11, face = 0} end,
                        FacingYaw = function() return 0 end}
  local hits = {}
  SpikeGmod.Catch = {HitTest = function(ply, kind, opts) hits[#hits + 1] = {kind = kind, opts = opts} end}
  util = {AddNetworkString = function() end}
  net = {Receive = function() end, ReadUInt = function() return 0 end, ReadFloat = function() return 0 end}
  bit = bit or require("bit")
  RealTime = function() return Wd.clock end
  local IN = dofile(L .. "input_sv.lua")
  local p = Wd.add_player("tb_a", true)
  p.model = SpikeGmod.MODELS.spike
  local mt = getmetatable(p)
  mt.SetNWString = function(s, k, v) s.nw[k] = v end
  mt.SetNWInt, mt.SetNWFloat, mt.SetNWBool = mt.SetNWString, mt.SetNWString, mt.SetNWString
  mt.GetNWBool = function(s, k, d) local v = s.nw[k] if v == nil then return d end return v end
  mt.Crouching = function() return false end
  p.eye = Angle(0, 90, 0)
  return Wd, IN, p, hits, state
end
local function ticks(Wd, n) for _ = 1, n do Wd.tick(1 / 30 + 1e-6) end end

function T.test_tick_net_pound_tests_the_catch_body_every_fall_tick()
  local Wd, _, p, hits, state = setupIn("pound")
  p:Give("spike_net")
  ticks(Wd, 3)
  assert(#hits == 0, "anim 22: no event")
  state.anim = "pound_fall"
  ticks(Wd, 4)
  assert(#hits == 4, #hits)
  for _, h in ipairs(hits) do
    assert(h.kind == "net" and h.opts.vol == "pound_net" and h.opts.done == hits[1].opts.done)
  end
  state.anim = "pound_land"
  ticks(Wd, 3)
  assert(#hits == 4, "anim 69: no event")
  state.anim = "pound_fall"                               -- the next pound: a fresh target set
  ticks(Wd, 1)
  assert(#hits == 5 and hits[5].opts.done ~= hits[1].opts.done)
end

function T.test_tick_other_gadgets_get_the_long_stun_body()
  for _, cls in ipairs({"spike_club", "spike_slingback", "spike_radar", "spike_hoop"}) do
    local Wd, _, p, hits = setupIn("pound_fall")
    p:Give(cls)
    ticks(Wd, 3)                                        -- (the stub's first tick starts the 30 Hz clock)
    assert(#hits >= 2, cls .. " " .. #hits)
    assert(hits[1].kind == "club" and hits[1].opts.vol == "pound_club", cls)
  end
end

function T.test_tick_no_gadget_no_body()
  local Wd, _, _, hits = setupIn("pound_fall")
  ticks(Wd, 5)
  assert(#hits == 0)
end

return T
