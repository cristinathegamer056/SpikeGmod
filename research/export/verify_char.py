"""Round-trip check for any character: re-pose the exported SMDs with Source rules and compare to the decoder.
usage: python verify_char.py <disc.bin> <outdir> <char> [preview.png]"""
import sys, os, numpy as np
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.dirname(__file__))
import builder.apeexport as X, verify_smd as V
disc, out, ch = sys.argv[1:4]; DISC = X.Disc(disc); cfg, d = X.char_cfg(DISC, ch)
SETS = dict(X.set_models(DISC, cfg, d))   # Jake: Spike's sets driving his mesh (apeexport.RigOn)
parents, bind, tris = V.read_smd(os.path.join(out, f'{ch}_ref.smd')); Wb = V.worlds(parents, bind[0])
bad = {}; scale = 0.25; worst = 0; nfr = 0; nanim = 0
for pre, kw in cfg['sets']:
    m = SETS[pre]
    B = X.world(m.local_from(*SETS[cfg['sets'][0][0]].anim_frames(0)[0]))
    for ai, r in enumerate(m.ranges):
        p = os.path.join(out, 'anims', f'{pre}_{ai:02d}.smd')
        if not os.path.exists(p): continue
        _, frames, _ = V.read_smd(p); want_frames = m.anim_frames(ai); nanim += 1
        nm = f'{pre}_{ai:02d}'
        if X.NAMES.get(ch, {}).get(nm, nm) in X.LOOPS: want_frames = X.loop_frames(want_frames)   # + wrap frame
        assert len(frames) == len(want_frames), (nm, len(frames), len(want_frames))
        for fr, (root, ang) in zip(frames, want_frames):
            Wa = V.worlds(parents, fr); Wd = X.world(m.local_from(root, ang))
            for mat, vs in tris[::5]:
                for bone, pp, n, u, v in vs:
                    got = (Wa[bone] @ np.linalg.inv(Wb[bone]) @ np.append(pp, 1))[:3]
                    R, t = Wd[bone]; R0, t0 = B[bone]
                    want = X.C @ (R @ (R0.T @ (X.C.T @ (pp / scale) - t0)) + t) * scale   # X.C: PSX -> SMD (faces -Y; studiomdl turns sequences +90)
                    e = float(np.abs(got - want).max()); worst = max(worst, e)
                    if e > 0.01: bad.setdefault((pre, ai), []).append((round(e, 3), bone))
            nfr += 1
print(f'{ch}: {nanim} anims, {nfr} frames, worst vertex error {worst:.5f} units')
flips = sum(1 for _, vs in tris if np.dot(np.cross(vs[1][1] - vs[0][1], vs[2][1] - vs[0][1]), vs[0][2] + vs[1][2] + vs[2][2]) < 0)
print(f'triangles {len(tris)}, winding disagreeing with normals: {flips}')
if len(sys.argv) > 4:
    import glob
    names = sorted(os.path.basename(f)[:-4] for f in glob.glob(os.path.join(out, 'anims', '*.smd')))
    orig = V.read_smd
    # reuse V.preview, which takes anims 0 and 9 by number: point it at this character's files
    V.read_smd = lambda path: orig(path.replace('anim_00', names[0]).replace('anim_09', names[min(9, len(names) - 1)]))
    V.preview(out, parents, tris, Wb, sys.argv[4])
print({k: (len(v), max(v)) for k, v in bad.items()})
