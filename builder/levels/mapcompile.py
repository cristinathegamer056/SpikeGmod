"""Compile a level's VMF into a .bsp with the map tools of the player's own Garry's Mod install (Task 4 of the
levels plan; the dev level notes (private; players: README.md "Levels") "Map shell").

The GMod install is only READ: the tools run from its bin folder, but -game points at a gameinfo.txt written into
the temp work folder (work/gamecfg). The staged content (game_dir: the level's models/ and materials/, so vbsp finds
the chunk models for prop_static) is mounted by work/gamecfg/cfg/mount.cfg: MEASURED 2026-12-11, GMod's tools ignore
extra gameinfo SearchPaths (absolute, quoted, backslash or |gameinfo_path|-relative: "Error loading studio model",
0 static props) but read <-game>/cfg/mount.cfg (15 models / 62 props found). Every output (.bsp, .prt, .lin, .log) goes
next to the VMF copy in the work folder. Same VMF + same content -> the same .bsp bytes (the dev level notes (private; players: README.md "Levels")
"Reproducible compile").
"""
import os, re, shutil, struct, subprocess

TOOLS = ('vbsp', 'vvis', 'vrad')
BIN_DIRS = ('bin', os.path.join('bin', 'win64'))   # CHOICE (MEASURED order, the dev level notes (private; players: README.md "Levels")): 32-bit tools first

# Flags (the dev level notes (private; players: README.md "Levels") "Reproducible compile"). -novconfig: never open the Hammer config dialog. -threads 1: one
# thread, the same order of work every run.
VBSP_FLAGS = ['-novconfig']
VVIS_FLAGS = ['-novconfig', '-threads', '1']
VRAD_FLAGS = ['-novconfig', '-threads', '1']

# Our own copy of the sky tool material, so vbsp knows the shell's faces are sky without reading GMod's packs.
# PUBLIC INFO: the %compile* flags of Valve's tools/toolsskybox.vmt.
SKYBOX_VMT = '"UnlitGeneric"\n{\n\t"$basetexture" "tools/toolsskybox"\n\t"%compilesky" 1\n\t"%compilenonsolid" 0\n}\n'
NODRAW_VMT = '"LightmappedGeneric"\n{\n\t"$basetexture" "tools/toolsnodraw"\n\t"%compilenodraw" 1\n}\n'   # PUBLIC INFO
# s10 (helper/fossil-borders): the clip tool material (vmf.CLIP_MATERIAL, the edge walls). PUBLIC INFO: vbsp's
# %compileclip = CONTENTS_PLAYERCLIP | CONTENTS_MONSTERCLIP, a non-visible content (no faces are emitted).
CLIP_VMT = '"LightmappedGeneric"\n{\n\t"$basetexture" "tools/toolsclip"\n\t"%compileclip" 1\n}\n'
GAMEINFO = ('"GameInfo"\n{\n\tgame "spikegmod-levels"\n\tFileSystem\n\t{\n\t\tSteamAppId 4000\n\t\tSearchPaths\n\t\t{\n'
            '\t\t\tGame |gameinfo_path|.\n\t\t}\n\t}\n}\n')
MOUNT_CFG = '"mountcfg"\n{\n\t"spikegmod_level"\t"%s"\n}\n'     # GMod's mount list format (garrysmod/cfg/mount.cfg)


class MapCompileError(Exception):
    def __init__(self, tool, log_tail):
        super().__init__('%s failed:\n%s' % (tool, log_tail)); self.tool = tool; self.log_tail = log_tail


def find_map_tools(gmod_dir):
    """{'vbsp', 'vvis', 'vrad': exe path, 'bin': folder} from the first bin folder holding all three, else None."""
    for b in BIN_DIRS:
        d = os.path.join(gmod_dir, b)
        paths = {t: os.path.join(d, t + '.exe') for t in TOOLS}
        if all(os.path.isfile(p) for p in paths.values()):
            paths['bin'] = d
            return paths
    return None


def stage_content(out_dir, compiled, game_dir):
    """Copy what vbsp / vrad read into game_dir: the compiled models (compile_chunks' {model: folder}) under
    models/ae/<map>/ and export_chunks' materials (out_dir/materials). Returns game_dir."""
    for model, folder in sorted(compiled.items()):
        dst = os.path.join(game_dir, 'models', os.path.dirname(model)); os.makedirs(dst, exist_ok=True)
        base = os.path.basename(model)[:-4]
        for f in sorted(os.listdir(folder)):
            if f.split('.')[0] == base: shutil.copyfile(os.path.join(folder, f), os.path.join(dst, f))
    src = os.path.join(out_dir, 'materials')
    if os.path.isdir(src): shutil.copytree(src, os.path.join(game_dir, 'materials'), dirs_exist_ok=True)
    return game_dir


def _run(tool, args, cwd, timeout):
    try:
        p = subprocess.run(args, cwd=cwd, capture_output=True, text=True, errors='replace', timeout=timeout)
    except subprocess.TimeoutExpired:
        raise MapCompileError(tool, 'timed out after %s s' % timeout)
    log = (p.stdout or '') + (p.stderr or '')
    return p.returncode, log


def compile_map(vmf, tools, work, game_dir, timeout=1800):
    """vbsp + vvis + vrad on a copy of `vmf` in `work` -> path of the .bsp (work/<name>.bsp). Raises
    MapCompileError (tool, log tail) when a tool fails, the map leaks or no .bsp is written."""
    work = os.path.abspath(work); os.makedirs(work, exist_ok=True)
    name = os.path.splitext(os.path.basename(vmf))[0]
    for ext in ('.vmf', '.bsp', '.prt', '.lin', '.log'):
        p = os.path.join(work, name + ext)
        if os.path.exists(p): os.remove(p)
    shutil.copyfile(vmf, os.path.join(work, name + '.vmf'))
    cfg = os.path.join(work, 'gamecfg')
    os.makedirs(os.path.join(cfg, 'materials', 'tools'), exist_ok=True)
    with open(os.path.join(cfg, 'gameinfo.txt'), 'w', newline='\n') as f: f.write(GAMEINFO)
    os.makedirs(os.path.join(cfg, 'cfg'), exist_ok=True)
    with open(os.path.join(cfg, 'cfg', 'mount.cfg'), 'w', newline='\n') as f:
        f.write(MOUNT_CFG % os.path.abspath(game_dir).replace('\\', '/'))
    with open(os.path.join(cfg, 'materials', 'tools', 'toolsskybox.vmt'), 'w', newline='\n') as f: f.write(SKYBOX_VMT)
    with open(os.path.join(cfg, 'materials', 'tools', 'toolsnodraw.vmt'), 'w', newline='\n') as f: f.write(NODRAW_VMT)
    with open(os.path.join(cfg, 'materials', 'tools', 'toolsclip.vmt'), 'w', newline='\n') as f: f.write(CLIP_VMT)
    target = os.path.join(work, name)
    for tool, flags in (('vbsp', VBSP_FLAGS), ('vvis', VVIS_FLAGS), ('vrad', VRAD_FLAGS)):
        rc, log = _run(tool, [tools[tool]] + flags + ['-game', cfg, target], tools['bin'], timeout)
        tail = '\n'.join(log.splitlines()[-30:])
        if rc != 0: raise MapCompileError(tool, tail)
        if tool == 'vbsp' and ('LEAKED' in log or os.path.exists(target + '.lin')):
            raise MapCompileError(tool, 'the map leaks (sky shell not sealed)\n' + tail)
        missing = sorted(set(re.findall(r'Error loading studio model[^"]*"([^"]+)"', log)))
        if missing: raise MapCompileError(tool, 'models not found: ' + ', '.join(missing))
    bsp = target + '.bsp'
    if not os.path.isfile(bsp): raise MapCompileError('vrad', 'no .bsp written')
    zero_static_prop_padding(bsp)
    return bsp


SPRP_RECORD = 72          # MEASURED: GMod's vbsp writes static prop lump v10 records of 72 bytes (6710-byte lump =
                          # 4 + 15 x 128 dict + leaf list + 4 + 62 x 72), the Source 2013 StaticPropLump_t (PUBLIC INFO,
                          # public/gamebspfile.h): origin, angles, 3 x u16, u8 m_Solid at +30, int m_Skin at +32, ...,
                          # u32 m_Flags at +64 (MEASURED 0x110 with disableshadows), 2 x u16 lightmap size at +68
SPRP_PAD = 31             # the alignment byte between m_Solid (+30) and m_Skin (+32): never written by vbsp, so it
                          # holds stack junk that changes from run to run (MEASURED 2026-12-11: 1, 0x33, 0x7F, 0xBF,
                          # 0xC1 or 0 for the same VMF, with and without -threads 1); the engine never reads it


def _sprp(b):
    """(offset of the first record, record count, version) of the static prop game lump, or None."""
    off = struct.unpack_from('<i', b, 8 + 16 * 35)[0]
    for i in range(struct.unpack_from('<i', b, off)[0]):
        gid, _, ver, goff, glen = struct.unpack_from('<iHHii', b, off + 4 + 16 * i)
        if gid != 0x73707270: continue                       # 'sprp'
        nd = struct.unpack_from('<i', b, goff)[0]
        d = goff + 4 + 128 * nd; d += 4 + 2 * struct.unpack_from('<i', b, d)[0]
        n = struct.unpack_from('<i', b, d)[0]
        if n and (goff + glen - d - 4) != n * SPRP_RECORD:
            raise MapCompileError('vbsp', 'static prop lump v%d: %d bytes for %d props, not %d each'
                                  % (ver, goff + glen - d - 4, n, SPRP_RECORD))
        return d + 4, n, ver
    return None


def zero_static_prop_padding(bsp):
    """Set the padding byte SPRP_PAD of every static prop record to 0 (the only bytes that differ between two
    compiles of the same VMF; the dev level notes (private; players: README.md "Levels") "Reproducible compile"). Returns the number of records."""
    with open(bsp, 'rb') as f: b = bytearray(f.read())
    sp = _sprp(b)
    if sp is None: return 0
    d, n, ver = sp
    if ver != 10: raise MapCompileError('vbsp', 'static prop lump v%d (expected 10)' % ver)
    for i in range(n): b[d + i * SPRP_RECORD + SPRP_PAD] = 0
    with open(bsp, 'wb') as f: f.write(b)
    return n


def static_props(bsp):
    """(model names, prop count) of a .bsp's static prop game lump ('sprp'; BSP v20 lump 35, PUBLIC INFO: Valve
    BSP format: dictionary of 128-byte names, leaf list, then the props)."""
    with open(bsp, 'rb') as f: b = f.read()
    off = struct.unpack_from('<i', b, 8 + 16 * 35)[0]
    for i in range(struct.unpack_from('<i', b, off)[0]):
        gid, _, _, goff, _ = struct.unpack_from('<iHHii', b, off + 4 + 16 * i)
        if gid != 0x73707270: continue                       # 'sprp'
        nd = struct.unpack_from('<i', b, goff)[0]
        names = [b[goff + 4 + 128 * k:goff + 4 + 128 * (k + 1)].split(b'\0')[0].decode() for k in range(nd)]
        d = goff + 4 + 128 * nd; d += 4 + 2 * struct.unpack_from('<i', b, d)[0]
        return names, struct.unpack_from('<i', b, d)[0]
    return [], 0
