"""Copy studiomdl.exe and the DLLs it needs out of a Garry's Mod install into a private tools folder.

The install is only ever READ. We never run anything inside it; only the copy is executed.
usage: python -m builder.copy_studiomdl "<GarrysMod dir>" <dest>
"""
import os, re, shutil, sys

# Files copied from <gmod>/bin/win64 (final list, confirmed by a first successful compile; see FILES below).
FILES = ['studiomdl.exe', 'tier0.dll', 'vstdlib.dll', 'filesystem_stdio.dll', 'mdllib.dll', 'steam_api64.dll',
         'vphysics.dll', 'materialsystem.dll', 'studiorender.dll', 'datacache.dll',
         'shaderapiempty.dll']  # last one: first run said "Missing shader API"

# studiomdl inside a Garry's Mod install, in the order tried. bin/win64 is the one our tools copy came from (tested);
# bin/studiomdl.exe (32-bit, next to the 32-bit DLLs) is a fallback for installs without win64: UNTESTED.
STUDIOMDL_IN_GMOD = [('bin', 'win64', 'studiomdl.exe'), ('bin', 'studiomdl.exe')]

def gmod_studiomdl(gmod_dir):
    """Path of the studiomdl.exe inside a Garry's Mod folder, or None. Only looks; never runs or writes."""
    for parts in STUDIOMDL_IN_GMOD:
        p = os.path.join(gmod_dir, *parts)
        if os.path.isfile(p): return p
    return None

def steam_path():
    """Steam folder from the registry (HKCU Software\\Valve\\Steam SteamPath, read-only), or None."""
    try:
        import winreg
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r'Software\Valve\Steam') as k:
            return winreg.QueryValueEx(k, 'SteamPath')[0]
    except (ImportError, OSError):
        return None

def find_gmod(steam=None):
    """Garry's Mod folder via the Steam folder (default: registry) + libraryfolders.vdf (read-only), or None."""
    steam = steam or steam_path()
    if not steam: return None
    libs = [steam]
    try:
        with open(os.path.join(steam, 'steamapps', 'libraryfolders.vdf'), encoding='utf-8', errors='replace') as f:
            libs += [m.replace('\\\\', '\\') for m in re.findall(r'"path"\s+"([^"]+)"', f.read())]
    except OSError:
        pass
    for lib in libs:
        p = os.path.join(lib, 'steamapps', 'common', 'GarrysMod')
        if gmod_studiomdl(p): return os.path.normpath(p)
    return None

def copy_studiomdl(gmod_dir, dest):
    src = os.path.join(gmod_dir, 'bin', 'win64')
    os.makedirs(dest, exist_ok=True)
    done = []
    for n in FILES:
        shutil.copyfile(os.path.join(src, n), os.path.join(dest, n)); done.append(n)
    return done

if __name__ == '__main__':
    if len(sys.argv) != 3: sys.exit(__doc__)
    for n in copy_studiomdl(sys.argv[1], sys.argv[2]): print(n)
