"""Rigid (one-matrix) models of Ape Escape, e.g. Spike's gadgets, read from the user's disc.

Format (decoded 2026-12-09, research/NOTES.md "Gadget models"): disc entry 8 holds three type-1 blocks
(0x34B0, 0x8E18, 0xD788). Each is a bundle: u32 count, then count u32 offsets in 4-byte words from the block
start. Each item is a rigid model, drawn by the rigid projector 0x800161C0 (descriptor +0 = this header,
vertex count = header +6):
    u16 a, u16 faces, u16 b, u16 verts, u32 colour word (low 16 bits = colour count; bit 31 set on most),
    colours (RGBx), vertices (SVECTOR, 8 B), faces (same records as the skeletal models: builder.apeexport.Model).
The faces end 4 bytes before the next item (a zero word). `a` and `b` are not understood (GUESS: flags).
"""
import struct
import numpy as np

BLOCKS = (0x34B0, 0x8E18, 0xD788)   # entry 8 type-1 blocks (entry 8 table types)

def bundle(d, block):
    """offsets (in d) of the items of one type-1 block."""
    n = struct.unpack_from('<I', d, block)[0]
    return [block + 4 * o for o in struct.unpack_from('<%dI' % n, d, block + 4)]

def parse_faces(d, o, nf):
    faces = []
    for _ in range(nf):
        b0, b1, b2, cmd = d[o:o + 4]; quad, tex = bool(cmd & 8), bool(cmd & 4)
        f = dict(cmd=cmd, idx=struct.unpack_from('<4H', d, o + 4)[:4 if quad else 3], tex=tex)
        if tex:
            f['uv'] = [(d[o + 12], d[o + 13]), (d[o + 16], d[o + 17]), (d[o + 20], d[o + 21])] + ([(d[o + 22], d[o + 23])] if quad else [])
            f['clut'] = struct.unpack_from('<H', d, o + 14)[0]; f['tpage'] = struct.unpack_from('<H', d, o + 18)[0]
            f['tcol'] = list(d[o + b1 * 4 - 4:o + b1 * 4])   # helper/netglow: texture modulation colours (last word)
        else:
            f['col'] = list(d[o + 12:o + 16])
        if b1 == 0: raise ValueError('bad face record at 0x%x' % o)
        faces.append(f); o += b1 * 4
    return faces, o

class RigidModel:
    def __init__(self, d, hdr):
        self.d, self.hdr = d, hdr
        self.a, self.nf, self.b, self.nv = struct.unpack_from('<4H', d, hdr)
        self.cword = struct.unpack_from('<I', d, hdr + 8)[0]; self.ncol = self.cword & 0xFFFF
        cols = hdr + 12; verts = cols + 4 * self.ncol; faces = verts + 8 * self.nv
        self.pal = [tuple(d[cols + 4 * i:cols + 4 * i + 3]) for i in range(self.ncol)]
        self.verts_off, self.faces_off = verts, faces
        self.v = np.array([struct.unpack_from('<3h', d, verts + 8 * k) for k in range(self.nv)], float)
        self.faces, self.end = parse_faces(d, faces, self.nf)
        for f in self.faces:
            if max(f['idx']) >= self.nv: raise ValueError('vertex index out of range in model 0x%x' % hdr)
