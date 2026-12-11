// gmcl_spikepad: Garry's Mod client module, native DualSense / DualShock 4 reading + rumble for Spike for Garry's
// Mod (docs/input.md "Binary module"). Lua, after require("spikepad"):
//   spikepad.Poll() -> rx, ry, lx, ly, buttons, l2, r2, connected
//       sticks -128..127 (x right, y UP), buttons = Ape Escape's pad bits (L2 0x1, R2 0x2, L1 0x4, R1 0x8,
//       triangle 0x10, circle 0x20, cross 0x40, square 0x80, select 0x100, L3 0x200, R3 0x400, start 0x800,
//       up 0x1000, right 0x2000, down 0x4000, left 0x8000; extras PS 0x10000, touchpad 0x20000, mute 0x40000),
//       l2/r2 analog 0..255, connected bool. All zero / false when no pad is connected.
//   spikepad.Rumble(left, right, seconds) -> bool   left = strong motor, right = weak motor, 0..255; replaces the
//       running rumble; seconds <= 0 stops (cap 5 s). false = no pad that can rumble right now.
//   spikepad.Info() -> connected, kind ("dualsense", "dualsense_edge", "ds4", ""), bus ("usb", "bt", ""), canRumble
//   spikepad.Version  number
// Nothing here blocks: a background thread owns the device (src/pad_hid.cpp).
#include "GarrysMod/Lua/Interface.h"
#include "pad_hid.h"

using namespace GarrysMod::Lua;

static spikepad::Reader* g_reader = nullptr;
static const int VERSION = 1;

static double OptNumber(ILuaBase* L, int pos) {
  return L->IsType(pos, Type::Number) ? L->GetNumber(pos) : 0.0;
}

LUA_FUNCTION(SpikePad_Poll) {
  spikepad::State s = g_reader ? g_reader->Get() : spikepad::State();
  LUA->PushNumber(s.rx);
  LUA->PushNumber(s.ry);
  LUA->PushNumber(s.lx);
  LUA->PushNumber(s.ly);
  LUA->PushNumber(double(s.buttons));
  LUA->PushNumber(s.l2);
  LUA->PushNumber(s.r2);
  LUA->PushBool(s.connected);
  return 8;
}

LUA_FUNCTION(SpikePad_Rumble) {
  double l = OptNumber(LUA, 1), r = OptNumber(LUA, 2), sec = OptNumber(LUA, 3);
  bool ok = g_reader && g_reader->Rumble(int(l + 0.5), int(r + 0.5), sec);
  LUA->PushBool(ok);
  return 1;
}

LUA_FUNCTION(SpikePad_Info) {
  spikepad::Info i = g_reader ? g_reader->GetInfo() : spikepad::Info();
  LUA->PushBool(i.connected);
  LUA->PushString(spikepad::KindName(i.kind));
  LUA->PushString(spikepad::BusName(i.bus));
  LUA->PushBool(i.canRumble);
  return 4;
}

GMOD_MODULE_OPEN() {
  if (!g_reader) {
    g_reader = new spikepad::Reader();
    g_reader->Start();
  }
  LUA->PushSpecial(SPECIAL_GLOB);
  LUA->CreateTable();
  LUA->PushCFunction(SpikePad_Poll);
  LUA->SetField(-2, "Poll");
  LUA->PushCFunction(SpikePad_Rumble);
  LUA->SetField(-2, "Rumble");
  LUA->PushCFunction(SpikePad_Info);
  LUA->SetField(-2, "Info");
  LUA->PushNumber(VERSION);
  LUA->SetField(-2, "Version");
  LUA->SetField(-2, "spikepad");
  LUA->Pop();
  return 0;
}

GMOD_MODULE_CLOSE() {
  if (g_reader) {
    g_reader->Stop();   // stops the rumble and joins the thread before the DLL can be unloaded
    delete g_reader;
    g_reader = nullptr;
  }
  return 0;
}
