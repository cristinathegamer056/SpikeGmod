"""Build the Spike addon from the user's own disc.

usage: python -m builder.build <disc> <out_dir> [--studiomdl PATH] [--dev] [--tex-style vanilla|smooth] [--no-levels]
       [--gmod DIR]
Writes <out_dir>/spikegmod/ = addon/spikegmod/ + compiled models + materials. Exit 0 and a last line 'Done: <path>';
a wrong disc or a failed compile prints the message and exits 2.
Without --studiomdl the studiomdl.exe of the Garry's Mod install is run (player path).
--dev adds the DEV test bridge (devtools/testbridge, see docs/TESTBRIDGE.md). Never for builds that are shared.
Levels (default on, --no-levels off): maps/ae_*.bsp + their models, built with the map tools of Garry's Mod (--gmod, else
found via Steam; run read only); without the tools the maps are skipped with a warning (the dev level notes (private; players: README.md "Levels") "Build step").
--tex-style: 'vanilla' (default, PS1 point sampling, no mips) or 'smooth' (mipmapped, not vanilla); docs/TEXTURES.md.
"""
import argparse, os, shutil, struct, subprocess, sys, tempfile
import numpy as np
from builder.disc import WrongDisc, open_disc, check_disc
from builder.compile import compile_qc, CompileError
from builder.copy_studiomdl import find_gmod, gmod_studiomdl
from builder.levels import export as levels_export
from builder import apeexport, catchfx, music, dispenser, gadgetmodels, gadgets, hudtex, monkeyattack, pickups, radar, shadowtex, soundexport, uisounds, vtf

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADDON = os.path.join(ROOT, 'addon', 'spikegmod')
MAT_DIR = 'materials/models/spikegmod'
MODEL_DIR = 'models/spikegmod'

def read_tga(path):
    """Read the 32-bit uncompressed TGAs written by apeexport.write_tga. Returns RGBA uint8 [h, w, 4]."""
    with open(path, 'rb') as f: d = f.read()
    w, h, bpp, desc = struct.unpack_from('<HHBB', d, 12)
    assert d[2] == 2 and bpp == 32, 'unsupported TGA'
    px = np.frombuffer(d, np.uint8, w * h * 4, 18).reshape(h, w, 4)[..., [2, 1, 0, 3]]
    return (px if desc & 0x20 else px[::-1]).copy()

EYE_MATERIALS = {apeexport.eye_material(w) for w in apeexport.EYES}   # face plates whose texture frame the proxy picks

def convert_materials(src_dir, mat_out, tex_style='vanilla', vmt_dir='models/spikegmod'):
    """TGAs in src_dir -> VTF + VMT in mat_out; vmt_dir = the material folder the VMTs name (levels: 'ae/<map>')."""
    os.makedirs(mat_out, exist_ok=True)
    for fn in sorted(os.listdir(src_dir)):
        if not fn.lower().endswith('.tga'): continue
        name = fn[:-4]; rgba = read_tga(os.path.join(src_dir, fn))
        vtf.write_vtf(os.path.join(mat_out, name + '.vtf'), rgba, tex_style)
        vmt = os.path.join(mat_out, name + '.vmt')
        vtf.write_vmt(vmt, vmt_dir + '/' + name, bool((rgba[..., 3] == 0).any()))
        extra = []
        if name in gadgets.GLOW_MATERIALS or name in gadgetmodels.GLOW_MATERIALS: extra.append('"$selfillum" "1"')
        if name.endswith(gadgetmodels.ADDITIVE_SUFFIX): extra += ['"$additive" "1"', '"$nocull" "1"']   # PSX semi-trans B+F; nocull GUESS
        if name in gadgetmodels.NOCULL_MATERIALS: extra.append('"$nocull" "1"')   # helper/punch: the flat spring strip
        if name in EYE_MATERIALS:   # Spike's eye frames: the SpikeEyes proxy (lua/spikegmod/eyes.lua) moves the texture u
            extra += ['"Proxies"', '{', '\t"SpikeEyes"', '\t{', '\t}', '}']
        unlit = gadgetmodels.is_modulated(name)   # helper/netglow: baked PSX modulation, drawn unlit like the PS1
        if extra or unlit:
            with open(vmt) as f: t = f.read()
            if unlit: t = t.replace('"VertexLitGeneric"', '"UnlitGeneric"')
            with open(vmt, 'w', newline='\n') as f: f.write(t.replace('}', ''.join('\t%s\n' % x for x in extra) + '}'))

def export_gadgets(disc_path, out):
    """The real club and net from the disc (builder/gadgetmodels.py); the box stand-ins if that decode fails."""
    try:
        with open_disc(disc_path) as disc: return gadgetmodels.export_gadgets(disc, out)
    except Exception as e:   # keep the build going with the stand-ins, and say so
        print('gadget models could not be decoded (%s: %s); using the box stand-ins' % (type(e).__name__, e), flush=True)
        if os.path.isdir(out): shutil.rmtree(out)
        os.makedirs(out); return gadgets.export_gadgets(out)

def export_pickups(disc_path, out):
    """Cookie / chip / big chip / 1-up models (builder/pickups.py). A decode failure must not break the build: the
    pickup entities then say the content is missing."""
    try:
        with open_disc(disc_path) as disc: return pickups.export_pickups(disc, out)
    except Exception as e:
        print('pickup models could not be decoded (%s: %s); building without them' % (type(e).__name__, e), flush=True)
        if os.path.isdir(out): shutil.rmtree(out)
        return []

def export_dispenser(disc_path, out, base):
    """[helper/dispenser] The cookie dispenser model and its bob / squash table (builder/dispenser.py). Optional: on a
    decode failure the entity says the content is missing."""
    try:
        with open_disc(disc_path) as disc:
            dispenser.export_data(disc, base)
            return dispenser.export_model(disc, out)
    except Exception as e:
        print('cookie dispenser could not be decoded (%s: %s); building without it' % (type(e).__name__, e), flush=True)
        if os.path.isdir(out): shutil.rmtree(out)
        p = os.path.join(base, *dispenser.LUA_FILE.split('/'))
        if os.path.isfile(p): os.remove(p)
        return []

def export_attack(disc_path, out, base):
    """Monkey attack models and the banana peel sprite (builder/monkeyattack.py). Optional content: on a decode
    failure the monkeys still attack, with sprite shots and no held items."""
    try:
        with open_disc(disc_path) as disc:
            monkeyattack.export_sprites(disc, base)
            return monkeyattack.export_models(disc, out)
    except Exception as e:
        print('monkey attack models could not be decoded (%s: %s); building without them' % (type(e).__name__, e), flush=True)
        if os.path.isdir(out): shutil.rmtree(out)
        return []

def export_sounds(disc_path, base):
    """Vanilla sounds (builder/soundexport.py). A decode failure must not break the build: warn, go on without sounds
    (the addon then plays nothing; lua/spikegmod/sound_events.lua checks for sound_data.lua)."""
    try:
        with open_disc(disc_path) as disc: m = soundexport.export_sounds(disc, base, warn=lambda t: print('sounds: ' + t, flush=True))
        print('sounds: %d written' % len(m), flush=True)
    except Exception as e:
        print('sounds could not be decoded (%s: %s); building without sounds' % (type(e).__name__, e), flush=True)
        for p in (os.path.join(base, *soundexport.SOUND_DIR.split('/')), os.path.join(base, *soundexport.LUA_FILE.split('/'))):
            if os.path.isdir(p): shutil.rmtree(p, ignore_errors=True)
            elif os.path.isfile(p): os.remove(p)

def export_music(disc_path, base):
    """Ape Escape music (builder/music.py, docs/music.md): every song rendered to OGG + music_data.lua. A failure of
    the whole step must not break the build (the player then shows 'no music'); single songs are skipped with a note.
    Developers can skip this slow step with SPIKE_BUILD_MUSIC=0 (never in a player build: the exe does not read it)."""
    if os.environ.get('SPIKE_BUILD_MUSIC', '1') == '0' and not getattr(sys, 'frozen', False):
        print('music: skipped (SPIKE_BUILD_MUSIC=0)', flush=True); return
    import time
    t0 = time.time()
    print('music: rendering the songs (this is the slow part of the build)', flush=True)
    try:
        with open_disc(disc_path) as disc:
            tr = music.export(disc, base, warn=lambda t: print('music: ' + t, flush=True))
        print('music: %d tracks in %.0f s' % (len(tr), time.time() - t0), flush=True)
    except Exception as e:
        print('music could not be decoded (%s: %s); building without music' % (type(e).__name__, e), flush=True)
        for p in (os.path.join(base, *music.MUSIC_DIR.split('/')), os.path.join(base, *music.LUA_FILE.split('/'))):
            if os.path.isdir(p): shutil.rmtree(p, ignore_errors=True)
            elif os.path.isfile(p): os.remove(p)

def export_ui_sounds(disc_path, out_dir, on=True):
    """[helper/uisounds] The SEPARATE addon spikegmod_uisounds (builder/uisounds.py, docs/ui_sounds.md): Ape Escape's
    menu sounds over Garry's Mod's own UI sounds. off: an older build of it in out_dir is removed. A failure must not
    break the build (Spike does not need it)."""
    if not on:
        uisounds.remove(out_dir, log=lambda t: print(t, flush=True)); return None
    try:
        with open_disc(disc_path) as disc: return uisounds.export(disc, out_dir, log=lambda t: print(t, flush=True))
    except Exception as e:
        print('ui sounds could not be decoded (%s: %s); building without them' % (type(e).__name__, e), flush=True)
        uisounds.remove(out_dir, log=lambda t: print(t, flush=True))
        return None

def export_maps(disc_path, base, studiomdl, gmod, tex_style='vanilla', on=True, names=None):
    """[helper/levels] The Ape Escape level maps (builder/levels/export.py, the dev level notes (private; players: README.md "Levels") "Build step"): maps/ae_*.bsp,
    models/ae, materials/ae and lua/spikegmod/levels/data in the addon. Optional: missing map tools or a failing
    level only skip maps. gmod: the Garry's Mod folder whose bin/ map tools are run (read only)."""
    data = os.path.join(base, *levels_export.DATA_DIR.split('/'))
    if os.path.isdir(data): shutil.rmtree(data)   # generated per build; never a copy from the source tree
    if not on:
        print('levels: skipped (maps off)', flush=True); return []
    try:
        built = levels_export.export_levels(disc_path, base, studiomdl, gmod, names=names or levels_export.NAMES,
                                            tex_style=tex_style,
                                            warn=lambda t: print('levels: ' + t, flush=True))
    except Exception as e:
        print('levels: maps skipped (%s: %s)' % (type(e).__name__, e), flush=True); return []
    print('levels: %d map(s) built%s' % (len(built), ': ' + ', '.join(built) if built else ''), flush=True)
    return built

def build(disc_path, out_dir, studiomdl=None, dev=False, tex_style='vanilla', ui_sounds=True, levels=True, gmod=None):
    music.need_soundfile()   # user rule: no soundfile -> stop with a clear message (never a WAV fallback)
    if studiomdl is not None and not os.path.isfile(studiomdl):
        raise CompileError('studiomdl not found: %s' % studiomdl)
    with open_disc(disc_path) as disc: check_disc(disc)
    if studiomdl is None:
        gmod = gmod or find_gmod()
        if not gmod: raise CompileError("Garry's Mod was not found; pass --studiomdl")
        studiomdl = gmod_studiomdl(gmod)
    elif levels and gmod is None:
        gmod = find_gmod()   # read-only lookup: the map tools (vbsp / vvis / vrad) of the player's install
    base = os.path.join(out_dir, 'spikegmod')
    if os.path.isdir(base): shutil.rmtree(base)
    shutil.copytree(ADDON, base)
    if dev:   # DEV only; imported here so player builds (and the exe, which excludes it) never load the bridge code
        from builder import devbridge
        devbridge.install(base); print(devbridge.WARNING, flush=True)
    export_sounds(disc_path, base)
    model_out = os.path.join(base, MODEL_DIR); os.makedirs(model_out, exist_ok=True)
    mat_out = os.path.join(base, MAT_DIR)
    tmp = tempfile.mkdtemp(prefix='spikegmod_build_')
    try:
        jobs = []
        for which in apeexport.CHARACTERS:
            src = os.path.join(tmp, 'src', which); apeexport.export(disc_path, src, which=which); jobs.append((which, src))
        gsrc = os.path.join(tmp, 'src', 'gadgets')
        jobs += [(w, gsrc) for w in export_gadgets(disc_path, gsrc)]
        psrc = os.path.join(tmp, 'src', 'pickups')
        jobs += [(w, psrc) for w in export_pickups(disc_path, psrc)]
        dsrc = os.path.join(tmp, 'src', 'dispenser')
        jobs += [(w, dsrc) for w in export_dispenser(disc_path, dsrc, base)]
        asrc = os.path.join(tmp, 'src', 'attack')
        jobs += [(w, asrc) for w in export_attack(disc_path, asrc, base)]
        for which, src in jobs:
            print('compiling', which, flush=True)
            res = compile_qc(os.path.join(src, which + '.qc'), studiomdl, os.path.join(tmp, 'work_' + which), timeout=300)
            for fn in os.listdir(res):
                if fn.startswith(which + '.'): shutil.copyfile(os.path.join(res, fn), os.path.join(model_out, fn))
        for src in {s for _, s in jobs}: convert_materials(os.path.join(src, 'materials'), mat_out, tex_style)
        try: hudtex.export(disc_path, base)   # vanilla HUD sprites (docs/HUD.md); the HUD falls back to text without them
        except Exception as e: print('HUD sprites could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
        try:                                  # Monkey Radar sprites + close-up records (builder/radar.py, docs/radar.md)
            with open_disc(disc_path) as disc: radar.export(disc, base)
        except Exception as e: print('radar sprites could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
        try: shadowtex.export_path(disc_path, base)   # vanilla blob shadow (docs/shadow.md); without it GMod's stays
        except Exception as e: print('shadow texture could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
        try: catchfx.export_path(disc_path, base, tex_style)   # [helper/catchfx] capture effect textures (entry 1)
        except Exception as e: print('capture effect textures could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    # [helper/levels] after the models; Time Station (WIP_NAMES) only in --dev builds until it is finished
    export_maps(disc_path, base, studiomdl, gmod, tex_style, levels,
                levels_export.NAMES + (levels_export.WIP_NAMES if dev else ()))
    try:                                      # [helper/victory] the stage-clear jingle (XA, fast; not the music step)
        with open_disc(disc_path) as disc: music.export_jingles(disc, base, warn=lambda t: print('jingles: ' + t, flush=True))
    except Exception as e: print('the stage-clear jingle could not be decoded (%s: %s)' % (type(e).__name__, e), flush=True)
    export_music(disc_path, base)
    export_ui_sounds(disc_path, out_dir, ui_sounds)   # [helper/uisounds] its own folder next to spikegmod
    return base

def main(argv=None):
    ap = argparse.ArgumentParser(); ap.add_argument('disc'); ap.add_argument('out_dir'); ap.add_argument('--studiomdl')
    ap.add_argument('--dev', action='store_true', help='include the DEV test bridge (never share such a build)')
    ap.add_argument('--tex-style', choices=vtf.STYLES, default='vanilla', help='texture filtering (vanilla = PS1 look)')
    ap.add_argument('--ui-sounds', dest='ui_sounds', action='store_true', default=True,
                    help="also build spikegmod_uisounds: Ape Escape's menu sounds over Garry's Mod's own UI sounds, "
                         'everywhere while it is installed (default)')
    ap.add_argument('--no-ui-sounds', dest='ui_sounds', action='store_false', help='do not build it (removes an old one)')
    ap.add_argument('--no-levels', dest='levels', action='store_false', default=True,
                    help='do not build the Ape Escape level map (ae_fossil_field; --dev also ae_time_station)')
    ap.add_argument('--gmod', help="Garry's Mod folder whose map tools build the levels (default: found via Steam)")
    a = ap.parse_args(argv)
    try: base = build(a.disc, a.out_dir, a.studiomdl, a.dev, a.tex_style, a.ui_sounds, a.levels, a.gmod)
    except WrongDisc as e: print(e.message); return 2
    except CompileError as e: print('Model compile failed:\n' + e.log_tail); return 2
    except music.MissingDependency as e: print(e.message); return 2
    print('Done: ' + base); return 0

if __name__ == '__main__': sys.exit(main())
