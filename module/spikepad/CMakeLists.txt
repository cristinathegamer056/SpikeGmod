# gmcl_spikepad: optional Garry's Mod client module (native DualSense / DualShock 4 + rumble). See docs/input.md.
# Build with build.bat (x64 = GMod's x86-64 branch, and Win32). Output never goes into git or the GMod install.
cmake_minimum_required(VERSION 3.20)
project(spikepad CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# Static CRT: the DLL needs no Visual C++ runtime installed.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

if(CMAKE_SIZEOF_VOID_P EQUAL 8)
  set(SPIKEPAD_SUFFIX win64)
else()
  set(SPIKEPAD_SUFFIX win32)
endif()

add_library(spikepad_core STATIC src/pad_core.cpp src/pad_hid.cpp)
target_include_directories(spikepad_core PUBLIC src)
target_compile_definitions(spikepad_core PUBLIC UNICODE _UNICODE NOMINMAX)
target_link_libraries(spikepad_core PUBLIC setupapi hid)
if(MSVC)
  target_compile_options(spikepad_core PRIVATE /W4)
endif()

# GMod naming: gmcl_<name>_<platform>.dll, loaded by require("spikepad") from garrysmod/lua/bin.
add_library(gmcl_spikepad SHARED src/gmcl_spikepad.cpp)
target_include_directories(gmcl_spikepad PRIVATE vendor/gmod-module-base/include)
target_link_libraries(gmcl_spikepad PRIVATE spikepad_core)
set_target_properties(gmcl_spikepad PROPERTIES PREFIX "" OUTPUT_NAME "gmcl_spikepad_${SPIKEPAD_SUFFIX}")

add_executable(test_core test/test_core.cpp src/pad_core.cpp)
target_include_directories(test_core PRIVATE src)

add_executable(spikepad_harness test/harness.cpp)
target_link_libraries(spikepad_harness PRIVATE spikepad_core)
