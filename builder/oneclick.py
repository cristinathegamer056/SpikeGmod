"""One-click builder: the program inside SpikeGmodBuilder.exe (docs/BUILDER_EXE.md). Player builds only.

No arguments: a small window (pick the disc, pick the output folder, optionally copy into Garry's Mod).
With arguments (CLI):  SpikeGmodBuilder.exe <disc .bin/.cue> [--out DIR] [--install] [--gmod DIR] [--studiomdl PATH]
                       [--tex-style S] [--no-levels] [--no-ui-sounds]
  --gmod       the Garry's Mod folder, when the Steam library scan does not find it.
  --install    also copy the finished addon into <Garry's Mod>/garrysmod/addons/spikegmod (giving it IS the OK).
  --studiomdl  use this studiomdl.exe instead of the one in the Garry's Mod install (developers / testing).
  --no-levels  do not build the Ape Escape level maps (default: built with Garry's Mod's own vbsp / vvis / vrad).
Exit codes: 0 done, 2 a plain problem (disc, Garry's Mod, compile), 1 an unexpected error.

What it does: reads the disc image (read only), runs studiomdl from the player's own Garry's Mod install with a
temporary game folder (-game) under %TEMP%, writes <out>/spikegmod. Nothing is written into Garry's Mod except, when
the player says yes, a copy of the finished addon in garrysmod/addons/spikegmod. There is no --dev here: the DEV test
bridge is never part of this program (dev builds stay `python -m builder.build --dev`).
"""
import argparse, os, shutil, sys, tempfile, threading, traceback
from builder import build as B
from builder.compile import CompileError
from builder.copy_studiomdl import find_gmod, gmod_studiomdl
from builder.disc import WrongDisc, open_disc, check_disc
from builder import uisounds, vtf
from builder.levels import mapcompile

APP = "Spike for Garry's Mod - builder"
ADDON_NAME = 'spikegmod'
ADDON_TITLE = "Spike for Garry's Mod"   # addon/spikegmod/addon.json "title"
US_ID = 'SCUS_944.23'
SECTOR = 2352
NO_DEV = 'Developer builds (--dev, the test bridge) are not part of this program. Nothing was built.'

class BuildError(Exception):
    """A problem the player can fix; .message is plain language."""
    def __init__(self, message): super().__init__(message); self.message = message

def default_out():
    """<Documents>/SpikeGmod build (falls back to the home folder)."""
    home = os.path.expanduser('~'); docs = os.path.join(home, 'Documents')
    return os.path.join(docs if os.path.isdir(docs) else home, 'SpikeGmod build')

def _boot_id(disc):
    """The boot file named in SYSTEM.CNF (e.g. 'SCUS_944.23'), or None."""
    try:
        r = disc.find('/SYSTEM.CNF')
        if not r: return None
        txt = disc.read(r[0], min(r[1], 2048)).decode('ascii', 'replace')
        for line in txt.splitlines():
            if line.strip().upper().startswith('BOOT'):
                return line.split('\\')[-1].split(';')[0].strip().upper() or None
    except Exception:
        return None
    return None

def check_disc_file(path):
    """Plain-language disc check before anything is written. Raises BuildError; returns None if it is the US disc."""
    if not path: raise BuildError('Pick your Ape Escape disc image first (the .bin or .cue file).')
    if not os.path.isfile(path): raise BuildError('The disc image was not found:\n%s' % path)
    ext = os.path.splitext(path)[1].lower()
    if ext not in ('.bin', '.cue', '.img'):
        raise BuildError('This is not a disc image the builder can read:\n%s\n\nPick the .bin (or .cue) file of your '
                         'US Ape Escape disc (SCUS-94423).' % path)
    try:
        disc = open_disc(path)
    except WrongDisc as e:
        raise BuildError(e.message)
    with disc:
        size = os.fstat(disc.f.fileno()).st_size
        if size < 16 * SECTOR * 2 or size % SECTOR:
            raise BuildError('This file does not look like a raw CD image (.bin with 2352-byte sectors):\n%s\n\n'
                             'ISO, CHD, PBP and zipped images are not supported. Use a .bin/.cue copy of your disc.' % disc.f.name)
        try:
            check_disc(disc)
        except WrongDisc:
            boot = _boot_id(disc)
            if boot is None:
                raise BuildError('This is not an Ape Escape disc image (no PlayStation boot file found):\n%s' % path)
            if boot != US_ID:
                raise BuildError('This disc image is %s, not the US Ape Escape (SCUS-94423).\n'
                                 'Only the US version is supported for now.' % boot.replace('_', '-').replace('.', ''))
            raise BuildError('This is the US Ape Escape disc, but some of its files do not match (the image is damaged '
                             'or modified). Make a fresh copy of your disc and try again.')

def gmod_folder(path):
    """A folder the player picked as Garry's Mod: the GarrysMod folder itself, its garrysmod subfolder, or a file inside
    it. Returns the GarrysMod folder (the one holding bin/ and garrysmod/) or raises BuildError. Only looks."""
    if not path: return None
    p = os.path.abspath(path)
    for c in (p, os.path.dirname(p), os.path.dirname(os.path.dirname(p))):
        if gmod_studiomdl(c) and os.path.isdir(os.path.join(c, 'garrysmod')): return os.path.normpath(c)
    raise BuildError("This is not a Garry's Mod folder (no bin\\win64\\studiomdl.exe and garrysmod folder in it):\n%s\n\n"
                     "Pick the GarrysMod folder, usually ...\\steamapps\\common\\GarrysMod in a Steam library." % path)

def find_studiomdl(override=None, gmod=None):
    """(studiomdl path, Garry's Mod folder or None). override wins; else the install's own studiomdl."""
    if override:
        if not os.path.isfile(override): raise BuildError('studiomdl was not found:\n%s' % override)
        return os.path.abspath(override), gmod
    if not gmod:
        raise BuildError("Garry's Mod was not found on this PC (looked in your Steam libraries).\n"
                         "Install Garry's Mod from Steam, or point the builder at its folder (the window's Garry's Mod "
                         "folder box, or --gmod \"...\\steamapps\\common\\GarrysMod\"), then run it again.")
    s = gmod_studiomdl(gmod)
    if not s: raise BuildError("Garry's Mod was found at %s, but its model compiler (bin\\win64\\studiomdl.exe) "
                               "is missing. In Steam, verify the integrity of Garry's Mod's files." % gmod)
    return s, gmod

def _inside(child, parent):
    child, parent = os.path.normcase(os.path.abspath(child)), os.path.normcase(os.path.abspath(parent))
    return child == parent or child.startswith(parent.rstrip('\\/') + os.sep)

def _is_ours(folder):
    try:
        with open(os.path.join(folder, 'addon.json'), encoding='utf-8') as f: return ADDON_TITLE in f.read()
    except OSError:
        return False

def check_out(out, gmod):
    """The output folder must be outside Garry's Mod, and an existing <out>/spikegmod must be an old build of ours."""
    if not out: raise BuildError('Pick an output folder first.')
    if gmod and _inside(out, gmod):
        raise BuildError("Pick an output folder outside Garry's Mod. To put the addon into Garry's Mod, "
                         "tick 'Also copy it into Garry's Mod' (or use --install).")
    base = os.path.join(out, ADDON_NAME)
    if os.path.exists(base) and not _is_ours(base):
        raise BuildError('%s already exists and is not a Spike build. Pick another output folder.' % base)

def addon_target(gmod):
    return os.path.join(gmod, 'garrysmod', 'addons', ADDON_NAME)

def install_addon(base, gmod, log=print):
    """Copy the finished addon into <gmod>/garrysmod/addons/spikegmod (replacing an older Spike build). Only call after
    the player said yes. Writes nothing else in the install."""
    addons = os.path.dirname(addon_target(gmod))
    if not os.path.isdir(addons): raise BuildError("Garry's Mod's addons folder was not found:\n%s" % addons)
    dst = addon_target(gmod)
    if os.path.exists(dst) and not _is_ours(dst):
        raise BuildError('%s exists and is not a Spike build; it was left alone. Copy the addon by hand.' % dst)
    tmp = dst + '.new'
    if os.path.exists(tmp): shutil.rmtree(tmp)
    shutil.copytree(base, tmp)
    if os.path.exists(dst): shutil.rmtree(dst)
    os.rename(tmp, dst)
    log('Copied into Garry\'s Mod: %s' % dst)
    return dst

# [helper/uisounds] the separate menu-sound addon (builder/uisounds.py): built next to spikegmod, installed into
# addons/spikegmod_uisounds; unticked on a later run, an installed copy of it is removed (only if it is ours).
UI_NAME = uisounds.ADDON_NAME
UI_CHECKBOX = ("Also install the Ape Escape menu sounds (replaces Garry's Mod's click sounds everywhere, "
               "main menu included; untick and build again to remove them)")

def ui_target(gmod):
    return os.path.join(gmod, 'garrysmod', 'addons', UI_NAME)

def install_ui_sounds(ui_base, gmod, log=print):
    """Copy <out>/spikegmod_uisounds into addons/spikegmod_uisounds (replacing an older one of ours)."""
    dst = ui_target(gmod)
    if os.path.exists(dst) and not uisounds._is_ours(dst):
        raise BuildError('%s exists and is not ours; it was left alone.' % dst)
    tmp = dst + '.new'
    if os.path.exists(tmp): shutil.rmtree(tmp)
    shutil.copytree(ui_base, tmp)
    if os.path.exists(dst): shutil.rmtree(dst)
    os.rename(tmp, dst)
    log("Copied into Garry's Mod: %s" % dst)
    return dst

def uninstall_ui_sounds(gmod, log=print):
    """The box was unticked: remove addons/spikegmod_uisounds if it is ours. Returns True when removed."""
    dst = ui_target(gmod)
    if os.path.isdir(dst) and uisounds._is_ours(dst):
        shutil.rmtree(dst); log("Removed from Garry's Mod: %s (Garry's Mod's own menu sounds are back)" % dst)
        return True
    return False

# [helper/levels] the Ape Escape level maps (builder/levels/export.py, the dev level notes (private; players: README.md "Levels") "Build step")
LEVELS_CHECKBOX = ("Build the Ape Escape level Fossil Field as a map (ae_fossil_field; uses Garry's Mod's own "
                   "map tools, adds a minute or two)")

def plan(disc, out, studiomdl, gmod, install, ui_sounds=True, levels=True):
    """What the build reads and writes, said up front."""
    L = ['Reads (read only): %s' % os.path.abspath(disc),
         'Model compiler: %s' % studiomdl,
         "  run with a temporary game folder under %s; nothing is written into Garry's Mod by it" % tempfile.gettempdir()]
    tools = mapcompile.find_map_tools(gmod) if levels and gmod else None   # only looks
    if tools: L.append('Level map tools: %s (vbsp, vvis, vrad), run the same way' % tools['bin'])
    elif levels: L.append("Level maps: Garry's Mod's map tools (vbsp, vvis, vrad) were not found, so the maps will be skipped")
    L += ['Temporary files: %s\\spikegmod_build_*, spikegmod_levels_* (deleted at the end)' % tempfile.gettempdir(),
          'Writes: %s' % os.path.join(os.path.abspath(out), ADDON_NAME)]
    if ui_sounds: L.append('Writes: %s (menu sounds)' % os.path.join(os.path.abspath(out), UI_NAME))
    if install and gmod:
        L.append('Then, if you say yes, copies it to: %s' % addon_target(gmod))
        L.append(('  and the menu sounds to: %s' if ui_sounds else '  and removes the menu sounds, if installed: %s')
                 % ui_target(gmod))
    return L

def run(disc, out, studiomdl=None, install=False, tex_style='vanilla', log=print, confirm=None, gmod=None,
        ui_sounds=True, levels=True):
    """The whole job. install: copy into Garry's Mod after a successful build if confirm(target) returns True
    (confirm None = already confirmed, as with --install). Returns the built addon folder. Raises BuildError."""
    check_disc_file(disc)
    log('Disc OK: US Ape Escape (SCUS-94423).')
    if gmod is None: gmod = find_gmod()   # read-only lookup; also keeps the output folder out of the install
    studiomdl, gmod = find_studiomdl(studiomdl, gmod)
    if install and not gmod: raise BuildError("Garry's Mod was not found, so the addon cannot be copied into it.")
    out = os.path.normpath(os.path.abspath(out)); check_out(out, gmod)
    for line in plan(disc, out, studiomdl, gmod, install, ui_sounds, levels): log(line)
    os.makedirs(out, exist_ok=True)
    try:
        base = B.build(disc, out, studiomdl, dev=False, tex_style=tex_style, ui_sounds=ui_sounds,   # dev never on here
                       levels=levels, gmod=gmod)
    except WrongDisc as e:
        raise BuildError(e.message)
    except CompileError as e:
        raise BuildError('The model compiler (studiomdl) failed. Its last lines:\n' + e.log_tail)
    except B.music.MissingDependency as e:
        raise BuildError(e.message)
    log('Built: %s' % base)
    if install:
        target = addon_target(gmod)
        if confirm is None or confirm(target):
            install_addon(base, gmod, log)
            ui_base = os.path.join(out, UI_NAME)
            if ui_sounds and os.path.isdir(ui_base): install_ui_sounds(ui_base, gmod, log)
            elif not ui_sounds: uninstall_ui_sounds(gmod, log)
        else: log("Not copied into Garry's Mod. Copy the spikegmod folder into garrysmod/addons yourself.")
    return base

# ---------------------------------------------------------------- CLI

def _attach_console():
    """The exe is a window program: in CLI mode send print() to the caller's pipe or console."""
    if sys.stdout is not None or os.name != 'nt': return
    import ctypes, msvcrt
    k = ctypes.windll.kernel32; k.GetStdHandle.restype = ctypes.c_void_p
    streams = {}
    for name, hid in (('stdout', -11), ('stderr', -12)):
        h = k.GetStdHandle(hid)
        if h and h != ctypes.c_void_p(-1).value:
            try: streams[name] = open(msvcrt.open_osfhandle(h, os.O_WRONLY), 'w', buffering=1, encoding='utf-8', errors='replace')
            except OSError: pass
    if len(streams) < 2 and k.AttachConsole(-1):
        for name in ('stdout', 'stderr'):
            streams.setdefault(name, open('CONOUT$', 'w', buffering=1, encoding='utf-8', errors='replace'))
    sys.stdout = streams.get('stdout') or open(os.devnull, 'w'); sys.stderr = streams.get('stderr') or sys.stdout

def parse(argv):
    ap = argparse.ArgumentParser(prog='SpikeGmodBuilder', description=APP + ' (no arguments: open the window)')
    ap.add_argument('disc', help='your US Ape Escape disc image, .bin or .cue')
    ap.add_argument('--out', default=None, help='output folder (default: %s)' % default_out())
    ap.add_argument('--install', action='store_true', help="also copy the addon into Garry's Mod (garrysmod/addons/spikegmod)")
    ap.add_argument('--gmod', help="the Garry's Mod folder, if it is not found in your Steam libraries")
    ap.add_argument('--studiomdl', help="use this studiomdl.exe instead of Garry's Mod's own (testing)")
    ap.add_argument('--tex-style', choices=vtf.STYLES, default='vanilla', help='texture filtering (vanilla = PS1 look)')
    ap.add_argument('--ui-sounds', dest='ui_sounds', action='store_true', default=True,
                    help="also build / install spikegmod_uisounds: Ape Escape's menu sounds over Garry's Mod's click "
                         'sounds everywhere (default)')
    ap.add_argument('--no-ui-sounds', dest='ui_sounds', action='store_false',
                    help='leave them out; with --install an installed copy is removed')
    ap.add_argument('--no-levels', dest='levels', action='store_false', default=True,
                    help='do not build the Ape Escape level map (ae_fossil_field)')
    return ap.parse_args(argv)

def cli(argv):
    if any(a.split('=')[0] == '--dev' for a in argv):   # not an option here at all; say so plainly
        print(NO_DEV); return 2
    a = parse(argv)
    try:
        base = run(a.disc, a.out or default_out(), a.studiomdl, a.install, a.tex_style, gmod=gmod_folder(a.gmod),
                   ui_sounds=a.ui_sounds, levels=a.levels)
    except BuildError as e:
        print('Problem: ' + e.message); return 2
    except Exception:
        print('Something unexpected went wrong. Nothing was copied into Garry\'s Mod. Details:')
        traceback.print_exc(file=sys.stdout); return 1
    print('Done: ' + base)
    if not a.install: print("Copy the spikegmod folder into garrysmod/addons and restart Garry's Mod.")
    else: print("Restart Garry's Mod to load it.")
    return 0

# ---------------------------------------------------------------- window

class _QueueWriter:
    def __init__(self, q): self.q = q
    def write(self, s):
        if s: self.q.put(('log', s))
    def flush(self): pass

def gui():
    import queue, tkinter as tk
    from tkinter import filedialog, messagebox, scrolledtext
    root = tk.Tk(); root.title(APP); root.minsize(640, 420)
    q = queue.Queue(); gmod = find_gmod()
    disc_v, out_v = tk.StringVar(), tk.StringVar(value=default_out())
    inst_v = tk.BooleanVar(value=False)
    ui_v = tk.BooleanVar(value=True)   # [helper/uisounds]
    lv_v = tk.BooleanVar(value=True)   # [helper/levels] build the level maps, default on
    frm = tk.Frame(root, padx=10, pady=10); frm.pack(fill='both', expand=True)
    tk.Label(frm, text='Builds the Spike addon from YOUR OWN US Ape Escape disc image (SCUS-94423). '
                       'No game files come with this program.', wraplength=600, justify='left').grid(row=0, column=0, columnspan=3, sticky='w')
    tk.Label(frm, text='Disc image (.bin/.cue):').grid(row=1, column=0, sticky='w', pady=(8, 0))
    tk.Entry(frm, textvariable=disc_v, width=60).grid(row=1, column=1, sticky='we', pady=(8, 0))
    def pick_disc():
        p = filedialog.askopenfilename(title='Your Ape Escape disc image', filetypes=[('Disc image', '*.bin *.cue *.img'), ('All files', '*.*')])
        if p: disc_v.set(os.path.normpath(p))
    tk.Button(frm, text='Browse...', command=pick_disc).grid(row=1, column=2, padx=(6, 0), pady=(8, 0))
    tk.Label(frm, text='Output folder:').grid(row=2, column=0, sticky='w')
    tk.Entry(frm, textvariable=out_v, width=60).grid(row=2, column=1, sticky='we')
    def pick_out():
        p = filedialog.askdirectory(title='Where to write the spikegmod folder')
        if p: out_v.set(os.path.normpath(p))
    tk.Button(frm, text='Browse...', command=pick_out).grid(row=2, column=2, padx=(6, 0))
    gmod_v = tk.StringVar(value=gmod or '')
    tk.Label(frm, text="Garry's Mod folder:").grid(row=3, column=0, sticky='w')
    tk.Entry(frm, textvariable=gmod_v, width=60).grid(row=3, column=1, sticky='we')
    def pick_gmod():
        p = filedialog.askdirectory(title="Your Garry's Mod folder (...\\steamapps\\common\\GarrysMod)")
        if p: gmod_v.set(os.path.normpath(p))
    tk.Button(frm, text='Browse...', command=pick_gmod).grid(row=3, column=2, padx=(6, 0))
    if not gmod:
        tk.Label(frm, text="Garry's Mod was not found in your Steam libraries. Pick its folder (it has bin and garrysmod "
                           "in it): the builder needs its model compiler.", fg='#a00', wraplength=600,
                 justify='left').grid(row=4, column=0, columnspan=3, sticky='w')
    cb = tk.Checkbutton(frm, text="Also copy it into Garry's Mod (garrysmod\\addons\\spikegmod) - you will be asked first",
                        variable=inst_v, wraplength=600, justify='left')
    cb.grid(row=5, column=0, columnspan=3, sticky='w', pady=(6, 0))
    tk.Checkbutton(frm, text=UI_CHECKBOX, variable=ui_v, wraplength=600, justify='left').grid(
        row=6, column=0, columnspan=3, sticky='w')   # [helper/uisounds]
    tk.Checkbutton(frm, text=LEVELS_CHECKBOX, variable=lv_v, wraplength=600, justify='left').grid(
        row=7, column=0, columnspan=3, sticky='w')   # [helper/levels]
    btns = tk.Frame(frm); btns.grid(row=8, column=0, columnspan=3, sticky='w', pady=6)
    build_b = tk.Button(btns, text='Build', width=12); build_b.pack(side='left')
    open_b = tk.Button(btns, text='Open output folder', state='disabled'); open_b.pack(side='left', padx=6)
    status = tk.Label(frm, text='Ready.', anchor='w'); status.grid(row=9, column=0, columnspan=3, sticky='we')
    logw = scrolledtext.ScrolledText(frm, height=16, state='disabled'); logw.grid(row=10, column=0, columnspan=3, sticky='nsew')
    frm.columnconfigure(1, weight=1); frm.rowconfigure(10, weight=1)
    result = {}

    def add_log(s):
        logw.configure(state='normal'); logw.insert('end', s); logw.see('end'); logw.configure(state='disabled')

    def ask_install(target):   # called from the worker; asks on the window thread and waits
        ev = threading.Event(); ans = {}
        q.put(('ask', (target, ev, ans))); ev.wait(); return ans.get('yes', False)

    def worker(disc, out, inst, gdir, ui, lv):
        import contextlib
        w = _QueueWriter(q)
        with contextlib.redirect_stdout(w):
            try:
                base = run(disc, out, None, inst, 'vanilla', log=print, confirm=ask_install, gmod=gmod_folder(gdir),
                           ui_sounds=ui, levels=lv)
                q.put(('done', base))
            except BuildError as e:
                q.put(('fail', e.message))
            except Exception:
                q.put(('log', traceback.format_exc())); q.put(('fail', 'Something unexpected went wrong (details in the log). '
                                                                     "Nothing was copied into Garry's Mod."))

    def poll():
        try:
            while True:
                kind, val = q.get_nowait()
                if kind == 'log': add_log(val)
                elif kind == 'ask':
                    target, ev, ans = val
                    ans['yes'] = messagebox.askyesno(APP, "Copy the finished addon into Garry's Mod?\n\n%s\n\n"
                                                     'An older Spike build there is replaced. Nothing else in Garry\'s Mod '
                                                     'is changed.' % target, parent=root)
                    ev.set()
                elif kind == 'done':
                    result['base'] = val; build_b.configure(state='normal'); open_b.configure(state='normal')
                    status.configure(text='Done: ' + val)
                    messagebox.showinfo(APP, 'Done!\n\nYour addon is in:\n%s\n\nIf it is not in Garry\'s Mod yet, copy the '
                                        "spikegmod folder into garrysmod/addons. Restart Garry's Mod to load it." % val, parent=root)
                elif kind == 'fail':
                    build_b.configure(state='normal'); status.configure(text='Stopped: see the message.')
                    add_log('\nProblem: %s\n' % val); messagebox.showerror(APP, val, parent=root)
        except queue.Empty:
            pass
        root.after(100, poll)

    def start():
        build_b.configure(state='disabled'); open_b.configure(state='disabled')
        logw.configure(state='normal'); logw.delete('1.0', 'end'); logw.configure(state='disabled')
        status.configure(text='Building... (about a minute)')
        threading.Thread(target=worker, args=(disc_v.get().strip(), out_v.get().strip(), inst_v.get(),
                                                   gmod_v.get().strip(), ui_v.get(), lv_v.get()), daemon=True).start()

    build_b.configure(command=start)
    open_b.configure(command=lambda: os.startfile(result['base']) if result.get('base') else None)
    root.after(100, poll); root.mainloop()
    return 0

def main(argv=None):
    argv = sys.argv[1:] if argv is None else list(argv)
    if not argv or argv == ['--gui']: return gui()
    _attach_console()
    return cli(argv)

if __name__ == '__main__': sys.exit(main())
