-- Stub of the GMod API used by the DEV test bridge (devtools/testbridge/lua/spikegmod_dev/tb_game.lua).
-- S.install(realm, opts) sets the globals and returns a world table to steer the fake game.
-- opts.files = {read = fn(path, where) -> text|nil, write = fn(path, text)} replaces the in-memory filesystem.
local S = {}
local DEV = "devtools/testbridge/lua/"

local VEC, ANG = {}, {}
VEC.__index, ANG.__index = VEC, ANG
local function mkvec(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VEC) end
local function mkang(p, y, r) return setmetatable({p = p or 0, y = y or 0, r = r or 0}, ANG) end
function VEC.Length2D(v) return math.sqrt(v.x * v.x + v.y * v.y) end
VEC.__add = function(a, b) return mkvec(a.x + b.x, a.y + b.y, a.z + b.z) end

local ENT = {}
ENT.__index = ENT
function ENT:EntIndex() return self.idx end
function ENT:GetClass() return self.class end
function ENT:GetPos() return self.pos end
function ENT:SetPos(v) self.pos = v end
function ENT:GetVelocity() return self.vel or mkvec() end
function ENT:SetLocalVelocity(v) self.vel = v end
function ENT:GetAngles() return self.ang or mkang() end
function ENT:SetAngles(a) self.ang = a end
function ENT:GetModel() return self.model end
function ENT:SetModel(m) self.model = m end
function ENT:GetSequence() return 0 end
function ENT:GetSequenceName() return self.seqname or "idle" end
function ENT:GetCycle() return 0.5 end
function ENT:GetPlaybackRate() return 1 end
function ENT:IsPlayer() return self.isPlayer == true end
function ENT:IsValid() return not self.removed end
function ENT:Remove() self.removed = true end
function ENT:Spawn() self.spawned = (self.spawned or 0) + 1; self.alive = true end
function ENT:Activate() end
-- player methods
function ENT:IsBot() return self.bot == true end
function ENT:Nick() return self.name end
function ENT:UserID() return self.idx + 100 end
function ENT:Alive() return self.alive ~= false end
function ENT:EyeAngles() return self.eye or mkang() end
function ENT:SetEyeAngles(a) self.eye = a end
function ENT:EyePos() return self.pos + mkvec(0, 0, 44) end
function ENT:OnGround() return true end
function ENT:IsFrozen() return self.frozen == true end
function ENT:Health() return 100 end
function ENT:GetMoveType() return 2 end
function ENT:WaterLevel() return 0 end
function ENT:GetActiveWeapon() return self.wep or setmetatable({removed = true}, ENT) end
function ENT:GetHull() return mkvec(-12, -12, 0), mkvec(12, 12, 50) end
function ENT:GetViewOffset() return mkvec(0, 0, 44) end
function ENT:GetNWInt(k, d) return (self.nw or {})[k] or d end
function ENT:GetNWString(k, d) return (self.nw or {})[k] or d end
function ENT:GetNWFloat(k, d) return (self.nw or {})[k] or d end
function ENT:Give(c) self.wep = setmetatable({class = c, idx = 900}, ENT); return self.wep end
function ENT:SelectWeapon() end
function ENT:Kick(r) self.kicked = r; self.removed = true end
function ENT:Kill() self.alive = false end
function ENT:KillSilent() self.alive = false end

local CMD = {}
CMD.__index = CMD
function CMD:ClearMovement() self.fwd, self.side, self.up = 0, 0, 0 end
function CMD:ClearButtons() self.buttons = 0 end
function CMD:SetForwardMove(v) self.fwd = v end
function CMD:SetSideMove(v) self.side = v end
function CMD:SetUpMove(v) self.up = v end
function CMD:SetButtons(b) self.buttons = b end
function CMD:SetViewAngles(a) self.view = a end
S.newcmd = function() return setmetatable({}, CMD) end

function S.install(realm, opts)
  opts = opts or {}
  local W = {game = {}, data = {}, hooks = {}, ents = {}, prints = {}, timers = {}, clock = 1000, ctime = 50,
             maxplayers = opts.maxplayers or 4, captures = 0, capture_data = "JPEGDATA", cvar = 1, globals = {}}
  SERVER, CLIENT = realm == "sv", realm == "cl"
  Vector, Angle = mkvec, mkang
  isvector = function(v) return getmetatable(v) == VEC end
  isangle = function(v) return getmetatable(v) == ANG end
  isentity = function(v) return getmetatable(v) == ENT end
  IsValid = function(e) return e ~= nil and type(e) == "table" and e.IsValid ~= nil and e:IsValid() end
  MsgN = function(...) W.prints[#W.prints + 1] = table.concat({...}, " ") end
  SysTime = function() return W.clock end
  CurTime = function() return W.ctime end
  AddCSLuaFile = function() end
  include = function(f) return dofile(DEV .. f) end
  CreateConVar = function() return {GetInt = function() return W.cvar end} end
  GetConVar = function(n) if n == "fps_max_nofocus" then return {GetString = function() return "30" end} end end
  ConVarExists = function(n) return n == "spike_pvp" end
  IsConCommandBlocked = function(n) return n == "exec" or n == "fps_max_nofocus" end
  CompileString = function(code, name)
    local f, err = loadstring(code, name)
    return f or err
  end
  SetGlobalString = function(k, v) W.globals[k] = v end
  GetGlobalString = function(k, d) return W.globals[k] or d end
  local files = opts.files
  file = {
    Read = function(p, where)
      if files then return files.read(p, where) end
      if where == "GAME" then return W.game[p] end
      return W.data[p]
    end,
    Write = function(p, t) if files then files.write(p, t) else W.data[p] = t end end,
    CreateDir = function() end,
    Open = function(p, mode, where)
      assert(mode == "wb" and where == "DATA", "stub file.Open supports wb/DATA only")
      local buf = {}
      return {Write = function(_, d) buf[#buf + 1] = d end,
              Close = function() file.Write(p, table.concat(buf)) end}
    end,
  }
  hook = {Add = function(ev, name, fn) W.hooks[ev] = W.hooks[ev] or {}; W.hooks[ev][name] = fn end}
  timer = {Simple = function(_, fn) W.timers[#W.timers + 1] = fn end}
  game = {
    GetMap = function() return "gm_flatgrass" end, MaxPlayers = function() return W.maxplayers end,
    SinglePlayer = function() return false end, IsDedicated = function() return false end,
    ConsoleCommand = function(l) W.console = (W.console or "") .. l end,
  }
  navmesh = {IsLoaded = function() return false end}
  local function players()
    local o = {}
    for _, e in ipairs(W.ents) do if e.isPlayer and not e.removed then o[#o + 1] = e end end
    return o
  end
  function W.add_player(name, bot)
    local p = setmetatable({idx = #W.ents + 1, isPlayer = true, bot = bot, name = name, class = "player",
                            pos = mkvec(0, 0, 0), model = "models/player/kleiner.mdl", nw = {}}, ENT)
    W.ents[#W.ents + 1] = p
    return p
  end
  function W.add_ent(class, fields)
    local e = setmetatable({idx = #W.ents + 1, class = class, pos = mkvec(0, 0, 0), nw = {}}, ENT)
    for k, v in pairs(fields or {}) do e[k] = v end
    W.ents[#W.ents + 1] = e
    return e
  end
  player = {
    GetAll = players,
    CreateNextBot = function(name) return W.add_player(name, true) end,
  }
  Entity = function(i) return W.ents[i] or setmetatable({removed = true}, ENT) end
  ents = {
    GetAll = function() local o = {} for _, e in ipairs(W.ents) do if not e.removed then o[#o + 1] = e end end return o end,
    FindByClass = function(c) local o = {} for _, e in ipairs(W.ents) do if e.class == c then o[#o + 1] = e end end return o end,
    Create = function(c) return W.add_ent(c) end,
  }
  ScrW, ScrH = function() return 1280 end, function() return 720 end
  render = {Capture = function(t) W.captures = W.captures + 1; W.last_capture = t; return W.capture_data end}
  LocalPlayer = function() local p = players()[1]; return p end
  SpikeGmod = {MODELS = {spike = "models/spikegmod/spike.mdl"}, ContentOK = true,
               IsSpike = function(p) return p.model == "models/spikegmod/spike.mdl" end}
  -- GMod IN_* globals
  IN_ATTACK, IN_JUMP, IN_WALK, IN_SPEED = 1, 2, 262144, 131072

  function W.run(ev, ...)
    local last
    for _, fn in pairs(W.hooks[ev] or {}) do
      local r = fn(...)
      if r ~= nil then last = r end
    end
    return last
  end
  -- advance real and game time and run Think
  function W.tick(dt)
    dt = dt or 0.1
    W.clock, W.ctime = W.clock + dt, W.ctime + dt
    W.run("Think")
  end
  function W.flush_timers() local t = W.timers; W.timers = {}; for _, f in ipairs(t) do f() end end
  return W
end

S.SESSION = "abcdef01"

-- Helpers to talk the protocol in tests.
function S.enable(W, J, extra)
  local t = {session = S.SESSION}
  for k, v in pairs(extra or {}) do t[k] = v end
  W.game["spikegmod_tb/enable.txt"] = J.encode(t)
end

function S.send(W, J, seq, realm, op, args)
  W.game[string.format("spikegmod_tb/cmd_%s_%06d.txt", S.SESSION, seq)] =
    J.encode({session = S.SESSION, seq = seq, realm = realm, op = op, args = args or {}})
end

function S.result(W, J, seq)
  local t = W.data[string.format("spikegmod_test/res_%s_%06d.txt", S.SESSION, seq)]
  return t and J.decode(t) or nil
end

function S.load(realm, opts)
  local W = S.install(realm, opts)
  local TB = dofile(DEV .. "spikegmod_dev/tb_game.lua")
  return W, TB
end

return S
