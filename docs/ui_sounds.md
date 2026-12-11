# Ape Escape menu sounds over Garry's Mod's own (helper/uisounds)

User request (2026-12-10): "Replace the GMod cursor sounds with Ape Escape ones", everywhere, Garry's Mod's main menu
included. A sound file in an addon at the same path as one of the game's wins over the game's copy while the addon is
mounted, so this is the only way to reach the main menu. It is therefore a **separate addon**, `spikegmod_uisounds`
(user change), built next to `spikegmod` and never part of it.

## 1. Vanilla menu sounds (EXE, static; PlaySe 0x800877F8, 2-D, common bank)

| Name | Id | Where the game plays it |
|---|---|---|
| menu_move (`ui_move`) | 0 | 0x80080374 pause menu page cursor (pad 0x5000), 0x80080A78 gadget menu D-pad |
| menu_select (`ui_select`) | 3 | 0x8007FE38, 0x8007FE94, 0x8007FF18, 0x8007FF78 (a pause menu entry opens its page, `sb` page id at 0x800BEF74), 0x80080514 |
| menu_back (`ui_close`) | 1 | 0x8007FFC4 pause menu closed (pad 0xC00), 0x80080E44 page back (pad 0x8F0), 0x80080D60 / 0x80080DAC gadget menu |
| menu_open (`ui_menu`) | 2 | 0x8005C364 Start / Select open the pause / gadget menu |
| menu_denied (`ui_denied`) | 48 | 0x80080C84 locked gadget, 0x8004898C L2 refused |

Not used: id 0x10 (0x8008011C, a pause page action on pad 0x800) and 0xD (0x8007F52C): meaning not studied.
Id 3 is also the slingback ammo change (`sling_ammo`, EXE 0x8007AD9C): same sound, two names (soundexport.SHARED_IDS).
Lengths of the game's own render (MEASURED, builder/sounds.render): 0 0.095 s, 1 0.171 s, 2 0.774 s, 3 0.137 s, 48 0.393 s.

## 2. Garry's Mod's UI sounds (read from the install, read only) and what replaces them

| GMod file | Where GMod plays it | Vanilla |
|---|---|---|
| sound/garrysmod/ui_hover.wav | html/js/menu/control.Menu.js:346,348,350 (main menu: mouse over an entry) | menu_move |
| sound/garrysmod/ui_click.wav | control.Menu.js:347,349 (main menu: click) | menu_select |
| sound/garrysmod/ui_return.wav | control.Menu.js:351 (main menu: back entries) | menu_back |
| sound/garrysmod/content_downloaded.wav | lua/menu/derma_icon_browser.lua:116 | menu_open (CHOICE) |
| sound/ui/buttonrollover.wav | bin/GameUI.dll (Source VGUI dialogs: options, server browser) | menu_move |
| sound/ui/buttonclick.wav | GameUI.dll, garrysmod/bin/client.dll (button press) | menu_move (CHOICE: press + release would be two select sounds) |
| sound/ui/buttonclickrelease.wav | GameUI.dll (release); lua/vgui/spawnicon.lua:260; sandbox contenticon.lua 288-513, gmod_tool stool.lua:266 (spawn menu, tool picks) | menu_select |

The first four are in garrysmod_dir.vpk, the `ui/` three in sourceengine/hl2_sound_misc_dir.vpk (listed, not
extracted). Left alone (CHOICE): buttons/button10.wav, button15.wav, npc/roller/mine/rmine_chirp_answer1.wav (sandbox
notifications; the same files are map button / NPC sounds), UI/menu_focus.wav (named by the engine but not shipped,
so GMod is silent there now). Derma's own controls (DButton etc.) play no sound in GMod.

Format: the game's SPU output for the id (builder/sounds.render), 16-bit PCM WAV, 44100 Hz stereo, the vanilla level
baked in (no normalisation).

## 3. Building and installing

- Builder: `python -m builder.build <disc> <out>` writes `<out>/spikegmod` and `<out>/spikegmod_uisounds`
  (addon.json title "Spike for Garry's Mod: Ape Escape menu sounds", type "effects" (user), the seven WAVs, manifest.json).
  `--no-ui-sounds` builds without it and removes an older `<out>/spikegmod_uisounds` of ours.
- SpikeGmodBuilder.exe: the box "Also install the Ape Escape menu sounds ..." (ticked by default). With "Also copy it
  into Garry's Mod" it is copied to `garrysmod/addons/spikegmod_uisounds`; unticked on a later run (with the copy box
  ticked) the installed folder is REMOVED. CLI: `--ui-sounds` / `--no-ui-sounds`.
- Never in git: the WAVs are decoded from the player's disc at build time. builder/uisounds.py is public builder code.

## 4. Turning it off

- Untick the menu-sounds box and run the builder again with "Also copy it into Garry's Mod" ticked, or
- delete `garrysmod/addons/spikegmod_uisounds` (Garry's Mod closed). Spike itself is unaffected either way.
- It cannot be switched off in Garry's Mod's Addons menu: that menu lists engine.GetAddons() (Workshop subscriptions)
  and toggles them with subscriptions.SetShouldMountAddon(workshop id) (garrysmod/lua/menu/mainmenu.lua:575,
  html/js/menu/control.Addons.js:158-163); a folder in garrysmod/addons has no Workshop id and is always mounted.

## 5. Our own menus

Monkey Hunt and Spike Race round menus (F1) and the music panel (in those menus and Utilities > Spike > Music) play
the vanilla sounds from spikegmod's own files (`ui_move` hover, `ui_select` click / pick, `ui_close` window closed,
`ui_menu` window opened; spikegmod/ui_sound.lua, CHOICE mapping as GMod's own main menu). They work without the
override addon.
