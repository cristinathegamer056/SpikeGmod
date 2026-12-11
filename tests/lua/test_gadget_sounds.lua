-- [helper/sounds2] Per gadget: every sound name its code plays exists in the exported sound list
-- (builder/soundexport.py SOUNDS, parsed from the source: the same table that writes the WAVs and sound_data.lua).
-- Names are collected from the call sites in each gadget's files (Play / LoopStart / SendSounds / sounds(ply, {...}))
-- and from the core modules' sound constants. Also: no gadget starts a sound through CreateSound any more (the
-- Source sound-system path was never heard in game; SoundEvents.LoopStart is the one loop path).
local T = {}

local function read(p)
  local f = assert(io.open(p, "rb"), p)
  local s = f:read("*a"); f:close()
  return s
end

local EXPORTED = {}
for name in read("builder/soundexport.py"):gmatch("\n%s*%('([%w_]+)',%s*'[%w_]+',%s*'[%w_]+',%s*%d+") do
  EXPORTED[name] = true
end

local L = "addon/spikegmod/lua/"
local SV = L .. "spikegmod/input_sv.lua"   -- the server ticks of the slingback, hoop, punch and RC car send some sounds
local FILES = {
  club = {L .. "weapons/spike_club.lua"},
  net = {L .. "weapons/spike_net.lua"},
  radar = {L .. "weapons/spike_radar.lua"},
  slingback = {L .. "weapons/spike_slingback.lua", L .. "entities/spike_slingback_shot.lua", SV},
  hoop = {L .. "weapons/spike_hoop.lua", SV},
  flyer = {L .. "weapons/spike_flyer.lua"},
  punch = {L .. "weapons/spike_punch.lua", SV},
  rccar = {L .. "weapons/spike_rccar.lua", L .. "entities/spike_rccar_car.lua", SV},
  waternet = {L .. "spikegmod/waternet.lua", L .. "entities/spike_waternet_net.lua"},
}

-- quoted names at the sound call sites of a source text
local function callSiteNames(src, out)
  for n in src:gmatch('[%.:]Play%(%s*"([%w_]+)"') do out[n] = true end
  for n in src:gmatch('LoopStart%(%s*"([%w_]+)"') do out[n] = true end
  for list in src:gmatch('SendSounds%([^{}\n]-{([^}]*)}') do
    for n in list:gmatch('"([%w_]+)"') do out[n] = true end
  end
  for list in src:gmatch('[^%w_]sounds%(%s*[%w_]+%s*,%s*{([^}]*)}') do
    for n in list:gmatch('"([%w_]+)"') do out[n] = true end
  end
  return out
end

-- the core modules' sound constants, per gadget
local function coreNames()
  local C = "addon/spikegmod/lua/spikegmod/core/"
  local out = {club = {}, net = {}, radar = {}, slingback = {}, hoop = {}, flyer = {}, punch = {}, rccar = {}, waternet = {}}
  local Rd = dofile(C .. "radar.lua")
  local st = {}
  for _, step in ipairs({{true, 0}, {true, 3}, {false, 0}}) do
    local a = Rd.audio(st, step[1], step[2])
    if a.start then out.radar[a.start] = true end
    for _, n in ipairs(a.stop) do out.radar[n] = true end
  end
  local H = dofile(C .. "hoop.lua")
  local hs = {}
  for _, step in ipairs({{true, true}, {false, false}}) do
    local a = H.audio(hs, step[1], step[2])
    for _, n in ipairs(a.start) do out.hoop[n] = true end
    for _, n in ipairs(a.stop) do out.hoop[n] = true end
  end
  local F = dofile(C .. "flyer.lua")
  out.flyer[F.SOUND_SPIN] = true; out.flyer[F.SOUND_FLY] = true
  local P = dofile(C .. "punch.lua")
  out.punch[P.HIT_SOUND] = true
  local RC = dofile(C .. "rccar.lua")
  for k, v in pairs(RC) do if type(k) == "string" and k:sub(1, 4) == "SND_" then out.rccar[v] = true end end
  bit = bit or {band = function(a, b) return a % (b + 1) end}
  local G = dofile(C .. "gadget_rules.lua")
  for _, n in pairs(G.SLING_SOUNDS) do out.slingback[n] = true end   -- impact / lock / ammo / pull / release by id
  local W = dofile(C .. "waternet.lua")
  out.waternet[W.SOUND] = true
  for _, l in pairs(W.LOOP_SOUNDS) do for _, n in ipairs(l) do out.waternet[n] = true end end
  out.waternet.spike_air_warn = true                       -- spikegmod/waternet.lua airWarn (SE.Play below)
  return out
end

local function eachGadget(fn)
  local core = coreNames()
  local names = {"club", "net", "radar", "slingback", "hoop", "flyer", "punch", "rccar", "waternet"}
  for _, g in ipairs(names) do
    local used = {}
    for k in pairs(core[g] or {}) do used[k] = true end
    for _, p in ipairs(FILES[g]) do callSiteNames(read(p), used) end
    fn(g, used)
  end
end

function T.export_table_parsed()
  local n = 0
  for _ in pairs(EXPORTED) do n = n + 1 end
  assert(n >= 90, n)
  assert(EXPORTED.club_swing and EXPORTED.radar_idle and EXPORTED.waternet_shoot and EXPORTED.swim_stroke_b)
end

-- one test per gadget (the brief: a Lua test per gadget)
for _, g in ipairs({"club", "net", "radar", "slingback", "hoop", "flyer", "punch", "rccar", "waternet"}) do
  T["every_" .. g .. "_sound_is_exported"] = function()
    local found = false
    eachGadget(function(name, used)
      if name ~= g then return end
      found = true
      local missing = {}
      for n in pairs(used) do if not EXPORTED[n] then missing[#missing + 1] = n end end
      table.sort(missing)
      assert(#missing == 0, g .. ": not exported: " .. table.concat(missing, ", "))
    end)
    assert(found)
  end
end

-- gadgets whose sounds come from their code (not only anim events) must name some
function T.gadget_code_names_sounds()
  local need = {radar = 2, slingback = 4, hoop = 2, flyer = 2, punch = 1, rccar = 6, waternet = 6}
  eachGadget(function(g, used)
    local n = 0
    for _ in pairs(used) do n = n + 1 end
    if need[g] then assert(n >= need[g], g .. " names " .. n .. " sounds") end
  end)
end

-- the slingback's id table (impact / lock / ammo) points at exported names too
function T.sling_sound_table_is_exported()
  bit = bit or {band = function(a, b) return a % (b + 1) end}
  local G = dofile("addon/spikegmod/lua/spikegmod/core/gadget_rules.lua")
  for id, n in pairs(G.SLING_SOUNDS) do assert(EXPORTED[n], id .. " -> " .. n) end
end

-- loops go through SoundEvents.LoopStart (PlayFile); CreateSound only stays in sound_events.lua's 'source' fallback
function T.no_gadget_uses_create_sound()
  for g, files in pairs(FILES) do
    for _, p in ipairs(files) do
      if p ~= SV then
      assert(not read(p):find("CreateSound%("), p .. " still calls CreateSound")
      end
    end
  end
end

return T
