"""Jake research (builder/jake.py, docs/jake.md): his rig is Spike's rig plus two hair bones, his animation blocks parse
to exactly the next item of their entry, and Spike's animations pose him standing on the ground."""
import os, unittest
import numpy as np
from builder import apeexport as A, jake as J

DISC = os.environ.get('SPIKE_DISC')


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestJake(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.disc = A.open_disc(DISC); A.check_disc(cls.disc)
        cls.spike = A.Model(cls.disc.entry(8))
        cls.jake = J.jake_model(cls.disc)

    @classmethod
    def tearDownClass(cls): cls.disc.close()

    def test_bones_0_15_are_spikes(self):
        self.assertEqual((self.jake.nb, self.jake.nv, self.jake.nf), (18, 271, 295))
        for i in range(16):   # parent and offset identical; vertex counts differ (his own mesh)
            self.assertEqual(self.jake.bones[i][2:], self.spike.bones[i][2:], i)
        self.assertEqual([self.jake.bones[b][5] - 1 for b in J.HAIR_BONES], [3, 16])   # hair tail on the head

    def test_all_copies_same_geometry(self):
        for e, o in J.JAKE_COPIES:
            m = A.Model(self.disc.entry(e), hdr=o, anim=0, keyed=(0, 0))
            self.assertEqual(m.bones, self.jake.bones, (e, o))
            self.assertTrue(np.array_equal(m.vloc, self.jake.vloc), (e, o))

    def test_anim_blocks_fit_his_hierarchy_and_end_at_next_item(self):
        par = J.bone_parents(self.jake)
        for e, o in J.JAKE_ANIMS:
            c = J.ChanAnim(self.disc.entry(e), o)
            self.assertEqual(c.parents(18), par, (e, o))
        # the next item (entry table offset, or the next model header in 199) starts 4 bytes after the last frame
        for e, o, nxt in ((38, 0x4778, 0x11E9C), (72, 0x4FAC, 0xF944), (199, 0x4A7A4, 0x4C1DC), (67, 0x2534, 0x163C8)):
            self.assertEqual(J.ChanAnim(self.disc.entry(e), o).end + 4, nxt, (e, o))
        c = J.ChanAnim(self.disc.entry(72), 0x4FAC)
        self.assertEqual(([b - a + 1 for a, b in c.ranges], c.nch), ([320, 250], 19))

    def test_helmet_boy_is_spikes_tree_reordered(self):
        h = A.Model(self.disc.entry(J.HELMET['entry']), hdr=J.HELMET['hdr'], anim=0, keyed=(0, 0))
        inv = {b: s for s, b in enumerate(J.SPIKE_TO_HELMET)}
        for s, b in enumerate(J.SPIKE_TO_HELMET):
            sp, hp = self.spike.bones[s][5] - 1, h.bones[b][5] - 1
            self.assertEqual(sp, -1 if hp < 0 else inv[hp], s)
        c = J.ChanAnim(self.disc.entry(67), 0x2534)
        self.assertEqual(c.parents(16), J.bone_parents(h))

    def test_spike_idle_stands_jake_on_the_ground(self):
        hair = J.hair_angles(self.disc)
        root, ang = self.spike.anim_frames(0)[0]
        vj, _ = J.pose_with_spike(self.jake, root, ang, hair)
        W = A.world(self.spike.local_from(root, ang))
        vs = np.array([W[self.spike.vbone[k]][0] @ self.spike.vloc[k] + W[self.spike.vbone[k]][1] for k in range(self.spike.nv)])
        self.assertAlmostEqual(vj[:, 1].max(), vs[:, 1].max(), delta=0.5)      # PSX y down: same lowest point (feet)
        self.assertGreater(vj[:, 1].max() - vj[:, 1].min(), vs[:, 1].max() - vs[:, 1].min())   # Jake is taller (hair)


if __name__ == '__main__':
    unittest.main()


@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestJakeExport(unittest.TestCase):
    """The 'jake' character (apeexport.CHARACTERS['jake']): Jake's mesh, Spike's sequences, Spike's bone names."""
    @classmethod
    def setUpClass(cls):
        import tempfile
        cls.tmp = tempfile.TemporaryDirectory(); cls.out = {}
        for c in ('spike', 'jake'):
            o = os.path.join(cls.tmp.name, c); A.export(DISC, o, which=c); cls.out[c] = o

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def _qc(self, c):
        with open(os.path.join(self.out[c], c + '.qc')) as f: return f.read().splitlines()

    def test_same_sequences_as_spike(self):
        seq = lambda c: [l.split('"')[1] + ('loop' if l.endswith('loop') else '') for l in self._qc(c) if l.startswith('$sequence')]
        self.assertEqual(seq('jake'), seq('spike'))
        self.assertEqual(len(seq('jake')), 158)
        self.assertIn('$modelname "spikegmod/jake.mdl"', self._qc('jake'))

    def test_bone_names_are_spikes_plus_hair(self):
        import sys
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'research', 'export'))
        with open(os.path.join(self.out['jake'], 'jake_ref.smd')) as f: lines = f.read().splitlines()
        names = [l.split('"')[1] for l in lines[2:lines.index('end')]]
        self.assertEqual(names, ['spike_b%02d' % i for i in range(18)])

    def test_materials_are_jakes_and_no_eye_proxy(self):
        mats = sorted(os.listdir(os.path.join(self.out['jake'], 'materials')))
        self.assertEqual(mats, ['jake_colours.tga', 'jake_p002a_c3c2b.tga'])
        self.assertIsNone(A.eye_material('jake'))     # no blink frames on disc: no SpikeEyes proxy

    def test_face_plates_lifted_off_the_skin(self):
        with A.open_disc(DISC) as disc:
            cfg, d = A.char_cfg(disc, 'jake'); m = A.set_models(disc, cfg, d)[0][1]
        W = A.world(m.local_from(*m.anim_frames(0)[0]))
        vw = np.array([W[m.vbone[k]][0] @ m.vloc[k] + W[m.vbone[k]][1] for k in range(m.nv)])
        self.assertEqual(sorted(A.decal_offsets(m, vw)), [0, 1, 2])   # over skin faces 292-294 (GAME DATA)
