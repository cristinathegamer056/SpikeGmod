"""Run the pure-Lua tests with LuaJIT. Exits non-zero on failure.

LuaJIT is found at <SPIKE_TOOLS>/luajit/luajit.exe (SPIKE_TOOLS defaults to tools).
"""
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def luajit_path():
    tools = os.environ.get("SPIKE_TOOLS", "tools")
    return Path(tools) / "luajit" / "luajit.exe"


def run():
    """Return (returncode, output). returncode None if luajit is missing."""
    exe = luajit_path()
    if not exe.exists():
        return None, "luajit not found at %s" % exe
    libdir = (ROOT / "addon" / "spikegmod" / "lua").as_posix()
    env = dict(os.environ)
    env["LUA_PATH"] = libdir + "/?.lua;" + libdir + "/?/init.lua"
    r = subprocess.run([str(exe), "tests/lua/run.lua", "tests/lua"], cwd=str(ROOT),
                       env=env, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def main():
    code, out = run()
    print(out)
    if code is None:
        return 2
    return code


if __name__ == "__main__":
    sys.exit(main())
