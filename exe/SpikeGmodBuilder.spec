# PyInstaller spec for SpikeGmodBuilder.exe. Build with exe/build_exe.py (docs/BUILDER_EXE.md), not by hand.
# Bundles: the builder code (builder/*), numpy, soundfile + its libsndfile DLL (_soundfile_data), tkinter, and the TRACKED Lua addon files (git ls-files addon/spikegmod).
# Never bundled: devtools/ (DEV test bridge), tools/ (studiomdl copy, LuaJIT), research/, any disc or built game data.
import os, subprocess
from PyInstaller.utils.hooks import collect_dynamic_libs
ROOT = os.path.dirname(SPECPATH) if os.path.basename(SPECPATH) == 'exe' else SPECPATH
files = subprocess.run(['git', 'ls-files', '-z', 'addon/spikegmod'], cwd=ROOT, capture_output=True, text=True,
                       check=True).stdout.split('\0')
datas = [(os.path.join(ROOT, f), os.path.dirname(f)) for f in files if f]
assert datas and not any('devtools' in f or 'testbridge' in f for f, _ in datas)

# soundfile finds libsndfile next to the _soundfile_data package: bundle that DLL where the frozen import looks for it
sndlib = collect_dynamic_libs('_soundfile_data', destdir='_soundfile_data')
assert sndlib, 'soundfile is not installed in the build venv (exe/requirements-exe.txt)'
import _soundfile_data   # libsndfile is LGPL-2.1: ship its licence text next to the DLL
datas.append((os.path.join(os.path.dirname(_soundfile_data.__file__), 'COPYING'), '_soundfile_data'))

a = Analysis([os.path.join(ROOT, 'builder', 'oneclick.py')], pathex=[ROOT], datas=datas, binaries=sndlib,
             hiddenimports=['soundfile', '_soundfile_data', '_cffi_backend'],
             excludes=['builder.tests', 'builder.devbridge', 'unittest.mock', 'pydoc', 'IPython', 'matplotlib', 'scipy', 'PIL'],
             noarchive=False)
pyz = PYZ(a.pure)
exe = EXE(pyz, a.scripts, a.binaries, a.datas, [], name='SpikeGmodBuilder', console=False, upx=False, debug=False,
          strip=False, runtime_tmpdir=None)
