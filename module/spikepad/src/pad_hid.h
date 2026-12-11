// Windows HID reader for one Sony pad (DualSense / DualSense Edge / DualShock 4, USB or Bluetooth).
// A background thread finds the pad (SetupDi + HidD_*), reads its input reports (overlapped ReadFile) and sends
// rumble output reports; the caller only copies the latest state, so nothing it calls ever blocks on the device.
// The device is opened shared (FILE_SHARE_READ | FILE_SHARE_WRITE), so Steam Input or DS4Windows can keep using it.
#pragma once
#include "pad_core.h"

namespace spikepad {

struct Info {
  bool connected = false;
  Kind kind = Kind::None;
  Bus bus = Bus::None;
  bool canRumble = false;   // opened for writing
  int inLen = 0, outLen = 0;
};

class Reader {
 public:
  Reader();
  ~Reader();
  bool Start();             // starts the thread (idempotent)
  void Stop();              // stops rumble, closes the device, joins the thread
  State Get() const;        // latest state (zeros when no pad)
  Info GetInfo() const;
  // left = strong/low-frequency motor, right = weak/high-frequency motor (0..255) for `seconds` (<= 0 stops).
  // Replaces any running rumble. Returns false when no pad can rumble right now.
  bool Rumble(int left, int right, double seconds);

  struct Impl;
 private:
  Impl* d;
};

}  // namespace spikepad
