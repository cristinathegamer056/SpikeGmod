# Optional: gmcl_spikepad (native DualSense / DualShock 4 + rumble)

Spike for Garry's Mod does **not** need this. Without it you play with keyboard + mouse, or with a gamepad through
Garry's Mod (`joystick 1`, Steam Input). The module adds:
- direct reading of a DualSense, DualSense Edge or DualShock 4 (USB tested with a DualSense; Bluetooth and DualShock 4
  are covered by unit tests only): both sticks, all buttons, analog triggers;
- rumble at the moments the original game rumbles (`spike_rumble 1`).

It is a Garry's Mod *binary module*, a DLL. Garry's Mod loads binary modules only from `garrysmod\lua\bin`, outside
any addon folder, so it cannot come with the addon or the Workshop and is a separate, optional download:
`gmcl_spikepad.zip` on the Releases page (https://github.com/cristinathegamer056/SpikeGmod-Release/releases).

## Which file
| Your Garry's Mod branch | File |
|---|---|
| x86-64 (64-bit; Steam: Garry's Mod > Properties > Betas > "x86-64 - Chromium + 64-bit binaries") | `gmcl_spikepad_win64.dll` |
| default (32-bit main branch) | `gmcl_spikepad_win32.dll` |

Not sure? Install both: Garry's Mod loads only the one matching its build. They depend only on Windows' own
`kernel32.dll`, `setupapi.dll` and `hid.dll` (no Visual C++ runtime needed). They contain nothing from any game.

## Install
1. Close Garry's Mod.
2. Open your Garry's Mod folder (Steam: right-click Garry's Mod > Manage > Browse local files), then `garrysmod\lua`.
3. Create a folder named `bin` there if it does not exist.
4. Copy the DLL(s) into `garrysmod\lua\bin\`.
5. Start Garry's Mod. Check in the console:
   `lua_run_cl print(util.IsBinaryModuleInstalled("spikepad"))` should print `true`.
6. `spike_input auto` (the default) uses the module whenever you touch the pad; `spike_input module` forces it.

The module opens the pad shared, so Steam and Steam Input keep working. Known limit: Steam can send its own output
reports to the pad, which may cut one of our rumbles short (not seen yet).

## Uninstall
Delete `gmcl_spikepad_win64.dll` / `gmcl_spikepad_win32.dll` from `garrysmod\lua\bin\`.

## Build it yourself
Source: `module/spikepad` (C++17, CMake). Needs Visual Studio 2022 or newer (or Build Tools) with
"Desktop development with C++" (MSVC and its bundled CMake).
1. Get Facepunch's Garry's Mod module headers (not included in this repository: they carry no license file).
   `module\spikepad\build.bat` prints these steps if they are missing:

       git clone -b development https://github.com/Facepunch/gmod-module-base "%TEMP%\gmod-module-base"
       git -C "%TEMP%\gmod-module-base" checkout e0156e5f96cd0bad8eed738f0d20e2c9a14b2a0d
       xcopy /e /i "%TEMP%\gmod-module-base\include" module\spikepad\vendor\gmod-module-base\include

2. `module\spikepad\build.bat <output folder>` builds x64 and Win32 Release:
   `<out>\x64\Release\gmcl_spikepad_win64.dll`, `<out>\Win32\Release\gmcl_spikepad_win32.dll`, plus `test_core.exe`
   (unit tests, no pad needed) and `spikepad_harness.exe` (prints a connected pad's state; `--rumble` tests the
   motors) next to each.

Lua side: `addon/spikegmod/lua/spikegmod/input.lua` loads it with `require("spikepad")` only when
`util.IsBinaryModuleInstalled("spikepad")` is true, inside `pcall`, so a missing or broken module changes nothing.
