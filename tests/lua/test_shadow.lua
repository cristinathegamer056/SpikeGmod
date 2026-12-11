-- core/shadow.lua (vanilla blob shadow, EXE 0x8001F604 / 0x80063E9C / 0x80042DC0) and spikegmod/shadow.lua on stubs.
local S = dofile("addon/spikegmod/lua/spikegmod/core/shadow.lua")
local function eq(a, b, m) if a ~= b then error((m or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local function near(a, b, m) if math.abs(a - b) > 1e-6 then error((m or "") .. " expected " .. b .. " got " .. a, 2) end end
local T = {}

function T.vanilla_sizes()
  eq(S.SPIKE_HALF, 84); eq(S.MONKEY_HALF, 80); eq(S.HEIGHT_DIV, 20)
  near(S.half(S.SPIKE_HALF, 0), 21, "Spike on the ground: 84 PSX = 21 u half, 42 u across")
  near(S.half(S.MONKEY_HALF, 0), 20, "monkey: 80 PSX = 20 u")
end

function T.shrinks_with_height_in_whole_steps()
  -- 20 PSX = 5 GMod units of height take 1 PSX unit (0.25 u) off the half size; vanilla truncates
  near(S.half(84, 4.9), 21, "19.6 PSX up: still 84")
  near(S.half(84, 5), 20.75, "20 PSX up: 83")
  near(S.half(84, 100), 16, "400 PSX up: 84 - 20 = 64")
  near(S.half(84, 419), 0.25, "1676 PSX: 84 - 83 = 1")
  eq(S.half(84, 420), nil, "1680 PSX: 0 -> nothing drawn")
  eq(S.half(80, 400), nil, "monkey gone at 1600 PSX")
end

function T.ground_above_feet_draws_nothing()
  eq(S.half(84, -5), nil, "ground above the feet (vanilla a1 < y)")
  near(S.half(84, -1), 21, "within the trace slack: on the ground")
  eq(S.half(84, nil), nil)
end

function T.reach_covers_the_whole_fade()
  near(S.reach(84), 420 + S.TOLERANCE); near(S.reach(80), 400 + S.TOLERANCE)
end

function T.solve_water_and_no_ground()
  eq(S.solve(84, 100, nil), nil, "no ground in reach")
  eq(S.solve(84, 100, {z = 90, water = true}), nil, "water surface below: vanilla +0x136 = 0")
  near(S.solve(84, 100, {z = 90, water = false}), 20.5, "10 u = 40 PSX up: 82")
end

function T.ledge_offset_only_on_ledge_anims()
  local x, y = S.offset("run", 0); eq(x, 0); eq(y, 0)
  x, y = S.offset("ledge_hang", 0); near(x, -4); near(y, 0)
  x, y = S.offset("ledge_climb", 90); near(x, 0); near(y, -4)
end

function T.gmod_shadow_rule()
  eq(S.gmodShadow(true, true), false, "Spike with the vanilla shadow: GMod's off")
  eq(S.gmodShadow(true, false), true, "switched off: GMod's back")
  eq(S.gmodShadow(false, true), true, "other models keep GMod's")
  eq(S.gmodShadow(true, false, true), false, "helper/rttshadow: a shadow copy casts it instead")
  eq(S.gmodShadow(false, false, false), true)
end

-- ------------------------------------------------------------------------------------------ glue (stubbed)
local V = {}
V.__index = V
local function vec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, V) end
V.__add = function(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
V.__sub = function(a, b) return vec(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__mul = function(a, b) if type(a) == "number" then a, b = b, a end return vec(a.x * b, a.y * b, a.z * b) end

local G = {"SpikeGmod", "CLIENT", "SERVER", "hook", "CreateConVar", "GetConVar", "IsValid", "Vector", "bit", "util",
           "player", "ents", "LocalPlayer", "render", "Material", "file", "MASK_WATER", "MASK_PLAYERSOLID",
           "CurTime", "FCVAR_ARCHIVE", "FCVAR_REPLICATED", "FCVAR_NOTIFY", "BLEND_ONE", "BLENDFUNC_REVERSE_SUBTRACT", "color_white", "game"}

local function ent(t)
  t.shadowCalls = {}
  t.GetPos = function(self) return self.pos end
  t.DrawShadow = function(self, on) self.shadowCalls[#self.shadowCalls + 1] = on end
  t.IsPlayer = function(self) return self.player == true end
  t.IsNPC = function() return false end
  t.IsWeapon = function() return false end
  t.IsDormant = function() return false end
  t.GetNoDraw = function() return false end
  t.Alive = function(self) return self.alive ~= false end
  t.ShouldDrawLocalPlayer = function(self) return self.third ~= false end
  t.GetSequence = function() return 0 end
  t.GetSequenceName = function(self) return self.seq or "idle" end
  t.GetAngles = function() return {y = 0} end
  return t
end

local function withStubs(world, fn)
  local saved = {}
  for _, k in ipairs(G) do saved[k] = _G[k] end
  local hooks, quads, blends = {}, {}, {}
  local ok, err = pcall(function()
    CLIENT, SERVER = true, false
    local clock = 0
    CurTime = function() clock = clock + 1 return clock end
    MASK_WATER, MASK_PLAYERSOLID = 0x10, 0x1
    FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY = 1, 2, 4
    BLEND_ONE, BLENDFUNC_REVERSE_SUBTRACT = 1, 2
    color_white = {}
    bit = {bor = function(a, b) return a + b end, band = function(a, b) return (a % (2 * b) >= b) and b or 0 end}
    Vector = vec
    IsValid = function(e) return e ~= nil end
    hook = {Add = function(n, id, f) hooks[n] = f end}
    CreateConVar = function() end
    GetConVar = function(n) return (world.cvs and world.cvs[n]) or world.cv end
    game = world.map and {GetMap = function() return world.map end} or nil
    file = {Exists = function() return world.tex ~= false end}
    Material = function() return {IsError = function() return false end} end
    render = {SetMaterial = function() end,
              OverrideBlend = function(on, s, d, f) blends[#blends + 1] = {on, f} end,
              DrawQuadEasy = function(p, n, w, h) quads[#quads + 1] = {p = p, n = n, w = w, h = h} end}
    util = {PointContents = function(p) return (world.waterZ and p.z < world.waterZ) and 0x10 or 0 end,
            TraceLine = function(t)
              local gz = world.groundZ
              if world.waterZ and world.waterZ > gz then
                return {Hit = true, HitPos = vec(t.start.x, t.start.y, world.waterZ), HitNormal = vec(0, 0, 1), Contents = 0x10}
              end
              if gz < t.endpos.z then return {Hit = false} end
              return {Hit = true, HitPos = vec(t.start.x, t.start.y, gz), HitNormal = world.normal or vec(0, 0, 1), Contents = 1}
            end}
    player = {GetAll = function() return world.players end}
    ents = {FindByClass = function(c) return world.classes[c] or {} end}
    LocalPlayer = function() return world.players[1] end
    SpikeGmod = {IsSpike = function(p) return p.spike == true end}
    local M = dofile("addon/spikegmod/lua/spikegmod/shadow.lua")
    fn(M, hooks, quads, blends)
  end)
  for _, k in ipairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

function T.glue_spike_gets_a_vanilla_shadow_and_no_gmod_shadow()
  local spike = ent({player = true, spike = true, pos = vec(0, 0, 40)})
  local other = ent({player = true, spike = false, pos = vec(100, 0, 0)})
  local monkey = ent({SpikeMonkey = true, pos = vec(50, 0, 0)})
  local corpse = ent({SpikeCorpse = true, pos = vec(-50, 0, 0)})
  local world = {groundZ = 0, players = {spike, other}, classes = {spike_corpse = {corpse}, ["spike_monkey*"] = {monkey}}}
  withStubs(world, function(M, hooks, quads, blends)
    hooks.Think()
    eq(spike.shadowCalls[1], false, "Spike: GMod shadow off"); eq(#other.shadowCalls, 0, "other model untouched")
    eq(monkey.shadowCalls[1], false); eq(corpse.shadowCalls[1], false)
    hooks.PreDrawTranslucentRenderables(false, false)
    eq(#quads, 3, "Spike, corpse, monkey (not the other model)")
    near(quads[1].w, 38, "Spike 40 u up = 160 PSX: 84 - 8 = 76 PSX = 19 u half")
    near(quads[1].p.z, S.LIFT, "on the ground, lifted"); near(quads[1].p.x, 0)
    near(quads[2].w, 42, "corpse on the ground: 21 u half"); near(quads[3].w, 40, "monkey: 20 u half")
    eq(blends[1][1], true); eq(blends[1][2], BLENDFUNC_REVERSE_SUBTRACT or 2, "screen - texel"); eq(blends[2][1], false)
    hooks.PreDrawTranslucentRenderables(true, false); eq(#quads, 3, "depth pass: nothing")
  end)
end

function T.glue_water_look_view_and_switch()
  local spike = ent({player = true, spike = true, pos = vec(0, 0, 0)})
  local world = {groundZ = -10, waterZ = 5, players = {spike}, classes = {}}
  withStubs(world, function(M, hooks, quads)
    hooks.Think(); eq(spike.shadowCalls[1], false)
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0, "in the water: none")
    world.waterZ = -5; spike.pos = vec(0, 0, 0)
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0, "water surface below: none")
    world.waterZ = nil; spike.third = false
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0, "look view (not drawn): none")
    spike.third = true; spike.alive = false
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0, "dead player: the corpse has it")
    spike.alive = true
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 1)
    world.cv = {GetBool = function() return false end}
    hooks.Think(); eq(spike.shadowCalls[#spike.shadowCalls], true, "switched off: GMod shadow back")
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 1, "and no vanilla one")
  end)
end

function T.glue_no_texture_keeps_gmod_shadow()
  local spike = ent({player = true, spike = true, pos = vec(0, 0, 0)})
  withStubs({groundZ = 0, tex = false, players = {spike}, classes = {}}, function(M, hooks, quads)
    hooks.Think(); eq(#spike.shadowCalls, 0, "never turned off")
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0)
  end)
end

function T.glue_proxy_turns_gmod_shadow_off_and_keeps_it_off()
  -- helper/rttshadow: spike_vanilla_shadow 0 (the new default) + a shadow copy: the player's own shadow off (client),
  -- and put back off when a network update of his effects turned EF_NOSHADOW back on.
  local spike = ent({player = true, spike = true, pos = vec(0, 0, 0)})
  local noshadow = false
  spike.DrawShadow = function(self, on) self.shadowCalls[#self.shadowCalls + 1] = on; noshadow = not on end
  spike.IsEffectActive = function(self, f) return f == 16 and noshadow end
  local world = {groundZ = 0, players = {spike}, classes = {}, cv = {GetBool = function() return false end}}
  local savedEF = EF_NOSHADOW
  EF_NOSHADOW = 16
  local ok, err = pcall(withStubs, world, function(M, hooks, quads)
    local copy = true
    SpikeGmod.ShadowProxy = {OwnShadowOff = function() return copy end}
    hooks.Think(); eq(spike.shadowCalls[1], false, "copy on: own shadow off")
    noshadow = false                                   -- the server's value came back over the network
    M.Sync(spike); eq(spike.shadowCalls[2], false, "re-applied")
    eq(#spike.shadowCalls, 2); M.Sync(spike); eq(#spike.shadowCalls, 2, "no repeat while it holds")
    copy = false; M.Sync(spike); eq(spike.shadowCalls[3], true, "copy off: GMod's back")
    hooks.PreDrawTranslucentRenderables(false, false); eq(#quads, 0, "no vanilla blob with spike_vanilla_shadow 0")
  end)
  EF_NOSHADOW = savedEF
  if not ok then error(err, 0) end
end

function T.glue_level_maps_use_the_blob_by_default()
  -- levels Task 7: on an ae_* map the blob is drawn although spike_vanilla_shadow is 0 (Source puts no RTT shadow on
  -- the level's static props); spike_level_shadow 0 gives the choice back; other maps keep spike_vanilla_shadow.
  local off, on = {GetBool = function() return false end}, {GetBool = function() return true end}
  -- ae_other: a third-party ae_* map is not ours (shadow.lua LEVEL_MAPS): no forced blob, old pre-translucent pass
  for _, c in ipairs({{"ae_fossil_field", on, 1}, {"ae_fossil_field", off, 0}, {"gm_flatgrass", on, 0},
                      {"ae_time_station", on, 1}, {"ae_other", on, 0}}) do
    local spike = ent({player = true, spike = true, pos = vec(0, 0, 0)})
    local world = {groundZ = 0, players = {spike}, classes = {}, map = c[1],
                   cvs = {spike_vanilla_shadow = off, spike_level_shadow = c[2]}}
    withStubs(world, function(M, hooks, quads)
      hooks.PreDrawTranslucentRenderables(false, false)
      local ae = c[1] == "ae_fossil_field" or c[1] == "ae_time_station"
      eq(#quads, ae and 0 or c[3], c[1] .. " pre-translucent pass")
      hooks.PostDrawTranslucentRenderables(false, false)
      -- levels Task 9: ae_* maps draw the blob after the translucent props (the Time Station's mirror floor)
      eq(#quads, c[3], c[1] .. " level cvar " .. tostring(c[2] == on))
    end)
  end
end

return T
