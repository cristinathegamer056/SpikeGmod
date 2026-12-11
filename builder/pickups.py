"""Pickup models (cookie, energy chip, big energy chip, 1-up) from the user's own disc, as static props.

Source (helper/health 2026-12-09, docs/health_study.md "Pickups"): disc entry 8 type-1 block 0x8E18 (builder/rigid.py),
loaded at RAM 0x80103000 in the Fossil Field capture; each item has a 16-byte descriptor at 0x800F4C30 + 16 * item.
- item 15: the energy chip. GAME DATA + EXE: the chip counter's 3-D chip (0x8005FFA0 jal 0x800207B4 with the
  descriptor 0x800F4D20 = item 15) and the yellow triangle seen next to the counter in the research copy.
- item 14: the cookie (brown disc, 108 x 108 x 22 PSX, textured page 0x3D CLUT 0x70B7). Identified by look (render
  previews); its world-object code was not traced: GUESS on the pairing, the look is unmistakable.
- item 17: the 1-up (Spike's red shirt, page 0x2F CLUT 0x36FF), the same shirt as the lives HUD icon. By look.
- item 16: a bigger hollow yellow triangle. GUESS: the big energy chip (pickup kind 5); not traced.
- items 18 / 19: the slingback ammo, kinds 6 (explosive, counter 0x800F51C1) and 7 (homing, 0x800F51C2). EXE: the
  world-object draw switch 0x80084454 (jump table 0x800A61B8 by object kind - 1) draws kind 6 with item 0x12 and kind 7
  with item 0x13 (0x80084498 / 0x800844A0 -> 0x800845E0); the same switch gives kind 1 item 14 (cookie), kind 2 item
  17 (1-up), kind 3 item 15 (chip), kind 5 item 16 (big chip), which confirms the guesses above. Kind 4: item 13.
Vertices are kept in the item's own frame (centred on its origin, as stored), scale 0.25 (PSX -> GMod).
"""
import os
import numpy as np
from builder.apeexport import tim_stream
from builder.gadgetmodels import STATIC_TURN, write_gadget
from builder.rigid import RigidModel, bundle

ENTRY, BLOCK = 8, 0x8E18
ITEMS = {'pickup_cookie': 14, 'pickup_chip': 15, 'pickup_chip_big': 16, 'pickup_life': 17,
         'pickup_ammo_explosive': 18, 'pickup_ammo_homing': 19}
MASS = 1.0   # GUESS (props only; the pickups are triggers)


def models(d):
    its = bundle(d, BLOCK)
    return {name: RigidModel(d, its[i]) for name, i in ITEMS.items()}


def export_pickups(disc, out, prefix='spikegmod', scale=0.25, turn=STATIC_TURN):
    """Write <name>.qc, SMDs and TGAs for every pickup into out from the open Disc. Returns the names."""
    d = disc.entry(ENTRY)
    vram = np.zeros((512, 1024), np.uint16)
    for e in (5, 9): tim_stream(disc.entry(e), vram)
    os.makedirs(out, exist_ok=True)
    for name, m in models(d).items():
        write_gadget(name, [(name, m, m.v)], vram, out, scale, turn)
        qc = [f'$modelname "{prefix}/{name}.mdl"', f'$cdmaterials "models/{prefix}/"', '$staticprop',
              '$surfaceprop "default"', f'$body "body" "{name}_ref.smd"', f'$sequence "idle" "{name}_ref.smd"',
              f'$collisionmodel "{name}_phys.smd"', '{', f'  $mass {MASS}', '}']
        with open(os.path.join(out, name + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    return list(ITEMS)
