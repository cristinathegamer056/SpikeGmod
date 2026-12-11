# Textures: how the originals look, and how we write them (helper/texhud, 2026-12-09)

## Vanilla (PUBLIC INFO + EXE/GAME DATA)
- The PS1 GPU samples textures with **nearest neighbour** (no bilinear) and has **no mipmaps** and no LOD: every pixel
  reads one texel through the CLUT (PUBLIC INFO: PS1 GPU, e.g. psx-spx "GPU"). Ape Escape's character and gadget
  textures are 4-bit CLUT pages (research/NOTES.md "Textures"; GAME DATA: entries 5/9, packed TIM streams).
- Transparency: a texel whose CLUT colour is 0x0000 is not drawn (cutout). Texels with the STP bit (bit 15) are blended
  only on semi-transparent primitives (net tpage 0x3E: mode 1, back + front = additive).
- So distant textures shimmer/alias on the real console; up close texels are big crisp squares.

## What went wrong (GLITCHES s2)
`builder/vtf.py` wrote ONE level (mip count 1) with POINTSAMPLE | CLAMPS | CLAMPT but **without NOMIP**. Source treats
a texture without NOMIP as mipmapped and complains on load ("... 1 mip levels and without NoMIP flag", once per VTF).
Alpha was flagged EIGHTBITALPHA although it is 1-bit (0/255) cutout.

## Fix (default = vanilla)
`python -m builder.build ... --tex-style vanilla` (the default):
- flags POINTSAMPLE | NOMIP | NOLOD | CLAMPS | CLAMPT, plus ONEBITALPHA when alpha is only 0/255 (EIGHTBITALPHA only
  for real partial alpha, e.g. the HUD's 50 % STP texels).
- one level; mip 0 is the decoded texture **pixel for pixel** (builder/tests/test_vtf.py, test_hudtex.py).
- NOLOD keeps mat_picmip / texture quality settings from dropping the only level (would halve the texels).
- Anisotropic filtering does not apply: point sampling has no minification filter to sharpen.
- VMT unchanged: VertexLitGeneric + $alphatest for cutout; the net keeps $additive.

## Trade-off and the non-vanilla option
No mips + point sampling = exactly the PS1 look up close, and the PS1's distant shimmer (moire on the monkeys' and
Spike's 4-bit textures a few hundred units away). Mips would stop the shimmer but are not vanilla, and Source cannot
combine point-sampled magnification with filtered mips in one texture (POINTSAMPLE switches mip filtering off,
GUESS from the Source SDK shader API behaviour; untested in game).

`--tex-style smooth` (NOT vanilla, opt-in, documented setting): each texel is blown up 4x by nearest neighbour (edges
stay crisp up close), transparent texels get their neighbours' colour (no black fringes), then a full box-filtered mip
chain (alpha kept binary for $alphatest), flags TRILINEAR | ANISOTROPIC. No distant shimmer; texel edges are slightly
soft when magnified more than 4x. Files are ~21x bigger (256x256 -> 1024x1024 + chain). STEP 4 is GUESS.

## Needs eyes (GMod)
- Console: the NoMIP warning gone on load (vanilla build).
- Up close: crisp square texels on Spike/monkeys/club/net; far away: shimmer like the PS1 (expected).
- Optional: compare a `--tex-style smooth` build at a distance.
