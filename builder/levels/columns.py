"""Vanilla collision columns -> convex solids (s8, helper/stadium-map; the dev level notes (private; players: README.md "Levels") "Collision columns",
docs/stadium.md "Collision").

The level's world-hit area (block +0x10) holds a W x H grid of 512-PSX cells; each cell chains 20-byte column records
(+0 s16 cell x, +2 s16 layer, +4 s16 cell z, +6 s16 half x, +8 s16 top, +0xA s16 half z, +0xC u16 surface,
+0x10 s16 next, +0x12 u8 shape). The floor query 0x8004D8C0 calls one handler per record (table 0x800AF180, by
shape) with the point relative to the cell centre; a handler returns the floor height above the record's layer base
(layer * 512), or "no floor" outside the record's footprint. A record is a solid prism from its layer base up to
that surface.

The handlers were RUN, not guessed: research/tools/hitgrid/mipsrun.py interprets the EXE (RAM capture
research/captures/fossil_field_ram1.bin) and research/tools/hitgrid/stadshape.py samples each handler on every
Stadium Attack record. Shapes decoded (EXE, by running them; height h above the layer base, x / z relative to the
cell centre, -256..256 inside the record's half sizes, C division for / 2):
    0          flat: h = record top (any footprint +- half x / z)
    7 / 8 / 9 / 10      45 deg ramps: h = 256 + z / 256 - x / 256 - z / 256 + x       (0x8004EA1C; top ignored)
    11 .. 18   half ramps (0x8004ED30, base = shape << 8 - k): 11: 128 + z/2, 12: 384 + z/2, 13: 128 - x/2,
               14: 384 - x/2, 15: 128 - z/2, 16: 384 - z/2, 17: 128 + x/2, 18: 384 + x/2          (top ignored)
    38 .. 41   flat half cells cut on a diagonal (0x8004F330): h = record top where 38: x + z >= 0, 39: x >= z,
               40: x + z <= 0, 41: x <= z
    46 .. 53, 55 .. 58  NO floor for a normal probe: their handlers (0x8004E63C, 0x8004E8F8) answer only while G+0x296
               == 1, which Spike's ledge test sets for its own query (EXE 0x80064040; the floor query clears it,
               0x8004DDD8). They are the 0x4006 "no ledge grab" edge strips (docs/stadium.md "Surfaces"): not solid.
Every other shape raises (not decoded; Stadium Attack uses none).
MEASURED against the emulated EXE: research/tools/hitgrid/stadcheck.py compares floor() below with the game's own
floor query 0x8004D8C0 on all of Stadium Attack (docs/stadium.md "Collision").
"""
import struct

CELL = 512                       # EXE 0x8004D8C0: sra 9
LEDGE_ONLY = frozenset(list(range(46, 54)) + [55, 56, 57, 58])
RAMP = {7: (256, 0, 1), 8: (256, -1, 0), 9: (256, 0, -1), 10: (256, 1, 0)}            # (base, dx, dz): h = base + dx x + dz z
HALF = {11: (128, 0, 1), 12: (384, 0, 1), 13: (128, -1, 0), 14: (384, -1, 0),         # h = base + (dx x + dz z) / 2
        15: (128, 0, -1), 16: (384, 0, -1), 17: (128, 1, 0), 18: (384, 1, 0)}
DIAG = {38: lambda x, z: x + z >= 0, 39: lambda x, z: x >= z, 40: lambda x, z: x + z <= 0, 41: lambda x, z: x <= z}
DIAG_POLY = {38: ((256, -256), (256, 256), (-256, 256)), 39: ((-256, -256), (256, -256), (256, 256)),
             40: ((-256, -256), (256, -256), (-256, 256)), 41: ((-256, -256), (256, 256), (-256, 256))}
DECODED = frozenset([0]) | frozenset(RAMP) | frozenset(HALF) | frozenset(DIAG) | LEDGE_ONLY


def _tdiv2(v): return int(v / 2)            # MIPS: srl 31 + addu + sra 1 = division toward zero


def parse_columns(d, blk):
    """(W, H, grid, records) of the level block at blk. grid[row * W + col] = first record or None; records = dicts
    (i, cx, layer, cz, hx, top, hz, surface, next, shape)."""
    area = blk + 4 * struct.unpack_from('<I', d, blk + 0x10)[0]
    offs = struct.unpack_from('<5I', d, area)
    W, H = struct.unpack_from('<2h', d, area + offs[0])
    grid = [None if g >= 0x8000 else g for g in struct.unpack_from('<%dH' % (W * H), d, area + offs[0] + 4)]
    n = struct.unpack_from('<H', d, area + offs[1])[0]
    recs = []
    for i in range(n):
        f = struct.unpack_from('<9hBB', d, area + offs[1] + 2 + 20 * i)
        recs.append(dict(i=i, cx=f[0], layer=f[1], cz=f[2], hx=f[3], top=f[4], hz=f[5], surface=f[6] & 0xFFFF,
                         next=f[8], shape=f[9]))
    return W, H, grid, recs


def height(rec, x, z):
    """Floor height above the record's layer base at (x, z) relative to its cell centre, or None (no floor there)."""
    s = rec['shape']
    if s in LEDGE_ONLY: return None
    if s not in DECODED: raise ValueError('collision shape %d not decoded' % s)
    if not (-rec['hx'] <= x <= rec['hx'] and -rec['hz'] <= z <= rec['hz']): return None
    if s == 0: return rec['top']
    if s in RAMP: b, dx, dz = RAMP[s]; return b + dx * x + dz * z
    if s in HALF: b, dx, dz = HALF[s]; return b + _tdiv2(dx * x + dz * z)
    return rec['top'] if DIAG[s](x, z) else None


def cell_records(W, H, grid, recs, col, row):
    if not (0 <= col < W and 0 <= row < H): return []
    out, i, seen = [], grid[row * W + col], set()
    while i is not None and 0 <= i < len(recs) and i not in seen:
        seen.add(i); out.append(recs[i])
        i = recs[i]['next'] if recs[i]['next'] >= 0 else None
    return out


def floor(W, H, grid, recs, x, y, z):
    """Highest column floor (PSX y, down) at or below the query layer at (x, y, z), or None; with the record
    (the floor query's rule: records whose layer <= the query layer count, EXE 0x8004DA58)."""
    col, row = (x + W * 256) >> 9, (z + H * 256) >> 9
    qlayer = int(-y / CELL)                     # 0x8004D9D8: -y, rounded toward zero, sra 9
    rx, rz = x + W * 256 - col * CELL - 256, z + H * 256 - row * CELL - 256
    best = None
    for r in cell_records(W, H, grid, recs, col, row):
        if r['layer'] > qlayer: continue
        h = height(r, rx, rz)
        if h is None: continue
        up = r['layer'] * CELL + h
        if best is None or up > best[0]: best = (up, r)
    return (None, None) if best is None else (-best[0], best[1])


def solids(W, H, grid, recs, keep=None):
    """Convex prisms (dicts) of every record that is solid for a normal probe, flat full cells merged:
    poly = footprint [(x, z)] world PSX, counter-clockwise seen from above in GMod axes (x, y = PSX z);
    bottom = layer base (PSX up = -y); top = (a, bx, bz): surface up = a + bx * x + bz * z over world PSX x, z;
    surface = the record's surface word; recs = record indices.
    keep: optional record filter (record dict -> bool); records it refuses are left out before the shape check
    (Fossil Field keeps only its layer-0 edge walls: leveldata.edge_walls)."""
    out, flat = [], {}
    seen = set()
    for row in range(H):
        for col in range(W):
            for r in cell_records(W, H, grid, recs, col, row):
                if keep is not None and not keep(r): continue
                s = r['shape']
                if s in LEDGE_ONLY: continue
                if s not in DECODED: raise ValueError('collision shape %d not decoded (record %d)' % (s, r['i']))
                cx, cz = col * CELL - W * 256 + 256, row * CELL - H * 256 + 256
                key = (col, row, r['layer'], r['top'], s, r['hx'], r['hz'])
                if key in seen: continue                 # GAME DATA: some cells repeat a record (e.g. 103 / 104)
                seen.add(key)
                base = r['layer'] * CELL
                if s == 0 and r['hx'] == 256 and r['hz'] == 256:
                    flat.setdefault((r['layer'], r['top'], r['surface']), set()).add((col, row)); continue
                if s in DIAG: poly = [(cx + a, cz + b) for a, b in DIAG_POLY[s]]
                else: poly = [(cx - r['hx'], cz - r['hz']), (cx + r['hx'], cz - r['hz']),
                              (cx + r['hx'], cz + r['hz']), (cx - r['hx'], cz + r['hz'])]
                if s == 0 or s in DIAG: top = (base + r['top'], 0, 0)
                elif s in RAMP:
                    b, dx, dz = RAMP[s]; top = (base + b - dx * cx - dz * cz, dx, dz)
                else:
                    b, dx, dz = HALF[s]; top = (base + b - (dx * cx + dz * cz) / 2, dx / 2, dz / 2)
                out.append(dict(poly=poly, bottom=base, top=top, surface=r['surface'], shape=s, recs=[r['i']]))
    for (layer, t, surf), cells in sorted(flat.items()):
        for c0, r0, c1, r1 in _rects(cells):
            x0, z0 = c0 * CELL - W * 256, r0 * CELL - H * 256
            x1, z1 = (c1 + 1) * CELL - W * 256, (r1 + 1) * CELL - H * 256
            out.append(dict(poly=[(x0, z0), (x1, z0), (x1, z1), (x0, z1)], bottom=layer * CELL,
                            top=(layer * CELL + t, 0, 0), surface=surf, shape=0, recs=[]))
    return out


def _rects(cells):
    """Greedy cover of a set of (col, row) cells by rectangles (c0, r0, c1, r1), inclusive; deterministic."""
    left, out = set(cells), []
    for c, r in sorted(cells, key=lambda t: (t[1], t[0])):
        if (c, r) not in left: continue
        c1 = c
        while (c1 + 1, r) in left: c1 += 1
        r1 = r
        while all((k, r1 + 1) in left for k in range(c, c1 + 1)): r1 += 1
        for rr in range(r, r1 + 1):
            for k in range(c, c1 + 1): left.discard((k, rr))
        out.append((c, r, c1, r1))
    return out


def top_at(s, x, z):
    a, bx, bz = s['top']; return a + bx * x + bz * z


def hit_box_solids(hits, skip=()):
    """Solid static world hit objects (kind 0, flags low nibble 1) as prisms, as the floor query's box test
    (0x8004DF38 / 0x8004E298) sees them for Spike: x +- size x, z +- size z, from y up to the top y - size y; +0x10
    top nibble 4 = the footprint of column shape (+0x10 & 0x3F) (0x8004E1CC; Stadium Attack 18 / 19 = shape 41,
    MEASURED with the emulated floor query). `skip` = indices that are not solid (the race overlay 0x80093740 sets
    +0x18 bit 0x8000 on the dash-zone regions)."""
    out = []
    for i, h in enumerate(hits):
        if i in skip or h['kind'] != 0 or (h['flags'] & 0xF) != 1 or h['flags'] & 0x8000: continue
        (x, y, z), (sx, sy, sz) = h['pos'], h['size']
        nib, shape = h['f10'] >> 12, h['f10'] & 0x3F
        if nib == 0: poly = [(x - sx, z - sz), (x + sx, z - sz), (x + sx, z + sz), (x - sx, z + sz)]
        elif nib == 4 and shape in DIAG_POLY and sx == 256 and sz == 256:
            poly = [(x + a, z + b) for a, b in DIAG_POLY[shape]]
        else: raise ValueError('hit object %d: box kind %#x not decoded' % (i, h['f10']))
        out.append(dict(poly=poly, bottom=-y, top=(-(y - sy), 0, 0), surface=6, shape=-1, recs=[], hit=i))
    return out


def prism_faces(s, scale=0.25):
    """Faces of a prism as GMod polygons [(x, y, z)], counter-clockwise seen from outside (normal out); degenerate
    sides (the top meets the bottom along the edge) are left out, a side with one zero end is a triangle."""
    poly = s['poly']
    def g(x, z, up): return (x * scale, z * scale, up * scale)
    bot = [g(x, z, s['bottom']) for x, z in poly]
    top = [g(x, z, top_at(s, x, z)) for x, z in poly]
    faces = [top, bot[::-1]]
    n = len(poly)
    for k in range(n):
        a, b = k, (k + 1) % n
        q = [bot[a], bot[b]]
        if top[b][2] > bot[b][2]: q.append(top[b])
        if top[a][2] > bot[a][2]: q.append(top[a])
        if len(q) >= 3: faces.append(q)
    return faces


def check_prism(s):
    """The prism's top is above its bottom everywhere (else it is not a solid)."""
    return all(top_at(s, x, z) >= s['bottom'] for x, z in s['poly']) and \
        any(top_at(s, x, z) > s['bottom'] for x, z in s['poly'])


def inside(W, H, grid, recs, x, y, z):
    """True if PSX (x, y, z) lies strictly inside a record's solid (above its layer base, below its surface)."""
    col, row = (x + W * 256) >> 9, (z + H * 256) >> 9
    rx, rz = x + W * 256 - col * CELL - 256, z + H * 256 - row * CELL - 256
    for r in cell_records(W, H, grid, recs, col, row):
        h = height(r, rx, rz)
        if h is not None and r['layer'] * CELL < -y < r['layer'] * CELL + h: return True
    return False
