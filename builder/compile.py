"""Run a studiomdl on a QC, into a work folder.

Development and the tests pass the LOCAL copy (tools/studiomdl, a developer copy that is never shipped). The player build (builder.build without
--studiomdl) passes the studiomdl.exe of the player's own Garry's Mod install, found automatically.
"""
import os, struct, subprocess

class CompileError(Exception):
    def __init__(self, log_tail): super().__init__(log_tail); self.log_tail = log_tail

GAMEINFO = '"GameInfo" { game "spikegmod-build" FileSystem { SteamAppId 4000 SearchPaths { Game |gameinfo_path|. } } }\n'

def compile_qc(qc_path, studiomdl, work, timeout=300):
    """Compile qc_path; returns the folder holding the .mdl/.vvd/.dx90.vtx. Raises CompileError(log_tail)."""
    os.makedirs(work, exist_ok=True)
    with open(os.path.join(work, 'gameinfo.txt'), 'w') as f: f.write(GAMEINFO)
    qc_path = os.path.abspath(qc_path)
    try:
        p = subprocess.run([os.path.abspath(studiomdl), '-game', os.path.abspath(work), '-nop4', '-nox360', qc_path],
                           cwd=os.path.dirname(os.path.abspath(studiomdl)), capture_output=True, text=True, errors='replace',
                           timeout=timeout)
    except subprocess.TimeoutExpired:
        raise CompileError('studiomdl timed out after %s s' % timeout)
    log = (p.stdout or '') + (p.stderr or '')
    tail = '\n'.join(log.splitlines()[-30:])
    if p.returncode != 0: raise CompileError(tail)
    name = None
    with open(qc_path, errors='replace') as f:
        for l in f:
            if l.startswith('$modelname'): name = l.split('"')[1]; break
    if not name: raise CompileError('no $modelname in QC\n' + tail)
    d = os.path.dirname(os.path.join(work, 'models', name))
    if not os.path.exists(os.path.join(work, 'models', name)): raise CompileError('no .mdl produced\n' + tail)
    return d

def mdl_sequence_count(mdl_path):
    # numlocalseq: studiohdr_t v48 offset 188 (the brief said 200; measured 158 at 188 for spike, 0 at 200)
    with open(mdl_path, 'rb') as f: h = f.read(192)
    if h[:4] != b'IDST': raise ValueError('not an IDST mdl')
    return struct.unpack_from('<i', h, 188)[0]
