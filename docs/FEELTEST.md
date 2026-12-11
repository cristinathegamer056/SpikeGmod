# Feel test: fleeing monkeys, gadget reach, sneaking up

What the game itself does is in research/NOTES.md "Monkey AI and gadget reach (vanilla)". Distances below are
GMod units (1 PSX unit = 0.25).

**Before you start.** How it feels depends on Spike's speeds, which helper/movement is porting from the game.
Until that is merged, Spike walks and runs faster than in Ape Escape, so monkeys will feel easier to catch. The
scenarios do not depend on Spike's speeds: judge what the monkeys do, not how fast you reach them.

## Commands (admin or the listen-server host)
- `spike_scenario flee` / `reach` / `sneak`: removes every Pipo Monkey and places the layout around you, facing
  the way you look.
- `spike_scenario_reset`: puts you back where the last scenario started and respawns its monkeys.
- `spike_scenario clear`: removes the monkeys.
- `spike_monkey_debug 1`: shows the distance to the nearest monkey (in units and PSX units), its state and what it
  noticed (noise, notice distance, bearing, line of sight), plus a tag and distance over each monkey. `0` turns it
  off (the default).
- `spike_monkey_burst 0` (the default): monkeys flee the way they do in the game. `1` (stop and look back) is the
  addon's own idea; the game never does that.

## Checklist
1. **flee, standing still.** Run `spike_scenario flee` and do not move. Expected: F1 (250 ahead, looking at
   you) runs about 1 s later. F2, F3 and B1 stay calm.
   Judge: does the delay before it runs feel right?
2. **flee, walking.** `spike_scenario_reset`, then walk slowly toward F2. Expected: it notices you at about 375
   and runs when its idle cycle ends. Judge: is 375 the distance you would expect from the game?
3. **flee, running.** Reset, then run toward F3 (the wary one). Expected: it notices you at about 750. A normal
   monkey (F2) notices a running Spike at about 500.
4. **Flee speed.** Chase one monkey. Expected: right behind it, it runs at about 140 units/s. Once you are 150
   or more behind, it slows to about 70. Spike's run in the game (about 215) catches it.
   Judge: does it feel like Ape Escape?
5. **Calming down.** Let a monkey get away, then stand out of its range (step back past 375 and stand still).
   Expected: it keeps running for 10 to 20 s, then plays flee_stop and goes back to idle and looking around.
6. **reach, club.** `spike_scenario reach`. The monkeys never notice you. Face R40 (ahead) and swing the club.
   Then face R80 (left) and swing. Expected: both are stunned. The monkey is knocked back, dazed briefly and gets
   up, about 1.7 s in all. Then face R100 (behind you) and swing. Expected: a miss (the club reaches about 85).
   Judge: does the reach look right against the club in the animation?
7. **reach, net.** Reset. Net R100 (behind you) and R80. Expected: both are caught, without stunning them first.
   R125 (right) is out of reach for both gadgets. A monkey right at your feet (closer than about 12) is under the
   net and is missed. Judge: does the net catch where its head lands?
8. **sneak.** `spike_scenario sneak`. S1 stands 300 ahead with its back to you. Walk up behind it and net it.
   Expected: from behind it does not see you at any speed. It sees you only when it happens to look back (more
   often the closer you are). When it looks back and sees you, it shows its alert pose and runs.
   S2 (ahead-left, looking left) sees you only if you are in front of it or it looks your way.
   Judge: does sneaking feel like the game? Is running behind a monkey's back too easy?
9. **calm.** `spike_scenario calm`, stay where you are (700-900 away). Expected (vanilla calm cycle, helper/monkeys):
   each monkey idles about 1 s, looks round, then walks a short way (about 110 u at 75 u/s), idles, laughs now and
   then (voice about 1 s into the laugh), sometimes flips. Lamps blue with a soft blue glow. Pants: C1 and C2
   yellow (Fossil Field type), C3 pale (timid), C4 blue (fast runner). Walk up to one: the lamp turns red and it runs
   (sometimes a small hop with two chatter squeaks). Hide for 10 s: yellow lamp; 20 s: it stops, calm again.
   The other layouts keep their monkeys in place (no walks) so their distances stay right.
10. Write down anything that felt wrong. Say which step it was and whether the debug overlay was on.

## Known differences (GUESS or not ported)
- Flee and walk routes: the game follows the level's path graph. GMod maps have none: with a navmesh a monkey
  heads for a nav area about one path segment away (fleeing: not toward you); without one it flees straight away
  from you and walks in a random direction (CHOICE).
- The noise level comes from the animation Spike would play now. GMod has no jog animation, so anything faster
  than the walk/run split counts as running.
- The club's third hit volume (frame 6, decoded: two spheres on the club) is not wired yet. Stun after the club's
  other attack type (2.8 s) is not modelled.
- The club spin makes a monkey flinch (vanilla: attack type 0x14, a 14-tick flinch in place, then it flees if it
  was alerted or looks round if calm), never stuns. Its volume is the game's (two spheres on the club, about 42 and
  61 out from Spike); GUESS: swept all round Spike every spin tick, so a monkey behind you is hit at once (the game
  reaches it within one turn, 0.4 s).
- After any club hit a monkey ignores the club for 1 s (vanilla 30 ticks); the net still catches it.
- Hit timing: each sphere is tested on its own vanilla frame (club_swing_1 frames 4 and 5, net_swing_start frame 9),
  once per target per swing, in the direction Spike faces on that tick.
- The helmet light follows the game (blue calm, red alerted, yellow after a missed calm check or when a calm monkey
  was hit). The lamp flare is the game's (helper/monkeylamp): 2 flickering flares, or 8 sweeping round the head
  while idle / looking / attacking / stunned and just after a colour change.
- Monkeys that fight back (shoot, throw, punch: types 0x00 / 0x100 / 0x140) are not in yet: their projectiles were
  not decoded (docs/monkeys_study.md).
