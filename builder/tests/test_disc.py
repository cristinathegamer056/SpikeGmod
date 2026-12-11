import os, tempfile, unittest
from builder import disc as D

DISC = os.environ.get('SPIKE_DISC')

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestDisc(unittest.TestCase):
    def test_check_disc_ok(self):
        with D.open_disc(DISC) as d: D.check_disc(d)

    def test_wrong_disc_rejected(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'short.bin')
            with open(DISC, 'rb') as f, open(p, 'wb') as g: g.write(f.read(4 * 1024 * 1024))
            with D.open_disc(p) as d, self.assertRaises(D.WrongDisc) as c: D.check_disc(d)
            self.assertIn('SCUS-94423', c.exception.message)

    def test_cue_path_accepted(self):
        cue = os.path.splitext(DISC)[0] + '.cue'
        if not os.path.exists(cue): self.skipTest('no .cue next to the disc')
        with D.open_disc(cue) as d: D.check_disc(d)

    def test_missing_path(self):
        with self.assertRaises(D.WrongDisc) as c: D.open_disc(os.path.join(tempfile.gettempdir(), 'nope_spike.bin'))
        self.assertIn('not found', c.exception.message)

if __name__ == '__main__': unittest.main()
