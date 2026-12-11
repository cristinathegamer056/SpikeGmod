# Death and game over: vanilla study and our implementation (helper/death, 2026-12-10)

Sources. EXE = static disassembly of the Fossil Field RAM dump (research/captures/fossil_field_ram1.bin, main EXE
0x80010000-0x800B5000; wt/health-scratch/all.asm). GAME DATA = disc entry 8 (loaded verbatim at 0x80103000; the
same bytes are in the RAM dump). MEASURED values are from docs/health_study.md. The research copy was not run.
Spike = 0x800EC1E0; G = 0x800F4350 (0x800EC350 + 0x8000).

## 1. Vanilla
| What | Value | Source |
|---|---|---|
| Trigger | Spike's tick: HP (+0xE8) <= 0 -> 0x80062BA8 | EXE 0x800623E0 |
| Death anim | unless the posture class (+0x70 & 0xF0) is already 0xE0: SetAnim(34) | EXE 0x80062BBC |
| In water | 0x80066094: +0x138 >> 12 == 1 (water volume, the swim test) -> SetAnim(73) instead | EXE |
| Jingle | 0x80011F6C(13 or 15) by tick parity: a CD track (music, not ported) | EXE 0x80062BCC |
| Chain | rows 34 -> 35, 35 -> 35, 73 -> 74, 74 -> 74 (cond 30 = anim ended): the last pose is held | GAME DATA +0x276CC |
| Lengths | 34 = 50 frames, 35 = 1, 73 = 69, 74 = 1; all class 0xE (dead); one frame per tick | GAME DATA +0x2745C |
| Scene | 0x8005D890: Spike anim 35, 74 or 45 -> scene mode 10 | EXE |
| Lives | mode 10 (0x8005D63C): lives (G+0x13C) - 1; 0 left -> mode 9 (game over), else mode 11 (restart) | EXE |
| Timing | lives - 1 50 ticks after HP 0, respawn 123 ticks after HP 0 | MEASURED (health_study) |
| Anim 45 | strength-0 hit (Damage(5) + anim 45, 0x800625F4): class 0xE, loops (row 45 -> 45), also ends the life | EXE + GAME DATA |

- **Camera.** The camera tick (0x800495F4) and the rig code (0x80046000-0x8004C000) have no case for anims 34/35/73/74
  or for HP: a static search for reads of Spike +0x5E / +0x70 / +0xE8 there finds only anim 45 (0x8004A490,
  0x8004A88C) and the gadget anims (128+). So the normal follow camera keeps running on the motionless Spike.
- **Game over.** There is no separate in-level "game over" animation: the last life ends with the same 34 -> 35 (or
  73 -> 74). At 0 lives the scene goes to mode 9 (0x8005D4DC): it counts G+0x158, saves the level's caught-monkey
  flags (0x80096E0C) and sets the main state G+0x130 = 2, i.e. it leaves the level for another scene (the game over
  screen). What that screen shows was not decoded (its code is not in the level RAM dump). The sandbox has no game
  over (health.lua restarts the lives), so nothing of it is ported.

## 2. Implementation
- core/death.lua (pure, tests/lua/test_death.lua), spikegmod/death.lua (hooks), entities/spike_corpse.lua.
- Sequence names (builder/apeexport.py): 34 death, 35 death_lie (loop), 73 death_water, 74 death_water_lie (loop).
- Server: DoPlayerDeath adds DMG_REMOVENORAGDOLL (GMod's own DoPlayerDeath then makes no ragdoll and still counts
  deaths and frags) and spawns spike_corpse: the player's model, skin and bodygroups, at his position, yaw = the
  movement core's facing (the yaw he is drawn with). It plays death then death_lie at tick 50 (water: 69). A ragdoll
  made anyway (another addon) is removed in PlayerDeath. Removed at PlayerSpawn and on disconnect.
- Client: the dead player is not drawn (PrePlayerDraw); the corpse is his body. eyes.lua: ENT.SpikeCorpse = HP 0
  (half-closed eyes, no blink).
- Camera (camera.lua): while dead (and not in a real spectator mode) the vanilla rig keeps running with the corpse as
  the subject (velocity 0, class 0xE, the stick and camera keys still reach it); no re-init at the death; re-init at
  the respawn. `spike_death_anim 0` = GMod's ragdoll and death view.
- Respawn timing: unchanged (health.lua, 123 ticks).

## CHOICE / GUESS
- GUESS: "in water" = feet in water (movement.lua WaterFeetDepth > 0); vanilla tests the surface record under Spike.
- GUESS: the corpse falls with sv_gravity if he died in the air, stays put in water (vanilla physics in class 0xE
  not traced).
- GUESS: no L1 / L2 look on a dead Spike (look mode is left silently).
- CHOICE: the respawn re-inits the camera (vanilla restarts the level).
- Not ported: the death jingle (CD music), anim 45 as a death anim (GMod has no strength-0 hit; Damage(5) here
  plays 34 like the vanilla instant death 0x80072F98).
- Not seen in game: the water pair 73 / 74 (names by code path only), the corpse's look and the camera while dead.
