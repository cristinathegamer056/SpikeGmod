"""Build SpikeGmodBuilder.exe with PyInstaller, then audit what is inside it (docs/BUILDER_EXE.md).

usage (with the build venv's python, see exe/requirements-exe.txt):
    <venv>\\Scripts\\python exe\\build_exe.py --dist <folder> [--work <folder>]
    <venv>\\Scripts\\python exe\\build_exe.py --audit-only <path to SpikeGmodBuilder.exe>
The audit fails (exit 1) if the bundle holds any game data, any Valve file (studiomdl and its DLLs), the DEV test
bridge, or Lua files that are not the tracked addon. It prints the bundle's file list summary.
"""
import argparse, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SPEC = os.path.join(ROOT, 'exe', 'SpikeGmodBuilder.spec')
GAME_EXT = ('.mdl', '.vtf', '.vvd', '.vtx', '.phy', '.smd', '.tga', '.wav', '.bin', '.cue', '.iso', '.img', '.vmt', '.ogg')
VALVE = {'studiomdl.exe', 'tier0.dll', 'vstdlib.dll', 'filesystem_stdio.dll', 'mdllib.dll', 'steam_api64.dll',
         'vphysics.dll', 'materialsystem.dll', 'studiorender.dll', 'datacache.dll', 'shaderapiempty.dll', 'gameinfo.txt'}
BANNED_PARTS = ('devtools', 'testbridge', 'spikegmod_dev', 'spikegmod_tb', 'sound_data.lua', 'music_data.lua', 'research/', 'tools/')

def bundle_names(exe):
    """Every file name in the exe's archive, plus 'pyz:<module>' for each bundled Python module."""
    from PyInstaller.archive.readers import CArchiveReader
    r = CArchiveReader(exe); names = sorted(r.toc)
    out = list(names)
    for n in names:
        if n.endswith('.pyz') or n == 'PYZ.pyz' or n.startswith('PYZ'):
            try: out += ['pyz:' + m for m in sorted(r.open_embedded_archive(n).toc)]
            except Exception: pass
    return out

def tracked_addon():
    fs = subprocess.run(['git', 'ls-files', 'addon/spikegmod'], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split()
    return {f for f in fs}

def audit(names, tracked):
    """Problems found in a bundle listing (empty list = clean)."""
    bad = []
    for n in names:
        if n.startswith('pyz:'):
            m = n[4:]
            if m.startswith(('builder.tests', 'builder.devbridge', 'devtools', 'tools', 'research')): bad.append(n)
            continue
        low = n.replace('\\', '/').lower(); base = low.rsplit('/', 1)[-1]
        if low.endswith(GAME_EXT): bad.append(n + '  (game data type)')
        elif base in VALVE: bad.append(n + '  (Valve file)')
        elif any(p in low for p in BANNED_PARTS): bad.append(n + '  (dev/research/tools file)')
        elif low.startswith('addon/') and n.replace('\\', '/') not in tracked: bad.append(n + '  (not a tracked addon file)')
    addon = {n.replace('\\', '/') for n in names if n.replace('\\', '/').startswith('addon/')}
    missing = sorted(tracked - addon)
    if missing: bad += ['missing tracked addon file: ' + m for m in missing]
    return bad

def summary(names):
    addon = [n for n in names if n.replace('\\', '/').startswith('addon/')]
    pyz = [n for n in names if n.startswith('pyz:')]
    builder = [n for n in pyz if n.startswith('pyz:builder')]
    rest = [n for n in names if n not in addon and n not in pyz]
    tops = sorted({n.replace('\\', '/').split('/')[0] for n in rest})
    return ['%d files in the archive, %d Python modules (%d from builder/: %s)' % (len(names) - len(pyz), len(pyz), len(builder),
            ', '.join(sorted(b[4:] for b in builder))),
            '%d addon Lua/json files (tracked addon/spikegmod)' % len(addon),
            'other top-level entries: ' + ', '.join(tops)]

def main(argv=None):
    ap = argparse.ArgumentParser(); ap.add_argument('--dist', default=os.path.join(ROOT, 'build', 'exe'))
    ap.add_argument('--work', default=None); ap.add_argument('--audit-only')
    a = ap.parse_args(argv)
    exe = a.audit_only
    if not exe:
        work = a.work or os.path.join(os.path.dirname(os.path.abspath(a.dist)), 'pyi-work')
        subprocess.run([sys.executable, '-m', 'PyInstaller', '--noconfirm', '--clean', '--distpath', a.dist,
                        '--workpath', work, SPEC], cwd=ROOT, check=True)
        exe = os.path.join(a.dist, 'SpikeGmodBuilder.exe')
    names = bundle_names(exe)
    for line in summary(names): print(line)
    bad = audit(names, tracked_addon())
    print('exe: %s (%.1f MB)' % (exe, os.path.getsize(exe) / 1e6))
    if bad:
        print('AUDIT FAILED:'); [print('  ' + b) for b in bad]; return 1
    print('AUDIT OK: no game data, no Valve files, no test bridge, only the tracked addon Lua.')
    return 0

if __name__ == '__main__': sys.exit(main())
