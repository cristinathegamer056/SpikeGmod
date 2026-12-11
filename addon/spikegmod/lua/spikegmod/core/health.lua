-- Vanilla health, lives and energy chips for Spike players. Pure logic (no GMod API), tested in tests/lua/test_health.lua.
-- Source: Ape Escape (US, SCUS-94423), docs/health_study.md and research/NOTES.md "Health and pickups (vanilla)".
-- EXE = disassembly of research/captures/fossil_field_ram1.bin; MEASURED = research copy, slot 8 (2026-12-09).
-- 1 tick = 1/30 s (logic counter 0x800EC350). Spike = 0x800EC1E0; globals G = 0x800F4350.
local M = {}

M.TICK = 1 / 30
M.MAX_HP = 5                 -- EXE 0x8005E794 Heal: hp = min(hp + n, 5); HP s16 at Spike +0xE8 (0x800EC2C8)
M.INVULN_TICKS = 60          -- EXE 0x8005E6F0 Damage: +0xEA = 0x3C; 0x80066FC8 counts it down 1 per tick
                             -- (MEASURED: 60 ticks after a fall hit). No blink while it runs (MEASURED, see BLINK).
M.BLINK_TICKS = 15           -- EXE 0x80066018: HUD +0x1E = 15; Spike's draw 0x80063A80 skips odd values (1 on/1 off).
                             -- Set only by the bump/knockback handlers (0x80067378.., 0x80067614, 0x80067828), not by
                             -- Damage: after fall damage Spike stayed visible on every sampled tick (MEASURED).
M.HEALTH_PER_HP = 20         -- CHOICE: GMod health = HP * 20 (5 HP = 100), so GMod and other addons see sane values
M.KILL_DAMAGE = 100          -- CHOICE: GMod damage >= this counts as vanilla Damage(5) (strength-0 attack 0x800625F4,
                             -- instant death 0x80072F98); any smaller hit is Damage(1) (attack strength 1-3, hazard)
M.LIVES_START = 5            -- GUESS: the value in research save slot 8 (G+0x13C); a new game's count not checked
M.LIVES_MAX = 100            -- EXE 0x80078AC4: G+0x13C capped at 100
M.CHIPS_PER_LIFE = 100       -- EXE 0x80078B5C: chips (G+0x168) >= 100 -> +1 life, chips - 100
M.RESPAWN_TICKS = 123        -- MEASURED: HP 0 (anim 34) -> respawn with HP 5 (anim 0) = 123 ticks (4.1 s)
M.LIVES_DROP_TICKS = 50      -- MEASURED: lives -1 50 ticks after HP 0
M.LIVES_SHOW_TICKS = 47      -- MEASURED: lives row slides in 47 ticks after the respawn

-- Pickup kinds (EXE Pickup(kind) 0x80078A18, jump table 0x800A5EA8). Sounds: names in builder/soundexport.py.
M.PICKUP = {
  cookie = {kind = 1, sound = "pickup_generic"},       -- Heal(1), sound 122
  life = {kind = 2, sound = "pickup_extra_life"},      -- lives + 1 (max 100), sound 13
  chip = {kind = 3, sound = "pickup_generic", chips = 1},     -- chips + 1, sound 122
  chip_big = {kind = 5, sound = "pickup_generic", chips = 5}, -- chips + 5, sound 122
}

function M.new(now)
  return {hp = M.MAX_HP, invUntil = -math.huge, lives = M.LIVES_START, chips = 0}
end

function M.health_for(hp) return math.max(0, hp) * M.HEALTH_PER_HP end

-- GMod health -> HP (CHOICE): HP is the source of truth, but anything else that changes ply:Health() (health kits,
-- admin tools) is followed: HP = ceil(health / 20), clamped 0..5.
function M.hp_from_health(health)
  local hp = math.ceil((health or 0) / M.HEALTH_PER_HP)
  return math.max(0, math.min(M.MAX_HP, hp))
end

-- Keep st.hp in step with ply:Health() when something outside this module changed it.
function M.sync(st, health)
  if health ~= M.health_for(st.hp) then st.hp = M.hp_from_health(health) end
  return st.hp
end

-- Vanilla damage amount for a GMod hit. fall: EXE 0x80066770 Damage(1); others see M.KILL_DAMAGE.
function M.amount(fall, gmodDamage)
  if fall then return 1 end
  if (gmodDamage or 0) >= M.KILL_DAMAGE then return M.MAX_HP end
  return 1
end

function M.invulnerable(st, now) return now < st.invUntil end

-- One GMod damage event at time now (seconds). info = {fall = bool, amount = GMod damage}.
-- Returns n (HP lost; 0 = blocked) and the new HP.
-- Fall damage ignores the invulnerability (EXE 0x80066770 calls Damage(1) with no +0xEA test); other hits are
-- blocked while it runs (CHOICE following the monkey-attack test 0x80037390: returns at once if +0xEA != 0).
function M.damage(st, now, info)
  if st.hp <= 0 then return 0, st.hp end
  if not info.fall and M.invulnerable(st, now) then return 0, st.hp end
  local n = M.amount(info.fall, info.amount)
  st.hp = math.max(0, st.hp - n)             -- EXE 0x8005E738: hp - n, clamped at 0
  st.invUntil = now + M.INVULN_TICKS * M.TICK
  return n, st.hp
end

function M.heal(st, n)
  st.hp = math.min(M.MAX_HP, st.hp + n)      -- EXE 0x8005E7C0: min(hp + n, 5)
  return st.hp
end

-- Spike draw test for a blink counter value c (EXE 0x80063A80: hidden when c > 0 and c is odd).
function M.blink_visible(c) return not (c > 0 and c % 2 == 1) end

function M.add_lives(st, n)
  st.lives = math.min(M.LIVES_MAX, st.lives + n)
  return st.lives
end

-- Energy chips (EXE 0x80078AE8): chips + n; at 100 -> +1 life (sound 13) and chips - 100.
-- Returns gotLife (bool).
function M.add_chips(st, n)
  local c = st.chips + n
  local life = false
  if c >= M.CHIPS_PER_LIFE then
    M.add_lives(st, 1)
    c = c - M.CHIPS_PER_LIFE
    life = true
  end
  st.chips = c
  return life
end

-- A pickup by name (M.PICKUP). Returns a result {sounds = {...}, life = bool, chips = n, healed = bool}.
-- Sounds in vanilla order: Pickup() plays its own sound first (122, or 13 for a 1-up), then the 100th chip adds 13.
function M.pickup(st, name)
  local p = M.PICKUP[name]
  if not p then return nil end
  local r = {sounds = {p.sound}, life = false, chips = 0, healed = false}
  if name == "cookie" then
    local before = st.hp
    M.heal(st, 1)
    r.healed = st.hp > before
  elseif name == "life" then
    M.add_lives(st, 1)
    r.life = true
  else
    r.chips = p.chips
    if M.add_chips(st, p.chips) then
      r.life = true
      r.sounds[#r.sounds + 1] = "pickup_extra_life"
    end
  end
  return r
end

-- Death (HP 0 -> GMod death): lives - 1. Vanilla game over at 0 lives; the sandbox has none: CHOICE, the count
-- starts again at LIVES_START.
function M.on_death(st)
  st.lives = st.lives - 1
  if st.lives <= 0 then st.lives = M.LIVES_START end
  return st.lives
end

function M.on_spawn(st)
  st.hp = M.MAX_HP
  st.invUntil = -math.huge
  return st.hp
end

return M
