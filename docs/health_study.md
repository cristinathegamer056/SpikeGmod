# Health, lives, chips and pickups: vanilla study and our implementation (helper/health, 2026-12-09)

Sources. EXE = disassembly of the Fossil Field RAM dump (research/captures/fossil_field_ram1.bin; main EXE
0x80010000-0x800B5000). MEASURED = research copy (research/recomp-tb), savestate slot 8 loaded read-only, values read
every 30 Hz tick over the debug server and screenshots (scratch scripts in wt/health-scratch, not in git).
GAME DATA = disc entries 5, 8 and 9 (decoded by the builder, nothing in git).
Addresses: Spike = 0x800EC1E0; HUD struct = 0x800F4DB0 (flags +0x20); globals G = 0x800EC350 + 0x8000 = 0x800F4350
(research/NOTES.md "Sounds part 2" wrote G = 0x800FC350: the code computes 0x800F4350, see 0x80078AA0).

## 1. Hit points
| Rule | Value | Source |
|---|---|---|
| HP | s16 at Spike +0xE8 (0x800EC2C8), 5 on spawn | EXE / MEASURED |
| Max | 5, never grows (Heal clamps to 5; no other writer of a max) | EXE 0x8005E7C0 |
| Damage(n) | hp - n clamped at 0; HUD +0x14 = n, +0x16 = 12 (no reader found); +0xEA = 60; +0xF0 = 1; skipped in game modes 0x1F / 0x20 | EXE 0x8005E6F0 |
| Heal(n) | min(hp + n, 5) | EXE 0x8005E794 (only caller: Pickup kind 1) |
| Invulnerability | +0xEA counts down 1 per tick, clamped 0..150, in the contact handler | EXE 0x80066FC8; MEASURED 60 -> 0 in 60 ticks |
| Who checks it | monkey attack 0x80037390 (returns if +0xEA != 0); fall damage does NOT (0x80066770 calls Damage(1) directly) | EXE |
| Fall damage | 1 HP after 6 ticks at the fall cap; anim 75; +0xFE = 60 (landing effect) | EXE 0x80066808, MEASURED |
| Attack hit | strength 1-3: Damage(1), anim 77 for 15 ticks (+0xF1 = 15) then anim 43, rumble (1, 150, 12); strength 0: Damage(5) + anim 45 | EXE 0x80062508, 0x800625F4, 0x80067024 |
| Hazard floor | Damage(1) (surface 0x0A) | EXE 0x80066FC8 (NOTES part 2) |
| Instant death | Damage(5) + anim 34 | EXE 0x80072F98 |
| Big cookie | none: Pickup has no heal-all kind; Heal has one caller (kind 1, n = 1) | EXE |

### Blink
- Spike's draw (0x80063A80) skips drawing while HUD +0x1E > 0 and odd: a 1-on / 1-off blink at 30 Hz. +0x1E is
  counted down once per tick (0x80063580) and set to 15 only by 0x80066018, called from the bump/knockback handlers
  (0x80067378 / 0x8006754C / 0x80067578 in game modes 5-6, 0x80067614, 0x80067828). (EXE)
- Damage itself does NOT blink: after fall damage Spike was visible on every sampled tick of the 60 invulnerable
  ticks (MEASURED, ~40 frames sampled over ticks 60-125), and no Damage path writes +0x1E. (EXE + MEASURED)
- Implemented: no blink on damage (vanilla). `core/health.lua blink_visible` keeps the bump rule for later; GMod has
  no vanilla bump yet, so it is not wired.

### Knockback
Attack hits play anim 77 for 15 ticks with a push velocity (+0x114/+0x120 and +0x11C/+0x128, scaled at 0x80062460;
directions not decoded). Not implemented here: movement belongs to helper/moves; GMod's own damage force applies.

## 2. Death, respawn, lives (MEASURED, slot 8, HP set to 1, dropped from 6000 PSX up)
- HP 0 on landing (anim 34), lives (G+0x13C) - 1 50 ticks later, anim 35 3 ticks after that, respawn with HP 5 and
  anim 0 123 ticks after HP 0 (4.1 s). The lives row and the monkey row slide in 47 ticks after the respawn.
  (NOTES part 2's "~6.7 s" was wall time including the fall.)
- Lives are stored with the current life included: the HUD shows G+0x13C - 1 (EXE 0x80095818; slot 8 G = 5 shows
  "x 4", after a death "x 3": MEASURED screenshot). Max 100 (EXE 0x80078AC4).
- Game over at 0 lives: no own in-level anim (the same 34 -> 35); the scene leaves the level (EXE mode 9,
  docs/death.md). The sandbox has no game over.

## 3. Pickups (EXE Pickup(kind) 0x80078A18, called from the touch handler 0x80078900; jump table 0x800A5EA8)
| kind | what | effect | sound |
|---|---|---|---|
| 1 | cookie | Heal(1) | 122 |
| 2 | 1-up | G+0x13C + 1 (max 100), lives row shown with the gain blink (0x80095600(0, 1)) | 13 |
| 3 | energy chip | G+0x168 + 1; at >= 100: lives + 1, chips - 100, sound 13, lives row shown | 122 |
| 5 | big energy chip | as 3 with + 5 | 122 |
| 4 | Specter coin | G+0x16A + 1 (max 60) | 14 |
| 6 / 7 | counters 0x800F5120 +0xA1 / +0xA2, capped by G+0x154 / +0x156 (GUESS: gadget ammo) | | 122 |
In game mode 0x13 (G+0x120) chips go to 0x8005DD78 instead (a mini game; not studied).
Chip pickup: HUD +2 = n (pending), +3 = 3, then the chip counter shows (0x800958C0(0)).

Models (GAME DATA, disc entry 8 block 0x8E18, loaded at 0x80103000; descriptors 0x800F4C30 + 16 * item):
item 15 = energy chip (the chip counter's 3-D chip, descriptor 0x800F4D20, EXE 0x8005FFA0: certain); item 14 =
cookie, item 17 = 1-up shirt (by look: unmistakable, world-object code not traced); item 16 = a bigger hollow yellow
triangle, GUESS the big chip; item 13 = Specter coin (by look, not used). Pickup touch radius, spin and bob: not
decoded (GUESS in the entity). Builder: builder/pickups.py.

## 4. HUD (positions in PS1 pixels of the 384 x 240 picture; docs/HUD.md has the monkey row)
- Cookie stack (0x8005E4A8, flag 0x10): drawn every tick in play, no slide. Flame plate SPRT 71 x 63 at (24, 38),
  u 0x80 v 0x40, tpage 0x1A, CLUT 0x7A2B; then cookies 0 .. HP-1, each SPRT 32 x 32 u 0xE0 v 0x60, tpage 0x0F,
  CLUT 0x367F, at table 0x800B01E0: (18, 54) (26, 43) (36, 33) (48, 26) (61, 22). The plate is linked last into the
  ordering table, so it is drawn first; later cookies cover earlier ones. A lost cookie just disappears (MEASURED:
  5 cookies at tick 56, 4 at tick 60), no animation; a dead Spike shows the plate alone.
  0x8005E42C(1) (Damage / Heal) only sets the flag and caps +0x1C at 20 (no visible effect found).
- Lives row (0x80095690, flag 8): shirt SPRT 32 x 32 (u 0xC0 v 0x60, tpage 0x0F mode 2, CLUT 0x3AFF) at (20, 192),
  "x" glyph at (52, 200), number at (76, 200), digits 24 px apart without leading zeros (0x8005F87C). Slide like the
  monkey row (40 px, 2 px/tick, hold 40, out). On a new life (+0x10 = 52, counted down per tick): c >= 26 old number,
  26 > c >= 9 old number only when c & 2, c < 9 new number with y 199 / 201 (c & 1). While the row is up the L2 chip
  is lifted by 28 - offset (HUD +4).
- Digit sheet (0x8005F770): tpage 0x1D, CLUT 0x7C37, 24 x 24 glyphs at u (g % 3) * 24, v 0xA0 + (g / 3) * 24,
  g = (d + 9) % 10, "x" = 10 (sheet: 1-9, 0, x, infinity).
- Energy chip counter in play (0x8005FD80, flag 1; also in the pause menu). Timer +0: on a pickup 0x800958C0(0):
  < 14 keep, < 80 -> 8, else -> 0. Per tick: pending chips count down one every 3 ticks, each further one clicks
  122; shown value (chips - pending) mod 100, always two digits, tens at (166, y + 8), ones at (186, y' + 8);
  t < 15: y = table 0x800B0200[t + 2], y' = [t] (-20, -10, 0, 5 ... 30, 25, 23, 25, 30, 26, 30, 26, 30: a bounce);
  15..80: 30; 81..90: 30 - (t - 80) * 4; at 91 the flag is cleared. Plus a 3-D chip (item 15) at (150, y + 22),
  depth 0x148, drawn by 0x800207B4 (not implemented: GMod HUD draws 2-D only; see "Not done").
- Sprites: builder/hudtex.py health_icons atlas (256 x 128), pixel-identical to the live VRAM capture
  gadget_vram.npy (test_hudtex.test_health_matches_live_vram).

## 5. Implementation (CHOICE / GUESS list)
- core/health.lua (pure, tests/lua/test_health.lua) + spikegmod/health.lua (hooks, tests/lua/test_health_hook.lua).
- CHOICE: GMod health = HP * 20 (5 HP = 100); health set by others (kits, tools) is followed: HP = ceil(health / 20).
- CHOICE: any GMod damage = Damage(1); GMod damage >= 100 = Damage(5) (vanilla strength-0 / instant death).
- CHOICE: non-fall hits are blocked during the invulnerability (the monkey-attack rule); falls always land (EXE).
- CHOICE: auto respawn after 123 ticks (`spike_health_respawn 0` = GMod's own); lives - 1 at the GMod death
  (vanilla: 50 ticks later); at 0 lives the count restarts at LIVES_START (no game over in the sandbox).
- GUESS: LIVES_START 5 (the slot 8 value; a new game's start not checked).
- CHOICE: only Spike players take pickups; GMod's health number is hidden for a Spike player (`spike_health 0`
  turns the whole system off).
- CHOICE: the shirt's STP texels are drawn 50 % like the other sprites (vanilla tpage mode 2 = subtract).
- GUESS: pickup touch radius 16 u, spawn height 24 u, spin 180 deg/s; big chip model = item 16.
- The hurt sounds (core/sound_logic.lua, not ours) pick hit strength by GMod damage: after our conversion a hit is
  20 (spike_hit_2) and a kill 100. Their own 2-s cooldown also hides the sound of a fall inside the invulnerability.

## Not done
- 3-D chip next to the counter; Specter coins and kinds 6/7; the bump blink (no vanilla bump in GMod yet);
  knockback velocity; game over.
