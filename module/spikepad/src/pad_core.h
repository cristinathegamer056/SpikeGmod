// Pure report parsing / building for Sony pads (no Windows, no GMod): unit-tested by test/test_core.cpp.
// Report layouts: PUBLIC INFO (Linux drivers/hid/hid-playstation.c, the DualSense/DS4 report structs), checked
// against nothing in this repo until a pad is read with the harness (test/harness.cpp).
#pragma once
#include <cstddef>
#include <cstdint>

namespace spikepad {

enum class Kind : int { None = 0, DualSense = 1, DualSenseEdge = 2, DS4 = 3 };
enum class Bus : int { None = 0, Usb = 1, Bluetooth = 2 };

const uint16_t SONY_VID = 0x054C;
Kind KindFromPid(uint16_t vid, uint16_t pid);
const char* KindName(Kind k);
const char* BusName(Bus b);

// Ape Escape's pad bits (research/NOTES.md "Controls (vanilla)", EXE: game pad block 0x800E5320 +0x158).
enum : uint32_t {
  BTN_L2 = 0x1, BTN_R2 = 0x2, BTN_L1 = 0x4, BTN_R1 = 0x8,
  BTN_TRIANGLE = 0x10, BTN_CIRCLE = 0x20, BTN_CROSS = 0x40, BTN_SQUARE = 0x80,
  BTN_SELECT = 0x100, BTN_L3 = 0x200, BTN_R3 = 0x400, BTN_START = 0x800,
  BTN_UP = 0x1000, BTN_RIGHT = 0x2000, BTN_DOWN = 0x4000, BTN_LEFT = 0x8000,
  // Extras (no PS1 equivalent): PS button, touchpad click, DualSense mute button.
  BTN_PS = 0x10000, BTN_TOUCHPAD = 0x20000, BTN_MUTE = 0x40000,
};

// L2/R2 count as pressed from this analog value on (0..255). GUESS: 50 % (docs/controls_study.md 6A).
const int TRIGGER_THRESHOLD = 128;

struct State {
  bool connected = false;
  int rx = 0, ry = 0, lx = 0, ly = 0;   // -128..127, x right, y UP (the game's ring convention)
  int l2 = 0, r2 = 0;                   // analog triggers 0..255
  uint32_t buttons = 0;                 // BTN_* bits
  uint32_t reports = 0;                 // input reports parsed since connect (for the harness)
};

// Stick byte (0..255, y grows DOWN on the pad) -> stick unit. x: raw - 128; y: 127 - raw (the game's 0x7F - raw).
inline int StickX(uint8_t raw) { return int(raw) - 128; }
inline int StickY(uint8_t raw) { return 127 - int(raw); }

// Decode one input report (buf[0] = report id) into st. `bus` is what the device was opened as (the plain BT report
// 0x01 and the USB report 0x01 share an id). Returns false (st untouched) for reports it does not know.
bool ParseInput(Kind kind, Bus bus, const uint8_t* buf, size_t len, State& st);

// Build the rumble output report into out (zeroed, outCap bytes; on Windows outCap must be the device's
// OutputReportByteLength). left = strong low-frequency motor, right = weak high-frequency motor, 0..255.
// `seq` is the BT sequence counter (0..15). Returns the number of bytes to send (0 = cannot build).
size_t BuildRumble(Kind kind, Bus bus, uint8_t left, uint8_t right, uint8_t seq, uint8_t* out, size_t outCap);

uint32_t Crc32(uint32_t crc, const uint8_t* p, size_t n);   // zlib crc32 (pass 0 to start)

}  // namespace spikepad
