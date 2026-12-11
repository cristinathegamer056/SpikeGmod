@echo off
rem Builds gmcl_spikepad (x64 and Win32) + test_core + spikepad_harness with Visual Studio's CMake.
rem   build.bat [OUTDIR]      default OUTDIR = <repo>\build\spikepad (git-ignored)
rem Results: OUTDIR\x64\Release\gmcl_spikepad_win64.dll, OUTDIR\Win32\Release\gmcl_spikepad_win32.dll,
rem          test_core.exe and spikepad_harness.exe next to each DLL.
rem Never point OUTDIR into the Garry's Mod install: installing the DLL needs the user's OK (docs/input.md).
setlocal EnableDelayedExpansion
set "SRC=%~dp0."
set "OUT=%~1"
if "%OUT%"=="" set "OUT=%~dp0..\..\build\spikepad"

if not exist "!SRC!\vendor\gmod-module-base\include\GarrysMod\Lua\Interface.h" goto nosdk

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "!VSWHERE!" goto novs
set "VS="
for /f "usebackq delims=" %%i in (`"!VSWHERE!" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VS=%%i"
if "!VS!"=="" goto novs
set "CMAKE=!VS!\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
if not exist "!CMAKE!" goto nocmake

for %%A in (x64 Win32) do (
  "!CMAKE!" -S "!SRC!" -B "!OUT!\%%A" -A %%A
  if errorlevel 1 exit /b 1
  "!CMAKE!" --build "!OUT!\%%A" --config Release
  if errorlevel 1 exit /b 1
)
echo built into !OUT!
exit /b 0

:nosdk
echo The Garry's Mod module headers are missing: vendor\gmod-module-base\include\GarrysMod\Lua\*.h
echo Get them (Facepunch's gmod-module-base, branch "development", commit e0156e5; see vendor\gmod-module-base\NOTICE.txt):
echo   git clone -b development https://github.com/Facepunch/gmod-module-base "%TEMP%\gmod-module-base"
echo   git -C "%TEMP%\gmod-module-base" checkout e0156e5f96cd0bad8eed738f0d20e2c9a14b2a0d
echo   xcopy /e /i "%TEMP%\gmod-module-base\include" "!SRC!\vendor\gmod-module-base\include"
exit /b 1
:novs
echo No Visual Studio / Build Tools with the C++ x64/x86 tools found (vswhere). Install "Desktop development with C++".
exit /b 1
:nocmake
echo CMake not found in !VS! (install the "C++ CMake tools for Windows" component).
exit /b 1
