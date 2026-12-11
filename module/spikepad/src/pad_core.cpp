#include "pad_core.h"

#include <cstring>

namespace spikepad {

Kind KindFromPid(uint16_t vid, uint16_t pid) {
  if (vid != SONY_VID) return Kind::None;
  switch (pid) {
    case 0x0CE6: return Kind::DualSense;
    case 0x0DF2: return Kind::DualSenseEdge;
    case 0x05C4:                      // DualShock 4 (first model)
    case 0x09CC:                      // DualShock 4 (second model)
    case 0x0BA0:                      // DualShock 4 USB wireless adapter
      return Kind::DS4;
    default: return Kind::None;
  }
}

const char* KindName(Kind k) {
  switch (k) {
    case Kind::DualSense: return "dualsense";
    case Kind::DualSenseEdge: return "dualsense_edge";
    case Kind::DS4: return "ds4";
    default: return "";
  }
}

const char* BusName(Bus b) {
  switch (b) {
    case Bus::Usb: return "usb";
    case Bus::Bluetooth: return "bt";
    default: return "";
  }
}

static bool IsDualSense(Kind k) { return k == Kind::DualSense || k == Kind::DualSenseEdge; }

// Shared decode once the fields are located. b0: hat (low nibble) + face buttons, b1: shoulders/sticks/menu,
// b2: PS / touchpad / mute. Same bit meaning on the DualSense and the DS4.
static void Decode(uint8_t lx, uint8_t ly, uint8_t rx, uint8_t ry, uint8_t l2, uint8_t r2,
                   uint8_t b0, uint8_t b1, uint8_t b2, bool hasMute, State& st) {
  st.lx = StickX(lx); st.ly = StickY(ly);
  st.rx = StickX(rx); st.ry = StickY(ry);
  st.l2 = l2; st.r2 = r2;
  uint32_t b = 0;
  switch (b0 & 0x0F) {              // hat: 0 = N, clockwise, 8+ = released
    case 0: b |= BTN_UP; break;
    case 1: b |= BTN_UP | BTN_RIGHT; break;
    case 2: b |= BTN_RIGHT; break;
    case 3: b |= BTN_DOWN | BTN_RIGHT; break;
    case 4: b |= BTN_DOWN; break;
    case 5: b |= BTN_DOWN | BTN_LEFT; break;
    case 6: b |= BTN_LEFT; break;
    case 7: b |= BTN_UP | BTN_LEFT; break;
    default: break;
  }
  if (b0 & 0x10) b |= BTN_SQUARE;
  if (b0 & 0x20) b |= BTN_CROSS;
  if (b0 & 0x40) b |= BTN_CIRCLE;
  if (b0 & 0x80) b |= BTN_TRIANGLE;
  if (b1 & 0x01) b |= BTN_L1;
  if (b1 & 0x02) b |= BTN_R1;
  if (b1 & 0x10) b |= BTN_SELECT;   // Create (DualSense) / Share (DS4)
  if (b1 & 0x20) b |= BTN_START;    // Options
  if (b1 & 0x40) b |= BTN_L3;
  if (b1 & 0x80) b |= BTN_R3;
  if (l2 >= TRIGGER_THRESHOLD) b |= BTN_L2;
  if (r2 >= TRIGGER_THRESHOLD) b |= BTN_R2;
  if (b2 & 0x01) b |= BTN_PS;
  if (b2 & 0x02) b |= BTN_TOUCHPAD;
  if (hasMute && (b2 & 0x04)) b |= BTN_MUTE;
  st.buttons = b;
}

bool ParseInput(Kind kind, Bus bus, const uint8_t* p, size_t len, State& st) {
  if (!p || len < 10) return false;
  const uint8_t id = p[0];
  if (IsDualSense(kind)) {
    // Full report: USB 0x01 (64 bytes, data at +1), BT 0x31 (78 bytes, data at +2). Layout from the data start:
    // lx ly rx ry l2 r2 seq b0 b1 b2.
    size_t base = 0;
    if (id == 0x01 && bus == Bus::Usb && len >= 11) base = 1;
    else if (id == 0x31 && len >= 12) base = 2;
    if (base) {
      const uint8_t* d = p + base;
      Decode(d[0], d[1], d[2], d[3], d[4], d[5], d[7], d[8], d[9], true, st);
      st.reports++;
      return true;
    }
    // Plain BT report 0x01 (before anyone switched the pad to full reports): lx ly rx ry b0 b1 b2 l2 r2.
    if (id == 0x01 && bus == Bus::Bluetooth) {
      Decode(p[1], p[2], p[3], p[4], p[8], p[9], p[5], p[6], p[7], false, st);
      st.reports++;
      return true;
    }
    return false;
  }
  if (kind == Kind::DS4) {
    // USB 0x01 and plain BT 0x01: data at +1; full BT 0x11: data at +3. Layout: lx ly rx ry b0 b1 b2 l2 r2.
    size_t base = 0;
    if (id == 0x01) base = 1;
    else if (id == 0x11 && len >= 12) base = 3;
    if (!base) return false;
    const uint8_t* d = p + base;
    Decode(d[0], d[1], d[2], d[3], d[7], d[8], d[4], d[5], d[6], false, st);
    st.reports++;
    return true;
  }
  return false;
}

uint32_t Crc32(uint32_t crc, const uint8_t* p, size_t n) {
  crc = ~crc;
  for (size_t i = 0; i < n; i++) {
    crc ^= p[i];
    for (int k = 0; k < 8; k++) crc = (crc >> 1) ^ (0xEDB88320u & (0u - (crc & 1u)));
  }
  return ~crc;
}

// BT output reports end with a CRC32 over the byte 0xA2 (HID output header) + the report minus its last 4 bytes.
static void PutBtCrc(uint8_t* out, size_t size) {
  const uint8_t hdr = 0xA2;
  uint32_t c = Crc32(0, &hdr, 1);
  c = Crc32(c, out, size - 4);
  out[size - 4] = uint8_t(c);
  out[size - 3] = uint8_t(c >> 8);
  out[size - 2] = uint8_t(c >> 16);
  out[size - 1] = uint8_t(c >> 24);
}

size_t BuildRumble(Kind kind, Bus bus, uint8_t left, uint8_t right, uint8_t seq, uint8_t* out, size_t cap) {
  if (!out) return 0;
  if (IsDualSense(kind)) {
    // Common block: valid_flag0, valid_flag1, motor_right, motor_left, ... Only "compatible vibration" +
    // "haptics select" are flagged valid, so the lightbar/LEDs/triggers Steam may have set are left alone.
    if (bus == Bus::Usb) {
      if (cap < 48) return 0;
      std::memset(out, 0, cap);
      out[0] = 0x02;
      out[1] = 0x01 | 0x02;
      out[3] = right;
      out[4] = left;
      return cap;
    }
    if (bus == Bus::Bluetooth) {
      const size_t n = 78;
      if (cap < n) return 0;
      std::memset(out, 0, cap);
      out[0] = 0x31;
      out[1] = uint8_t((seq & 0x0F) << 4);
      out[2] = 0x10;             // tag
      out[3] = 0x01 | 0x02;
      out[5] = right;
      out[6] = left;
      PutBtCrc(out, n);
      return cap;               // Windows wants the full OutputReportByteLength (78 on BT)
    }
    return 0;
  }
  if (kind == Kind::DS4) {
    // Common block: valid_flag0 (0x01 = motors only), valid_flag1, reserved, motor_right, motor_left, lightbar...
    if (bus == Bus::Usb) {
      if (cap < 32) return 0;
      std::memset(out, 0, cap);
      out[0] = 0x05;
      out[1] = 0x01;
      out[4] = right;
      out[5] = left;
      return cap;
    }
    if (bus == Bus::Bluetooth) {
      const size_t n = 78;
      if (cap < n) return 0;
      std::memset(out, 0, cap);
      out[0] = 0x11;
      out[1] = 0xC0;             // HID + CRC32 flags
      out[3] = 0x01;
      out[6] = right;
      out[7] = left;
      PutBtCrc(out, n);
      return cap;
    }
  }
  return 0;
}

}  // namespace spikepad
