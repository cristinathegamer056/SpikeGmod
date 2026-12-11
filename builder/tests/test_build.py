import os, subprocess, sys, tempfile, unittest

DISC = os.environ.get('SPIKE_DISC')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MODELS = ['spike', 'monkey', 'monkey_snow', 'monkey_suit', 'club', 'net',
          'pickup_cookie', 'pickup_chip', 'pickup_chip_big', 'pickup_life']

def run_build(*args):
    return subprocess.run([sys.executable, '-m', 'builder.build', *args], cwd=ROOT, capture_output=True, text=True)

@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestBuild(unittest.TestCase):
    def test_build_tree(self):
        with tempfile.TemporaryDirectory() as t:
            p = run_build(DISC, t, '--studiomdl', STUDIOMDL)
            self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
            base = os.path.join(t, 'spikegmod')
            self.assertEqual(p.stdout.strip().splitlines()[-1], 'Done: ' + base)
            for m in MODELS:
                for ext in ('.mdl', '.vvd', '.dx90.vtx'):
                    self.assertTrue(os.path.exists(os.path.join(base, 'models', 'spikegmod', m + ext)), m + ext)
            mats = os.path.join(base, 'materials', 'models', 'spikegmod')
            vtfs = [f for f in os.listdir(mats) if f.endswith('.vtf')]
            self.assertTrue(vtfs)
            for f in vtfs:
                self.assertTrue(os.path.exists(os.path.join(mats, f[:-4] + '.vmt')), f)
                with open(os.path.join(mats, f[:-4] + '.vmt')) as g:
                    self.assertIn('"models/spikegmod/%s"' % f[:-4], g.read())
            self.assertTrue(os.path.exists(os.path.join(base, 'lua', 'autorun', 'spikegmod_init.lua')))
            for f in ('monkeyhunt.txt', 'gamemode/init.lua', 'gamemode/cl_init.lua', 'gamemode/shared.lua',
                      'gamemode/core/mh_round.lua', 'gamemode/core/mh_place.lua'):   # Monkey Hunt gamemode
                self.assertTrue(os.path.exists(os.path.join(base, 'gamemodes', 'monkeyhunt', f)), f)
            for f in ('spikerace.txt', 'gamemode/init.lua', 'gamemode/cl_init.lua', 'gamemode/shared.lua',
                      'gamemode/cl_hud.lua', 'gamemode/cl_menu.lua', 'gamemode/cl_world.lua',
                      'gamemode/core/sr_race.lua', 'gamemode/core/sr_course.lua',
                      'gamemode/core/sr_arrow.lua'):   # [helper/race] Spike Race
                self.assertTrue(os.path.exists(os.path.join(base, 'gamemodes', 'spikerace', f)), f)
            for f in ('countdown.lua', 'countdown_cl.lua', 'place.lua', 'spots_sv.lua', 'boost.lua'):   # shared
                self.assertTrue(os.path.exists(os.path.join(base, 'lua', 'spikegmod', 'gm', f)), f)

@unittest.skipUnless(DISC, 'SPIKE_DISC not set')
class TestBuildWrongDisc(unittest.TestCase):
    def test_wrong_disc_exit_code(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'short.bin')
            with open(DISC, 'rb') as f, open(p, 'wb') as g: g.write(f.read(4 * 1024 * 1024))
            r = run_build(p, os.path.join(t, 'out'), '--studiomdl', STUDIOMDL)
            self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
            self.assertIn('SCUS-94423', r.stdout)

class TestBuildBadStudiomdl(unittest.TestCase):
    def test_missing_studiomdl_is_a_plain_message(self):
        with tempfile.TemporaryDirectory() as t:
            r = run_build('no_such_disc.bin', os.path.join(t, 'out'), '--studiomdl', os.path.join(t, 'nope.exe'))
            self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
            self.assertIn('studiomdl not found: ' + os.path.join(t, 'nope.exe'), r.stdout)
            self.assertNotIn('Traceback', r.stderr)

class TestRepoClean(unittest.TestCase):
    def test_no_game_data_in_repo(self):
        out = subprocess.run(['git', 'ls-files'], cwd=ROOT, capture_output=True, text=True).stdout.split()
        bad = [f for f in out if f.lower().endswith(('.mdl', '.vtf', '.vvd', '.vtx', '.smd', '.tga', '.bin'))]
        self.assertEqual(bad, [])

if __name__ == '__main__': unittest.main()
