"""Ape Escape (SCUS-94423) disc image access and US-disc check."""
import struct, os, re, hashlib

class WrongDisc(Exception):
    def __init__(self, message):
        super().__init__(message); self.message = message

MSG = "This is not the US Ape Escape disc (SCUS-94423). Other versions are not supported yet."

# DAT entry -> SHA-1, measured 2026-12-09 from the user's US disc (KKIIDDZZ.DAT entries).
EXPECTED = {
    5: '8f2c2c8331f38a39cd8fc7fba8428f99f7a92459',
    8: '4439662a45a81ff8d3040182cf8f3364ecae5df6',
    9: 'bb57a9ed0d128c9069a5fd8e59b395fc832010cb',
    19: '8c24920c3df047b8c0959b2b3e4309dbbe3647a5',
    90: '721c68503151b8ca1c0a1574bdad7b1c7dd8eec6',
    91: 'bd99f4159631ab645427cfba10a3252486016e44',
    155: '9e51a4ac2bd9b47120c13ed373fb07572ba5a906',
    156: '390b0455f861bd9476ca972df577a1bf37628614',
    267: '5b5dedb04daa44caa07ed73996287d484e66781a',
    268: '72e62caa8f23acd11ee4bae61579fce2edecab05',
    269: 'b49665136b3d273867741f67147378b883952d57',
}

class Disc:
    def __init__(self, path):
        self.f = open(path, 'rb')
    def close(self): self.f.close()
    def __enter__(self): return self
    def __exit__(self, *a): self.close()
    def read(self, lba, n):
        out = bytearray()
        for i in range((n + 2047) // 2048):
            self.f.seek((lba + i) * 2352 + 24); out += self.f.read(2048)
        return bytes(out[:n])
    def find(self, name):
        pvd = self.read(16, 2048)
        def walk(lba, size, path):
            data = self.read(lba, size); i = 0
            while i < len(data):
                l = data[i]
                if l == 0: i = (i // 2048 + 1) * 2048; continue
                elba, esz = struct.unpack_from('<I', data, i + 2)[0], struct.unpack_from('<I', data, i + 10)[0]
                flags = data[i + 25]; nm = data[i + 33:i + 33 + data[i + 32]].decode('ascii', 'replace')
                if nm not in ('\0', '\1'):
                    p = path + nm
                    if flags & 2:
                        r = walk(elba, esz, p + '/')
                        if r: return r
                    elif p.split(';')[0] == name: return elba, esz
                i += l
        return walk(struct.unpack_from('<I', pvd, 158)[0], struct.unpack_from('<I', pvd, 166)[0], '/')
    def dat_entries(self):
        hl, _ = self.find('/KKIIDDZZ.HED'); dl, _ = self.find('/KKIIDDZZ.DAT')
        hed = self.read(hl, 2048); ents = []
        for i in range(512):
            s, z = struct.unpack_from('<HH', hed, i * 4)
            if i and s == 0 and z == 0: break
            ents.append((dl + s, z * 128))
        return ents
    def entry(self, i):
        lba, n = self.dat_entries()[i]; return self.read(lba, n)

def open_disc(path):
    """Open a .bin (raw 2352-byte sectors) or a .cue (resolves the FILE line's .bin next to it)."""
    if path.lower().endswith('.cue'):
        if not os.path.isfile(path): raise WrongDisc(f"Disc image not found: {path}")
        txt = open(path, encoding='utf8', errors='replace').read()
        m = re.search(r'^\s*FILE\s+(?:"([^"]+)"|(\S+))', txt, re.M | re.I)
        if not m: raise WrongDisc("Could not find a FILE line in the .cue file.")
        path = os.path.join(os.path.dirname(os.path.abspath(path)), m.group(1) or m.group(2))
    if not os.path.isfile(path): raise WrongDisc(f"Disc image not found: {path}")
    return Disc(path)

def check_disc(disc):
    """Raise WrongDisc unless this is the US disc."""
    try:
        ents = disc.dat_entries()
        for i, want in EXPECTED.items():
            if i >= len(ents) or hashlib.sha1(disc.entry(i)).hexdigest() != want:
                raise WrongDisc(MSG)
    except WrongDisc:
        raise
    except Exception as e:  # ISO walk failed (no KKIIDDZZ.HED etc.) or truncated image
        raise WrongDisc(MSG) from e
