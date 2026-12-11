"""Models and sprites of the monkeys' attacks, from the user's own disc (lua/spikegmod/core/monkey_attack.lua uses them).

Source (helper/fight 2026-12-10, docs/monkeys_study.md section 8):
- Held items: disc entry 8 block 0xD788 (descriptors 0x800F4630, drawn by EXE 0x80039ED4 / 0x8003A214 for every enabled
  action group whose table 0x800AEBB4 entry names an item). Item 5 = machine gun (g0), item 6 = blaster (g5), both on
  matrix 17 (bone 16, the hand); item 7 = missile pack (g1) on matrix 3 (bone 2). Kept in the bone's own frame.
- Shots: block 0x8E18 (descriptors 0x800F4C30 + 16 * item, drawn by 0x80059B54 for kinds >= 6). Item 1 = missile
  (kind 6), item 3 = rock (kind 7), item 12 = bomb (kind 10). Item 4 = the crate of kinds 8 / 9 (no record uses g3).
- Banana peel (kind 5): a sprite, disc entry 2 (tim_stream): texture page 0x5B (4 bit), CLUT 0x7CAD, 8 frames of
  32 x 32 at u = 32 * frame, v = 64 (EXE 0x80059780 / 0x8005A04C; matches the research copy's VRAM capture).
Scale 0.25 (PSX -> GMod) as every other model.
"""
import os
import numpy as np
from builder import vtf
from builder.apeexport import sample_page, tim_stream
from builder.gadgetmodels import STATIC_TURN, write_gadget
from builder.rigid import RigidModel, bundle

ENTRY = 8
HELD_BLOCK, SHOT_BLOCK = 0xD788, 0x8E18
HELD = {'monkey_gun': 5, 'monkey_blaster': 6, 'monkey_pack': 7}
SHOTS = {'monkey_missile': 1, 'monkey_rock': 3, 'monkey_bomb': 12}
BANANA_ENTRY, BANANA_TPAGE, BANANA_CLUT, BANANA_FRAMES = 2, 0x5B, 0x7CAD, 8
PREFIX = 'spikegmod/attack'
MAT_DIR = 'materials/spikegmod/attack'
MASS = 1.0   # GUESS (props only; the entities move them)


def models(d):
    held, shots = bundle(d, HELD_BLOCK), bundle(d, SHOT_BLOCK)
    out = {name: RigidModel(d, held[i]) for name, i in HELD.items()}
    out.update({name: RigidModel(d, shots[i]) for name, i in SHOTS.items()})
    return out


def banana_frames(disc):
    """8 RGBA 32 x 32 frames of the peel (colour 0 transparent)."""
    vram = np.zeros((512, 1024), np.uint16)
    tim_stream(disc.entry(BANANA_ENTRY), vram)
    page = sample_page(vram, BANANA_TPAGE, BANANA_CLUT)
    return [page[64:96, 32 * f:32 * f + 32].copy() for f in range(BANANA_FRAMES)]


def write_sprite_vmt(path, texture):
    lines = ['"UnlitGeneric"', '{', '\t"$basetexture" "%s"' % texture, '\t"$translucent" "1"',
             '\t"$vertexalpha" "1"', '\t"$vertexcolor" "1"', '\t"$nocull" "1"', '}']
    with open(path, 'w', newline='\n') as f: f.write('\n'.join(lines) + '\n')


def export_sprites(disc, addon_base):
    """materials/spikegmod/attack/banana_<n>.vtf/.vmt into the addon. Returns the names."""
    out = os.path.join(addon_base, *MAT_DIR.split('/'))
    os.makedirs(out, exist_ok=True)
    names = []
    for i, rgba in enumerate(banana_frames(disc)):
        name = 'banana_%d' % i
        vtf.write_vtf(os.path.join(out, name + '.vtf'), rgba, 'vanilla')
        write_sprite_vmt(os.path.join(out, name + '.vmt'), PREFIX + '/' + name)
        names.append(name)
    return names


def export_models(disc, out, scale=0.25, turn=STATIC_TURN):
    """Write <name>.qc, SMDs and TGAs for every attack model into out. Returns the names (compiled as
    models/spikegmod/<name>.mdl)."""
    d = disc.entry(ENTRY)
    vram = np.zeros((512, 1024), np.uint16)
    for e in (5, 9): tim_stream(disc.entry(e), vram)
    os.makedirs(out, exist_ok=True)
    for name, m in models(d).items():
        write_gadget(name, [(name, m, m.v)], vram, out, scale, turn)
        qc = [f'$modelname "spikegmod/{name}.mdl"', '$cdmaterials "models/spikegmod/"', '$staticprop',
              '$surfaceprop "default"', f'$body "body" "{name}_ref.smd"', f'$sequence "idle" "{name}_ref.smd"',
              f'$collisionmodel "{name}_phys.smd"', '{', f'  $mass {MASS}', '}']
        with open(os.path.join(out, name + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    return list(HELD) + list(SHOTS)
