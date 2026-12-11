"""Read back what studiomdl wrote (.mdl bone names, .vvd vertices per LOD), for tests and checks.

Layouts: Source SDK 2013 studio.h (studiohdr_t v48: numbones @156, boneindex @160, numbodyparts @232, bodypartindex @236;
mstudiobone_t 216 bytes, name offset @0) and vertexFileHeader_t (64 bytes; mstudiovertex_t 48 bytes).
"""
import math, struct
import numpy as np

def bone_names(mdl_path):
    with open(mdl_path, 'rb') as f: d = f.read()
    if d[:4] != b'IDST': raise ValueError('not an IDST mdl')
    nb, bi = struct.unpack_from('<ii', d, 156); out = []
    for i in range(nb):
        o = bi + i * 216; s = o + struct.unpack_from('<i', d, o)[0]
        out.append(d[s:d.index(b'\0', s)].decode('ascii', 'replace'))
    return out

def vvd_lods(vvd_path):
    """[(pos[n,3], bone[n]) per LOD] in model space (the game's frame), first bone of each vertex."""
    with open(vvd_path, 'rb') as f: d = f.read()
    if d[:4] != b'IDSV': raise ValueError('not an IDSV vvd')
    nlods = struct.unpack_from('<i', d, 12)[0]; counts = struct.unpack_from('<8i', d, 16)
    nfix, fixstart, vstart = struct.unpack_from('<3i', d, 48)
    def verts(first, n):
        a = np.frombuffer(d, np.uint8, n * 48, vstart + first * 48).reshape(n, 48)
        pos = a[:, 16:28].copy().view('<f4').reshape(n, 3); bone = a[:, 12].astype(int)
        return pos.astype(float), bone
    out = []
    for lod in range(nlods):
        if nfix == 0: out.append(verts(0, counts[lod])); continue
        P, B = [], []
        for k in range(nfix):
            fl, src, n = struct.unpack_from('<3i', d, fixstart + 12 * k)
            if fl >= lod: p, b = verts(src, n); P.append(p); B.append(b)
        out.append((np.concatenate(P), np.concatenate(B)) if P else (np.zeros((0, 3)), np.zeros(0, int)))
    return out

def _quat64(v):
    x, y, z = ((((v >> s) & 0x1fffff) - 1048576) / 1048576.5 for s in (0, 21, 42))
    w = math.sqrt(max(0.0, 1 - x * x - y * y - z * z))
    return (x, y, z, -w if v >> 63 else w)

def _quat48(a, b, c):
    x, y, z = (a - 32768) / 32768, (b - 32768) / 32768, ((c & 0x7fff) - 16384) / 16384
    w = math.sqrt(max(0.0, 1 - x * x - y * y - z * z))
    return (x, y, z, -w if c & 0x8000 else w)

def quat_matrix(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])

def euler_matrix(rx, ry, rz):   # RadianEuler -> matrix, Rz * Ry * Rx (as in the SMD)
    cx, sx, cy, sy, cz, sz = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry), math.cos(rz), math.sin(rz)
    return (np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]]) @ np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
            @ np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]]))

def ref_turn(mdl_path, anim=b'@ref'):
    """Rotation the game applies on top of the .vvd vertices in the '@ref' animation (the bind pose as a sequence):
    root bone rotation in that animation times the inverse of the root's bind rotation. A 3x3 matrix.
    mstudioanimdesc_t (100 bytes): name @4, animindex @56; mstudioanim_t: bone u8, flags u8 (0x20 RAWROT2 = Quaternion64,
    0x02 RAWROT = Quaternion48), nextoffset s16, data."""
    with open(mdl_path, 'rb') as f: d = f.read()
    nb, bi = struct.unpack_from('<ii', d, 156)
    bind = euler_matrix(*struct.unpack_from('<3f', d, bi + 60))       # mstudiobone_t.rot (RadianEuler) @60
    nanim, ai = struct.unpack_from('<ii', d, 180)
    for k in range(nanim):
        o = ai + k * 100; s = o + struct.unpack_from('<i', d, o + 4)[0]
        if d[s:d.index(b'\0', s)] != anim: continue
        p = o + struct.unpack_from('<i', d, o + 56)[0]
        while True:
            bone, fl, nxt = struct.unpack_from('<BBh', d, p)
            if bone == 0:
                if fl & 0x20: q = _quat64(struct.unpack_from('<Q', d, p + 4)[0])
                elif fl & 0x02: q = _quat48(*struct.unpack_from('<3H', d, p + 4))
                else: raise ValueError('root of @ref is not a raw rotation (flags %#x)' % fl)
                return quat_matrix(q) @ bind.T
            if nxt == 0: break
            p += nxt
    raise ValueError('no %s animation with a root bone' % anim.decode())
