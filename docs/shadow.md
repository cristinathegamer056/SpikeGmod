# Spike's shadow (helper/shadow, 2026-12-10)

User report: "Spike's shadow doesn't match his model and gadgets when he's turning."

## Cause
GMod's render-to-texture shadow is built from the player entity's own angles (his eye yaw). Spike's body is drawn
with another yaw (he faces where he runs: `SetRenderAngles` in camera.lua PrePlayerDraw), so the shadow showed a
Spike turned the wrong way while he turned. The held gadgets are client-side copies drawn after him
(gadget_draw.lua) and cast no shadow at all.

## Vanilla (EXE static disassembly of research/captures/fossil_field_ram1.bin; VRAM capture fossil_field_vram1.bin)
Ape Escape has no model shadow. It draws a round blob on the ground under Spike and under each monkey:

| What | Value | Source |
|---|---|---|
| Drawer | 0x8001F604(pos, ground y, half size, slope) | EXE |
| Shape | square -half..+half (x, z) at the GROUND height under the object, two FT4 | EXE 0x8001F71C.. |
| Turning | none: fixed forward vector (0, 0, 4096), only tilted to the ground slope (normal (-s.lo, 0x200, -s.hi), 0x80014A84) | EXE 0x8001F684.. |
| Height | half = size - (ground - y) / 20 (truncated); <= 0 or ground above the feet: not drawn | EXE 0x8001F62C..0x8001F668 |
| Blend | GP0 0x2F (raw texture, semi-transparent), tpage 0x4F: semi-transparency mode 2 = screen - texel | EXE 0x8001F7B4 / 0x8001F7D8 |
| Texture | VRAM page (960, 0) 4-bit, u 0xE0-0xFF, v 0x40-0x5F (32 x 32 soft disc), CLUT 0x3D3F (1008, 244); centre colour 0xBDEF = 15/31 subtracted | EXE + disc entry 9 = live VRAM (exact) |
| Spike | half 0x54 = 84 PSX (21 u, 42 u across); ground = Spike +0x12C (terrain probe 0x800433B0); position = Spike +0x1C/+0x20 | EXE 0x80063E00..0x80063EA0 |
| Spike gates | none over water (+0x136 = 0 when the probe's surface type is 1, 0x80060D30); none in the L2 look / sling-aim views (0x800E6902 / 0x800E6916) | EXE 0x80063E64..0x80063E8C |
| Spike ledge | anims 14 / 15 (ledge_hang / ledge_climb): moved back by facing >> 8 = 16 PSX | EXE 0x80063E14.. |
| Monkeys | same drawer, half = monkey +0x168 = 0x50 = 80 PSX (20 u), ground from probe 0x80043400 | EXE 0x80042D88..0x80042DC0, init 0x8003A50C |
| Gadgets | no shadow of their own (only Spike's blob) | EXE: the drawer has 5 callers (this table), none a held-gadget drawer |
| Others | 0x80051C50 (world objects, half +0xA0), 0x80059C40 (half 32, next to the shot code), 0x80071C4C (half 64) | EXE, not ported |

Death: Spike's shadow call has no anim / HP gate, so a dead Spike keeps his blob (not over water).

## GMod
- `spikegmod/core/shadow.lua` (pure maths) + `spikegmod/shadow.lua` (glue) + `autorun/spikegmod_shadow.lua`.
- ConVar `spike_vanilla_shadow` (0 default since helper/rttshadow: GMod's shadow, see below; 1 = the vanilla blob).
  With it on, GMod's shadow is turned off (`DrawShadow(false)`, server and client) for Spike players, `spike_corpse`
  and `spike_monkey*`, and for our held gadget SWEPs; other player models are not touched. No built texture: GMod's
  shadow stays.
- Each frame (PreDrawTranslucentRenderables, after the opaque models): a trace straight down from the feet (world
  and props; players, NPCs, monkeys, corpses ignored; water stops it), a quad on the hit plane, half size by the
  vanilla formula, drawn with `render.OverrideBlend(ONE, ONE, REVERSE_SUBTRACT)` = screen - texel.
- Texture: `builder/shadowtex.py` -> `materials/spikegmod/shadow/blob.vtf` (32 x 32 point sampled, RGB = subtracted
  amount, 5-bit << 3).

CHOICE / GUESS: lift 0.5 u above the ground (vanilla sorts by OT depth); ground normal = the trace's hit normal (vanilla
uses the probe's slope); 2 u trace slack above the feet; props count as ground (vanilla terrain only); the look-view
gate is the local player's own view only (others still see his shadow); GMod's HDR / tonemapping may change how dark
the subtract looks (GUESS).

# GMod shadow that follows Spike (helper/rttshadow, 2026-12-10)

User: "I still want Spike to have his Garry's Mod shadows, but I want the shadow to follow exactly what Spike is doing,
even showing what gadget he's holding." Default now: GMod's render-to-texture (RTT) shadow, cast by hidden copies.

## Engine facts (Source SDK 2013, `src/game/client/`; GMod's engine is a fork: GUESS that these parts are unchanged)
| Fact | Where |
|---|---|
| The RTT shadow is projected with the caster's `GetRenderAngles()` / `GetRenderOrigin()` | clientshadowmgr.cpp `BuildRenderToTextureShadow` |
| Its texture is drawn by `modelrender->DrawModelShadowSetup / DrawModelShadow` (calls the caster's `SetupBones`); no Lua draw (RenderOverride, ENT:Draw, PrePlayerDraw) runs for it | clientshadowmgr.cpp `DrawShadowHierarchy` |
| Shadow textures are drawn (`ComputeShadowTextures`) inside the view render, after `CClientShadowMgr::PreRender` (dirty shadows) and before the opaque entities (so before PrePlayerDraw, where camera.lua sets Spike's body yaw) | viewrender.cpp |
| No shadow when `EF_NODRAW` or `EF_NOSHADOW` | c_baseanimating.cpp `ShadowCastType` |
| `kRenderNone` = not drawn (out of the leaf system) | c_baseentity.cpp `ShouldDraw` |
| No pose parameters / bone controllers / IK = `SHADOWS_RENDER_TO_TEXTURE` (not `_DYNAMIC`): texture redrawn only when dirty | c_baseanimating.cpp, clientshadowmgr.cpp (`SHADOW_FLAGS_ANIMATING_SOURCE`) |
| Studio models never receive RTT shadows | c_baseentity.cpp `ShouldReceiveProjectedTextures` |
| A move child renders INTO its parent's shadow texture; if the parent casts none, its own | clientshadowmgr.cpp `ShouldUseParentShadow` |
| A carried weapon casts a shadow (it is the owner's move child): our gadget SWEPs sit bone-merged at the hull centre (gadget_draw.lua), so that shadow is in the wrong place | c_basecombatweapon.cpp `ShadowCastType` |

So the player's shadow shows the eye-yaw pose, and the hand-drawn gadget copies (SetNoDraw) cast nothing.

## Method (spikegmod/shadow_proxy.lua + core/shadow_proxy.lua)
- Per player, ClientsideModel copies: the body (Spike players) and each solid gadget part. Every frame in `PreRender`
  (GUESS: after the client animation, before the view render): the body copy takes the player's position, the body
  angles camera.lua draws (movement facing + swim pitch; spike_move 0: the yaw camera.lua applied last frame, stored
  as `ply.spikeRenderAng`), model, sequence, cycle (playback rate 0), skin, bodygroups, scale; `InvalidateBoneCache`,
  `SetupBones`, `MarkShadowAsDirty`. Gadget parts are placed from the BODY COPY's bones with the draw code's maths
  (gadget_draw `HandFrame`; hoop at spike_b00 + sway offset; radar screens / head on the hand matrix).
- Parts: club, net, slingback, radar stick, flyer = the hand model; radar adds two screens + the head (not while
  climbing); hoop = the hoop at the waist. CHOICE: see-through additive parts cast none (charged hoop ring, radar beam,
  flyer blur disc: the still propeller is used), nor the slingback band (sprite beams).
- helper/punch: the Magic Punch casts its glove and spring (slots g1 / g2) at spike_b00, placed and scaled by
  `core/punch.lua drawLocal` like weapons/spike_punch.lua (extension SpikePunchE, crouch posture); none while hidden.
- The player's own shadow off (client `DrawShadow(false)`, re-applied when a network update brings `EF_NOSHADOW`
  back); our gadget SWEPs' shadows off while the copies (or the vanilla blob) are on.
- Not drawn (dead: the corpse casts its own; local player in the L2 look / aim views; dormant): no copy, no shadow.
  Monkeys and the corpse need no copy: they are drawn with their own angles.
- Other player models holding a gadget: gadget copies only (their own shadow is already right).
- Not bone merge: it needs SetParent onto the player (the copy would render into the player's shadow, with his eye
  angles), and the player's bones in the shadow pass are the eye-yaw ones. Copying the animation is exact for Spike:
  one sequence + cycle, no gesture layers or pose parameters anywhere in the addon.

## ConVars (client, saved)
- `spike_shadow_proxy` 1 (default) / 0 = GMod's plain shadow.
- `spike_shadow_proxy_mode` (live): 1 copy hidden by an empty RenderOverride (default); 2 copy hidden by
  RENDERMODE_TRANSALPHA + alpha 0; 3 copies VISIBLE (debug: they must sit exactly on Spike); 4 no body copy: the
  player's own shadow, `SetRenderAngles` + `SetupBones` + `MarkShadowAsDirty` before the frame (experiment); 5 as 1
  with the gadget copies parented to the body copy (one shadow texture, no darker overlap).

## Live check (test bridge; GUESS until run)
- `SpikeGmod.ShadowDebug()` (client): mode, r_shadows, per player: plan, own shadow off, eye / body / render yaw, weapon
  shadow off, every copy (model, pos, angles, yaw vs body / render yaw, nodraw, noshadow, render mode, alpha, parent,
  seq, cycle). Lua cannot read the engine's ShadowType: nodraw / noshadow / render mode decide it.
- Test plan step `rttshadow`: top-down fixed-camera shots of bot tb_a turned three ways (eye yaw 0), side view,
  copy off (comparison), mode 3 (visible copies), each gadget in hand, mode 5.

GUESS: PreRender runs before the shadow pass (else one frame of lag); an empty RenderOverride keeps the RTT shadow;
TRANSALPHA alpha 0 keeps it; ClientsideModels get a shadow (DrawShadow(true) + CreateShadow); calling SetupBones from
PreRender is allowed; mode 4's render angles stick until the shadow pass; mode 5's parented csents render into the body
copy's texture.

## helper/gadgetfix (2026-12-10): the Magic Punch's shadow
User: the punch's shadow did not follow (the other gadgets were fine). Cause: `spike_punch` was missing from
`core/shadow_proxy.lua GADGET_CLASSES`, so the punch SWEP kept its own engine shadow: its world model `punch.mdl` (the
menu pose, glove + spring) is bone-merged at the hull centre with the player's eye angles, and with the player's own
shadow off it casts its own (ShouldUseParentShadow), next to the copies' right one. Fix: in the list (a test checks
every `M.KIND` class is). Also: the glove / spring copies now use their own slots `p1` / `p2`: they set a model scale
(glove) and a RenderMultiply matrix (spring) that SetModel does not reset, so a re-used g1 / g2 copy (next gadget's
stick, club...) kept them. The visible punch csmodels (weapons/spike_punch.lua) are SetNoDraw: they cast nothing.
That GUESS (GMod applies the spring copy's `EnableMatrix("RenderMultiply")` in its shadow texture) was WRONG. User in
game: "it's following the glove part, but not the springs". RenderMultiply is applied when the model is drawn; the RTT
shadow texture is drawn from the caster's bones only (DrawModelShadow), so the spring's shadow stayed the unscaled item,
a 128 u strip at every extension. Fix: the spring copy is stretched with `ManipulateBoneScale(0, ...)` (bone
manipulations are part of the bone setup the shadow pass uses; GUESS until seen). Its one bone `static_prop` is
identity (builder/gadgetmodels.py STATIC_TURN note), so the scale axes are drawLocal's model axes. Not the cause: the
copy is cast (not nodraw, no EF_NOSHADOW: the glove copy takes the same path and casts); its model bounds are the
full-length strip, larger than the scaled one, so no culling; the shadow build material `engine/shadowbuild` is
`$nocull` (read from GMod's hl2_misc VPK), so the one-sided strip is not culled. ConVar `spike_shadow_spring` (client,
live): 1 bone scale (default), 0 the old RenderMultiply (comparison). ShadowDebug reports `springScale` / `springMatrix`
for the p2 copy.

# Flicker and height fade (helper/shadowfix, 2026-12-10)
User: "Spike's shadow seems to flicker and doesn't match the opacity of how close he is to the ground."
Static reading only: the engine facts below are from Source SDK 2013 `src/game/client/` (copies in
`wt/rttshadow-scratch/`; GMod's engine is a fork: GUESS that these parts are unchanged) and the GMod wiki.

## Flicker: what can change from frame to frame
| Candidate | Finding |
|---|---|
| Copies re-created / re-parented | Created once per player and slot, re-used. Parked (EF_NODRAW: the engine DESTROYS the shadow, `ShadowCastType` NONE) when a slot is unused, and re-created (`CreateShadow`) when it comes back: a flag that flips for a frame (drawn: `ShouldDrawLocalPlayer`, spawn warp; a gadget part's hidden anims) destroyed and re-made the shadow. FIX: park only after `PARK_FRAMES` = 3 frames unused (CHOICE); settings changes park at once. |
| Player's own EF_NOSHADOW | Set on the client only (`DrawShadow(false)`); the server never sets it, so any server update of the player's `m_fEffects` brings his own (eye-yaw) shadow back until shadow.lua re-applies it. The proxy re-applies it every frame in PreRender (after the network update), so at most no frame should show it; the recorder counts every toggle (`ownToggle`). |
| Shadow update a frame late | GUESS (unchanged): GMod's `PreRender` hook runs before `g_pClientShadowMgr->PreRender` / `ComputeShadowTextures` (viewrender.cpp). The engine itself applies the falloff bias a frame late (clientshadowmgr.cpp "FIXME ... off by a frame"). |
| Two shadows overlapping | The body copy + gadget copies are separate shadows (mode 5 parents them into one texture). SWEP shadows are off. |
| MarkShadowAsDirty every frame | Needed: Spike's model has no pose parameters, so its RTT texture is static and redrawn only when dirty. Not a flicker by itself. |
| Texture slots / budget | REAL LIMIT: `ComputeShadowTextures` redraws at most `r_shadowmaxrendered` (32, wiki ConVar list) dirty shadow textures a frame, largest screen area first; the others get the blobby LOD shadow THAT frame (`DrawRenderToTextureShadowLOD`), and a texture the allocator cannot place too (`HasValidTexture`). Every animated caster (NPCs, NextBot monkeys) and our copies (dirty every frame) count. With many monkeys in view, the smallest of Spike's shadows (gadget parts first) can swap between the real shadow and a blob from frame to frame. The recorder reports `r_shadowmaxrendered` and the casters near the view. Not changed (a user graphics setting). |
| Punch / gadget copies toggling | Covered by the park guard. |

## Height fade
- The engine fades every RTT shadow with distance: from the caster's bounding sphere down to the map's shadow distance
  (`env shadow_control`, engine default 50 u) the darkness falls by 240/255, then the shadow is cut
  (`BuildOrthoShadow`: `falloffStart`, `maxHeight = distance + falloffStart`, `MAX_FALLOFF_AMOUNT` 240). The shadow does
  not shrink.
- Lua cannot change that per entity: `C_BaseEntity::GetShadowCastDistance` reads `m_flShadowCastDistance`, and the
  GMod wiki Entity page has no setter for it (the shadow functions are DrawShadow, CreateShadow, DestroyShadow,
  MarkShadowAsDirty, UpdateShadow). `r_shadowdist` / shadow_control are global.
- The caster's ALPHA does set the shadow's darkness: `C_BaseEntity::ComputeFxBlend` -> `SetFalloffBias(handle, 255 -
  blend)`, blend = colour alpha when the render mode is not normal; bias 255 = "totally transparent" (the engine then
  disables the shadow, clientshadowmgr.cpp). So the hidden copy is drawn `RENDERMODE_TRANSALPHA` (still hidden by
  the empty RenderOverride) with alpha = the fade.
- Vanilla's blob does not fade: it shrinks (half = 84 - height / 20 PSX, gone at 420 u). Keeping the body shape (the
  user's choice), the vanilla size ratio becomes the opacity: fade = half(height) / half(0), 0 where vanilla draws
  none (no ground within 420 u, over water) - CHOICE. Measured with the same ground probe as the blob
  (shadow.lua `Probe`). The engine's own falloff still applies on top (it cannot be turned off per entity).
- ConVar `spike_shadow_height` (client, saved): 1 = vanilla fade (default), 0 = the engine's rule only. Other player
  models keep their own shadow (no fade). The blob (spike_vanilla_shadow) stays off by default.
- GUESS until seen: the fx blend is computed for the hidden copy (it is in the view's render lists while on screen).
  Alternative if not: shrink the copy (SetModelScale by the ratio: the real body shape, vanilla's size rule).

## Recording (client, test bridge `lua` realm cl)
```
SpikeGmod.ShadowRecord(5)                 -- start: 5 s of per-frame rows
-- wait 5.5 s
return SpikeGmod.ShadowRecordResult()     -- frames, churn, flag changes, values, r_shadowmaxrendered, casters
```
`spike_shadow_debug 1` records continuously (last 1200 frames) and prints every flag change to the console.
Test plan step `shadowflicker`.

## Ape Escape level maps (levels Task 7, 2026-12-11)
`spike_level_shadow` (server, archived, default 1): on `ae_*` maps the vanilla blob is drawn even with
`spike_vanilla_shadow 0`. MEASURED in game on ae_fossil_field: the level is all static props and Source projects no
dynamic (RTT) shadow onto static props (none with the props' disableshadows 0 either), so GMod's own shadow and the
shadow copies (shadow_proxy) showed nothing. 0 = follow `spike_vanilla_shadow`. Tests: tests/lua/test_shadow.lua
`glue_level_maps_use_the_blob_by_default`.
