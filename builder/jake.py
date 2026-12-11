"""Jake (also called Buzz; Hiroki in Japan): where his model and animations are on the disc, and how to pose
his mesh with Spike's animations. Research module for the "playable Jake" plan (docs/jake.md); not wired into the build.

Evidence (docs/jake.md, research/NOTES.md "Jake / Buzz"):
  - GAME DATA: the blue-haired boy (u16 header 295 faces, 18 bones, 271 verts) is in DAT entries 38, 72, 199 (x2), 241
    and 247 (x3), byte-identical geometry in every copy. Bones 0-15 are Spike's bones 0-15 EXACTLY (same parent, same
    offset, same vertex-count order of limbs); bones 16 and 17 are a two-piece hair tail on the head (bone 3).
  - GAME DATA: his own animations are channel-list blocks (format below) in entries 38 (10 anims), 72 (2), 199 (1),
    247 (1); every one has 19 or 54 channels on his 18-bone hierarchy.
  - Identification as Jake: GUESS (strong). He is the only character besides Spike with Spike's own rig, he appears
    with Spike in the intro-style cutscene pairs (entries 69-73: Spike + one character each) and in the levels with
    Specter's machines and the race car (entry 247). User to confirm by eye (wt/jake-scratch renders).
  - A second spiky boy with a white spiked helmet + visor and grey camouflage (337 faces, 16 bones, 322 verts; entries
    67, 199, 241, 279, 285, 294; boss variant 358 faces in 294 with 7 fight anims) is the other candidate (GUESS:
    Jake under Specter's helmet). Same tree as Spike, different bone order and lengths: SPIKE_TO_HELMET maps it.

Channel-list animation block (EXE 0x80015780, object +0x18 = block +4 after the range list; GAME DATA layout):
  u32 nranges, nranges x (u16 first, u16 last), u32 nch, nch x (u8 matrix index (= bone + 1), u8 parent matrix,
  u8 kind, u8 0), then frames of nch u32 words, frame f at channels + 4 * nch * (f + 1).
  kind 1 = rotation (x s10 bits 0-9, y s12 bits 10-21, z s10 bits 22-31, each x4 -> 4096 = 360 deg; RotMatrix
  0x8002FCC0), kind 2 = translation (same packing, no scale; replaces the bone table offset), kind 3 = scale (same
  packing x16, 4096 = 1.0; ScaleMatrix 0x80030E60). A bone with no rotation channel gets the identity (0x8004637C),
  no translation channel -> its bone table offset. Some blocks start with an extra u32 0 (level copies).
"""
import math, struct
import numpy as np
from builder import apeexport as A

# GAME DATA: one copy of each model (all copies of a model are byte-identical in geometry; textures move per level).
JAKE = dict(entry=72, hdr=0x29D0, tex=[68])          # 18 bones; entry 68 = the TIM stream that holds his face plates
JAKE_COPIES = [(38, 0x34), (72, 0x29D0), (199, 0x158D4), (199, 0x48A14), (241, 0x15944),
               (247, 0x1BA68), (247, 0x1D7F8), (247, 0x30B44)]
JAKE_ANIMS = [(38, 0x4778), (72, 0x4FAC), (199, 0x4A7A4), (247, 0x328D4)]   # channel blocks on his hierarchy
HELMET = dict(entry=67, hdr=0x3C, tex=[66])           # the helmet / visor boy, 16 bones (cutscene copy)
HELMET_ANIMS = [(67, 0x2534)]                         # 2 anims, 725 + 473 frames
HELMET_BOSS = dict(entry=294, hdr=0x1CCE8, tex=[293], anims=(294, 0x1F538))   # 358 faces, 7 anims (10..80 frames)
SPIKE_TO_HELMET = [0, 1, 2, 5, 4, 3, 7, 6, 9, 8, 11, 10, 15, 14, 13, 12]      # Spike bone i -> helmet-boy bone

HAIR_BONES = (16, 17)
# CHOICE: the hair tail pose while Jake plays Spike's animations = Jake's own first frame of entry 38 anim 0 (raw
# rotation words of channels 17 and 18). His own anims swing bone 16's z between -410 and -226 (raw, x4 = 4096 / 360
# deg) and bone 17's z between -89 and 70 (MEASURED over all 723 frames of entry 38).
HAIR_SOURCE = (38, 0x4778, 0)


def _sx(v, b): return v - (1 << b) if v & (1 << (b - 1)) else v
def unpack(w): return _sx(w & 1023, 10), _sx((w >> 10) & 4095, 12), _sx((w >> 22) & 1023, 10)


class ChanAnim:
    """A channel-list animation block (EXE 0x80015780)."""
    def __init__(self, d, o):
        n = struct.unpack_from('<I', d, o)[0]
        if n == 0: o += 4; n = struct.unpack_from('<I', d, o)[0]
        self.ranges = [struct.unpack_from('<HH', d, o + 4 + 4 * i) for i in range(n)]
        c = o + 4 + 4 * n
        self.nch = struct.unpack_from('<I', d, c)[0]
        self.ch = [tuple(d[c + 4 + 4 * i:c + 8 + 4 * i]) for i in range(self.nch)]
        self.f0 = c + 4 + 4 * self.nch; self.d = d
        self.nframes = max(b for a, b in self.ranges) + 1
        self.end = self.f0 + 4 * self.nch * self.nframes

    def parents(self, nb):
        """parent matrix index per bone (from the channel list), for matching a block to a skeleton."""
        p = {mi: par for mi, par, _k, _z in self.ch}
        return tuple(p.get(i + 1) for i in range(nb))

    def frame(self, f):
        """{matrix index: {kind: (x, y, z) raw}}"""
        out = {}; base = self.f0 + 4 * self.nch * f
        for k, (mi, _p, kind, _z) in enumerate(self.ch):
            out.setdefault(mi, {})[kind] = unpack(struct.unpack_from('<I', self.d, base + 4 * k)[0])
        return out

    def local(self, m, f):
        """[(parent, R, t)] for apeexport.world(), like Model.local_from."""
        fr = self.frame(f); out = []
        for i, (_c, _f, x, y, z, p) in enumerate(m.bones):
            ch = fr.get(i + 1, {})
            R = np.eye(3); t = np.array((x, y, z), float)
            if 1 in ch:
                ax, ay, az = (a * 4 * 2 * math.pi / 4096 for a in ch[1]); R = A.rz(az) @ A.ry(ay) @ A.rx(ax)
            if 3 in ch:
                R = R @ np.diag([s * 16 / 4096 for s in ch[3]])   # GUESS: scale after rotation (all MEASURED scales = 1.0)
            if 2 in ch: t = np.array(ch[2], float)
            out.append((p - 1, R, t))
        return out


def bone_parents(m): return tuple(b[5] for b in m.bones)


def hair_angles(disc):
    """Jake's hair bones 16, 17 as Model angles (4096 units) for posing him with Spike's 16-bone frames."""
    e, o, f = HAIR_SOURCE
    fr = ChanAnim(disc.entry(e), o).frame(f)
    return [tuple(a * 4 for a in fr[b + 1][1]) for b in HAIR_BONES]


def jake_model(disc):
    m = A.Model(disc.entry(JAKE['entry']), hdr=JAKE['hdr'], anim=0, keyed=(0, 0)); return m


def pose_with_spike(jm, root, spike_angles, hair):
    """World vertices of Jake (18 bones) in one of Spike's frames (root, 16 angles): Spike's bones 0-15 drive his,
    the hair keeps `hair`."""
    W = A.world(jm.local_from(root, list(spike_angles) + list(hair)))
    return np.array([W[jm.vbone[k]][0] @ jm.vloc[k] + W[jm.vbone[k]][1] for k in range(jm.nv)]), W
