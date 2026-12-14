import os, tempfile, time, unittest
from builder import apeexport as X

DISC = os.environ.get('SPIKE_DISC')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
NEED = DISC and os.path.exists(STUDIOMDL)

@unittest.skipUnless(NEED, 'SPIKE_DISC unset or studiomdl copy missing')
class TestCompile(unittest.TestCase):
    def _build(self, which, count, seqs=()):
        from builder.compile import compile_qc, mdl_sequence_count
        with tempfile.TemporaryDirectory() as t:
            out = os.path.join(t, 'src'); X.export(DISC, out, which=which)
            t0 = time.time()
            res = compile_qc(os.path.join(out, which + '.qc'), STUDIOMDL, os.path.join(t, 'work'))
            print(f'\n[compile] {which}: {time.time() - t0:.1f}s')
            mdl = os.path.join(res, which + '.mdl')
            self.assertTrue(os.path.exists(mdl))
            self.assertEqual(mdl_sequence_count(mdl), count)
            with open(mdl, 'rb') as f: data = f.read()
            for q in seqs: self.assertIn(b'\0' + q.encode() + b'\0', data, f'{which}: sequence {q} compiled')   # [helper/monkeyswim]
            self._check_facing_and_lods(which, mdl)

    # (right hand, left hand, head, front-of-head part) bone names; see research/NOTES.md (monkey bones) and gadget_draw.lua
    PARTS = {'spike': ('spike_b14', 'spike_b15', 'spike_b03', None)}
    PARTS['jake'] = PARTS['spike']   # helper/jake: Spike's rig and bone names
    PARTS.update({m: (m + '_b16', m + '_b15', m + '_b05', m + '_b10') for m in ('monkey', 'monkey_snow', 'monkey_suit')})

    def _check_facing_and_lods(self, which, mdl):
        """What the game draws: .vvd vertices turned by the @ref root turn. Must face +X (Source forward), one LOD."""
        import numpy as np
        from builder import mdlread as R
        names = R.bone_names(mdl); lods = R.vvd_lods(mdl[:-4] + '.vvd')
        self.assertEqual(len(lods), 1, which + ': expected LOD0 only')
        pos, bone = lods[0]; T = R.ref_turn(mdl)
        self.assertTrue(np.allclose(T, [[0, -1, 0], [1, 0, 0], [0, 0, 1]], atol=0.01), (which, T))   # studiomdl's +90 yaw
        g = pos @ T.T
        part = lambda n: g[bone == names.index(n)]
        right, left, head, front = self.PARTS[which]
        self.assertLess(part(right)[:, 1].mean(), -5, which + ': right hand not on the right (-Y)')
        self.assertGreater(part(left)[:, 1].mean(), 5, which + ': left hand not on the left (+Y)')
        h = part(head)
        if front: self.assertGreater(part(front)[:, 0].mean(), g[bone != names.index(head)][:, 0].mean() + 5,   # body without the head bone: the eyes bodygroup sits there
                                    which + ': jaw not in front of the body (+X)')
        else: self.assertGreater(h[:, 0].max(), -h[:, 0].min(), which + ': head does not reach further forward (+X)')

    def test_compile_spike(self): self._build('spike', 158)
    def test_compile_jake(self): self._build('jake', 158)    # helper/jake: Spike's 157 anims + ref
    def test_compile_monkeys(self):
        # [helper/capture] +1: capture_struggle (the vanilla struggle in the net, entry 8 +0x30AD8)
        for w, n in (('monkey', 49), ('monkey_snow', 55), ('monkey_suit', 49)): self._build(w, n, seqs=('swim', 'capture_struggle'))

    def test_compile_gadgets_have_physics(self):
        from builder import gadgets
        from builder.compile import compile_qc
        with tempfile.TemporaryDirectory() as t:
            src = os.path.join(t, 'src'); os.makedirs(src)
            for which in gadgets.export_gadgets(src):
                res = compile_qc(os.path.join(src, which + '.qc'), STUDIOMDL, os.path.join(t, 'work_' + which))
                self.assertTrue(os.path.exists(os.path.join(res, which + '.mdl')))
                self.assertTrue(os.path.exists(os.path.join(res, which + '.phy')), which + ' has no collision model')

    def test_compile_error_reported(self):
        from builder.compile import compile_qc, CompileError
        with tempfile.TemporaryDirectory() as t:
            qc = os.path.join(t, 'bad.qc')
            with open(qc, 'w') as f:
                f.write('$modelname "spikegmod/bad.mdl"\n$body "body" "missing.smd"\n$sequence "idle" "missing.smd"\n')
            with self.assertRaises(CompileError):
                compile_qc(qc, STUDIOMDL, os.path.join(t, 'work'))

class TestPure(unittest.TestCase):
    def test_sequence_count_magic(self):
        from builder.compile import mdl_sequence_count
        import struct
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'a.mdl'); b = bytearray(300); b[:4] = b'IDST'; struct.pack_into('<i', b, 4, 49); struct.pack_into("<i", b, 188, 7)
            with open(p, 'wb') as f: f.write(b)
            self.assertEqual(mdl_sequence_count(p), 7)
            b[:4] = b'XXXX'
            with open(p, 'wb') as f: f.write(b)
            with self.assertRaises(ValueError): mdl_sequence_count(p)
