# Gadgets on GMod NPCs and props (helper/npcdmg)

User request 2026-12-10: "have Spike's gadgets hurt other enemies and NPCs as well."

A SANDBOX ADDITION: vanilla Ape Escape has no NPCs, no physics props and no HP for anything but Spike. Every number
here is a CHOICE or GUESS. Monkeys and players keep their exact rules (vanilla / `spike_pvp`): none of this touches them.

Code: `core/npc_damage.lua` (pure rules), `spikegmod/npc_damage.lua` (server glue, ConVar), loaded by
`autorun/spikegmod_npcdmg.lua` (server only). Hooks into `catch.lua` (Catch.HitTest -> Catch.NpcHit, Catch.SlingHit
opts), `entities/spike_slingback_shot.lua` (pellet trace / body / blast) and `input_sv.lua` (hoop ring targets, slingback
targets); every edit in a shared file is marked `helper/npcdmg`. Tests: `tests/lua/test_npc_damage.lua`; in game:
testplan step `npc`.

## Who counts

`core/npc_damage.lua classify`:
- "npc": `IsNPC()` or `IsNextBot()` (citizens, Combine, zombies, manhacks, floor turrets, NextBots of other addons),
  not in its dead state. Hurt + pushed.
- "prop": a movable VPHYSICS object (prop_physics, ragdolls, vehicles, scripted physics entities) or anything else with
  health (func_breakable). Damaged and pushed like a GMod hit.
- Never: Spike himself, players (they keep `spike_pvp`), monkeys (`SpikeMonkey`), our own `spike_*` entities (pellets,
  pickups, ammo, monkey shots), held weapons, the world.

## Damage table (before `spike_gadget_damage`)

CHOICE: the vanilla monkey's own hit weights (research/NOTES.md "Attack type", EXE 0x80041280: flinch HP -300, stun
-400, long stun -500) divided by 20 (GUESS scale), so explosive > club swing > pellet as in vanilla.

| Gadget hit | Vanilla attack | Weight | Damage | Type | Push |
|---|---|---|---|---|---|
| Club swing (club:5 f4/f5/f6), crawl swing | 0x24 | stun | 20 | DMG_CLUB | along Spike's facing |
| Club spin | 0x14 | flinch | 15 | DMG_CLUB | outward from Spike (CHOICE) |
| Monkey Net (net:0 f9, crawl net) | none (catches) | catch (see "Net catch"); light hit for props, NO_CATCH classes, `spike_net_catch_npcs 0` | 5 | DMG_CLUB | along the facing |
| Normal pellet | 0xD02 | flinch | 15 | DMG_BULLET | along the pellet's flight |
| Homing pellet | 0xF24 | stun | 20 | DMG_BULLET | along the flight |
| Explosive pellet, direct hit and blast | 0xE36 | long stun | 25 | DMG_BLAST | flight / away from the blast centre |
| Super Hoop ring | 0x12 | flinch | 15 | DMG_CLUB | away from Spike + a knock (NPCs) |
| Monkey Radar | - | - | 0 | - | - |

- Push = damage x 300 (HL2's melee rule CalculateMeleeDamageForce, CHOICE) as the damage force; prop_physics /
  prop_ragdoll push themselves from it (engine), other physics entities get `ApplyForceOffset` of the same (GUESS).
- `spike_gadget_damage` (server, archived, default 1): scales every number; 0 = gadgets leave NPCs and props alone
  (no hit, no push, no homing on NPCs).
- Credit: `SetAttacker(Spike)`, `SetInflictor(his active gadget)` (spike_club / spike_net / spike_slingback /
  spike_hoop), so NPC relationships (a friendly turns hostile) and the kill feed work.
- No self damage: vanilla has none for the explosive, and the blast is our own sphere loop (not `util.BlastDamage`).

## Timing and shapes (same as the monkeys)

- Club / net: the same hit volumes on the same vanilla ticks (core/swing.lua M.HIT); one hit per target per swing (the
  swing's `done` set); the target body is the NPC's AABB (centre, half its narrower width, half its height:
  gadget_rules body() default); line of sight from Spike's eye as for monkeys. The ground pound (helper/poundnet): with a
  gadget held, the fall places that gadget's vanilla pound body every tick (docs/moves_study.md "Ground pound with a
  gadget"): the net catches NPCs like its swing (spike_net_catch_npcs), every other gadget hits them as a long stun
  (weight 25) along Spike's facing (the record's direction bytes 0, 0 = forward); no gadget, no hit.
- Slingback: an NPC is a body like a monkey (vanilla flat test vs the cylinder of its AABB, helper/hitshape); a pellet's move trace that runs into an NPC
  also counts as a body hit (big or thin NPCs). A prop stops the pellet as a wall (ricochet / blast / gone, as
  vanilla) and takes the pellet's hit. The explosive's growing blast (48 PSX x t, 9 ticks) hits every NPC and prop
  inside it once.
- Homing (CHOICE): NPCs / NextBots are auto-aim and lock-on targets too (after the monkeys, nearest in the cone wins),
  aimed at their body centre. Props are not targets.
- Hoop ring: the same three bodies and per-tick test as for monkeys. An NPC touched takes 15 and a knock (velocity
  250 u/s away + 120 up, GUESS) and is then immune to the ring for 30 ticks (CHOICE: the monkey's club immunity
  mirrored; vanilla monkeys are protected by it). NPCs count as contact (the ring loses 60 a body and Spike bounces,
  as off a monkey: GUESS); props are pushed but are no contact.

## Net catch (helper/npccatch)

User request 2026-12-10: "have it to where Spike can catch NPCs and enemies with his net, and they disappear from the
map with the effects and all." Code: `core/npc_damage.lua` (`NO_CATCH`, `net_action`), `spikegmod/npc_damage.lua`
(`NetAction`, `NetCatch`, ConVar), `catch.lua` `Catch.NpcHit`, `sound_events.lua` (`EV_CATCH_NPC`). Tests:
`tests/lua/test_npc_damage.lua` (net catch tests), `tests/lua/test_sound_events.lua`; in game: testplan step `npccatch`.

What happens is the monkey catch (`entities/spike_monkey.lua` `ENT:Catch`), step for step, so it looks and sounds the
same. The monkey code is not changed.
- The same net volumes on the same vanilla ticks, the same one-per-swing set, reach and line of sight as the light hit
  had (above).
- Hook `SpikeNpcCaught` (sounds): the monkey's capture sounds (sound_logic `CAPTURE`, EXE 0x8006C6D4: 54 + 55 + 82 and
  Spike's voice 132 at once, then 56, 57, 58 + 59 + 60 over 29 ticks), 2D for the catcher, 3D for everyone else.
  CHOICE: no monkey voice (the monkey's pickB cry) and no voice of the NPC.
- The catch effect `spikegmod_catch` at its feet (the monkey's: a ring of yellow glows and white sparkles; that look
  itself is the monkey's existing GUESS visual).
- Removed on the next tick (as the monkey: `timer.Simple(0, Remove)`). `Remove()` makes no ragdoll and takes the NPC's
  weapon with it (no drop).
- No rumble: vanilla has none on a catch (core/rumble.lua), so neither monkeys nor NPCs vibrate the pad.
- Spike: no special pose, as for monkeys (the net swing simply plays on).
- Not in the monkey counter (`MonkeyCatches` untouched); `SpikeNpcCatches` (NWInt) counts NPC catches for tests only.

CHOICE:
- Any living NPC / NextBot the net touches is caught at once, no stun first (vanilla monkeys: any net touch).
- It stops acting at once: `NPC_STATE_NONE`, schedule and enemy cleared, `StopMoving` (NPCs); flagged `SpikeNetCaught`,
  so no gadget touches it again before it is gone.
- Credit: `hook.Run("OnNPCKilled", npc, Spike, his net)`: the gamemode's kill feed shows Spike with the net, and other
  addons see a kill by Spike. No frags (GMod's base gamemode gives none for NPCs either).
- `NO_CATCH` (light hit only): `npc_strider`, `npc_combinegunship`, `npc_helicopter`, `npc_combinedropship` (vehicles /
  bosses), `npc_turret_floor`, `npc_turret_ceiling`, `npc_turret_ground`, `npc_combine_camera` (fixed machines),
  `npc_bullseye`, `npc_launcher`, `npc_enemyfinder`, `npc_enemyfinder_combinecannon`, `npc_apcdriver`,
  `npc_vehicledriver`, `npc_cranedriver`, `npc_furniture`, `npc_missiledefense` (invisible map helpers). Caught:
  everything else, manhacks, scanners, rollermines, antlion guards and other addons' NextBots included.
- ConVar `spike_net_catch_npcs` (server, archived, default 1): 0 = the old light hit. `spike_gadget_damage 0` still means
  the gadgets leave NPCs alone (no catch either).
- Props are never caught (light hit, as before). Players keep the PvP net (respawn), monkeys their own catch.

## Check by hand

- Club a citizen, zombie, Combine soldier: it is hurt, flinches its own way, the kill feed names you and the club; a
  rebel turns hostile.
- Spin the club in a crowd: everyone around is hit once per spin, thrown outward.
- Net an NPC (citizen, zombie, Combine soldier, manhack, antlion guard): the monkey catch ring and sparkles at its
  feet, the capture jingle and Spike's catch voice, it is gone at once, no ragdoll or dropped weapon, the kill feed shows
  you with the net, the monkey counter does not move. A strider, gunship or floor turret only gets the small tap, as
  does every NPC with `spike_net_catch_npcs 0`.
- Slingback a zombie (normal / homing / explosive): 15 / 20 / 25; homing pellets curve into NPCs; explosive next to
  crates and a ragdoll: they fly.
- Manhack, floor turret (tips over), NextBot from another addon.
- Hoop through a group of zombies: each knocked away, Spike bounces.
- `spike_gadget_damage 0`: nothing happens to NPCs / props; monkeys still stun / catch as before.
