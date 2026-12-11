"""The addon must never offer an Ape Escape map for download (maps are built from the player's disc, never shipped
or sent): no resource.AddFile / AddSingleFile / AddWorkshop call naming a maps/ path anywhere in addon/."""
import os, re, unittest

ADDON = os.path.join(os.path.dirname(__file__), '..', '..', 'addon')
CALL = re.compile(r'resource\s*\.\s*(AddFile|AddSingleFile|AddWorkshop)\b')
MAPS = re.compile(r'maps\s*[/\\]|\.bsp\b', re.I)


def offending(text):
    """Lines of `text` that call a resource.Add* function with a maps/ path (or .bsp) on the same line."""
    out = []
    for n, line in enumerate(text.splitlines(), 1):
        code = line.split('--', 1)[0]
        if CALL.search(code) and MAPS.search(code):
            out.append(n)
    return out


class LevelsGuard(unittest.TestCase):
    def test_detector_catches_calls(self):
        self.assertEqual(offending('resource.AddFile("maps/ae_x.bsp")'), [1])
        self.assertEqual(offending('x\nresource.AddSingleFile( "maps\\\\ae_x.bsp" )'), [2])
        self.assertEqual(offending('resource.AddWorkshop("maps/x")'), [1])
        self.assertEqual(offending('resource.AddFile("sound/x.wav")'), [])
        self.assertEqual(offending('-- resource.AddFile("maps/x.bsp")'), [])

    def test_no_addon_file_offers_a_map(self):
        bad = []
        for root, _, files in os.walk(ADDON):
            for f in files:
                if not f.endswith('.lua'):
                    continue
                p = os.path.join(root, f)
                with open(p, encoding='utf-8', errors='replace') as fh:
                    for n in offending(fh.read()):
                        bad.append('%s:%d' % (os.path.relpath(p, ADDON), n))
        self.assertEqual(bad, [])


if __name__ == '__main__':
    unittest.main()
