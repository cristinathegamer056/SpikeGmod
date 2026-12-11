"""Pure writer for Source VTF 7.2 textures and VMT materials.

Texture filtering (see docs/TEXTURES.md):
- 'vanilla' (default): what the PS1 GPU does. Point sampling (no bilinear), ONE level, no mipmaps
  (PUBLIC INFO: the PS1 GPU has no texture filtering and no mipmapping, it reads one CLUT texel per pixel).
  Flags POINTSAMPLE | NOMIP | NOLOD | CLAMPS | CLAMPT (+ ONEBITALPHA / EIGHTBITALPHA). NOMIP is what Source wants on a
  1-level VTF; without it the engine prints a warning per texture on load (GLITCHES s2). NOLOD keeps mat_picmip from
  dropping the (only) level. Mip 0 = the decoded texture, pixel for pixel. Distant surfaces shimmer, like on the PS1.
- 'smooth' (opt-in, NOT vanilla): each texel is blown up STEP x STEP by nearest neighbour (crisp edges up close),
  transparent texels get their neighbours' colour (no dark fringes), then a full box-filtered mip chain with
  trilinear + anisotropic filtering: no distant shimmer, slightly softer texel edges.
"""
import struct

import numpy as np

FMT_BGRA8888 = 12
FLAG_POINTSAMPLE = 0x1   # PS1 textures are unfiltered
FLAG_TRILINEAR = 0x2
FLAG_CLAMPS = 0x4
FLAG_CLAMPT = 0x8
FLAG_ANISOTROPIC = 0x10
FLAG_NOMIP = 0x100
FLAG_NOLOD = 0x200
FLAG_ONEBITALPHA = 0x1000
FLAG_EIGHTBITALPHA = 0x2000
HEADER_SIZE = 80
_HDR = "<4sIIIHHIHH4x3f4xfiBiBBH"

STYLES = ("vanilla", "smooth")
SMOOTH_STEP = 4          # nearest-neighbour upscale for 'smooth' (GUESS: 4 keeps texel edges sharp at GMod distances)
SMOOTH_MAX = 2048        # largest side the upscale may reach


def _pow2(n):
    return n > 0 and (n & (n - 1)) == 0


def alpha_flag(rgba):
    a = rgba[..., 3]
    if (a == 255).all():
        return 0
    return FLAG_ONEBITALPHA if np.isin(a, (0, 255)).all() else FLAG_EIGHTBITALPHA


def dilate_rgb(rgba, rounds=8):
    """Give fully transparent texels the mean colour of their opaque 4-neighbours (repeat `rounds` times).
    Alpha is not changed. Avoids black fringes when filtered levels mix transparent texels in."""
    out = rgba.copy()
    known = out[..., 3] > 0
    if known.all() or not known.any():
        return out
    rgb = out[..., :3].astype(np.float64)
    for _ in range(rounds):
        acc = np.zeros_like(rgb)
        cnt = np.zeros(known.shape)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            k = np.roll(known, (dy, dx), (0, 1))
            acc += np.roll(rgb, (dy, dx), (0, 1)) * k[..., None]
            cnt += k
        new = (~known) & (cnt > 0)
        if not new.any():
            break
        rgb[new] = acc[new] / cnt[new][:, None]
        known = known | new
    out[..., :3] = np.round(rgb).astype(np.uint8)
    return out


def mip_chain(rgba):
    """Box-filtered levels, largest first, down to 1x1. Alpha stays binary (>= 128 opaque) when it starts binary."""
    binary = np.isin(rgba[..., 3], (0, 255)).all()
    levels = [rgba]
    cur = rgba.astype(np.float64)
    while cur.shape[0] > 1 or cur.shape[1] > 1:
        h, w = cur.shape[:2]
        fy, fx = (2 if h > 1 else 1), (2 if w > 1 else 1)
        cur = cur.reshape(h // fy, fy, w // fx, fx, 4).mean(axis=(1, 3))
        lv = np.round(cur).astype(np.uint8)
        if binary:
            lv[..., 3] = np.where(cur[..., 3] >= 127.5, 255, 0)
        levels.append(lv)
    return levels


def prepare(rgba, style="vanilla"):
    """(levels largest first, flags) for a texture in the given style."""
    if style not in STYLES:
        raise ValueError("unknown texture style %r (use %s)" % (style, ", ".join(STYLES)))
    base = FLAG_CLAMPS | FLAG_CLAMPT | alpha_flag(rgba)
    if style == "vanilla":
        return [rgba], base | FLAG_POINTSAMPLE | FLAG_NOMIP | FLAG_NOLOD
    h, w = rgba.shape[:2]
    k = SMOOTH_STEP
    while k > 1 and max(h, w) * k > SMOOTH_MAX:
        k //= 2
    big = np.repeat(np.repeat(dilate_rgb(rgba), k, 0), k, 1)
    big[..., 3] = np.repeat(np.repeat(rgba[..., 3], k, 0), k, 1)
    return mip_chain(big), base | FLAG_TRILINEAR | FLAG_ANISOTROPIC


def write_vtf(path, rgba, style="vanilla"):
    rgba = np.asarray(rgba)
    if rgba.ndim != 3 or rgba.shape[2] != 4 or rgba.dtype != np.uint8:
        raise ValueError("rgba must be uint8 array of shape (h, w, 4)")
    h, w = rgba.shape[:2]
    if not (_pow2(w) and _pow2(h)):
        raise ValueError("VTF size must be power of two, got %dx%d" % (w, h))
    levels, flags = prepare(rgba, style)
    H, W = levels[0].shape[:2]
    refl = rgba[..., :3].reshape(-1, 3).mean(axis=0) / 255.0
    hdr = struct.pack(_HDR, b"VTF\0", 7, 2, HEADER_SIZE, W, H, flags, 1, 0,
                      float(refl[0]), float(refl[1]), float(refl[2]), 1.0,
                      FMT_BGRA8888, len(levels), -1, 0, 0, 1)
    hdr = hdr.ljust(HEADER_SIZE, b"\0")
    with open(path, "wb") as f:
        f.write(hdr)
        for lv in reversed(levels):          # VTF 7.2 stores the smallest mip first
            f.write(np.ascontiguousarray(lv[..., [2, 1, 0, 3]]).tobytes())


def read_vtf_info(path):
    with open(path, "rb") as f:
        d = f.read(HEADER_SIZE)
    v = struct.unpack_from(_HDR, d, 0)
    return {"width": v[4], "height": v[5], "flags": v[6], "mips": v[14], "format": v[13]}


def read_vtf(path, level=0):
    """Test helper: BGRA8888, no low-res image. Returns RGBA of mip `level` (0 = largest)."""
    with open(path, "rb") as f:
        d = f.read()
    v = struct.unpack_from(_HDR, d, 0)
    if v[0] != b"VTF\0" or v[13] != FMT_BGRA8888:
        raise ValueError("unsupported VTF")
    w, h, mips = v[4], v[5], v[14]
    sizes = [(max(h >> i, 1), max(w >> i, 1)) for i in range(mips)]
    off = v[3]
    for i in reversed(range(mips)):
        lh, lw = sizes[i]
        if i == level:
            px = np.frombuffer(d, np.uint8, lw * lh * 4, off).reshape(lh, lw, 4)
            return px[..., [2, 1, 0, 3]].copy()
        off += lw * lh * 4
    raise ValueError("no mip level %d" % level)


def write_vmt(path, texture, alphatest):
    lines = ['"VertexLitGeneric"', "{", '\t"$basetexture" "%s"' % texture]
    if alphatest:
        lines.append('\t"$alphatest" "1"')
    lines.append("}")
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
