"""GMod's LuaJIT parses Lua 5.1: a statement may not start with ';' (Lua 5.2's empty statement). The test runner's
LuaJIT accepts it, so this catches it (live bug 2026-12-10: spikegmod/gm/spots_sv.lua failed to compile in game and
broke Spike Race and Monkey Hunt at load)."""
import os, re, unittest

ADDON = os.path.join(os.path.dirname(__file__), '..', '..', 'addon', 'spikegmod')
LEADING_SEMI = re.compile(r'^\s*;')


class Lua51Syntax(unittest.TestCase):
    def test_no_statement_starts_with_a_semicolon(self):
        bad = []
        for root, _, files in os.walk(ADDON):
            for f in files:
                if not f.endswith('.lua'):
                    continue
                p = os.path.join(root, f)
                with open(p, encoding='utf-8', errors='replace') as fh:
                    for n, line in enumerate(fh, 1):
                        if LEADING_SEMI.match(line):
                            bad.append('%s:%d' % (os.path.relpath(p, ADDON), n))
        self.assertEqual(bad, [], 'Lua 5.2 empty statement; GMod (Lua 5.1) rejects it')


if __name__ == '__main__':
    unittest.main()
