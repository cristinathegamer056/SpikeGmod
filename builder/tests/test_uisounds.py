"""helper/uisounds: the separate menu-sound addon (builder/uisounds.py, docs/ui_sounds.md)."""
import contextlib, io, json, os, tempfile, unittest, wave
from unittest import mock
from builder import uisounds as U
from builder import build as B
from builder import oneclick as O
from builder.disc import open_disc

DISC = os.environ.get('SPIKE_DISC')

class TestMapping(unittest.TestCase):
    def test_vanilla_ids(self):   # EXE PlaySe 0x800877F8 call sites (docs/ui_sounds.md section 1)
        self.assertEqual(U.VANILLA, {'menu_move': 0, 'menu_back': 1, 'menu_open': 2, 'menu_select': 3, 'menu_denied': 48})

    def test_overrides(self):
        got = {p: n for p, n, _ in U.OVERRIDES}
        self.assertEqual(got, {
            'sound/garrysmod/ui_hover.wav': 'menu_move', 'sound/garrysmod/ui_click.wav': 'menu_select',
            'sound/garrysmod/ui_return.wav': 'menu_back', 'sound/garrysmod/content_downloaded.wav': 'menu_open',
            'sound/ui/buttonrollover.wav': 'menu_move', 'sound/ui/buttonclick.wav': 'menu_move',
            'sound/ui/buttonclickrelease.wav': 'menu_select'})
        for p, n, where in U.OVERRIDES:
            self.assertIn(n, U.VANILLA); self.assertTrue(p.startswith('sound/') and p.endswith('.wav')); self.assertTrue(where)
            self.assertNotIn('spikegmod', p, 'override paths are GMod\'s own')

    def test_addon_json(self):
        self.assertEqual(U.ADDON_NAME, 'spikegmod_uisounds')
        self.assertEqual(U.ADDON_JSON['type'], 'effects')   # user decision
        self.assertNotEqual(U.ADDON_TITLE, O.ADDON_TITLE)
        self.assertNotIn(O.ADDON_TITLE, U.ADDON_TITLE.replace(O.ADDON_TITLE + ':', ''))

    def test_title_never_mistaken_for_spike(self):
        # oneclick._is_ours(spikegmod) looks for O.ADDON_TITLE; the ui addon must not pass for the main addon's folder
        # check by accident in a way that matters: they live in different folders, and the ui check needs its own title
        with tempfile.TemporaryDirectory() as t:
            d = os.path.join(t, 'x'); os.makedirs(d)
            with open(os.path.join(d, 'addon.json'), 'w') as f: json.dump({'title': O.ADDON_TITLE}, f)
            self.assertFalse(U._is_ours(d))

class TestFlagAndInstall(unittest.TestCase):
    def test_off_writes_none_and_removes_ours(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertIsNone(B.export_ui_sounds('nodisc.bin', t, on=False))
            self.assertEqual(os.listdir(t), [])
            old = os.path.join(t, U.ADDON_NAME); os.makedirs(old)
            with open(os.path.join(old, 'addon.json'), 'w') as f: json.dump(U.ADDON_JSON, f)
            with contextlib.redirect_stdout(io.StringIO()): B.export_ui_sounds('nodisc.bin', t, on=False)
            self.assertFalse(os.path.exists(old))
            other = os.path.join(t, U.ADDON_NAME); os.makedirs(other)   # not ours: left alone
            with contextlib.redirect_stdout(io.StringIO()): B.export_ui_sounds('nodisc.bin', t, on=False)
            self.assertTrue(os.path.exists(other))

    def test_parse_flags(self):
        self.assertTrue(O.parse(['d.bin']).ui_sounds); self.assertFalse(O.parse(['d.bin', '--no-ui-sounds']).ui_sounds)
        self.assertTrue(O.parse(['d.bin', '--ui-sounds']).ui_sounds)

    def test_install_and_untick_removes(self):
        from builder.tests.test_oneclick import fake_gmod, touch
        with tempfile.TemporaryDirectory() as t:
            steam, g = fake_gmod(t)
            out = os.path.join(t, 'out'); ui = os.path.join(out, U.ADDON_NAME)
            touch(os.path.join(t, 'studiomdl.exe'))   # stand-in, never run (build is mocked)
            touch(os.path.join(ui, 'addon.json'), json.dumps(U.ADDON_JSON).encode())
            touch(os.path.join(ui, 'sound', 'garrysmod', 'ui_click.wav'), b'x')
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build', return_value=os.path.join(out, 'spikegmod')) as b, \
                 mock.patch.object(O, 'install_addon'):
                O.run('d.bin', out, os.path.join(t, 'studiomdl.exe'), install=True, gmod=g, confirm=lambda tgt: True,
                      log=lambda s: None)
                self.assertIs(b.call_args.kwargs['ui_sounds'], True)
                dst = O.ui_target(g)
                self.assertTrue(os.path.exists(os.path.join(dst, 'sound', 'garrysmod', 'ui_click.wav')))
                O.run('d.bin', out, os.path.join(t, 'studiomdl.exe'), install=True, gmod=g, confirm=lambda tgt: True,
                      log=lambda s: None, ui_sounds=False)
                self.assertIs(b.call_args.kwargs['ui_sounds'], False)
                self.assertFalse(os.path.exists(dst), 'unticked: removed from Garry\'s Mod')
                # a folder of that name that is not ours is never removed
                touch(os.path.join(dst, 'mine.txt'))
                O.run('d.bin', out, os.path.join(t, 'studiomdl.exe'), install=True, gmod=g, confirm=lambda tgt: True,
                      log=lambda s: None, ui_sounds=False)
                self.assertTrue(os.path.exists(os.path.join(dst, 'mine.txt')))
                # no install asked: Garry's Mod is not touched
                os.remove(os.path.join(dst, 'mine.txt')); os.rmdir(dst)
                O.run('d.bin', out, os.path.join(t, 'studiomdl.exe'), install=False, gmod=g, log=lambda s: None)
                self.assertFalse(os.path.exists(dst))

    def test_checkbox_text(self):
        self.assertIn('Ape Escape menu sounds', O.UI_CHECKBOX); self.assertIn('everywhere', O.UI_CHECKBOX)

@unittest.skipUnless(DISC and os.path.exists(DISC or ''), 'SPIKE_DISC unset')
class TestExportFromDisc(unittest.TestCase):
    def test_writes_every_override(self):
        with tempfile.TemporaryDirectory() as t:
            os.makedirs(os.path.join(t, 'spikegmod'))
            with open_disc(DISC) as disc: base = U.export(disc, t, log=lambda s: None)
            self.assertEqual(base, os.path.join(t, U.ADDON_NAME))
            self.assertEqual(os.listdir(os.path.join(t, 'spikegmod')), [], 'nothing goes into spikegmod')
            with open(os.path.join(base, 'addon.json'), encoding='utf-8') as f: aj = json.load(f)
            self.assertEqual(aj['type'], 'effects'); self.assertEqual(aj['title'], U.ADDON_TITLE)
            files = sorted(os.path.relpath(os.path.join(d, f), base).replace('\\', '/') for d, _, fs in os.walk(base) for f in fs)
            self.assertEqual(files, sorted(['addon.json', 'manifest.json'] + [p for p, _, _ in U.OVERRIDES]))
            lens = {}
            for p, n, _ in U.OVERRIDES:
                with wave.open(os.path.join(base, *p.split('/'))) as w:
                    self.assertEqual((w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getcomptype()), (44100, 2, 2, 'NONE'))
                    self.assertGreater(w.getnframes(), 1000)
                    lens.setdefault(n, w.getnframes())
                    self.assertEqual(lens[n], w.getnframes(), 'same vanilla sound, same file')
            self.assertLess(lens['menu_move'], 44100 * 0.2)   # 0.095 s cursor blip (MEASURED from the render)

    def test_build_step_fails_soft(self):
        with tempfile.TemporaryDirectory() as t, contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertIsNone(B.export_ui_sounds(os.path.join(t, 'missing.bin'), t, on=True))
            self.assertIn('ui sounds could not be decoded', out.getvalue())
            self.assertFalse(os.path.exists(os.path.join(t, U.ADDON_NAME)))

if __name__ == '__main__': unittest.main()
