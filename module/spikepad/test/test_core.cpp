// Unit tests for src/pad_core.cpp (no device needed): report decoding for every format, rumble report bytes, CRC.
// Build: module/spikepad/build.bat; run: <out>\x64\test_core.exe (exit 0 = all pass).
#include "pad_core.h"

#include <cstdio>
#include <cstring>

using namespace spikepad;

static int g_fail = 0, g_pass = 0;
#define CHECK(c)                                                         \
  do {                                                                   \
    if (c) g_pass++;                                                     \
    else { g_fail++; std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c); } \
  } while (0)

// Fill a report: data block at `base`, fields in the given order (DualSense full: lx ly rx ry l2 r2 seq b0 b1 b2).
static void Fill(uint8_t* r, size_t base, const uint8_t* f, size_t n) { std::memcpy(r + base, f, n); }

static void TestKinds() {
  CHECK(KindFromPid(0x054C, 0x0CE6) == Kind::DualSense);
  CHECK(KindFromPid(0x054C, 0x0DF2) == Kind::DualSenseEdge);
  CHECK(KindFromPid(0x054C, 0x05C4) == Kind::DS4);
  CHECK(KindFromPid(0x054C, 0x09CC) == Kind::DS4);
  CHECK(KindFromPid(0x045E, 0x0CE6) == Kind::None);
  CHECK(std::strcmp(KindName(Kind::DualSense), "dualsense") == 0);
  CHECK(std::strcmp(BusName(Bus::Bluetooth), "bt") == 0);
}

static void TestSticks() {
  CHECK(StickX(0) == -128 && StickX(128) == 0 && StickX(255) == 127);
  CHECK(StickY(0) == 127 && StickY(127) == 0 && StickY(255) == -128);   // y up, the game's 0x7F - raw
}

static void TestDualSenseUsb() {
  uint8_t r[64] = {0x01};
  // lx=0 (left), ly=255 (down), rx=255 (right), ry=0 (up), l2=200, r2=10, seq, b0 = hat N + triangle + cross,
  // b1 = L1 + R1 + create + options + L3 + R3, b2 = PS + touchpad + mute
  const uint8_t f[] = {0, 255, 255, 0, 200, 10, 7, 0x00 | 0x80 | 0x20, 0x01 | 0x02 | 0x10 | 0x20 | 0x40 | 0x80, 0x07};
  Fill(r, 1, f, sizeof(f));
  State s;
  CHECK(ParseInput(Kind::DualSense, Bus::Usb, r, sizeof(r), s));
  CHECK(s.lx == -128 && s.ly == -128 && s.rx == 127 && s.ry == 127);
  CHECK(s.l2 == 200 && s.r2 == 10);
  const uint32_t want = BTN_UP | BTN_TRIANGLE | BTN_CROSS | BTN_L1 | BTN_R1 | BTN_SELECT | BTN_START | BTN_L3 |
                        BTN_R3 | BTN_L2 | BTN_PS | BTN_TOUCHPAD | BTN_MUTE;
  CHECK(s.buttons == want);
  CHECK(s.reports == 1);
}

static void TestDualSenseBtFull() {
  uint8_t r[78] = {0x31, 0x00};
  const uint8_t f[] = {128, 128, 128, 128, 0, 255, 0, 0x08 | 0x10 | 0x40, 0x00, 0x00};   // hat none, square, circle
  Fill(r, 2, f, sizeof(f));
  State s;
  CHECK(ParseInput(Kind::DualSense, Bus::Bluetooth, r, sizeof(r), s));
  CHECK(s.lx == 0 && s.ly == -1 && s.rx == 0 && s.ry == -1);   // centre 128 -> x 0, y -1 (127 - 128)
  CHECK(s.buttons == (BTN_SQUARE | BTN_CIRCLE | BTN_R2));
}

static void TestDualSenseBtSimple() {
  uint8_t r[78] = {0x01};
  // lx ly rx ry b0 b1 b2 l2 r2: hat SW (5) + cross, R1, PS
  const uint8_t f[] = {10, 20, 30, 40, 0x05 | 0x20, 0x02, 0x01, 255, 0};
  Fill(r, 1, f, sizeof(f));
  State s;
  CHECK(ParseInput(Kind::DualSense, Bus::Bluetooth, r, sizeof(r), s));
  CHECK(s.lx == 10 - 128 && s.ly == 127 - 20 && s.rx == 30 - 128 && s.ry == 127 - 40);
  CHECK(s.buttons == (BTN_DOWN | BTN_LEFT | BTN_CROSS | BTN_R1 | BTN_PS | BTN_L2));
  CHECK(s.l2 == 255 && s.r2 == 0);
}

static void TestDs4() {
  uint8_t u[64] = {0x01};
  const uint8_t f[] = {255, 0, 0, 255, 0x02 | 0x10, 0x04 | 0x08, 0x02, 50, 150};   // hat E + square, L2/R2 bits
  Fill(u, 1, f, sizeof(f));
  State s;
  CHECK(ParseInput(Kind::DS4, Bus::Usb, u, sizeof(u), s));
  CHECK(s.lx == 127 && s.ly == 127 && s.rx == -128 && s.ry == -128);
  // L2/R2 come from the analog values (threshold 128), not the pad's own bits: 50 -> off, 150 -> on.
  CHECK(s.buttons == (BTN_RIGHT | BTN_SQUARE | BTN_R2 | BTN_TOUCHPAD));
  uint8_t b[78] = {0x11, 0xC0, 0x00};
  Fill(b, 3, f, sizeof(f));
  State s2;
  CHECK(ParseInput(Kind::DS4, Bus::Bluetooth, b, sizeof(b), s2));
  CHECK(s2.lx == s.lx && s2.ry == s.ry && s2.buttons == s.buttons);
}

static void TestRejects() {
  State s;
  s.rx = 5;
  uint8_t r[64] = {0x05};
  CHECK(!ParseInput(Kind::DualSense, Bus::Usb, r, sizeof(r), s));
  CHECK(!ParseInput(Kind::DS4, Bus::Usb, r, sizeof(r), s));
  CHECK(!ParseInput(Kind::None, Bus::Usb, r, sizeof(r), s));
  CHECK(!ParseInput(Kind::DualSense, Bus::Usb, r, 4, s));
  CHECK(s.rx == 5);   // untouched
}

static void TestCrc() {
  const char* t = "123456789";
  CHECK(Crc32(0, reinterpret_cast<const uint8_t*>(t), 9) == 0xCBF43926u);   // standard check value
}

static uint32_t Le32(const uint8_t* p) { return p[0] | (p[1] << 8) | (p[2] << 16) | (uint32_t(p[3]) << 24); }

static void TestRumbleReports() {
  uint8_t o[80];
  // DualSense USB (Windows output length 48)
  CHECK(BuildRumble(Kind::DualSense, Bus::Usb, 200, 50, 0, o, 48) == 48);
  CHECK(o[0] == 0x02 && o[1] == 0x03 && o[2] == 0 && o[3] == 50 && o[4] == 200);
  // DualSense BT: 78 bytes, seq in the high nibble, tag 0x10, CRC over 0xA2 + 74 bytes
  CHECK(BuildRumble(Kind::DualSense, Bus::Bluetooth, 255, 0, 3, o, 78) == 78);
  CHECK(o[0] == 0x31 && o[1] == 0x30 && o[2] == 0x10 && o[3] == 0x03 && o[5] == 0 && o[6] == 255);
  uint8_t hdr = 0xA2;
  uint32_t c = Crc32(Crc32(0, &hdr, 1), o, 74);
  CHECK(Le32(o + 74) == c);
  // DS4 USB 32 bytes
  CHECK(BuildRumble(Kind::DS4, Bus::Usb, 120, 1, 0, o, 32) == 32);
  CHECK(o[0] == 0x05 && o[1] == 0x01 && o[4] == 1 && o[5] == 120 && o[6] == 0);
  // DS4 BT 78 bytes
  CHECK(BuildRumble(Kind::DS4, Bus::Bluetooth, 120, 1, 0, o, 78) == 78);
  CHECK(o[0] == 0x11 && o[1] == 0xC0 && o[3] == 0x01 && o[6] == 1 && o[7] == 120);
  CHECK(Le32(o + 74) == Crc32(Crc32(0, &hdr, 1), o, 74));
  // too small / unknown
  CHECK(BuildRumble(Kind::DualSense, Bus::Usb, 1, 1, 0, o, 10) == 0);
  CHECK(BuildRumble(Kind::None, Bus::Usb, 1, 1, 0, o, 64) == 0);
  CHECK(BuildRumble(Kind::DualSense, Bus::None, 1, 1, 0, o, 64) == 0);
}

int main() {
  TestKinds();
  TestSticks();
  TestDualSenseUsb();
  TestDualSenseBtFull();
  TestDualSenseBtSimple();
  TestDs4();
  TestRejects();
  TestCrc();
  TestRumbleReports();
  std::printf("%d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
