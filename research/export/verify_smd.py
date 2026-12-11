"""Read the exported SMDs back with Source's rules (local = T * Rz*Ry*Rx, world = parent * local, rigid skinning
through the reference pose) and compare every vertex of every frame with the direct decode (spike_export.Model).
Also renders textured previews from the SMD + TGA files alone.
usage: python verify_smd.py <disc.bin> <outdir> [preview.png]"""
import sys, os, math, struct, zlib
import numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.dirname(__file__))
import builder.apeexport as X

def read_smd(path):
    L = [l.strip() for l in open(path)]
    i = L.index('nodes') + 1; parents = []
    while L[i] != 'end': parents.append(int(L[i].split()[-1])); i += 1
    i = L.index('skeleton') + 1; frames = []; cur = None
    while L[i] != 'end':
        if L[i].startswith('time'): cur = {}; frames.append(cur)
        else:
            v = L[i].split(); cur[int(v[0])] = tuple(map(float, v[1:7]))
        i += 1
    tris = []
    if 'triangles' in L:
        i = L.index('triangles') + 1
        while L[i] != 'end':
            mat = L[i]; vs = []
            for k in range(3):
                v = L[i + 1 + k].split(); vs.append((int(v[0]), np.array(list(map(float, v[1:4]))), np.array(list(map(float, v[4:7]))), float(v[7]), float(v[8])))
            tris.append((mat, vs)); i += 4
    return parents, frames, tris

def worlds(parents, fr):
    W = []
    for b, p in enumerate(parents):
        x, y, z, ax, ay, az = fr[b]
        M = np.eye(4); M[:3, :3] = X.rz(az) @ X.ry(ay) @ X.rx(ax); M[:3, 3] = (x, y, z)
        W.append(M if p < 0 else W[p] @ M)
    return W

def main():
    disc, out = sys.argv[1], sys.argv[2]
    m = X.Model(X.Disc(disc).entry(8)); scale = None
    parents, bind, tris = read_smd(os.path.join(out, 'spike_ref.smd'))
    Wb = worlds(parents, bind[0])
    # undo rigid skinning: SMD vertex -> bone local, keyed by the original vertex (match on bind position)
    direct_bind = X.world(m.frame_local(m.ranges[0][0]))
    root_t = direct_bind[0][1]; scale = bind[0][0][2] / (X.C @ root_t)[2] if (X.C @ root_t)[2] else 0.25
    worst = 0.0; nfr = 0
    for ai, (a, b, _) in enumerate(m.ranges):
        _, frames, _ = read_smd(os.path.join(out, 'anims', f'anim_{ai:02d}.smd'))
        assert len(frames) == b - a + 1, (ai, len(frames))
        for k, fr in enumerate(range(a, b + 1)):
            Wa = worlds(parents, frames[k]); Wd = X.world(m.frame_local(fr))
            for mat, vs in tris[::7]:
                for bone, p, n, u, v in vs:
                    loc = np.linalg.inv(Wb[bone]) @ np.append(p, 1)
                    got = (Wa[bone] @ loc)[:3]
                    # the same vertex straight from the decoder
                    R, t = Wd[bone]; R0, t0 = direct_bind[bone]
                    psx_local = R0.T @ (X.C.T @ (p / scale) - t0)
                    want = X.C @ (R @ psx_local + t) * scale
                    worst = max(worst, float(np.abs(got - want).max()))
            nfr += 1
    print(f'checked {nfr} frames of {len(m.ranges)} anims; worst vertex error {worst:.5f} Source units')
    # normals: outward? (dot of face normal with vertex normal written)
    flips = sum(1 for _, vs in tris if np.dot(np.cross(vs[1][1] - vs[0][1], vs[2][1] - vs[0][1]), vs[0][2] + vs[1][2] + vs[2][2]) < 0)
    print(f'triangles {len(tris)}, faces whose winding disagrees with the vertex normals: {flips}')
    if len(sys.argv) > 3: preview(out, parents, tris, Wb, sys.argv[3])

def read_tga(path):
    d = open(path, 'rb').read(); w, h = struct.unpack_from('<HH', d, 12)
    return np.frombuffer(d[18:18 + w * h * 4], np.uint8).reshape(h, w, 4)[:, :, [2, 1, 0, 3]]

def preview(out, parents, tris, Wb, png):
    texs = {}
    def tex(mat):
        if mat not in texs: texs[mat] = read_tga(os.path.join(out, 'materials', mat + '.tga'))
        return texs[mat]
    tiles = []
    for ai in (0, 9):
        _, frames, _ = read_smd(os.path.join(out, 'anims', f'anim_{ai:02d}.smd'))
        Wa = worlds(parents, frames[len(frames) // 2])
        P = []
        for mat, vs in tris:
            P.append([(Wa[b] @ np.linalg.inv(Wb[b]) @ np.append(p, 1))[:3] for b, p, n, u, v in vs])
        P = np.array(P)
        for yaw in (0, math.pi / 2, math.pi, -math.pi / 2):
            tiles.append(raster(P, tris, tex, yaw))
    img = np.concatenate([np.concatenate(tiles[:4], 1), np.concatenate(tiles[4:], 1)], 0)
    h, w, _ = img.shape; raw = b''.join(b'\0' + img[y].tobytes() for y in range(h))
    ch = lambda t, b: struct.pack('>I', len(b)) + t + b + struct.pack('>I', zlib.crc32(t + b) & 0xffffffff)
    open(png, 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw)) + ch(b'IEND', b''))

def raster(P, tris, tex, yaw, W=300):
    # Source: x forward, y left, z up. Camera looks from +x rotated by yaw; screen right = -y, up = z.
    c, s = math.cos(yaw), math.sin(yaw)
    Q = np.stack([-(P[..., 1] * c - P[..., 0] * s), -P[..., 2], -(P[..., 0] * c + P[..., 1] * s)], -1)
    mn = Q.reshape(-1, 3).min(0); mx = Q.reshape(-1, 3).max(0); sc = (W - 20) / max(mx[0] - mn[0], mx[1] - mn[1])
    img = np.full((W, W, 3), 40, np.uint8); zb = np.full((W, W), 1e9)
    for (mat, vs), q in zip(tris, Q):
        p = (q - mn) * sc + 10
        if (p[1, 0] - p[0, 0]) * (p[2, 1] - p[0, 1]) - (p[1, 1] - p[0, 1]) * (p[2, 0] - p[0, 0]) <= 0: continue  # backface cull (tests winding)
        x0, y0 = np.floor(p[:, :2].min(0)).astype(int); x1, y1 = np.ceil(p[:, :2].max(0)).astype(int)
        xs, ys = np.meshgrid(np.arange(max(x0, 0), min(x1 + 1, W)), np.arange(max(y0, 0), min(y1 + 1, W)))
        if xs.size == 0: continue
        a, b, cc = p; den = (b[1] - cc[1]) * (a[0] - cc[0]) + (cc[0] - b[0]) * (a[1] - cc[1])
        if abs(den) < 1e-9: continue
        w0 = ((b[1] - cc[1]) * (xs - cc[0]) + (cc[0] - b[0]) * (ys - cc[1])) / den
        w1 = ((cc[1] - a[1]) * (xs - cc[0]) + (a[0] - cc[0]) * (ys - cc[1])) / den; w2 = 1 - w0 - w1
        mm = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6); z = w0 * a[2] + w1 * b[2] + w2 * cc[2]; mm &= z < zb[ys, xs]
        T = tex(mat); u = w0 * vs[0][3] + w1 * vs[1][3] + w2 * vs[2][3]; v = w0 * vs[0][4] + w1 * vs[1][4] + w2 * vs[2][4]
        tu = np.clip((u * 256).astype(int), 0, 255); tv = np.clip(((1 - v) * 256).astype(int), 0, 255)
        col = T[tv, tu]; mm &= col[..., 3] > 0
        zb[ys[mm], xs[mm]] = z[mm]; img[ys[mm], xs[mm]] = col[..., :3][mm]
    return img

if __name__ == '__main__': main()
