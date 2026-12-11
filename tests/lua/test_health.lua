-- core/health.lua: vanilla HP, invulnerability, pickups, lives (docs/health_study.md).
local H = dofile("addon/spikegmod/lua/spikegmod/core/health.lua")
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. " got " .. tostring(a), 2) end end
local T = {}

function T.vanilla_constants()
  eq(H.MAX_HP, 5); eq(H.INVULN_TICKS, 60); eq(H.TICK, 1 / 30)
  eq(H.LIVES_MAX, 100); eq(H.CHIPS_PER_LIFE, 100); eq(H.RESPAWN_TICKS, 123)
end

function T.spawn_full_and_health_sync()
  local st = H.new()
  eq(st.hp, 5); eq(H.health_for(st.hp), 100)
  eq(H.hp_from_health(100), 5); eq(H.hp_from_health(81), 5); eq(H.hp_from_health(80), 4)
  eq(H.hp_from_health(1), 1); eq(H.hp_from_health(0), 0); eq(H.hp_from_health(250), 5); eq(H.hp_from_health(-5), 0)
  st.hp = 3
  eq(H.sync(st, 60), 3, "in step: unchanged")
  eq(H.sync(st, 85), 5, "a health kit raised GMod health")
end

function T.hit_costs_one_and_starts_invulnerability()
  local st = H.new()
  local n, hp = H.damage(st, 10, {fall = false, amount = 25})
  eq(n, 1); eq(hp, 4)
  assert(H.invulnerable(st, 10 + 1.9), "still invulnerable after 57 ticks")
  assert(not H.invulnerable(st, 10 + 2.0 + 1e-6), "60 ticks = 2 s")
  n = H.damage(st, 11, {fall = false, amount = 25})
  eq(n, 0, "blocked during the invulnerability"); eq(st.hp, 4)
  n = H.damage(st, 12.01, {fall = false, amount = 25})
  eq(n, 1); eq(st.hp, 3)
end

function T.fall_ignores_invulnerability()
  local st = H.new()
  H.damage(st, 0, {fall = false, amount = 10})
  local n = H.damage(st, 0.5, {fall = true, amount = 20})
  eq(n, 1, "EXE 0x80066770 has no +0xEA test"); eq(st.hp, 3)
  eq(H.amount(true, 500), 1, "a fall is always 1 HP")
end

function T.big_hit_is_damage_5_and_clamps_at_zero()
  local st = H.new()
  eq(H.amount(false, 99), 1); eq(H.amount(false, 100), 5)
  local n, hp = H.damage(st, 0, {fall = false, amount = 150})
  eq(n, 5); eq(hp, 0); eq(H.health_for(hp), 0)
  st = H.new(); st.hp = 2
  H.damage(st, 0, {fall = false, amount = 1000})
  eq(st.hp, 0, "hp - n clamped at 0 (EXE 0x8005E73C)")
  eq(H.damage(st, 10, {fall = true}), 0, "no damage when already at 0")
end

function T.heal_caps_at_five()
  local st = H.new(); st.hp = 4
  eq(H.heal(st, 1), 5); eq(H.heal(st, 1), 5)
end

function T.cookie_pickup()
  local st = H.new(); st.hp = 2
  local r = H.pickup(st, "cookie")
  eq(st.hp, 3); assert(r.healed); eq(r.sounds[1], "pickup_generic"); eq(#r.sounds, 1)
  st.hp = 5
  r = H.pickup(st, "cookie")
  eq(st.hp, 5); assert(not r.healed, "taken at full HP too (vanilla Heal clamps)")
end

function T.life_pickup_caps_at_100()
  local st = H.new()
  local r = H.pickup(st, "life")
  eq(st.lives, H.LIVES_START + 1); assert(r.life); eq(r.sounds[1], "pickup_extra_life")
  st.lives = 100
  H.pickup(st, "life"); eq(st.lives, 100)
end

function T.chips_roll_over_into_a_life()
  local st = H.new()
  local r = H.pickup(st, "chip")
  eq(st.chips, 1); eq(r.chips, 1); assert(not r.life)
  st.chips = 97
  r = H.pickup(st, "chip_big")
  eq(st.chips, 2, "97 + 5 = 102 -> 2"); eq(st.lives, H.LIVES_START + 1); assert(r.life)
  eq(r.sounds[1], "pickup_generic"); eq(r.sounds[2], "pickup_extra_life")
  st.chips = 99
  H.pickup(st, "chip"); eq(st.chips, 0)
  eq(H.pickup(st, "nope"), nil)
end

function T.death_and_spawn()
  local st = H.new()
  st.hp = 0
  eq(H.on_death(st), H.LIVES_START - 1)
  st.lives = 1
  eq(H.on_death(st), H.LIVES_START, "no game over in the sandbox (CHOICE)")
  H.damage(st, 0, {fall = false, amount = 1})
  H.on_spawn(st)
  eq(st.hp, 5); assert(not H.invulnerable(st, 0))
end

function T.blink_rule()
  -- EXE 0x80063A80: Spike hidden when the counter is > 0 and odd; 15 ticks from 0x80066018
  local shown = 0
  for c = H.BLINK_TICKS, 0, -1 do if H.blink_visible(c) then shown = shown + 1 end end
  eq(shown, 8); assert(H.blink_visible(0)); assert(not H.blink_visible(15)); assert(H.blink_visible(14))
end

return T
