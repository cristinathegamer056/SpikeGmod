"""Stun club and net STAND-INS built from boxes: the FALLBACK when the real models (builder/gadgetmodels.py, decoded
from disc entry 8) cannot be decoded. Every size is a GUESS. Units are Source units (Spike is about 50 units tall).
Like the real models, the grip is at the origin and the head points along -Z (gadget_draw.lua relies on that).
"""
import math, os
import numpy as np
from builder.apeexport import write_tga

WOOD = 'gadget_wood'
GLOW = 'gadget_glow'     # the build adds $selfillum to this material
GLOW_MATERIALS = {GLOW}
COLOURS = {WOOD: (150, 100, 50, 255), GLOW: (255, 230, 80, 255)}

def box(centre, size, yaw_y=0.0):
    """12 triangles (CCW seen from outside) for a box; rotated by yaw_y radians about the y axis. Returns [(pts, normal)]."""
    c, s = math.cos(yaw_y), math.sin(yaw_y)
    R = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    h = np.array(size, float) / 2; tris = []
    for a in range(3):
        u, v = (a + 1) % 3, (a + 2) % 3
        for sign in (1, -1):
            corners = []
            for cu, cv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = np.zeros(3); p[a] = sign * h[a]; p[u] = cu * h[u]; p[v] = cv * h[v]; corners.append(p)
            if sign < 0: corners = corners[::-1]
            n = np.zeros(3); n[a] = sign
            pts = [R @ p + centre for p in corners]; nn = R @ n
            tris += [([pts[0], pts[1], pts[2]], nn), ([pts[0], pts[2], pts[3]], nn)]
    return tris

def club_boxes():   # (centre, size, yaw, material) GUESS: 1 x 1 x 14 handle, 4-unit glowing head (head along -Z)
    return [((0, 0, -7), (1, 1, 14), 0, WOOD), ((0, 0, -16), (4, 4, 4), 0, GLOW)]

def net_boxes():    # GUESS: 16-unit handle, hoop of 8 boxes, 8 units across, in the x-z plane at the head (-Z)
    out = [((0, 0, -8), (1, 1, 16), 0, WOOD)]
    r = 4.0; zc = -(16 + r)
    for k in range(8):
        a = 2 * math.pi * k / 8
        # box at angle a on the circle; its long side is tangent to the circle
        out.append(((r * math.sin(a), 0, zc + r * math.cos(a)), (2 * r * math.tan(math.pi / 8), 0.5, 0.5), a + math.pi / 2, WOOD))
    return out

def write_smd(path, boxes):
    L = ['version 1', 'nodes', '0 "root" -1', 'end', 'skeleton', 'time 0', '0 0 0 0 0 0 0', 'end', 'triangles']
    for centre, size, yaw, mat in boxes:
        for pts, n in box(np.array(centre, float), size, yaw):
            L.append(mat)
            for p in pts: L.append('0 %.5f %.5f %.5f %.5f %.5f %.5f 0.5 0.5 1 0 1.0' % (*p, *n))
    L.append('end')
    with open(path, 'w', newline='\n') as f: f.write('\n'.join(L) + '\n')

def export_gadgets(out, prefix='spikegmod'):
    """Write club.qc / net.qc, their SMDs and the two material TGAs into out. Returns ['club', 'net']."""
    os.makedirs(os.path.join(out, 'materials'), exist_ok=True)
    for name, col in COLOURS.items():
        write_tga(os.path.join(out, 'materials', name + '.tga'), np.tile(np.array(col, np.uint8), (16, 16, 1)))
    for which, boxes in (('club', club_boxes()), ('net', net_boxes())):
        write_smd(os.path.join(out, which + '_ref.smd'), boxes)
        qc = [f'$modelname "{prefix}/{which}.mdl"', f'$cdmaterials "models/{prefix}/"', '$staticprop', '$surfaceprop "wood"',
              f'$body "body" "{which}_ref.smd"', f'$sequence "idle" "{which}_ref.smd"',
              # physics: the same boxes (convex pieces), so a dropped or spawned gadget is solid; mass is a GUESS
              f'$collisionmodel "{which}_ref.smd"', '{', '  $mass 2.0', '  $maxconvexpieces 16', '}']
        with open(os.path.join(out, which + '.qc'), 'w', newline='\n') as f: f.write('\n'.join(qc) + '\n')
    return ['club', 'net']
