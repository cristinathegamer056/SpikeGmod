"""The level step of the normal build (Task 6 of the levels plan; the dev level notes (private; players: README.md "Levels") "Build step").

export_levels(disc_path, base, studiomdl, gmod_dir) turns each level of the player's own disc into files of the built
addon `base` (= <out>/spikegmod), all built in a temp folder first and copied in only when the whole level worked:
    maps/<map>.bsp                               vbsp + vvis + vrad of the player's Garry's Mod (run read only)
    models/ae/<map>/*.mdl|vvd|vtx|phy            the chunk models (studiomdl)
    materials/ae/<map>/*.vtf|vmt                 their materials
    lua/spikegmod/levels/data/<map>.lua          movers + texture animations (write_level_data; shape: the header of
                                                 lua/spikegmod/levels/movers.lua)
Nothing is written anywhere else (never the repo tree, never the Garry's Mod install). Missing map tools skip every
map with one warning; a level that fails (decode, compile) is skipped with a warning and the others still build. The
maps are never offered for download by the addon (builder/tests/test_levels_guard.py).
"""
import math, os, shutil, tempfile, time

from builder.disc import open_disc
from builder.levels import chunks, mapcompile, vmf
from builder.levels.leveldata import read_level

NAMES = ('ae_fossil_field',)                     # released levels (the dev level notes (private; players: README.md "Levels"); training courses: out, user)
WIP_NAMES = ('ae_time_station',)                 # user 2026-12-11: not ready (green-room gaps, step); --dev builds only
DATA_DIR = 'lua/spikegmod/levels/data'           # gitignored; read by lua/autorun/spikegmod_levels.lua


# ---------------------------------------------------------------- the per-map Lua data file
def _num(x):
    """Lua number text: whole numbers as integers, other floats as Python's shortest exact repr."""
    x = float(x) if not isinstance(x, int) else x
    if isinstance(x, float):
        if not math.isfinite(x): raise ValueError('not a finite number: %r' % x)
        if x.is_integer(): x = int(x)
    return '0' if x == 0 else repr(x)


def _lua(v):
    if isinstance(v, str): return '"' + v.replace('\\', '\\\\').replace('"', '\\"') + '"'
    if isinstance(v, (list, tuple)): return '{' + ', '.join(_lua(x) for x in v) + '}'
    if isinstance(v, dict): return '{' + ', '.join('%s = %s' % (k, _lua(x)) for k, x in v.items()) + '}'
    if isinstance(v, bool): raise ValueError('no booleans in the level data')
    return _num(v)


def level_data(level, jobs):
    """{'movers': [...], 'texanims': [...]} for the Lua side (movers.lua header, the dev level notes (private; players: README.md "Levels") "Lua side").
    movers: one per Level.movers entry whose kind gets a map entity (vmf.MOVER_ENTITY_KINDS = rotate); its `ent` is
    vmf.mover_entity_name(i) and its base pose the entity's origin / angles in the VMF (the object job). Morph movers
    (tree crowns) have no entity and are not written (ruling 2026-12-11: still props, sway is a follow-up).
    texanims: one per material that shows Level.texanims[k] (ChunkJob.texanims), sorted by (k, material)."""
    movers = []
    for i, mv in enumerate(level.movers):
        if mv.kind not in vmf.MOVER_ENTITY_KINDS: continue
        job = next((j for j in jobs if j.kind == 'object' and j.mover == i), None)
        if job is None: continue        # no placed object: no entity to drive
        p = mv.params
        movers.append(dict(ent=vmf.mover_entity_name(i), kind=mv.kind, axis=p['axis'], period_ticks=p['period_ticks'],
                           start_tick=p['start_tick'], psx_sign=p['psx_sign'],
                           base_pos=dict(zip('xyz', job.origin)), base_ang=dict(zip('pyr', job.angles))))
    texanims = []
    for k, ta in enumerate(level.texanims):
        p = ta.params
        _, _, w, h = p['rect']
        for mat in sorted({m for j in jobs for m in j.texanims.get(k, [])}):
            if ta.kind == 'scroll':
                # the material's texture is the rect padded to powers of two (chunks.layout)
                texanims.append(dict(material=mat, kind='scroll', u_per_tick=0, v_per_tick=p['v_per_tick'],
                                     period_ticks=p['period_ticks'], start_tick=p['start_tick'],
                                     w=chunks.pow2(w), h=chunks.pow2(h)))
            elif ta.kind == 'flip':
                ticks = [t for t, _ in p['frames']]       # leveldata: frames sorted by tick = the stacking order
                texanims.append(dict(material=mat, kind='flip', frame_ticks=ticks, period_ticks=p['period_ticks'],
                                     start_tick=p['start_tick'], h=h, tex_h=chunks.pow2(h * len(ticks))))
            else:
                raise ValueError('texture animation kind %r has no Lua side' % ta.kind)
    return dict(movers=movers, texanims=texanims)


def write_level_data(path, level, jobs):
    """Write lua/spikegmod/levels/data/<map>.lua (Lua 5.1, deterministic text). Returns the data dict."""
    d = level_data(level, jobs)
    L = ['-- Generated by the Spike builder from your own Ape Escape disc (builder/levels/export.py). Do not share.',
         '-- Map %s: moving scenery and texture animations (shape: lua/spikegmod/levels/movers.lua).' % level.name,
         'return {', '  movers = {']
    L += ['    %s,' % _lua(m) for m in d['movers']]
    L += ['  },', '  texanims = {']
    L += ['    %s,' % _lua(a) for a in d['texanims']]
    L += ['  },', '}']
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8', newline='\n') as f: f.write('\n'.join(L) + '\n')
    return d


# ---------------------------------------------------------------- the build step
def _build_level(disc_path, name, tools, studiomdl, tmp, tex_style, log):
    """Everything of one level in tmp/<name>/; returns (game folder with models/ + materials/, .bsp, data file)."""
    t0 = time.time()
    log('levels: %s: reading the disc' % name)
    with open_disc(disc_path) as disc: level = read_level(disc, name)
    level.name = name
    work = os.path.join(tmp, name)
    out = os.path.join(work, 'out')
    jobs = chunks.export_chunks(level, out, tex_style)
    log('levels: %s: compiling %d models' % (name, len({j.model for j in jobs})))
    compiled = chunks.compile_chunks(jobs, studiomdl, os.path.join(work, 'mdl'))
    game = mapcompile.stage_content(out, compiled, os.path.join(work, 'game'))
    v = os.path.join(work, 'vmf', name + '.vmf'); os.makedirs(os.path.dirname(v))
    vmf.write_vmf(v, name, jobs, level)
    log('levels: %s: compiling the map' % name)
    bsp = mapcompile.compile_map(v, tools, os.path.join(work, 'map'), game)
    data = os.path.join(work, 'data', name + '.lua')
    write_level_data(data, level, jobs)
    log('levels: %s: done in %.0f s' % (name, time.time() - t0))
    return game, bsp, data


def _install(base, name, game, bsp, data):
    for sub in ('models', 'materials'):
        src = os.path.join(game, sub, 'ae', name)
        dst = os.path.join(base, sub, 'ae', name)
        if os.path.isdir(dst): shutil.rmtree(dst)
        shutil.copytree(src, dst)
    os.makedirs(os.path.join(base, 'maps'), exist_ok=True)
    shutil.copyfile(bsp, os.path.join(base, 'maps', name + '.bsp'))
    d = os.path.join(base, *DATA_DIR.split('/')); os.makedirs(d, exist_ok=True)
    shutil.copyfile(data, os.path.join(d, name + '.lua'))


def _last(text):
    lines = [l.strip() for l in (text or '').splitlines() if l.strip()]
    return lines[-1] if lines else ''


def _remove(base, name):
    for p in (os.path.join(base, 'models', 'ae', name), os.path.join(base, 'materials', 'ae', name)):
        if os.path.isdir(p): shutil.rmtree(p, ignore_errors=True)
    for p in (os.path.join(base, 'maps', name + '.bsp'), os.path.join(base, *DATA_DIR.split('/'), name + '.lua')):
        if os.path.isfile(p): os.remove(p)


def export_levels(disc_path, base, studiomdl, gmod_dir, names=NAMES, warn=print, tex_style='vanilla', log=None):
    """Build the level maps into the addon folder `base` (module docstring). Returns the built map names.
    warn(text): problems (one line per skipped map or 'maps skipped: ...'); log(text): progress lines
    (default: print, flushed)."""
    log = log or (lambda t: print(t, flush=True))
    for n in names: _remove(base, n)        # no part of an older build (or a copied data file) outlives a skip
    tools = mapcompile.find_map_tools(gmod_dir) if gmod_dir else None
    if tools is None:
        where = os.path.join(gmod_dir, 'bin') if gmod_dir else "Garry's Mod (not found)"
        warn("maps skipped: Garry's Mod's map tools (vbsp.exe, vvis.exe, vrad.exe) were not found in %s. Everything "
             "else is built. Verify Garry's Mod's files in Steam and build again to get the Ape Escape maps." % where)
        return []
    built = []
    tmp = tempfile.mkdtemp(prefix='spikegmod_levels_')
    try:
        for name in names:
            try:
                game, bsp, data = _build_level(disc_path, name, tools, studiomdl, tmp, tex_style, log)
                _install(base, name, game, bsp, data)
                built.append(name)
            except Exception as e:
                _remove(base, name)
                if isinstance(e, mapcompile.MapCompileError): what = '%s failed: %s' % (e.tool, _last(e.log_tail))
                elif getattr(e, 'log_tail', None): what = 'studiomdl failed: %s' % _last(e.log_tail)   # CompileError
                else: what = '%s: %s' % (type(e).__name__, _last(str(e)))
                warn('map %s skipped (%s)' % (name, what))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return built
