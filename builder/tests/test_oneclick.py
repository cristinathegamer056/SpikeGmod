"""The one-click builder (builder/oneclick.py, SpikeGmodBuilder.exe). Never runs a Garry's Mod install's studiomdl:
GMod detection runs on a fake GMod folder; builds use the tools copy (SPIKE_TOOLS) only.
The exe tests run when SPIKE_EXE points at a built SpikeGmodBuilder.exe (docs/BUILDER_EXE.md)."""
import contextlib, importlib.util, io, json, os, struct, subprocess, sys, tempfile, unittest
from unittest import mock
from builder import oneclick as O
from builder import copy_studiomdl as C

DISC = os.environ.get('SPIKE_DISC')
TOOLS = os.environ.get('SPIKE_TOOLS', 'tools')
STUDIOMDL = os.path.join(TOOLS, 'studiomdl', 'studiomdl.exe')
EXE = os.environ.get('SPIKE_EXE')
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MODELS = ['spike', 'monkey', 'monkey_snow', 'monkey_suit', 'club', 'net']

def touch(p, data=b''):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'wb') as f: f.write(data)

def fake_gmod(root, win64=True, bin32=False, addons=True):
    """A fake Steam library with a GarrysMod folder (empty stand-in files, never run)."""
    steam = os.path.join(root, 'Steam'); lib = os.path.join(root, 'Lib')
    touch(os.path.join(steam, 'steamapps', 'libraryfolders.vdf'),
          ('"libraryfolders"\n{\n "0" { "path" "%s" }\n "1" { "path" "%s" }\n}\n'
           % (steam.replace('\\', '\\\\'), lib.replace('\\', '\\\\'))).encode())
    g = os.path.join(lib, 'steamapps', 'common', 'GarrysMod')
    if win64: touch(os.path.join(g, 'bin', 'win64', 'studiomdl.exe'))
    if bin32: touch(os.path.join(g, 'bin', 'studiomdl.exe'))
    if addons: os.makedirs(os.path.join(g, 'garrysmod', 'addons'), exist_ok=True)
    return steam, g

def fake_iso(path, boot):
    """Minimal raw (2352-byte sector) ISO9660 image with a SYSTEM.CNF naming `boot`, or none if boot is None."""
    secs = {}
    def rec(lba, size, name, flags):
        n = name.encode(); l = 33 + len(n) + (len(n) + 1) % 2
        r = bytearray(l); r[0] = l
        struct.pack_into('<I', r, 2, lba); struct.pack_into('<I', r, 10, size); r[25] = flags; r[32] = len(n); r[33:33 + len(n)] = n
        return bytes(r)
    root = rec(18, 2048, '\0', 2) + rec(18, 2048, '\1', 2)
    if boot is not None:
        cnf = ('BOOT = cdrom:\\%s;1\r\nTCB = 4\r\n' % boot).encode()
        root += rec(19, len(cnf), 'SYSTEM.CNF;1', 0); secs[19] = cnf
    pvd = bytearray(2048); pvd[0] = 1; pvd[1:6] = b'CD001'; pvd[156:156 + 34] = rec(18, 2048, '\0', 2)
    secs[16] = bytes(pvd); secs[18] = root
    with open(path, 'wb') as f:
        for i in range(32):
            s = bytearray(2352); d = secs.get(i, b''); s[24:24 + len(d)] = d; f.write(s)

class TestArgs(unittest.TestCase):
    def test_parse(self):
        a = O.parse(['d.bin', '--out', 'o', '--install', '--studiomdl', 's.exe', '--tex-style', 'smooth'])
        self.assertEqual((a.disc, a.out, a.install, a.studiomdl, a.tex_style), ('d.bin', 'o', True, 's.exe', 'smooth'))
        a = O.parse(['d.cue'])
        self.assertEqual((a.out, a.install, a.studiomdl, a.tex_style), (None, False, None, 'vanilla'))

    def test_no_dev_option(self):
        self.assertFalse(hasattr(O.parse(['d.bin']), 'dev'))
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            O.parse(['d.bin', '--dev'])

    def test_dev_refused_before_anything_runs(self):
        for argv in (['d.bin', '--dev'], ['--dev', 'd.bin'], ['d.bin', '--dev=1']):
            out = io.StringIO()
            with mock.patch.object(O, 'run') as run, contextlib.redirect_stdout(out):
                self.assertEqual(O.cli(argv), 2)
            run.assert_not_called(); self.assertIn('not part of this program', out.getvalue())

    def test_run_never_passes_dev(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build', return_value='x') as b:
                O.run('d.bin', os.path.join(t, 'out'), STUDIOMDL, gmod=g, log=lambda s: None)
            self.assertIs(b.call_args.kwargs['dev'], False)

    def test_bad_disc_exit_code_and_message(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'notes.txt'); touch(p, b'hello')
            out = io.StringIO()
            with contextlib.redirect_stdout(out): self.assertEqual(O.cli([p, '--out', os.path.join(t, 'o')]), 2)
            self.assertIn('Problem: This is not a disc image', out.getvalue())
            self.assertFalse(os.path.exists(os.path.join(t, 'o')))

class TestDiscCheck(unittest.TestCase):
    def msg(self, path):
        with self.assertRaises(O.BuildError) as c: O.check_disc_file(path)
        return c.exception.message

    def test_plain_errors(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertIn('Pick your Ape Escape disc image', self.msg(''))
            self.assertIn('was not found', self.msg(os.path.join(t, 'nope.bin')))
            p = os.path.join(t, 'game.zip'); touch(p, b'PK'); self.assertIn('not a disc image', self.msg(p))
            p = os.path.join(t, 'game.bin'); touch(p, b'\0' * 2048 * 100)
            self.assertIn('2352-byte sectors', self.msg(p))
            p = os.path.join(t, 'bad.cue'); touch(p, b'REM nothing\n'); self.assertIn('FILE line', self.msg(p))

    def test_other_region(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'eu.bin'); fake_iso(p, 'SCES_015.64')
            m = self.msg(p); self.assertIn('SCES-01564', m); self.assertIn('Only the US version', m)

    def test_not_a_playstation_disc(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'x.bin'); fake_iso(p, None)
            self.assertIn('not an Ape Escape disc', self.msg(p))

    def test_us_id_but_files_differ(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'us.bin'); fake_iso(p, 'SCUS_944.23')
            self.assertIn('damaged or modified', self.msg(p))

    @unittest.skipUnless(DISC, 'SPIKE_DISC not set')
    def test_real_disc_ok_and_truncated(self):
        O.check_disc_file(DISC)
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'short.bin')
            with open(DISC, 'rb') as f, open(p, 'wb') as g: g.write(f.read(2352 * 2000))
            self.assertIn('damaged or modified', self.msg(p))

class TestFakeGmod(unittest.TestCase):
    def test_find_gmod_via_library(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            self.assertEqual(os.path.normcase(C.find_gmod(steam)), os.path.normcase(os.path.normpath(g)))
            s, gm = O.find_studiomdl(None, C.find_gmod(steam))
            self.assertEqual(os.path.normcase(s), os.path.normcase(os.path.join(g, 'bin', 'win64', 'studiomdl.exe')))

    def test_32bit_fallback_and_missing(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t, win64=False, bin32=True)
            self.assertTrue(C.gmod_studiomdl(g).endswith(os.path.join('bin', 'studiomdl.exe')))
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t, win64=False)
            self.assertIsNone(C.find_gmod(steam))
            with self.assertRaises(O.BuildError) as c: O.find_studiomdl(None, g)
            self.assertIn('verify the integrity', c.exception.message)
        with self.assertRaises(O.BuildError) as c: O.find_studiomdl(None, None)
        self.assertIn("Garry's Mod was not found", c.exception.message)
        self.assertIsNone(C.find_gmod(os.path.join(tempfile.gettempdir(), 'no_such_steam_dir')))

    def test_gmod_folder_picked_by_hand(self):
        """--gmod / the window's folder box: the GarrysMod folder, its garrysmod subfolder or its addons folder all
        resolve to the GarrysMod folder; anything else is a plain error; empty = scan Steam."""
        with tempfile.TemporaryDirectory() as t:
            _, g = fake_gmod(t)
            for p in (g, os.path.join(g, 'garrysmod'), os.path.join(g, 'garrysmod', 'addons')):
                self.assertEqual(os.path.normcase(O.gmod_folder(p)), os.path.normcase(g))
            self.assertIsNone(O.gmod_folder(''))
            with self.assertRaises(O.BuildError) as c: O.gmod_folder(t)
            self.assertIn("not a Garry's Mod folder", c.exception.message)
            self.assertEqual(O.parse(['d.bin', '--gmod', g]).gmod, g)

    def test_override_wins(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t); s = os.path.join(t, 'my', 'studiomdl.exe'); touch(s)
            self.assertEqual(O.find_studiomdl(s, g)[0], os.path.abspath(s))
            with self.assertRaises(O.BuildError): O.find_studiomdl(os.path.join(t, 'nope.exe'), g)

    def test_player_path_uses_install_studiomdl_without_running_it(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t); logs = []
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build', return_value='b') as b:
                O.run('d.bin', os.path.join(t, 'out'), None, gmod=g, log=logs.append)
            self.assertEqual(os.path.normcase(b.call_args.args[2]), os.path.normcase(os.path.join(g, 'bin', 'win64', 'studiomdl.exe')))
            self.assertTrue(any(l.startswith('Reads (read only)') for l in logs))
            self.assertTrue(any(l.startswith('Writes: ') for l in logs))

    def test_output_inside_gmod_refused(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build') as b, \
                 self.assertRaises(O.BuildError) as c:
                O.run('d.bin', os.path.join(g, 'garrysmod', 'addons'), STUDIOMDL, gmod=g, log=lambda s: None)
            b.assert_not_called(); self.assertIn('outside Garry', c.exception.message)
            self.assertEqual(os.listdir(os.path.join(g, 'garrysmod', 'addons')), [])

    def test_foreign_spikegmod_in_output_left_alone(self):
        with tempfile.TemporaryDirectory() as t:
            touch(os.path.join(t, 'out', 'spikegmod', 'mine.txt'))
            with self.assertRaises(O.BuildError): O.check_out(os.path.join(t, 'out'), None)
            self.assertTrue(os.path.exists(os.path.join(t, 'out', 'spikegmod', 'mine.txt')))

    def test_install_addon(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            base = os.path.join(t, 'out', 'spikegmod')
            touch(os.path.join(base, 'addon.json'), json.dumps({'title': O.ADDON_TITLE}).encode()); touch(os.path.join(base, 'new.txt'))
            dst = O.addon_target(g); touch(os.path.join(dst, 'addon.json'), json.dumps({'title': O.ADDON_TITLE}).encode())
            touch(os.path.join(dst, 'old.txt'))
            O.install_addon(base, g, log=lambda s: None)
            self.assertEqual(sorted(os.listdir(dst)), ['addon.json', 'new.txt'])
            self.assertEqual(os.listdir(os.path.dirname(dst)), ['spikegmod'])
            # someone else's folder of that name is never replaced
            os.remove(os.path.join(dst, 'addon.json'))
            with self.assertRaises(O.BuildError): O.install_addon(base, g, log=lambda s: None)
            self.assertTrue(os.path.exists(os.path.join(dst, 'new.txt')))

    def test_install_needs_yes(self):
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build', return_value=os.path.join(t, 'b')), \
                 mock.patch.object(O, 'install_addon') as inst:
                O.run('d.bin', os.path.join(t, 'out'), STUDIOMDL, install=True, gmod=g, confirm=lambda tgt: False, log=lambda s: None)
                inst.assert_not_called()
                O.run('d.bin', os.path.join(t, 'out'), STUDIOMDL, install=True, gmod=g, confirm=lambda tgt: True, log=lambda s: None)
                inst.assert_called_once()

def check_addon(tc, base):
    for m in MODELS:
        for ext in ('.mdl', '.vvd', '.dx90.vtx'):
            tc.assertTrue(os.path.exists(os.path.join(base, 'models', 'spikegmod', m + ext)), m + ext)
    tc.assertTrue([f for f in os.listdir(os.path.join(base, 'materials', 'models', 'spikegmod')) if f.endswith('.vtf')])
    tc.assertTrue(os.path.exists(os.path.join(base, 'materials', 'spikegmod', 'hud', 'monkey_icons.vtf')))
    tc.assertTrue(os.path.exists(os.path.join(base, 'lua', 'spikegmod', 'sound_data.lua')))
    tc.assertTrue(any(fs for _, _, fs in os.walk(os.path.join(base, 'sound', 'spikegmod'))))
    tc.assertTrue(os.path.exists(os.path.join(base, 'lua', 'autorun', 'spikegmod_init.lua')))
    tc.assertFalse(os.path.exists(os.path.join(base, 'lua', 'autorun', 'spikegmod_testbridge.lua')))

@unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
class TestOneClickBuild(unittest.TestCase):
    def test_build_and_install_into_fake_gmod(self):
        with tempfile.TemporaryDirectory() as t, mock.patch.dict(os.environ, {'SPIKE_BUILD_MUSIC': '0'}):  # music: test_music
            steam, g = fake_gmod(t); logs = []
            with contextlib.redirect_stdout(io.StringIO()):
                base = O.run(DISC, os.path.join(t, 'out'), STUDIOMDL, install=True, gmod=g, confirm=lambda tgt: True,
                             log=logs.append)
            check_addon(self, base); check_addon(self, O.addon_target(g))
            # [helper/uisounds] the separate menu-sound addon, built next to spikegmod and installed by default
            self.assertTrue(os.path.exists(os.path.join(O.ui_target(g), 'sound', 'garrysmod', 'ui_click.wav')))
            self.assertFalse(os.path.exists(os.path.join(base, 'sound', 'garrysmod')), 'nothing of it in spikegmod')
            # nothing else appeared in the fake install
            got = sorted(os.path.relpath(os.path.join(d, f), g) for d, _, fs in os.walk(g) for f in fs
                         if not os.path.relpath(d, g).startswith(os.path.join('garrysmod', 'addons', 'spikegmod')))
            self.assertEqual(got, [os.path.join('bin', 'win64', 'studiomdl.exe')])

def load_build_exe():
    spec = importlib.util.spec_from_file_location('build_exe', os.path.join(ROOT, 'exe', 'build_exe.py'))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m

class TestBundleAudit(unittest.TestCase):
    def test_audit_flags_bad_entries(self):
        be = load_build_exe(); tracked = {'addon/spikegmod/addon.json'}
        self.assertEqual(be.audit(['addon/spikegmod/addon.json', 'python315.dll', 'pyz:builder.build'], tracked), [])
        for bad in ('studiomdl.exe', 'tier0.dll', 'x/spike.mdl', 'a.vtf', 's.wav', 'devtools/testbridge/x.lua',
                    'addon/spikegmod/lua/spikegmod/sound_data.lua', 'addon/spikegmod/extra.lua', 'pyz:builder.tests.test_x',
                    'pyz:builder.devbridge'):
            self.assertTrue(be.audit(['addon/spikegmod/addon.json', bad], tracked), bad)
        self.assertTrue(be.audit([], tracked))   # tracked addon file missing

    def test_spec_bundles_only_tracked_addon(self):
        with open(os.path.join(ROOT, 'exe', 'SpikeGmodBuilder.spec')) as f: s = f.read()
        self.assertIn("'git', 'ls-files'", s); self.assertNotIn("'devtools'", s.split('assert')[0].split('datas =')[1])

@unittest.skipUnless(EXE and os.path.isfile(EXE), 'SPIKE_EXE not set (path to a built SpikeGmodBuilder.exe)')
class TestExe(unittest.TestCase):
    def ex(self, *args):
        return subprocess.run([EXE, *args], capture_output=True, text=True, timeout=600)

    def test_bundle_audit(self):
        if importlib.util.find_spec('PyInstaller') is None: self.skipTest('PyInstaller not installed (run with the build venv)')
        be = load_build_exe(); names = be.bundle_names(EXE)
        self.assertEqual(be.audit(names, be.tracked_addon()), [])

    def test_dev_refused(self):
        r = self.ex('d.bin', '--dev'); self.assertEqual(r.returncode, 2); self.assertIn('not part of this program', r.stdout)

    def test_wrong_file(self):
        with tempfile.TemporaryDirectory() as t:
            p = os.path.join(t, 'eu.bin'); fake_iso(p, 'SCES_015.64')
            r = self.ex(p, '--out', os.path.join(t, 'o'), '--studiomdl', STUDIOMDL)
            self.assertEqual(r.returncode, 2, r.stdout + r.stderr); self.assertIn('SCES-01564', r.stdout)
            self.assertFalse(os.path.exists(os.path.join(t, 'o')))

    @unittest.skipUnless(DISC and os.path.exists(STUDIOMDL), 'SPIKE_DISC unset or studiomdl copy missing')
    def test_full_build(self):
        with tempfile.TemporaryDirectory() as t:
            r = self.ex(DISC, '--out', t, '--studiomdl', STUDIOMDL)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            base = os.path.join(t, 'spikegmod'); self.assertIn('Done: ' + base, r.stdout)
            check_addon(self, base)

if __name__ == '__main__': unittest.main()
