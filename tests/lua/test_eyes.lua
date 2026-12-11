-- core/eyes.lua (vanilla eye frames, EXE 0x80067AF0) and spikegmod/eyes.lua (the SpikeEyes material proxy) on stubs.
local E = dofile("addon/spikegmod/lua/spikegmod/core/eyes.lua")
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

function T.vanilla_constants()
  eq(E.PERIOD, 120); eq(E.TICK, 1 / 30)
  eq(E.U[0], 64 / 256); eq(E.U[1], 128 / 256); eq(E.U[2], 192 / 256)
  eq(E.START, E.OPEN)
end

function T.pick_by_counter()
  eq(E.pick(0), E.OPEN); eq(E.pick(114), E.HALF); eq(E.pick(116), E.CLOSED); eq(E.pick(118), E.HALF)
  for _, c in ipairs({1, 50, 113, 115, 117, 119}) do eq(E.pick(c), E.KEEP, "c=" .. c) end
  eq(E.pick(240), E.OPEN); eq(E.pick(120 * 7 + 116), E.CLOSED)
end

function T.blink_sequence_over_one_period()
  -- frame after each tick 0..239 from the start frame: open until 113, then 2 half, 2 closed, 2 half, open at 120
  local st = E.new(); local seq = {}
  for c = 0, 239 do seq[c] = E.update(st, c, {}) end
  for c = 0, 113 do eq(seq[c], E.OPEN, "c=" .. c) end
  eq(seq[114], E.HALF); eq(seq[115], E.HALF); eq(seq[116], E.CLOSED); eq(seq[117], E.CLOSED)
  eq(seq[118], E.HALF); eq(seq[119], E.HALF); eq(seq[120], E.OPEN); eq(seq[234], E.HALF); eq(seq[236], E.CLOSED)
  local closed = 0
  for c = 0, 119 do if seq[c] ~= E.OPEN then closed = closed + 1 end end
  eq(closed, 6, "6 of 120 ticks (0.2 s every 4 s)")
end

function T.dead_is_half_closed_and_sticks_until_the_next_open_tick()
  local st = E.new()
  eq(E.update(st, 10, {hp = 5}), E.OPEN)
  eq(E.update(st, 11, {hp = 0}), E.HALF, "HP <= 0 -> 1 every tick")
  eq(E.update(st, 50, {hp = -1}), E.HALF)
  eq(E.update(st, 51, {hp = 5}), E.HALF, "the VRAM copy stays: still half after the respawn")
  eq(E.update(st, 113, {hp = 5}), E.HALF)
  eq(E.update(st, 119, {hp = 5}), E.HALF)
  eq(E.update(st, 120, {hp = 5}), E.OPEN, "c % 120 = 0 opens")
end

function T.overrides_order()
  eq(E.pick(116, {hud_off = true, hp = 0}), E.OPEN, "0x800F5AA0 first")
  eq(E.pick(5, {hp = 0, special = true}), E.HALF, "HP before the special case")
  eq(E.pick(5, {special = true}), E.CLOSED)
end

function T.skipped_ticks_are_run_and_long_gaps_capped()
  local a, b = E.new(), E.new()
  E.update(a, 100, {}); E.update(b, 100, {})
  for c = 101, 117 do E.update(a, c, {}) end
  eq(E.update(b, 117, {}), E.update(a, 117, {}), "a jump of 17 ticks = 17 single ticks")
  eq(b.frame, E.CLOSED)
  eq(E.update(b, 120 * 900 + 115, {}), E.HALF, "after a long gap: the last period decides")
  eq(E.update(b, 50, {}), E.HALF, "time going back changes nothing")
end

function T.first_sight_matches_a_spike_seen_all_along()
  for _, c in ipairs({5, 114, 115, 116, 117, 118, 119, 120, 1000}) do
    local seen = E.new(); for k = c - 300, c do E.update(seen, k, {}) end
    eq(E.update(E.new(), c, {}), seen.frame, "c=" .. c)
  end
end

-- spikegmod/eyes.lua with GMod stubs
local G = {"SpikeGmod", "CLIENT", "SERVER", "IsValid", "CurTime", "Matrix", "Vector", "include", "matproxy"}
local function load()
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local reg = {}
  local ok, res = pcall(function()
    CLIENT, SERVER = true, false
    IsValid = function(e) return e ~= nil and e.valid ~= false end
    CurTime = function() return 0 end
    Vector = function(x, y, z) return {x = x, y = y, z = z} end
    Matrix = function() return {SetTranslation = function(self, v) self.t = v end} end
    matproxy = {Add = function(t) reg[t.name] = t end}
    SpikeGmod = {Eyes = E}
    local M = dofile("addon/spikegmod/lua/spikegmod/eyes.lua")
    return {M = M, reg = reg}
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(res, 0) end
  return res
end

local function player(alive, hp)
  return {valid = true, IsPlayer = function() return true end, Alive = function() return alive end,
          GetNWInt = function(_, k, d) if k == "SpikeHP" and hp then return hp end return d end}
end

function T.proxy_registered_and_sets_the_transform()
  local L = load()
  assert(L.reg.SpikeEyes, "SpikeEyes proxy registered")
  local IsValid0 = _G.IsValid
  _G.IsValid = function(e) return e ~= nil and e.valid ~= false end
  local mat = {SetMatrix = function(self, k, m) self[k] = m end}
  local ply = player(true, 5)
  local saveCT, saveM, saveV = _G.CurTime, _G.Matrix, _G.Vector
  _G.Vector = function(x, y, z) return {x = x, y = y, z = z} end
  _G.Matrix = function() return {SetTranslation = function(self, v) self.t = v end} end
  _G.CurTime = function() return 116 / 30 end
  L.reg.SpikeEyes.bind(L.reg.SpikeEyes, mat, ply)
  eq(mat["$basetexturetransform"].t.x, E.U[E.CLOSED], "tick 116: closed")
  _G.CurTime = function() return 130 / 30 end
  L.reg.SpikeEyes.bind(L.reg.SpikeEyes, mat, ply)
  eq(mat["$basetexturetransform"].t.x, E.U[E.OPEN], "tick 130: open")
  L.reg.SpikeEyes.bind(L.reg.SpikeEyes, mat, nil)
  eq(mat["$basetexturetransform"].t.x, E.U[E.OPEN], "no entity: the shared cycle")
  _G.CurTime, _G.Matrix, _G.Vector = saveCT, saveM, saveV; _G.IsValid = IsValid0
end

function T.proxy_reads_dead_players_and_their_ragdolls()
  local L = load()
  local IsValid0 = _G.IsValid
  _G.IsValid = function(e) return e ~= nil and e.valid ~= false end
  local M = L.M
  eq(M.Opts(player(false, 5)).hp, 0, "dead player")
  eq(M.Opts(player(true, 0)).hp, 0, "HP 0 (vanilla health)")
  eq(M.Opts(player(true, 3)).hp, 3)
  eq(M.Opts(player(true, nil)).hp, nil, "health not managed: blink only")
  local owner = player(false)
  eq(M.Opts({valid = true, GetRagdollOwner = function() return owner end}).hp, 0, "a dead player's ragdoll")
  eq(M.Opts({valid = true, GetRagdollOwner = function() return nil end}).hp, nil, "a Spike prop / ragdoll")
  eq(M.FrameFor(player(false, 0), 5 / 30), E.HALF, "dead: half-closed")
  _G.IsValid = IsValid0
end

-- helper/death: the vanilla death body (entities/spike_corpse.lua, ENT.SpikeCorpse) is a dead Spike: HP 0
function T.proxy_reads_spike_corpse_as_dead()
  local L = load()
  local IsValid0 = _G.IsValid
  _G.IsValid = function(e) return e ~= nil and e.valid ~= false end
  local corpse = {valid = true, SpikeCorpse = true}
  eq(L.M.Opts(corpse).hp, 0, "spike_corpse = HP 0")
  eq(L.M.FrameFor(corpse, 5 / 30), E.HALF, "corpse: half-closed")
  eq(L.M.FrameFor(corpse, 116 / 30), E.HALF, "no blink on the corpse")
  _G.IsValid = IsValid0
end

function T.monkey_eyes_by_type()
  -- byte table 0x800AEBF8 indexed by type >> 6 (EXE 0x8003A2CC..0x8003A308)
  eq(E.monkey_eye_model(0x00), 1, "red, armed fighter: angry")
  eq(E.monkey_eye_model(0x40), 2, "blue, runner: sleepy")
  eq(E.monkey_eye_model(0x80), 0, "yellow, normal: plain")
  eq(E.monkey_eye_model(0xC0), 2, "timid: sleepy")
  eq(E.monkey_eye_model(0x100), 3, "green: 3-D glasses")
  eq(E.monkey_eye_model(0x140), 4, "dark grey: sunglasses")
  eq(E.monkey_eye_model(0x180), 0)
  eq(E.monkey_eye_model(nil), 0, "no type yet: the normal monkey (0x80)")
  eq(E.MONKEY_EYE_BODYGROUP, "eyes")
end

function T.monkey_profiles_get_their_eyes()
  local saved = SpikeGmod
  SpikeGmod = nil
  local ok, B = pcall(dofile, "addon/spikegmod/lua/spikegmod/core/monkey_brain.lua")
  SpikeGmod = saved
  if not ok then error(B) end
  local want = {gunner = 1, runner = 2, bomber = 3, brawler = 4, pistol = 0, thrower = 0, fossil_0 = 0, fossil_3 = 2}
  for name, m in pairs(want) do
    local p = B.PROFILES[name]
    assert(p, "profile " .. name)
    eq(E.monkey_eye_model(p.type), m, name)
  end
end

return T
