"""Builder step `sounds`: vanilla sound effects from the player's own disc -> WAVs + manifest + a generated Lua table.

Plan and evidence: docs/sounds_study.md (section 4) and research/NOTES.md "Sounds (vanilla)". Decoder: builder/sounds.py.
Writes (all under the built addon, never into git):
  sound/spikegmod/<group>/<file>.wav     one per entry of SOUNDS below
  sound/spikegmod/manifest.json          what was written and how (for tests and for checking labels)
  lua/spikegmod/sound_data.lua           sound registry + per-animation sound events for lua/spikegmod/sound_events.lua

Export rules (study section 4, user decision 2026-12-09; levels: docs/sounds_study.md section 5):
  - script = ONE key-on, one tone, no cc slides, no key-off  -> the raw decoded sample, 16-bit mono, at its exact
    native rate (no resampling, bit-exact). Looped samples get a 'cue ' chunk at the loop start. If the tone's SPU
    envelope is not flat over the sample (slow attack, e.g. the footsteps), the envelope is multiplied in at the native
    rate. The vanilla volume law (driver EXE 0x8009E6B4 + pan table EXE 0x800B4190 + SPU main volume, MEASURED) gives
    the sound's playback volume: the level the game's SPU outputs it at (sounds.output_gain). Not baked.
  - anything else (several keys/tones, slides, LFO) -> sounds.render(): the game's own dry SPU output at 44100 Hz
    stereo (driver tick, Gaussian interpolation, vanilla volume law; matches the research copy's output for 25 ids,
    builder/tests/test_sounds_vs_game.py). Volume 1.0 (baked). GUESS parts: cc 0A pan slide, cc 01/02 LFO depth,
    looped samples with no key-off held for sounds.LOOP_PREVIEW_S.
  No normalisation and no global level: the SPU mixes in 16 bits and its main volume is below full scale, so a render
  cannot exceed full scale (the game's own output never does either).
"""
import json, math, os, struct
from builder import sounds as S
from builder import apeexport

# ------------------------------------------------------------------------------------------------ THE table
# ONE line per sound: name (what the addon plays), group/file (where it goes), common-bank sound id, Source channel
# (only used by the 'source' playback backend), and where the label comes from. A mislabel is a one-line fix: change
# the id here (the trigger stays attached to the name). Origin tags as in docs/ROADMAP.md.
SOUNDS = [
    # name                 group      file              id   channel        label origin
    ('spike_jump',          'spike',   'jump',           17, 'CHAN_BODY',   'GAME DATA anim events 8/11 frame 0 + MEASURED'),
    ('spike_land',          'spike',   'land',           19, 'CHAN_BODY',   'MEASURED after every jump'),
    ('spike_step_a',        'spike',   'step_a',         49, 'CHAN_BODY',   'GAME DATA run anims 5/7 frame 4 + MEASURED'),
    ('spike_step_b',        'spike',   'step_b',         50, 'CHAN_BODY',   'GAME DATA run anims 5/7 frame 9 + MEASURED'),
    ('spike_voice_double_jump', 'spike', 'voice_double_jump', 133, 'CHAN_VOICE', 'GAME DATA anim 53 voice 3 + MEASURED'),
    ('spike_voice_135',     'spike',   'voice_135',      135, 'CHAN_VOICE', 'GAME DATA anim 15 voice 7 (meaning unknown)'),
    ('spike_voice_swing',   'spike',   'voice_swing',    134, 'CHAN_VOICE', 'GAME DATA club anim idx 5 frame 0 + MEASURED'),
    ('spike_voice_132',     'spike',   'voice_132',      132, 'CHAN_VOICE', 'GAME DATA club idx 3/4 + MEASURED at a capture'),
    ('spike_gadget_switch', 'spike',   'gadget_switch',  36, 'CHAN_ITEM',   'MEASURED gadget to gadget (first take-out silent); EXE 0x80080B60.. gadget menu assign (0x24)'),
    ('club_swing',          'club',    'swing',          20, 'CHAN_WEAPON', 'GAME DATA club idx 5 frame 0 / idx 3,4 frame 2 / anim 52 frame 5 + MEASURED'),
    ('club_hit',            'club',    'hit',            78, 'CHAN_BODY',   'MEASURED x2 + EXE 0x80035CB0 (3D)'),
    ('net_swing',           'net',     'swing',          26, 'CHAN_WEAPON', 'GAME DATA net idx 0 frame 5 / anim 52 frame 5 + MEASURED'),
    ('monkey_alert',        'monkey',  'alert',          83, 'CHAN_VOICE',  'MEASURED x4 (monkey anim 6)'),
    ('monkey_flee_cry',     'monkey',  'flee_cry',       73, 'CHAN_VOICE',  'MEASURED several (around anims 2/7)'),
    ('monkey_chatter_1',    'monkey',  'chatter_1',      68, 'CHAN_VOICE',  'MEASURED several while fleeing'),
    ('monkey_chatter_2',    'monkey',  'chatter_2',      69, 'CHAN_VOICE',  'MEASURED several while fleeing'),
    ('monkey_laugh',        'monkey',  'laugh',          70, 'CHAN_VOICE',  'MEASURED many (idle anim 21)'),
    ('monkey_stunned',      'monkey',  'stunned',        71, 'CHAN_VOICE',  'MEASURED x2 (with 78)'),
    ('capture_1',           'capture', 'capture_1',      54, 'CHAN_STATIC', 'EXE 0x8006C808 + MEASURED'),
    ('capture_2',           'capture', 'capture_2',      55, 'CHAN_STATIC', 'EXE 0x8006C810 + MEASURED'),
    ('capture_3',           'capture', 'capture_3',      56, 'CHAN_STATIC', 'EXE 0x8006C824 + MEASURED'),
    ('capture_4',           'capture', 'capture_4',      57, 'CHAN_STATIC', 'EXE 0x8006C838 + MEASURED'),
    ('capture_5',           'capture', 'capture_5',      58, 'CHAN_STATIC', 'EXE 0x8006C8E8 + MEASURED'),
    ('capture_6',           'capture', 'capture_6',      59, 'CHAN_STATIC', 'EXE 0x8006C8F0 + MEASURED'),
    ('capture_7',           'capture', 'capture_7',      60, 'CHAN_STATIC', 'EXE 0x8006C8F8 + MEASURED'),
    ('capture_monkey',      'capture', 'capture_monkey', 82, 'CHAN_STATIC', 'EXE 0x8004BCA4 (2D) + MEASURED at the catch'),
    # [helper/spawnfx] the level-entry warp (EXE 0x8006C92C, PlaySe 2-D by counter; core/spawn_fx.lua M.SOUNDS)
    ('spawn_8',             'spawn',   'spawn_8',         8, 'CHAN_STATIC', 'EXE 0x8006CA14: warp counter 29'),
    ('spawn_9',             'spawn',   'spawn_9',         9, 'CHAN_STATIC', 'EXE 0x8006CA1C: warp counter 29'),
    ('spawn_10',            'spawn',   'spawn_10',       10, 'CHAN_STATIC', 'EXE 0x8006CBFC: warp counter 1'),
    ('spawn_11',            'spawn',   'spawn_11',       11, 'CHAN_STATIC', 'EXE 0x8006CBE8: warp counter 6'),
    ('spawn_12',            'spawn',   'spawn_12',       12, 'CHAN_STATIC', 'EXE 0x8006CBB4: warp counter 10'),
    # [helper/mhsound] Time Attack start countdown (level controller 0x80095030, states 1/2: counter 0x800B37E6 = 90
    # from 0x80094F48, -1 a tick; counter % 30 == 0 -> PlaySe(6) 2-D + sprite 3/2/1, counter 0 -> PlaySe(7) + START!).
    # Played by the Monkey Hunt gamemode at its 3-2-1 (lua/spikegmod/gm/countdown.lua, used by Monkey Hunt and Spike Race).
    ('countdown_beep',      'countdown', 'beep',          6, 'CHAN_STATIC', 'EXE 0x80095168: Time Attack 3 / 2 / 1'),
    ('countdown_start',     'countdown', 'start',         7, 'CHAN_STATIC', 'EXE 0x800950FC: Time Attack START!'),
    # Spike hurt / death / landing variants (research/NOTES.md "Sounds (vanilla), part 2")
    ('spike_hurt',          'spike',   'hurt',           67, 'CHAN_BODY',   'MEASURED fall damage HP 5->4 and death (with 137); EXE 0x80066770'),
    ('spike_voice_hurt',    'spike',   'voice_hurt',     137, 'CHAN_VOICE', 'MEASURED fall damage + death; EXE hazard floor / anim 29'),
    ('spike_hazard',        'spike',   'hazard',         66, 'CHAN_BODY',   'EXE 0x80066FC8: hazard floor (surface 0x0A) Damage(1) + 137'),
    ('spike_hit_1',         'spike',   'hit_1',          52, 'CHAN_BODY',   'EXE 0x80062508: hit by an attack of strength 1'),
    ('spike_hit_2',         'spike',   'hit_2',          51, 'CHAN_BODY',   'EXE 0x80062508: hit by an attack of strength 2'),
    ('spike_hit_3',         'spike',   'hit_3',          53, 'CHAN_BODY',   'EXE 0x80062508: hit by an attack of strength 3'),
    ('spike_voice_hit',     'spike',   'voice_hit',      139, 'CHAN_VOICE', 'EXE 0x8006C2E8 hit anims + 0x80067060 anim 43'),
    ('spike_land_soft',     'spike',   'land_soft',      18, 'CHAN_BODY',   'EXE 0x80066770: landing with fall speed +0x34 <= 0x20'),
    ('spike_skid',          'spike',   'skid',           15, 'CHAN_BODY',   'EXE 0x800717B4: 3 dust particles + 15 (no trigger: caller not traced)'),
    # [helper/dispenser] the row above was a misreading: 0x800717B4 is the cookie dispenser's use (record type 2): its
    # three calls of 0x80083AA8 drop three cookies (kind 1), not dust, then PlaySe(15) 2-D. Kept for old references.
    ('dispenser_hit',       'pickup',  'dispenser',      15, 'CHAN_STATIC', 'EXE 0x800717B4: cookie dispenser hit, 3 cookies + PlaySe(15) 2-D'),
    # Monkey voices by monkey type (EXE pickA 0x800356C0 / pickB 0x80035750; 83 = monkey_alert, 82 also capture_monkey)
    ('monkey_voice_82',     'monkey',  'voice_82',       82, 'CHAN_VOICE',  'EXE pickA: type 0x40/0xC0'),
    ('monkey_voice_84',     'monkey',  'voice_84',       84, 'CHAN_VOICE',  'EXE pickA: type 0x00/0x140'),
    ('monkey_voice_85',     'monkey',  'voice_85',       85, 'CHAN_VOICE',  'EXE pickB: type 0x40/0xC0'),
    ('monkey_voice_86',     'monkey',  'voice_86',       86, 'CHAN_VOICE',  'EXE pickB: other types (Fossil Field 0x80) + MEASURED at a net hit'),
    ('monkey_voice_87',     'monkey',  'voice_87',       87, 'CHAN_VOICE',  'EXE pickB: type 0x00/0x140'),
    # Monkey attacks (helper/fight, docs/monkeys_study.md section 8; lua core/monkey_attack.lua)
    ('monkey_throw',        'monkey',  'throw',          72, 'CHAN_WEAPON', 'EXE 0x800343B0 rock throw (+2 ticks); 0x8003EB24 tantrum bump'),
    ('monkey_missile',      'monkey',  'missile',        75, 'CHAN_WEAPON', 'EXE 0x80033DF0 missile launch (queued +5 ticks)'),
    ('monkey_missile_fly',  'monkey',  'missile_fly',    76, 'CHAN_WEAPON', 'EXE 0x80059508 missile spawn (kind 6)'),
    ('monkey_boom',         'monkey',  'boom',           77, 'CHAN_STATIC', 'EXE 0x8005A43C missile / bomb explosion'),
    ('monkey_blaster',      'monkey',  'blaster',        79, 'CHAN_WEAPON', 'EXE 0x80033E4C(5) blaster shot (+3 ticks)'),
    ('monkey_gun',          'monkey',  'gun',           100, 'CHAN_WEAPON', 'EXE 0x80033E4C(0) machine gun shot (+1 and +3 ticks)'),
    ('monkey_shot_hit',     'monkey',  'shot_hit',      107, 'CHAN_STATIC', 'EXE 0x80084C78 kind 1 end effect, first sound (GUESS: on a hit)'),
    ('monkey_shot_end',     'monkey',  'shot_end',       89, 'CHAN_STATIC', 'EXE 0x80084C78 kind 1 end effect, second sound (GUESS: life out)'),
    ('monkey_shot2_hit',    'monkey',  'shot2_hit',      90, 'CHAN_STATIC', 'EXE 0x80084C78 kind 2 end effect'),
    ('spike_knock',         'spike',   'knock',          95, 'CHAN_BODY',   'EXE 0x80067914 knockback anim 29 (every monkey hit)'),
    ('spike_bump',          'spike',   'bump',           91, 'CHAN_BODY',   'EXE 0x800676CC zero-speed bump (tantrum kind 3)'),
    ('spike_trip',          'spike',   'trip',           74, 'CHAN_BODY',   'EXE 0x800672B8 banana peel trip (body 0x600)'),
    ('spike_wall_bump',     'spike',   'wall_bump',      43, 'CHAN_BODY',   'EXE 0x80066900 wall bump (steep face, anims 47 / 66; helper/moves2)'),
    ('spike_voice_136',     'spike',   'voice_136',     136, 'CHAN_VOICE',  'EXE 0x8006896C(8) bump voice (only when Damage != 0)'),
    # Pickups (entities/spike_*; health.lua, the slingback ammo: input_sv.lua). EXE Pickup(kind) 0x80078A18
    ('pickup_generic',      'pickup',  'generic',        122, 'CHAN_ITEM',  'EXE: cookie, energy chip, big chip, kinds 6/7'),
    ('pickup_extra_life',   'pickup',  'extra_life',     13, 'CHAN_ITEM',   'EXE: 1-up and every 100th energy chip'),
    ('pickup_specter_coin', 'pickup',  'specter_coin',   14, 'CHAN_ITEM',   'EXE: Specter coin'),
    # Slingback Shooter (helper/sling, docs/slingback.md; core/gadget_rules.lua SLING_SOUNDS)
    ('sling_pull',          'sling',   'pull',           31, 'CHAN_WEAPON', 'GAME DATA e8_4 events: anims 128 / 133 frame 0'),
    ('sling_release',       'sling',   'release',        32, 'CHAN_WEAPON', 'GAME DATA e8_4 events: anims 132 / 135 frame 0'),
    ('sling_lock',          'sling',   'lock',           24, 'CHAN_ITEM',   'EXE 0x8007A4E4 homing lock-on'),
    ('sling_ammo',          'sling',   'ammo',            3, 'CHAN_ITEM',   'EXE 0x8007AD9C ammo type change (R3)'),
    ('sling_wall',          'sling',   'wall',           34, 'CHAN_STATIC', 'EXE 0x80085480 normal pellet on a wall (+0x27)'),
    ('sling_hit',           'sling',   'hit',            95, 'CHAN_STATIC', 'EXE 0x80085480 normal pellet on an object (+0x26; id shared with spike_knock)'),
    ('sling_explosive_hit', 'sling',   'explosive_hit', 121, 'CHAN_STATIC', 'EXE 0x800854F8 explosive pellet, both ends'),
    ('cam_look_on',         'spike',   'look_on',         4, 'CHAN_STATIC', 'EXE 0x80048414 / 0x8004B4F4 (2D): entering L2 look / slingback targeting'),
    ('cam_look_off',        'spike',   'look_off',        5, 'CHAN_STATIC', 'EXE 0x80048724 / 0x8004B534 (2D): leaving it'),
    # helper/controls (docs/controls_study.md): 2D interface sounds of the pad map
    ('ui_denied',           'spike',   'denied',         48, 'CHAN_STATIC', 'EXE 0x8004898C (2D): L2 refused (12-tick cooldown); 0x80080C80 locked gadget in the menu'),
    ('ui_menu',             'spike',   'menu',            2, 'CHAN_STATIC', 'EXE 0x8005C364 (2D): Start / Select open the pause / gadget menu'),
    ('ui_move',             'spike',   'menu_move',       0, 'CHAN_STATIC', 'EXE 0x80080A78 (2D): gadget menu D-pad cursor move (a0 = 0)'),
    ('ui_close',            'spike',   'menu_close',      1, 'CHAN_STATIC', 'EXE 0x80080DAC (2D): gadget menu closed by Select; 0x80080D60 back by Start (a0 = 1)'),
    ('ui_select',           'spike',   'menu_select',     3, 'CHAN_STATIC', 'EXE 0x8007FE38 / 0x8007FE94 / 0x8007FF18 / 0x8007FF78 (2D): pause menu entry chosen (id shared with sling_ammo; helper/uisounds)'),
    ('sling_homing_hit',    'sling',   'homing_hit',     79, 'CHAN_STATIC', 'EXE 0x80085520 homing pellet, both ends (id shared with monkey_blaster)'),
    # [helper/clubspin] the club spin's hum (docs/clubspin.md): 2-D, started by the club step while club anims 138..141
    # play (0x800878E0(0, 0x3D), handle 0x800F5168) and stopped outside them (0x8008806C); MEASURED key-on / key-off
    ('club_spin',           'club',    'spin',           61, 'CHAN_WEAPON', 'EXE 0x8009A9C8 / 0x8009A9FC: SE 0x3D looped during the spin and spin ends (anims 138-141)'),
    # Monkey Radar (helper/radar, docs/radar.md): 2-D loops started / stopped / re-pitched by the radar tick
    ('radar_idle',          'radar',   'idle',           37, 'CHAN_ITEM',   'EXE 0x80099D70: beam on, no signal (looped)'),
    ('radar_signal',        'radar',   'signal',         38, 'CHAN_ITEM',   'EXE 0x80099D70: beam on with a signal, pitch 0x1000 + 80 n (looped)'),
    # helper/hoop (begin): Super Hoop (docs/hoop.md). 2-D, started / stopped by the hoop tick 0x800986E0 and motion 16
    ('hoop_charged',        'hoop',    'charged',        44, 'CHAN_ITEM',   'EXE 0x80098884: hoop charged (state 1), volume 0x200 + 8 c (looped)'),
    ('hoop_run',            'hoop',    'run',            45, 'CHAN_ITEM',   'EXE 0x80098950: charged and in anim 141 hoop run (looped)'),
    ('hoop_dash',           'hoop',    'dash',           39, 'CHAN_BODY',   'EXE 0x800623C0: first tick of the hoop run (motion 16) after the charge'),
    # helper/hoop (end)
    # helper/flyer (begin): Sky Flyer (docs/flyer.md). 2-D loops started / stopped by the flyer tick 0x8009B1C0
    ('flyer_spin',          'flyer',   'spin',           29, 'CHAN_ITEM',   'EXE 0x8009B224: flyer spinning, anims 128-130 (looped)'),
    ('flyer_fly',           'flyer',   'fly',            30, 'CHAN_ITEM',   'EXE 0x8009B258: flyer take-off / flying, anims 131-132 (looped)'),
    # helper/flyer (end)
    # helper/punch (begin): Magic Punch (docs/punch.md). 27 = anim event (GAME DATA e8_6 list +0x2E230: anims 128 / 129
    # frame 2, type 1 = PlaySe 2-D); 28 = PlaySe(0x1C) 2-D when a glove body touched a world object (class 0xA)
    ('punch_swing',         'punch',   'swing',          27, 'CHAN_WEAPON', 'GAME DATA e8_6 events: anims 128 / 129 frame 2'),
    ('punch_hit',           'punch',   'hit',            28, 'CHAN_STATIC', 'EXE 0x8007A7A0: glove contact (body +0x2C >> 28 == 0xA), 2-D'),
    # helper/punch (end)
    # helper/rccar (begin): RC Car (docs/rccar.md). Motor loop 3-D at the car (collision record type 2, 0x80072A14)
    ('rccar_motor',         'rccar',   'motor',          22, 'CHAN_ITEM',   'EXE 0x80071F28 / 0x80072AEC: car motor, at the car, pitch 0xD00 + speed^2 (looped; the script\'s 2nd key, SPLIT)'),
    ('rccar_rev',           'rccar',   'rev',            22, 'CHAN_ITEM',   'EXE 0x80071F28: the motor\'s start (the script\'s 1st key with its pitch slide, SPLIT)'),
    ('rccar_stop',          'rccar',   'stop',           23, 'CHAN_BODY',   'EXE 0x80072AAC: 3-D at the car when it stops (|vx| + |vz| < 3)'),
    ('rccar_put',           'rccar',   'put',            46, 'CHAN_ITEM',   'EXE 0x8007AE34 (2-D): the car put down (gadget button again / R3)'),
    ('rccar_splash',        'rccar',   'splash',        114, 'CHAN_BODY',   'EXE 0x800998F8 (2-D): the car drives into water'),
    ('rccar_poof',          'rccar',   'poof',          121, 'CHAN_BODY',   'EXE 0x80099934 / 0x80099990 / 0x80072FF4 (2-D): the car is gone (id shared with sling_explosive_hit)'),
    # helper/rccar (end)
    # [helper/monkeyswim]: a monkey entering / leaving a swim edge (docs/monkeys_study.md section 14)
    ('monkey_splash',       'monkey',  'splash',        114, 'CHAN_BODY',   'EXE 0x80039280: QueueSe3D(0x72, 1) at the monkey entering / leaving water (id shared with rccar_splash)'),
    # [helper/sounds2] (begin): Water Net and swimming (docs/waternet.md). 40 = PlaySe 2-D at the shot (0x8007C6B4);
    # 115 / 63 = the swim loop 2-D (0x80068BC0 -> 0x800878E0): 115 stroke / treading with speed, 63 fast stroke (anim 71
    # with R1/R2). 115 and 63 are two looped keys each (GAME DATA scripts): exported as one raw looped file per key
    # (SPLIT 'key0' / 'key1') and played together. 35 = the air warning (0x80061450..0x800614C4, 2-D).
    ('waternet_shoot',      'waternet', 'shoot',         40, 'CHAN_WEAPON', 'EXE 0x8007C6B4: PlaySe(0x28) 2-D when the Water Net is shot (R3 while swimming)'),
    ('swim_stroke_a',       'waternet', 'stroke_a',     115, 'CHAN_BODY',   'EXE 0x80068C1C/0x80068C6C: swim loop 0x73 (anim 71, or moving), script key 1 of 2 (SPLIT)'),
    ('swim_stroke_b',       'waternet', 'stroke_b',     115, 'CHAN_BODY',   'EXE 0x80068C1C/0x80068C6C: swim loop 0x73, script key 2 of 2 (SPLIT)'),
    ('swim_fast_a',         'waternet', 'fast_a',        63, 'CHAN_BODY',   'EXE 0x80068C24: swim loop 0x3F (anim 71 with R1/R2 held), script key 1 of 2 (SPLIT)'),
    ('swim_fast_b',         'waternet', 'fast_b',        63, 'CHAN_BODY',   'EXE 0x80068C24: swim loop 0x3F, script key 2 of 2 (SPLIT)'),
    ('spike_air_warn',      'spike',   'air_warn',       35, 'CHAN_STATIC', 'EXE 0x80061450..0x800614C4: air below 300 every 25 ticks, below 150 every 10'),
    # [helper/sounds2] (end)
    # [helper/stadium-spikes] Stadium Attack's swinging spike balls (docs/stadium.md "Spike balls"): the race overlay's
    # handler 0x8013D8BC plays SE 0x81 at the ball's post every 23 ticks while Spike is within 0x400 PSX of it.
    ('stadium_spikeball',   'level',   'spikeball',     129, 'CHAN_STATIC', 'EXE overlay 0x8013D8BC: 0x80055404(obj, 0x81) every 23 ticks (+0xC9)'),
    # [helper/stadium-fireballs] Stadium Attack's lava fireballs (docs/stadium.md "Lava fireballs"): at every relaunch the
    # overlay plays SE 0x94 then 0x43, 3-D at the ball, when Spike is within 0xA00 PSX of it (0x8013DAA0).
    ('stadium_fireball',    'level',   'fireball',      148, 'CHAN_STATIC', 'EXE overlay 0x8013DD98: 0x8013DAA0(obj, 0x94) at a relaunch'),
    ('stadium_fireball_2',  'level',   'fireball_2',     67, 'CHAN_STATIC', 'EXE overlay 0x8013DDA4: 0x8013DAA0(obj, 0x43) at a relaunch (id shared with spike_hurt)'),
]
SHARED_IDS = {82, 95, 79, 121, 22, 115, 63, 114, 15, 3, 67}   # ids with two names (3: sling_ammo = ui_select, helper/uisounds;
                            # 15: spike_skid = dispenser_hit, helper/dispenser;
                            # 114: the RC car / monkey splash, helper/monkeyswim;
                            # 82: monkey voice by type, and the 2D voice at the catch EXE 0x8004BCA4;
                            # 95 / 79: Spike's knock / the monkey blaster and the slingback pellet ends;
                            # 121: the explosive pellet and the RC car's poof; 22: the RC car's rev + motor, helper/rccar;
                            # 67: Spike's hurt landing and the Stadium fireball relaunch, helper/stadium-fireballs)
# [helper/jakegrunt] Sounds from a LEVEL SE bank (not the common bank): the row of SOUNDS plus the DAT entry of the
# level bundle and the id table's bank key (EXE 0x800B2D08: key 2 = the level bank slot, ids 172-197 = level g0 i0-25).
# Not in BY_ID: no anim event names them; the Lua picks them by name (core/sound_logic.lua CHARACTER_SOUNDS).
LEVEL_SOUNDS = [
    # Jake's jump grunt: SE 177 = (key 2, g0, i5); in both Jake races the play init loads DAT 27 into the level slot
    # (EXE 0x8005C874..0x8005C8A8); 27 g0 i5 = one key (33, vel 100, program 0), 0.39 s. Vanilla CPU Jake: 177 + 17 at
    # EVERY jump (MEASURED, docs/jake.md section 4). Player Jake: double jump only, in place of spike_voice_double_jump
    # (user 2026-12-13, NOT VANILLA timing). User confirmed the clip by ear 2026-12-13.
    ('jake_voice_jump',     'jake',    'voice_jump',    177, 'CHAN_VOICE',  'EXE id table 177 = (2, 0, 5) + DAT 27 SE bank g0 i5 (docs/jake.md section 4)', 27, 2),
]

BY_ID = {}
for _row in SOUNDS: BY_ID.setdefault(_row[3], _row[0])   # anim events use the first name of an id

SOUND_DIR = 'sound/spikegmod'
LUA_FILE = 'lua/spikegmod/sound_data.lua'
FLAT_ATTACK = 32        # output samples (0.7 ms): an envelope that reaches full level this fast counts as flat. GUESS
FLAT_MIN = 0.99         # and never drops below this over the sample. GUESS

# ------------------------------------------------------------------------------------------------ WAV
def pcm_wav(path, pcm, rate, loop_start=None):
    """16-bit mono PCM WAV at `rate`; a 'cue ' chunk at loop_start (Source loops a WAV from its first cue point)."""
    data = struct.pack('<%dh' % len(pcm), *pcm)
    chunks = b'fmt ' + struct.pack('<IHHIIHH', 16, 1, 1, rate, rate * 2, 2, 16)
    if loop_start is not None:
        chunks += b'cue ' + struct.pack('<II', 28, 1) + struct.pack('<II4sIII', 1, loop_start, b'data', 0, 0, loop_start)
    chunks += b'data' + struct.pack('<I', len(data)) + data
    with open(path, 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', 4 + len(chunks)) + b'WAVE' + chunks)

# ------------------------------------------------------------------------------------------------ one sound
def classify(bank, events):
    """-> ('raw', note, velocity, program, tone) for a one-key/one-tone/no-slide/no-key-off script, else ('render',)."""
    keys = [d for t, k, d in events if k == 'key']
    others = [k for t, k, d in events if k not in ('key', 'end')]
    if len(keys) != 1 or others or keys[0][1] == 0: return ('render',)
    if [t for t, k, d in events if k == 'key'][0] != 0: return ('render',)
    note, vel, prog = keys[0]
    p = bank.se_programs.get(prog)
    tones = p.tones_for(note) if p else []
    if len(tones) != 1: return ('render',)
    return ('raw', note, vel, prog, tones[0])

def envelope_native(tone, n_pcm, rate):
    """The tone's SPU envelope (key held) sampled at the sample's native rate, and whether it is flat."""
    n_out = int(math.ceil(n_pcm * S.SPU_RATE / rate)) + 1
    env = S.adsr_envelope(tone.adsr1, tone.adsr2, n_out, n_out)
    flat = all(e >= FLAT_MIN for e in env[FLAT_ATTACK:])
    return [env[min(n_out - 1, int(i * S.SPU_RATE / rate))] for i in range(n_pcm)], flat

# helper/rccar (begin): sound 22 (the RC car's motor, GAME DATA script) is two keys: key 64 with a pitch slide (cc 0x41,
# a one-shot rev) at 0, and key 65 (a looped sample) at script time 48 (0.1 s). Exported as two files: the loop alone as
# the raw looped sample (seamless, cue at its loop start) and the rev as a render of the first key alone.
SPLIT = {'rccar_motor': 'last_key', 'rccar_rev': 'first_key',
         'swim_stroke_a': 'key0', 'swim_stroke_b': 'key1', 'swim_fast_a': 'key0', 'swim_fast_b': 'key1'}   # [helper/sounds2]
def split_events(events, how):
    keys = [n for n, (t, k, d) in enumerate(events) if k == 'key']
    if how in ('key0', 'key1'):   # [helper/sounds2] one key of a script whose keys all start together, alone
        return [(0, 'key', events[keys[int(how[-1])]][2]), (0, 'end', ())]
    if how == 'last_key':
        return [(0, 'key', events[keys[-1]][2]), (0, 'end', ())]
    return [e for e in events[:keys[1]] if e[1] != 'end'] + [(events[keys[1]][0], 'end', ())]
# helper/rccar (end)

def export_one(bank, ids, row, out_dir, bank_key=0):
    """bank_key: the id table's bank key the sound must have (0 = common bank; 2 = level bank, LEVEL_SOUNDS)."""
    name, group, fname, sid, chan, label = row[:6]
    key, g, i = ids[sid]
    if key != bank_key: raise ValueError('sound %d is in bank key %d, not %d' % (sid, key, bank_key))
    events = bank.events(g, i)
    if name in SPLIT: events = split_events(events, SPLIT[name])   # helper/rccar
    rel = '%s/%s/%s.wav' % (SOUND_DIR[len('sound/'):], group, fname)
    path = os.path.join(out_dir, *SOUND_DIR.split('/'), group, fname + '.wav')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    c = classify(bank, events)
    m = {'name': name, 'id': sid, 'se': [g, i], 'file': rel, 'channel': chan, 'label': label}
    if c[0] == 'raw':
        _, note, vel, prog, tone = c
        p = bank.se_programs[prog]
        pcm, lp, loops = bank.sample(tone)
        rate = int(round(S.tone_rate(note, tone)))
        env, flat = envelope_native(tone, len(pcm), rate)
        if not flat:
            pcm = [max(-32768, min(32767, int(round(s * e)))) for s, e in zip(pcm, env)]
        pcm_wav(path, pcm, rate, lp if loops else None)
        if loops:   # [helper/sounds2] the loop body alone (BASS loops whole files: sound_events.lua LoopStart)
            pcm_wav(path[:-4] + '_loop.wav', pcm[lp:], rate)
            m['loop_file'] = rel[:-4] + '_loop.wav'
        # vanilla volume law: the (left, right) registers the driver writes; the mono file plays at the louder side
        vl, vr = S.driver_volume(p.vol, bank.velcurve[vel], tone.vol, tone.pan)
        vol = S.output_gain(max(vl, vr))
        m.update(kind='raw', rate=rate, channels=1, samples=len(pcm), loop=bool(loops),
                 loop_start=lp if loops else None, volume=round(vol, 4), envelope_baked=not flat,
                 note=note, pan=tone.pan, vol_regs=[vl, vr])
    else:
        L, R = S.render(bank, events, S.SPU_RATE)
        peak = max([abs(x) for x in L + R] or [0])
        S.write_wav(path, L, R, S.SPU_RATE)
        m.update(kind='render', rate=S.SPU_RATE, channels=2, samples=len(L), loop=False, loop_start=None,
                 volume=1.0, peak=round(peak, 4), clipped=peak >= S.OUT_CEILING)   # the SPU's 16-bit mix hit its limit
    return m

# ------------------------------------------------------------------------------------------------ anim events
GADGET_SET = {'club': 'e8_1', 'net': 'e8_2', 'sling': 'e8_4', 'punch': 'e8_6'}   # apeexport.CHARACTERS: e8_1 = stun club, e8_2 = net,
                                                                # e8_4 = slingback (anim >= 128)
# helper/sling: the slingback's event list (GAME DATA entry 8 +0x2BC48, after its transition rows; not in
# sounds.ANIM_EVENT_LISTS). Its gadget anims (>= 128) go into the 'main' list: the sequence names are unique, so the
# client plays them while Spike holds the slingback without a 'sling' list (sound_events.lua knows club / net only).
SLING_EVENTS = 0x2BC48

PUNCH_EVENTS = 0x2E230     # helper/punch: the Magic Punch's event list (after its 14 rows at +0x2E1F4 and the 0xFF word)

def sling_sound_events(entry8, start=SLING_EVENTS):
    """-> (anim, frame, sound id) of the slingback list (or another gadget list at `start`), gadget anims only (the
    list also repeats main anims 23 / 24)."""
    o, out = start, []
    while entry8[o] != 0xFF:
        a, f, t, x = entry8[o:o + 4]
        if t not in S.EVENT_LEN: raise ValueError('event type %d at %#x' % (t, o))
        if a >= 128:
            if t == 1: out.append((a, f, x))
            elif t == 8 and x in S.VOICE: out.append((a, f, S.VOICE[x]))
        o += S.EVENT_LEN[t]
    return out

def seq_name(which, anim):
    """Vanilla anim index in an event list -> the sequence name in the compiled spike.mdl (apeexport.NAMES)."""
    f = 'anim_%02d' % anim if anim < 128 else '%s_%02d' % (GADGET_SET[which], anim - 128)
    return apeexport.NAMES['spike'].get(f, f)

def anim_events(entry8, warn=print):
    """EXE 0x80063508/0x80063528 walk Spike's main list always and the held gadget's list as well.
    -> {'main': {seq: [(frame, name), ...]}, 'club': {...}, 'net': {...}}"""
    out = {}
    for key, which in (('main', 'spike'), ('club', 'club'), ('net', 'net')):
        d = out[key] = {}
        for anim, frame, sid in S.anim_sound_events(entry8, which):
            name = BY_ID.get(sid)
            if name is None:
                warn('sound %d (anim %d frame %d, %s list) is not in soundexport.SOUNDS: skipped' % (sid, anim, frame, which))
                continue
            d.setdefault(seq_name(which, anim), []).append((frame, name))
    for anim, frame, sid in sling_sound_events(entry8):
        name = next((r[0] for r in SOUNDS if r[3] == sid and r[1] == 'sling'), BY_ID.get(sid))
        if name is None:
            warn('sound %d (anim %d frame %d, sling list) is not in soundexport.SOUNDS: skipped' % (sid, anim, frame)); continue
        out['main'].setdefault(seq_name('sling', anim), []).append((frame, name))
    for anim, frame, sid in sling_sound_events(entry8, PUNCH_EVENTS):      # helper/punch: same rule as the slingback
        name = next((r[0] for r in SOUNDS if r[3] == sid and r[1] == 'punch'), BY_ID.get(sid))
        if name is None:
            warn('sound %d (anim %d frame %d, punch list) is not in soundexport.SOUNDS: skipped' % (sid, anim, frame)); continue
        out['main'].setdefault(seq_name('punch', anim), []).append((frame, name))
    return out

# ------------------------------------------------------------------------------------------------ Lua
def _lstr(s): return '"%s"' % s.replace('\\', '\\\\').replace('"', '\\"')

def lua_table(manifest, events):
    L = ['-- GENERATED by builder/soundexport.py from the player\'s own disc at build time. Do not edit; not in git.',
         '-- sounds: name -> WAV under sound/, volume (vanilla script volume), Source channel, vanilla sound id.',
         '-- anim_events: list -> sequence name -> {vanilla frame (30 fps), sound name} (EXE 0x80064454, DAT entry 8).',
         'return {', '  sounds = {']
    for m in manifest:
        lf = (', loop_file = %s' % _lstr(m['loop_file'])) if m.get('loop_file') else ''   # [helper/sounds2]
        L.append('    %s = {file = %s, volume = %s, channel = %s, id = %d, kind = %s%s},' % (
            m['name'], _lstr(m['file']), repr(m['volume']), _lstr(m['channel']), m['id'], _lstr(m['kind']), lf))
    L += ['  },', '  anim_events = {']
    for key in ('main', 'club', 'net'):
        L.append('    %s = {' % key)
        for seq in sorted(events.get(key, {})):
            evs = ', '.join('{%d, %s}' % (f, _lstr(n)) for f, n in events[key][seq])
            L.append('      [%s] = {%s},' % (_lstr(seq), evs))
        L.append('    },')
    L += ['  },', '}']
    return '\n'.join(L) + '\n'

# ------------------------------------------------------------------------------------------------ step
def export_sounds(disc, base, warn=print):
    """Write every SOUNDS entry, the manifest and the Lua table into the addon folder `base`. Returns the manifest.
    One sound that fails is skipped with a warning; a failure to read the bank raises (build.py catches it)."""
    exe = S.exe_bytes(disc)
    S.load_pitch_table(exe)
    bank = S.common_bank(disc)
    ids = S.sound_ids(exe)
    manifest = []
    for row in SOUNDS:
        try:
            m = export_one(bank, ids, row, base); manifest.append(m)
            if m.get('clipped'): warn('sound %s clips (peak %.2f)' % (m['name'], m['peak']))
        except Exception as e: warn('sound %s (id %d) skipped: %s: %s' % (row[0], row[3], type(e).__name__, e))
    for row in LEVEL_SOUNDS:   # [helper/jakegrunt] level-bank sounds (one bank read per row; there is one row)
        try:
            _, se = S.level_banks(disc, row[6])
            if se is None: raise ValueError('DAT %d has no SE bank' % row[6])
            m = export_one(se, ids, row, base, bank_key=row[7]); m['bank'] = row[6]; manifest.append(m)
        except Exception as e: warn('sound %s (id %d) skipped: %s: %s' % (row[0], row[3], type(e).__name__, e))
    events = anim_events(disc.entry(8), warn)
    with open(os.path.join(base, *SOUND_DIR.split('/'), 'manifest.json'), 'w', encoding='utf-8') as f:
        json.dump({'sounds': manifest, 'anim_events': {k: {s: [list(e) for e in v] for s, v in d.items()}
                                                       for k, d in events.items()}}, f, indent=1)
    lua = os.path.join(base, *LUA_FILE.split('/'))
    os.makedirs(os.path.dirname(lua), exist_ok=True)
    with open(lua, 'w', encoding='utf-8', newline='\n') as f: f.write(lua_table(manifest, events))
    return manifest
