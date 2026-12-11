"""DEV ONLY: add or remove the in-game test bridge (devtools/testbridge) in a built addon folder.

Player builds never contain it: `python -m builder.build` copies only addon/spikegmod; the bridge is added only with
`--dev`, or afterwards with:  python -m builder.devbridge <built addon dir> [--remove]
"""
import argparse, os, shutil, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'devtools', 'testbridge')
WARNING = 'DEV BUILD: the test bridge is included. Do not share or publish this build.'

def files():
    """Bridge files, as paths relative to the addon root (forward slashes)."""
    out = []
    for d, _, fs in os.walk(SRC):
        for f in fs:
            out.append(os.path.relpath(os.path.join(d, f), SRC).replace(os.sep, '/'))
    return sorted(out)

def install(base):
    if not os.path.isdir(SRC):   # the public source tree has no devtools/ (tools/make_public_tree.py)
        raise SystemExit('the DEV test bridge is not in this copy of the project (no devtools/testbridge); build without --dev')
    if not os.path.isfile(os.path.join(base, 'addon.json')):
        raise SystemExit('not an addon folder (no addon.json): %s' % base)
    shutil.copytree(SRC, base, dirs_exist_ok=True)
    return files()

def remove(base):
    """Remove the bridge files and the inbox (commands, enable.txt) from a built addon."""
    gone = []
    for rel in files():
        p = os.path.join(base, rel)
        if os.path.exists(p): os.remove(p); gone.append(rel)
    for d in ('spikegmod_tb', os.path.join('lua', 'spikegmod_dev')):
        p = os.path.join(base, d)
        if os.path.isdir(p): shutil.rmtree(p)
    return gone

def present(base):
    return os.path.exists(os.path.join(base, 'lua', 'autorun', 'spikegmod_testbridge.lua'))

def main(argv=None):
    ap = argparse.ArgumentParser(); ap.add_argument('base'); ap.add_argument('--remove', action='store_true')
    a = ap.parse_args(argv)
    if a.remove:
        print('removed %d bridge files from %s' % (len(remove(a.base)), a.base))
    else:
        install(a.base); print(WARNING); print('bridge installed in ' + a.base)
    return 0

if __name__ == '__main__': sys.exit(main())
