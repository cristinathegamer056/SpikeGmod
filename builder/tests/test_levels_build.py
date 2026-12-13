"""Task 6 of the levels plan: the level step of the normal build (builder/levels/export.py export_levels) and the
per-map Lua data file it writes (lua/spikegmod/levels/data/<map>.lua, shape: the header of
addon/spikegmod/lua/spikegmod/levels/movers.lua). Stub levels, except the disc tests (SPIKE_DISC + tools/studiomdl +
the GMod map tools)."""
import contextlib, io, math, os, re, shutil, subprocess, tempfile, unittest
from unittest import mock

from builder.levels import chunks, vmf, export, mapcompile
from builder.levels.leveldata import Mover, TexAnim
from builder.tests.test_levels_chunks import obj, face, ANIM_KEY, page, ROOT, STUDIOMDL
from builder.tests.test_levels_map import stub_level, parse_vmf, entities, kv, GMOD

DISC = os.environ.get('SPIKE_DISC')
LUAJIT = os.path.join(os.environ.get('SPIKE_TOOLS', 'tools'), 'luajit', 'luajit.exe')
LUA_LIB = os.path.join(ROOT, 'addon', 'spikegmod', 'lua')


# ---- a reader for the Lua the writer emits (table constructors, strings, numbers, comments, `return`) ----
TOKEN = re.compile(r'\s+|--[^\n]*|(?P<str>"(?:[^"\\]|\\.)*")|(?P<num>-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)|'
                   r'(?P<name>[A-Za-z_]\w*)|(?P<op>[{}=,])')


def lua_tokens(text):
    out, i = [], 0
    while i < len(text):
        m = TOKEN.match(text, i)
        if not m: raise ValueError('not Lua the reader knows at %d: %r' % (i, text[i:i + 30]))
        i = m.end()
        for k in ('str', 'num', 'name', 'op'):
            if m.group(k) is not None: out.append((k, m.group(k)))
    return out


def lua_value(text):
    """The value of a chunk `return <table>` (Lua 5.1 table constructors: {a, b} and {k = v}, trailing commas)."""
    toks = lua_tokens(text)
    if toks[0] != ('name', 'return'): raise ValueError('the chunk must start with return')
    pos = [1]

    def take(): t = toks[pos[0]]; pos[0] += 1; return t

    def value():
        k, v = take()
        if k == 'str': return bytes(v[1:-1], 'utf-8').decode('unicode_escape')
        if k == 'num': return float(v) if any(c in v for c in '.eE') else int(v)
        if (k, v) == ('name', 'true'): return True
        if (k, v) == ('name', 'false'): return False
        if (k, v) != ('op', '{'): raise ValueError('unexpected %r' % v)
        arr, rec = [], {}
        while toks[pos[0]] != ('op', '}'):
            if toks[pos[0]][0] == 'name' and toks[pos[0] + 1] == ('op', '='):
                key = take()[1]; take(); rec[key] = value()
            else: arr.append(value())
            if toks[pos[0]] == ('op', ','): take()
            elif toks[pos[0]] != ('op', '}'): raise ValueError('missing , in a table')
        take()
        if arr and rec: raise ValueError('mixed table')
        return rec if rec or not arr else arr

    v = value()
    if pos[0] != len(toks): raise ValueError('text after the table')
    return v


def is_num(x): return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


def validate(d):
    """Python copy of SpikeGmod.Levels.validate (movers.lua) + the fields the movers / texanims read."""
    for k in ('movers', 'texanims'):
        if d.get(k) == {}: d[k] = []                         # an empty Lua table reads back as {}
    assert isinstance(d, dict) and isinstance(d.get('movers'), list) and isinstance(d.get('texanims'), list), d
    for m in d['movers']:
        assert m['kind'] == 'rotate', m                       # morph movers have no entity: never written
        assert re.fullmatch(r'ae_mover\d\d', m['ent']), m
        assert m['axis'] in ('x', 'y', 'z') and m['psx_sign'] in (-1, 1), m
        assert is_num(m['period_ticks']) and m['period_ticks'] > 0 and is_num(m['start_tick']), m
        assert set(m['base_pos']) == {'x', 'y', 'z'} and all(is_num(v) for v in m['base_pos'].values()), m
        assert set(m['base_ang']) == {'p', 'y', 'r'} and all(is_num(v) for v in m['base_ang'].values()), m
    for a in d['texanims']:
        assert a['kind'] in ('scroll', 'flip') and isinstance(a['material'], str), a
        assert is_num(a['period_ticks']) and a['period_ticks'] > 0 and is_num(a['start_tick']), a
        if a['kind'] == 'scroll':
            assert all(is_num(a[k]) for k in ('u_per_tick', 'v_per_tick', 'w', 'h')) and a['w'] > 0 and a['h'] > 0, a
        else:
            ft = a['frame_ticks']
            assert ft and all(is_num(t) for t in ft) and ft == sorted(set(ft)) and ft[-1] < a['period_ticks'], a
            assert is_num(a['h']) and a['h'] > 0 and a['tex_h'] >= len(ft) * a['h'], a


def anim_level():
    """test_levels_map's stub level (ring = rotate mover 0, crown = morph mover 1) + a scroll and a flip texture."""
    lv = stub_level()
    quad = [(0, -1536, 0), (512, -1536, 0), (0, -1024, 0), (512, -1024, 0)]
    flip_key = (0x0A, 0x1002)
    lv.objects += [obj(quad, [face((0, 1, 2, 3), [(192, 192), (255, 192), (192, 255), (255, 255)], key=ANIM_KEY)],
                       (2000, 0, 0), solid=False),
                   obj(quad, [face((0, 1, 2, 3), [(0, 0), (63, 0), (0, 63), (63, 63)], key=flip_key)],
                       (-2000, 0, 0), solid=False)]
    lv.textures[flip_key] = page(90)
    lv.texanims = [TexAnim(ANIM_KEY, 'scroll', dict(rect=(192, 192, 64, 64), v_per_tick=-4, period_ticks=16,
                                                    vram=(624, 448, 16, 64), start_tick=0)),
                   TexAnim(flip_key, 'flip', dict(rect=(0, 0, 64, 64), frames=[(0, (0, 64)), (20, (0, 128))],
                                                  period_ticks=40, vram=(512, 256, 32, 64), start_tick=0))]
    return lv


class DataFileTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='spike_lvbuild_')
        self.lv = anim_level(); self.lv.name = 'ae_test'
        self.out = os.path.join(self.tmp, 'out')
        self.jobs = chunks.export_chunks(self.lv, self.out)
        self.path = os.path.join(self.tmp, 'data', 'ae_test.lua')
        export.write_level_data(self.path, self.lv, self.jobs)
        with open(self.path, encoding='utf-8') as f: self.text = f.read()
        self.data = lua_value(self.text)

    def tearDown(self): shutil.rmtree(self.tmp, True)

    def test_shape(self):
        validate(self.data)
        self.assertFalse(re.search(r'^\s*;', self.text, re.M))        # Lua 5.1 (builder/tests/test_lua51_syntax.py)

    def test_movers_match_the_map(self):
        """Only the rotate mover is written; its ent is the VMF's prop_dynamic targetname, its base pose that entity's
        origin / angles."""
        v = os.path.join(self.tmp, 'ae_test.vmf'); vmf.write_vmf(v, 'ae_test', self.jobs, self.lv)
        dyn = {kv(e, 'targetname'): e for e in entities(parse_vmf(open(v).read())) if kv(e, 'classname') == 'prop_dynamic'}
        self.assertEqual([m['ent'] for m in self.data['movers']], [vmf.mover_entity_name(0)])
        self.assertEqual(sorted(dyn), [vmf.mover_entity_name(0)])
        m, e = self.data['movers'][0], dyn[vmf.mover_entity_name(0)]
        ox, oy, oz = (float(x) for x in kv(e, 'origin').split()); ap, ay, ar = (float(x) for x in kv(e, 'angles').split())
        self.assertEqual((m['base_pos']['x'], m['base_pos']['y'], m['base_pos']['z']), (ox, oy, oz))
        self.assertEqual((m['base_ang']['p'], m['base_ang']['y'], m['base_ang']['r']), (ap, ay, ar))
        self.assertEqual((m['axis'], m['period_ticks'], m['psx_sign'], m['start_tick']), ('y', 2160, -1, 0))

    def test_texanims(self):
        """One entry per material using the animation; each names an exported VMT; flip / scroll fields as
        the dev level notes (private; players: README.md "Levels") "Texture animations in GMod"."""
        ta = self.data['texanims']
        self.assertEqual(sorted(a['kind'] for a in ta), ['flip', 'scroll'])
        for a in ta:
            self.assertTrue(a['material'].startswith('ae/ae_test/anim'), a)
            self.assertTrue(os.path.isfile(os.path.join(self.out, 'materials', *a['material'].split('/')) + '.vmt'), a)
        s = next(a for a in ta if a['kind'] == 'scroll'); f = next(a for a in ta if a['kind'] == 'flip')
        self.assertEqual((s['u_per_tick'], s['v_per_tick'], s['period_ticks'], s['w'], s['h']), (0, -4, 16, 64, 64))
        self.assertEqual((f['frame_ticks'], f['period_ticks'], f['h'], f['tex_h']), ([0, 20], 40, 64, 128))

    def test_deterministic(self):
        p2 = os.path.join(self.tmp, 'again.lua'); export.write_level_data(p2, self.lv, self.jobs)
        self.assertEqual(open(p2, 'rb').read(), open(self.path, 'rb').read())

    @unittest.skipUnless(os.path.isfile(LUAJIT), 'luajit missing')
    def test_lua_validate(self):
        """The real SpikeGmod.Levels.validate (movers.lua) accepts the file, run by LuaJIT."""
        script = ('SpikeGmod = nil; local L = dofile(%r); local d = dofile(%r); '
                  'io.write(L.validate(d) and "OK" or "BAD", " ", #d.movers, " ", #d.texanims)'
                  % (os.path.join(LUA_LIB, 'spikegmod', 'levels', 'movers.lua').replace('\\', '/'),
                     self.path.replace('\\', '/')))
        r = subprocess.run([LUAJIT, '-e', script], capture_output=True, text=True)
        self.assertEqual(r.stdout, 'OK 1 2', r.stdout + r.stderr)


class OurMapNamesTests(unittest.TestCase):
    def test_lua_map_lists_match_names(self):
        """The Lua side acts on OUR maps only: its name lists equal export.NAMES (not any third-party ae_* map)."""
        for rel, pat in (('autorun/spikegmod_levels.lua', r'local OUR_MAPS = \{([^}]*)\}'),
                         ('spikegmod/shadow.lua', r'M\.LEVEL_MAPS = \{([^}]*)\}')):
            with open(os.path.join(LUA_LIB, rel), encoding='utf-8') as f: m = re.search(pat, f.read())
            self.assertIsNotNone(m, rel)
            self.assertEqual(sorted(re.findall(r'(\w+)\s*=\s*true', m.group(1))), sorted(export.NAMES + export.WIP_NAMES), rel)


class ExportLevelsTests(unittest.TestCase):
    def setUp(self): self.tmp = tempfile.mkdtemp(prefix='spike_lvbuild_')
    def tearDown(self): shutil.rmtree(self.tmp, True)

    def test_build_without_map_tools(self):
        """No vbsp / vvis / vrad: no map, one plain warning, nothing read from the disc, nothing written."""
        warns = []; base = os.path.join(self.tmp, 'spikegmod'); os.makedirs(base)
        with mock.patch.object(export, 'open_disc') as od:
            got = export.export_levels('no_disc.bin', base, STUDIOMDL, self.tmp, warn=warns.append)
        self.assertEqual(got, [])
        od.assert_not_called()
        self.assertEqual(len(warns), 1); self.assertTrue(warns[0].startswith('maps skipped: '), warns)
        self.assertEqual(os.listdir(base), [])
        warns = []
        self.assertEqual(export.export_levels('no_disc.bin', base, STUDIOMDL, None, warn=warns.append), [])
        self.assertTrue(warns[0].startswith('maps skipped: '), warns)

    def test_stale_data_removed(self):
        """A data file of an earlier build (e.g. copied with the addon tree) never outlives a skipped map."""
        base = os.path.join(self.tmp, 'spikegmod'); d = os.path.join(base, *export.DATA_DIR.split('/'))
        os.makedirs(d); open(os.path.join(d, 'ae_fossil_field.lua'), 'w').close()
        export.export_levels('no_disc.bin', base, STUDIOMDL, self.tmp, warn=lambda s: None)
        self.assertFalse(os.path.exists(os.path.join(d, 'ae_fossil_field.lua')))

    def test_build_step_never_breaks_the_build(self):
        """build.export_maps: an unexpected error is one 'maps skipped' line; levels off builds nothing; a data file
        copied with the addon tree is removed either way."""
        from builder import build as B
        base = os.path.join(self.tmp, 'spikegmod'); d = os.path.join(base, *export.DATA_DIR.split('/'))
        for on, side in ((True, RuntimeError('boom')), (False, None)):
            os.makedirs(d, exist_ok=True); open(os.path.join(d, 'ae_x.lua'), 'w').close()
            out = io.StringIO()
            with mock.patch.object(export, 'export_levels', side_effect=side) as el, contextlib.redirect_stdout(out):
                self.assertEqual(B.export_maps('d.bin', base, STUDIOMDL, self.tmp, on=on), [])
            self.assertFalse(os.path.exists(d))
            self.assertEqual(el.called, on)
            self.assertIn('maps skipped (RuntimeError: boom)' if on else 'levels: skipped', out.getvalue())

    def test_build_cli_options(self):
        from builder import build as B
        with mock.patch.object(B, 'build', return_value='b') as b, contextlib.redirect_stdout(io.StringIO()):
            B.main(['d.bin', 'o']); B.main(['d.bin', 'o', '--no-levels', '--gmod', 'G'])
        self.assertEqual(b.call_args_list[0].args[6:], (True, None))
        self.assertEqual(b.call_args_list[1].args[6:], (False, 'G'))

    def test_oneclick_levels_switch(self):
        """The exe: levels on by default, --no-levels / the unticked box turn them off; the plan names the map tools
        or says the maps will be skipped."""
        from builder import oneclick as O
        from builder.tests.test_oneclick import fake_gmod, touch
        self.assertTrue(O.parse(['d.bin']).levels); self.assertFalse(O.parse(['d.bin', '--no-levels']).levels)
        steam, g = fake_gmod(self.tmp)
        sm = os.path.join(self.tmp, 'studiomdl.exe'); touch(sm)   # a stand-in, never run (tools/studiomdl is not public)
        for on in (True, False):
            with mock.patch.object(O, 'check_disc_file'), mock.patch.object(O.B, 'build', return_value='x') as b:
                O.run('d.bin', os.path.join(self.tmp, 'out'), sm, gmod=g, log=lambda s: None, levels=on)
            self.assertIs(b.call_args.kwargs['levels'], on); self.assertEqual(b.call_args.kwargs['gmod'], g)
        self.assertIn('maps will be skipped', '\n'.join(O.plan('d.bin', 'o', sm, g, False)))
        for t in ('vbsp', 'vvis', 'vrad'): touch(os.path.join(g, 'bin', t + '.exe'))
        self.assertIn('Level map tools: %s' % os.path.join(g, 'bin'), '\n'.join(O.plan('d.bin', 'o', sm, g, False)))
        here = os.path.abspath('.').lower()   # the checkout's own path may contain 'map' (a worktree name)
        self.assertFalse([l for l in O.plan('d.bin', 'o', sm, g, False, levels=False)
                          if 'map' in l.lower().replace(here, '')])

    @unittest.skipUnless(os.path.isfile(STUDIOMDL) and os.path.isdir(GMOD), 'needs tools/studiomdl and Garry\'s Mod')
    def test_level_failure_isolated(self):
        """A decoder exception for one level still builds the other (stub level, real studiomdl + map tools)."""
        def read(disc, name):
            if name == 'ae_bad': raise ValueError('level block not where expected')
            lv = anim_level(); lv.name = name; return lv
        base = os.path.join(self.tmp, 'spikegmod'); os.makedirs(base); warns = []
        with mock.patch.object(export, 'open_disc', return_value=contextlib.nullcontext()), \
             mock.patch.object(export, 'read_level', side_effect=read), contextlib.redirect_stdout(io.StringIO()):
            got = export.export_levels('d.bin', base, STUDIOMDL, GMOD, names=('ae_bad', 'ae_good'), warn=warns.append)
        self.assertEqual(got, ['ae_good'])
        self.assertTrue(any('ae_bad' in w and 'level block not where expected' in w for w in warns), warns)
        self.assertTrue(os.path.isfile(os.path.join(base, 'maps', 'ae_good.bsp')))
        self.assertFalse(os.path.exists(os.path.join(base, 'maps', 'ae_bad.bsp')))
        self.assertTrue(os.path.isfile(os.path.join(base, *export.DATA_DIR.split('/'), 'ae_good.lua')))
        self.assertFalse(os.path.exists(os.path.join(base, *export.DATA_DIR.split('/'), 'ae_bad.lua')))
        self.assertFalse(os.path.exists(os.path.join(base, 'models', 'ae', 'ae_bad')))
        self.assertTrue(os.path.isfile(os.path.join(base, 'models', 'ae', 'ae_good', 'w00.mdl')))


@unittest.skipUnless(DISC and os.path.isfile(DISC) and os.path.isfile(STUDIOMDL) and os.path.isdir(GMOD),
                     'needs SPIKE_DISC, tools/studiomdl and Garry\'s Mod')
class DiscBuildTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix='spike_lvbuild_disc_')
        cls.base = os.path.join(cls.tmp, 'spikegmod'); os.makedirs(cls.base)
        cls.log = io.StringIO()
        with contextlib.redirect_stdout(cls.log):
            cls.got = export.export_levels(DISC, cls.base, STUDIOMDL, GMOD, names=export.NAMES + export.WIP_NAMES)

    @classmethod
    def tearDownClass(cls): shutil.rmtree(cls.tmp, True)

    def test_build_writes_maps(self):
        self.assertEqual(self.got, ['ae_fossil_field', 'ae_time_station', 'ae_stadium_attack'], self.log.getvalue())
        for name in self.got:
            bsp = os.path.join(self.base, 'maps', name + '.bsp')
            self.assertTrue(os.path.isfile(bsp), name)
            data = os.path.join(self.base, *export.DATA_DIR.split('/'), name + '.lua')
            with open(data, encoding='utf-8') as f: d = lua_value(f.read())
            validate(d)
            if name == 'ae_stadium_attack':   # nothing moves there (docs/stadium.md); hazards + the vanilla course
                self.assertEqual(d['movers'], []); self.assertTrue(d['texanims'])
                self.assertEqual([v['kind'] for v in d['volumes']], ['lava', 'lava', 'kill'])
                self.assertEqual(len(d['surfaces']), 54); self.assertEqual(d['course']['yaw'], 180)
                self.assertTrue(os.path.isfile(os.path.join(self.base, 'materials', 'ae', name, 'water.vmt')))
            else:
                self.assertTrue(d['movers'] and d['texanims'], name)
            mdl = os.path.join(self.base, 'models', 'ae', name); mat = os.path.join(self.base, 'materials', 'ae', name)
            self.assertTrue([f for f in os.listdir(mdl) if f.endswith('.mdl')], name)
            self.assertTrue([f for f in os.listdir(mat) if f.endswith('.vtf')], name)
            # every model the map places is in the addon; every animated material exists
            names, _ = mapcompile.static_props(bsp)
            for m in names: self.assertTrue(os.path.isfile(os.path.join(self.base, *m.split('/'))), m)
            for a in d['texanims']:
                self.assertTrue(os.path.isfile(os.path.join(self.base, 'materials', *a['material'].split('/')) + '.vmt'), a)
        # nothing but the addon folder was written
        self.assertEqual(sorted(os.listdir(self.base)), ['lua', 'maps', 'materials', 'models'])


if __name__ == '__main__':
    unittest.main()
