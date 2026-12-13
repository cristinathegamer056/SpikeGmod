# One-click builder: how we build SpikeGmodBuilder.exe

The exe is the Python builder (`builder/`) packaged with PyInstaller. No rewrite: the entry point is
`builder/oneclick.py` (window with no arguments, CLI with arguments), which calls `builder.build.build(..., dev=False)`.
Players never need Python. The exe is never committed and never published without the user's word.

## Files
- `builder/oneclick.py`: the program (disc check with plain messages, Garry's Mod detection, studiomdl choice,
  "reads / writes" log, optional confirmed copy into `garrysmod/addons/spikegmod`, tkinter window, CLI).
- `exe/SpikeGmodBuilder.spec`: PyInstaller spec. One file, window program (`console=False`), no UPX.
  Bundled data = `git ls-files addon/spikegmod` only (tracked Lua + addon.json).
- `exe/build_exe.py`: runs PyInstaller, then audits the bundle (fails if it holds game data, Valve files, the test
  bridge, or untracked addon files) and prints a summary.
- `exe/requirements-exe.txt`: pinned build-only dependencies.
- Tests: `builder/tests/test_oneclick.py` (CLI args, no --dev, disc errors incl. a fake EU image, fake-GMod detection,
  install into a fake GMod, bundle audit; `SPIKE_EXE=<exe>` also runs the exe itself).

## Build it
From the repo (or a worktree), in Git Bash. The venv lives outside the repo (here: the job's scratch folder):

    python -m venv <scratch>/venv
    <scratch>/venv/Scripts/python -m pip install -r exe/requirements-exe.txt
    <scratch>/venv/Scripts/python exe/build_exe.py --dist <scratch>/dist --work <scratch>/pyi-work

Default `--dist` is `build/exe` (git-ignored). The audit runs after every build; `--audit-only <exe>` audits an
existing exe. First build: Python 3.15.2, PyInstaller 6.22.3, numpy 2.5.5, 26.1 MB, about 15 s.

## Test it (developer rules)
- Never run the Garry's Mod install's studiomdl during development. Test the exe with the tools copy:
  `SpikeGmodBuilder.exe "<disc>" --out <scratch> --studiomdl tools/studiomdl/studiomdl.exe`
- Output only to scratch. Never `--install` into the real Garry's Mod; the install copy is tested on a fake GMod folder.
- Suites: `SPIKE_DISC=... SPIKE_EXE=<exe> <venv python> -m unittest discover -s builder/tests -t .` (the venv python
  has PyInstaller, so the bundle audit test runs too; system python skips it).

## What the exe does on a player's PC
1. Checks the disc image: exists, is `.bin/.cue/.img`, has 2352-byte sectors, passes `builder.disc.check_disc`
   (SHA-1 of 11 DAT entries). On failure it reads SYSTEM.CNF to say which: not a PlayStation/Ape Escape image, another
   version (shows its ID, e.g. SCES-01564), or the US disc but damaged/modified.
2. Finds Garry's Mod from the Steam registry key + `libraryfolders.vdf` (read only) and picks
   `bin\win64\studiomdl.exe` (fallback `bin\studiomdl.exe`, 32-bit: UNTESTED).
   Not found: the window shows a red note and a "Garry's Mod folder" box to browse to it (CLI: `--gmod <folder>`);
   the GarrysMod folder, its `garrysmod` or its `garrysmod\addons` folder are all accepted.
3. Refuses an output folder inside Garry's Mod, and an existing `<out>\spikegmod` that is not a Spike build.
4. Logs what it reads and writes, then builds: studiomdl runs with `-game <%TEMP%\spikegmod_build_*\work_*>` and
   its own folder as working dir; measured with the tools copy: nothing new appears in the studiomdl folder.
5. If the player ticked the box (or passed `--install`) and says yes, copies `<out>\spikegmod` to
   `garrysmod\addons\spikegmod` (replacing an older Spike build only; a foreign folder of that name is left alone).
6. [helper/uisounds] The box "Also install the Ape Escape menu sounds ..." (default on; CLI `--ui-sounds` /
   `--no-ui-sounds`) builds `<out>\spikegmod_uisounds` (builder/uisounds.py, docs/ui_sounds.md) and, with the copy box
   and the yes, copies it to `garrysmod\addons\spikegmod_uisounds`. Unticked (with the copy box and the yes): an
   installed `spikegmod_uisounds` of ours is removed; a foreign folder of that name is left alone. Without the copy
   box Garry's Mod is not touched at all.
7. [helper/levels] The box "Build the Ape Escape levels as maps ..." (default on; CLI `--no-levels`) builds
   `maps\ae_fossil_field.bsp` (Time Station: `--dev` builds only, user 2026-12-11) into `<out>\spikegmod` with the install's own
   `bin\vbsp.exe` / `vvis.exe` / `vrad.exe`, run read only with `-game <%TEMP%\spikegmod_levels_*\...>`
   (builder/levels/export.py; for players: README.md "Levels"). Missing tools: the maps are skipped with a warning and the
   rest is built. No hidden import is needed: `builder.build` imports `builder.levels.export` at the top. Tested in the
   frozen exe 2026-12-11 (v1.1.0 exe, real disc, read-only map tools): ae_fossil_field built, exit 0.

`--dev` is not an option: the CLI refuses it with a plain message, `build()` is always called with `dev=False`,
`devtools/` is not in the bundle, and neither is the `builder.devbridge` module (imported by `build()` only when
`dev` is on; excluded in the spec; the audit checks all three).

## Not checked yet
- The player path: running the INSTALL's studiomdl (needs the user's OK, with Garry's Mod closed or idle).
- Console output when typed in an interactive cmd/PowerShell (tested only with redirected output); GUESS that
  `start /wait` shows it.
- SmartScreen / antivirus: the exe is unsigned; PyInstaller one-file exes are sometimes flagged. UPX is off to lower that.
  Signing would need a certificate (user's call).
