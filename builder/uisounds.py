"""Builder step `uisounds`: Ape Escape's menu sounds over Garry's Mod's own UI sounds, as a SEPARATE addon.

User request (2026-12-10): "Replace the GMod cursor sounds with Ape Escape ones", everywhere, GMod's main menu included.
The only way is a file override: an addon that ships the same path (sound/garrysmod/ui_click.wav ...) wins over the
game's VPK copy while it is mounted. User change: it is its own addon folder, `spikegmod_uisounds`, next to `spikegmod`,
so it can be left out or removed without touching Spike (docs/ui_sounds.md). Nothing of it goes into `spikegmod`.

Vanilla menu sounds (static EXE, PlaySe 0x800877F8, 2-D; docs/ui_sounds.md section 1):
  0  cursor move      0x80080374 (pause menu page cursor, pad 0x5000), 0x80080A78 (gadget menu D-pad)
  3  select / confirm 0x8007FE38, 0x8007FE94, 0x8007FF18, 0x8007FF78 (pause menu entries open their page), 0x80080514
  1  back / close     0x8007FFC4 (pause menu closed, pad 0xC00), 0x80080E44 (page back), 0x80080D60 / 0x80080DAC
  2  menu open        0x8005C364 (Start / Select open the pause / gadget menu)
  48 refused          0x80080C84 (locked gadget in the menu), 0x8004898C
GMod's UI sounds (paths read from the install, read only; docs/ui_sounds.md section 2) -> the vanilla id below.
Format: the game's own SPU output (builder/sounds.render, 44100 Hz stereo 16-bit PCM WAV, vanilla volume baked):
Source plays 44.1 kHz PCM WAVs everywhere (surface.PlaySound, the HTML menu's lua.PlaySound, VGUI).
"""
import json, os, shutil
from builder import sounds as S

ADDON_NAME = 'spikegmod_uisounds'
ADDON_TITLE = "Spike for Garry's Mod: Ape Escape menu sounds"
ADDON_JSON = {'title': ADDON_TITLE, 'type': 'effects', 'tags': ['fun'], 'ignore': []}

# vanilla menu sounds: name -> common-bank sound id (EXE, see above)
VANILLA = {'menu_move': 0, 'menu_back': 1, 'menu_open': 2, 'menu_select': 3, 'menu_denied': 48}

# GMod path (under the addon) -> vanilla sound, and where GMod plays it (paths and lines from the install, read only)
OVERRIDES = [
    ('sound/garrysmod/ui_hover.wav', 'menu_move',
     'garrysmod/html/js/menu/control.Menu.js:346,348,350 (main menu: mouse over an entry)'),
    ('sound/garrysmod/ui_click.wav', 'menu_select',
     'garrysmod/html/js/menu/control.Menu.js:347,349 (main menu: click an entry)'),
    ('sound/garrysmod/ui_return.wav', 'menu_back',
     'garrysmod/html/js/menu/control.Menu.js:351 (main menu: click a .ui_sound_return / back entry)'),
    ('sound/garrysmod/content_downloaded.wav', 'menu_open',
     'garrysmod/lua/menu/derma_icon_browser.lua:116 (content ready; CHOICE: the menu-open jingle)'),
    ('sound/ui/buttonrollover.wav', 'menu_move',
     'bin/GameUI.dll string UI/buttonrollover.wav (Source VGUI dialogs: options, server browser)'),
    ('sound/ui/buttonclick.wav', 'menu_move',
     'bin/GameUI.dll + garrysmod/bin/client.dll string ui/buttonclick.wav (button PRESS; CHOICE: the cursor tick, '
     'so press + release are not two select sounds)'),
    ('sound/ui/buttonclickrelease.wav', 'menu_select',
     'bin/GameUI.dll (button release); garrysmod/lua/vgui/spawnicon.lua:260, sandbox spawnmenu contenticon.lua '
     '288-513, gmod_tool stool.lua:266 (spawn menu / tool clicks)'),
]
# Not overridden (CHOICE): buttons/button10.wav, button15.wav, npc/roller/mine/rmine_chirp_answer1.wav (sandbox
# notifications, also map / NPC sounds), UI/menu_focus.wav (named in the engine but not shipped: GMod is silent there).


def render_vanilla(disc):
    """-> {name: (left, right)} the vanilla menu sounds as the SPU outputs them at 44100 Hz."""
    exe = S.exe_bytes(disc)
    S.load_pitch_table(exe)
    bank = S.common_bank(disc)
    ids = S.sound_ids(exe)
    out = {}
    for name, sid in VANILLA.items():
        key, g, i = ids[sid]
        if key != 0: raise ValueError('sound %d is not in the common bank' % sid)
        out[name] = S.render(bank, bank.events(g, i), S.SPU_RATE)
    return out


def _is_ours(folder):
    try:
        with open(os.path.join(folder, 'addon.json'), encoding='utf-8') as f: return ADDON_TITLE in f.read()
    except OSError:
        return False


def remove(out_dir, log=print):
    """--no-ui-sounds: take away an older build of the override addon in out_dir (only if it is ours)."""
    base = os.path.join(out_dir, ADDON_NAME)
    if os.path.isdir(base) and _is_ours(base):
        shutil.rmtree(base); log('ui sounds: removed %s' % base)
        return True
    return False


def export(disc, out_dir, log=print):
    """Write <out_dir>/spikegmod_uisounds: addon.json + every OVERRIDES file + manifest.json. Returns the folder."""
    base = os.path.join(out_dir, ADDON_NAME)
    if os.path.exists(base):
        if not _is_ours(base): raise ValueError('%s exists and is not ours' % base)
        shutil.rmtree(base)
    rendered = render_vanilla(disc)
    os.makedirs(base)
    with open(os.path.join(base, 'addon.json'), 'w', encoding='utf-8') as f: json.dump(ADDON_JSON, f)
    manifest = []
    for rel, name, where in OVERRIDES:
        path = os.path.join(base, *rel.split('/'))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        L, R = rendered[name]
        S.write_wav(path, L, R, S.SPU_RATE)
        manifest.append({'file': rel, 'sound': name, 'id': VANILLA[name], 'gmod_use': where,
                         'rate': S.SPU_RATE, 'channels': 2, 'samples': len(L)})
    with open(os.path.join(base, 'manifest.json'), 'w', encoding='utf-8') as f:
        json.dump({'title': ADDON_TITLE, 'files': manifest}, f, indent=1)
    log('ui sounds: %d GMod UI sounds replaced in %s' % (len(manifest), base))
    return base
