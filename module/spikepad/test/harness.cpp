// spikepad_harness: prints what the module would give Lua, without Garry's Mod.
//   spikepad_harness.exe [seconds=5] [--rumble]
// Waits up to 3 s for a DualSense / DualShock 4 (USB or Bluetooth), then prints the state 10 times a second.
// --rumble also runs a short motor test (strong motor 1 s, weak motor 1 s); off by default.
// Exit code: 0 = a pad was read, 2 = no pad found.
#include "pad_hid.h"

#include <windows.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

using namespace spikepad;

static std::string Buttons(uint32_t b) {
  static const struct { uint32_t bit; const char* name; } names[] = {
      {BTN_TRIANGLE, "tri"}, {BTN_CIRCLE, "cir"}, {BTN_CROSS, "x"}, {BTN_SQUARE, "sq"}, {BTN_L1, "L1"},
      {BTN_R1, "R1"}, {BTN_L2, "L2"}, {BTN_R2, "R2"}, {BTN_L3, "L3"}, {BTN_R3, "R3"}, {BTN_SELECT, "select"},
      {BTN_START, "start"}, {BTN_UP, "up"}, {BTN_RIGHT, "right"}, {BTN_DOWN, "down"}, {BTN_LEFT, "left"},
      {BTN_PS, "PS"}, {BTN_TOUCHPAD, "tpad"}, {BTN_MUTE, "mute"}};
  std::string s;
  for (auto& n : names)
    if (b & n.bit) { if (!s.empty()) s += ' '; s += n.name; }
  return s.empty() ? "-" : s;
}

int main(int argc, char** argv) {
  double seconds = 5;
  bool rumble = false;
  for (int i = 1; i < argc; i++) {
    if (std::strcmp(argv[i], "--rumble") == 0) rumble = true;
    else seconds = std::atof(argv[i]);
  }
  if (seconds <= 0) seconds = 5;

  Reader r;
  if (!r.Start()) { std::printf("could not start the reader thread\n"); return 1; }
  Info info;
  for (int i = 0; i < 30 && !(info = r.GetInfo()).connected; i++) Sleep(100);
  if (!info.connected) {
    std::printf("no DualSense / DualShock 4 found (USB or Bluetooth). Plug it in or pair it, then run again.\n");
    r.Stop();
    return 2;
  }
  std::printf("pad: %s over %s, input report %d bytes, output %d bytes, rumble %s\n", KindName(info.kind),
              BusName(info.bus), info.inLen, info.outLen, info.canRumble ? "yes" : "no (opened read only)");
  if (rumble) {
    std::printf("rumble test: strong motor 1 s...\n");
    r.Rumble(200, 0, 1.0);
    Sleep(1200);
    std::printf("rumble test: weak motor 1 s...\n");
    r.Rumble(0, 255, 1.0);
    Sleep(1200);
  }
  const int n = int(seconds * 10);
  for (int i = 0; i < n; i++) {
    State s = r.Get();
    if (!s.connected) { std::printf("pad disconnected\n"); break; }
    std::printf("R %4d %4d  L %4d %4d  L2 %3d R2 %3d  bits 0x%05X  %-40s reports %u\n", s.rx, s.ry, s.lx, s.ly,
                s.l2, s.r2, s.buttons, Buttons(s.buttons).c_str(), s.reports);
    Sleep(100);
  }
  r.Stop();
  return 0;
}
