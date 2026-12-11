import os, glob, subprocess, sys, tempfile, unittest
from builder import disc as D
from builder import apeexport as X

DISC = os.environ.get('SPIKE_DISC')

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestExport(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.out = {}
        for c in ('spike', 'monkey'):
            o = os.path.join(cls.tmp.name, c); X.export(DISC, o, which=c); cls.out[c] = o
    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()
    def qc(self, c):
        with open(os.path.join(self.out[c], c + '.qc')) as f: return f.read()

    def test_spike_export_counts(self):
        o = self.out['spike']
        self.assertEqual(sum(l.startswith('$sequence') for l in self.qc('spike').splitlines()), 158)
        self.assertEqual(len(glob.glob(os.path.join(o, 'anims', '*.smd'))), 157)
        self.assertEqual(len(glob.glob(os.path.join(o, 'materials', '*.tga'))), 6)

    def test_loops_end_on_their_first_frame(self):
        # vanilla wraps last -> first in one tick (run: 10 frames = 10 ticks, EXE 0x80061E1C); a Source loop lasts
        # numframes - 1 frames, so looping sequences carry the first frame again at the end (helper/moves)
        def times(nm):
            with open(os.path.join(self.out['spike'], 'anims', nm + '.smd')) as f:
                txt = f.read().split('skeleton\n', 1)[1].rsplit('end\n', 1)[0]
            blocks = txt.split('time ')[1:]
            return [b.split('\n', 1)[1] for b in blocks]
        run = times('anim_05')                      # 'run', loop: 10 vanilla frames + wrap
        self.assertEqual(len(run), 11)
        self.assertEqual(run[0], run[-1])
        self.assertEqual(len(times('anim_08')), 3)   # jump_start: one-shot, untouched
        self.assertIn('"run" "anims/anim_05.smd" fps 30 loop', self.qc('spike'))
        self.assertEqual(X.loop_frames([1, 2, 3]), [1, 2, 3, 1])

    def _smd(self, c):
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'research', 'export'))
        import numpy as np, verify_smd as V
        parents, bind, tris = V.read_smd(os.path.join(self.out[c], c + '_ref.smd'))
        by = {}
        for _, vs in tris:
            for bone, pp, *_ in vs: by.setdefault(bone, []).append(pp)
        return {b: np.mean(v, 0) for b, v in by.items()}, {b: np.array(v) for b, v in by.items()}

    def test_smd_faces_minus_y(self):
        # studiomdl turns sequences +90 deg yaw, so the SMD must face -Y (then the game shows +X, Source forward).
        # Facing -Y with Z up: the character's right is -X, its left +X.
        import numpy as np
        mean, pts = self._smd('spike')
        self.assertLess(mean[14][0], -5); self.assertGreater(mean[15][0], 5)      # spike_b14 right hand, b15 left
        head = pts[3]; self.assertGreater(-head[:, 1].min(), head[:, 1].max())    # head (face/fringe) reaches further to -Y
        mean, pts = self._smd('monkey')
        allp = np.concatenate(list(pts.values()))
        self.assertLess(mean[10][1], allp[:, 1].mean() - 5)                     # jaw (b10) in front of the body
        self.assertLess(mean[16][0], -5); self.assertGreater(mean[15][0], 5)      # right hand b16, left hand b15

    def test_modelname_prefix(self):
        q = self.qc('spike')
        self.assertIn('$modelname "spikegmod/spike.mdl"', q)
        self.assertIn('$cdmaterials "models/spikegmod/"', q)

    def test_monkey_swim_sequence(self):
        # [helper/monkeyswim] range 11 = the swim (EXE states 0x0C / 0x24 on swim edges), looped like Spike's swim
        self.assertIn('$sequence "swim" "anims/anim_11.smd" fps 30 loop', self.qc('monkey').splitlines())
        self.assertNotIn('"anim_11"', self.qc('monkey'))

    def test_monkey_lod0_only(self):
        # lower LODs dropped: studiomdl lost every LOD face whose material LOD0 does not use (GLITCHES s2)
        self.assertNotIn('$lod', self.qc('monkey'))
        self.assertEqual(glob.glob(os.path.join(self.out['monkey'], '*lod*')), [])

    def _short(self, t):
        p = os.path.join(t, 'short.bin')
        with open(DISC, 'rb') as f, open(p, 'wb') as g: g.write(f.read(4 * 1024 * 1024))
        return p

    def test_export_rejects_wrong_disc(self):
        with tempfile.TemporaryDirectory() as t:
            with self.assertRaises(D.WrongDisc): X.export(self._short(t), os.path.join(t, 'o'))

    def test_cli_wrong_disc_exit_code(self):
        root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
        with tempfile.TemporaryDirectory() as t:
            r = subprocess.run([sys.executable, '-m', 'builder.apeexport', self._short(t), os.path.join(t, 'o')],
                               cwd=root, capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)
        self.assertIn('SCUS-94423', r.stdout + r.stderr)
        self.assertNotIn('Traceback', r.stdout + r.stderr)

if __name__ == '__main__': unittest.main()
