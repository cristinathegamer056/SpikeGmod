#include "pad_hid.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <setupapi.h>
#include <hidsdi.h>
#include <hidpi.h>

#include <cstring>
#include <string>
#include <vector>

namespace spikepad {

static const DWORD RESCAN_MS = 2000;          // look for a pad this often while none is open
static const DWORD LOOP_MS = 8;               // rumble start/stop resolution while a pad is open
static const DWORD WRITE_TIMEOUT_MS = 100;
static const double MAX_RUMBLE_S = 5.0;       // safety cap per Rumble() call

struct Reader::Impl {
  mutable SRWLOCK lock = SRWLOCK_INIT;
  State state;
  Info info;
  // rumble request (under lock)
  uint8_t reqLeft = 0, reqRight = 0;
  ULONGLONG reqUntil = 0;
  // thread
  HANDLE thread = nullptr;
  HANDLE stopEv = nullptr, wakeEv = nullptr;
  // device (thread only)
  HANDLE dev = INVALID_HANDLE_VALUE;
  Kind kind = Kind::None;
  Bus bus = Bus::None;
  bool writable = false;
  int inLen = 0, outLen = 0;
  uint8_t sentLeft = 0, sentRight = 0;
  uint8_t seq = 0;
  HANDLE readEv = nullptr, writeEv = nullptr;

  static DWORD WINAPI ThreadMain(LPVOID p) { static_cast<Impl*>(p)->Run(); return 0; }

  void Publish(const State& s, const Info& i) {
    AcquireSRWLockExclusive(&lock);
    state = s;
    info = i;
    ReleaseSRWLockExclusive(&lock);
  }

  bool TryOpen(const wchar_t* path) {
    HANDLE probe = CreateFileW(path, 0, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
    if (probe == INVALID_HANDLE_VALUE) return false;
    HIDD_ATTRIBUTES attr;
    attr.Size = sizeof(attr);
    Kind k = Kind::None;
    if (HidD_GetAttributes(probe, &attr)) k = KindFromPid(attr.VendorID, attr.ProductID);
    int inLen_ = 0, outLen_ = 0;
    bool gamepad = false;
    if (k != Kind::None) {
      PHIDP_PREPARSED_DATA pp = nullptr;
      if (HidD_GetPreparsedData(probe, &pp)) {
        HIDP_CAPS caps;
        if (HidP_GetCaps(pp, &caps) == HIDP_STATUS_SUCCESS) {
          gamepad = caps.UsagePage == 0x01 && caps.Usage == 0x05;   // Generic Desktop / Game Pad collection
          inLen_ = caps.InputReportByteLength;
          outLen_ = caps.OutputReportByteLength;
        }
        HidD_FreePreparsedData(pp);
      }
    }
    CloseHandle(probe);
    if (k == Kind::None || !gamepad || inLen_ < 10) return false;

    HANDLE h = CreateFileW(path, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                           OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
    bool w = true;
    if (h == INVALID_HANDLE_VALUE) {
      w = false;   // someone holds it without write sharing: read only, no rumble
      h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                      FILE_FLAG_OVERLAPPED, nullptr);
    }
    if (h == INVALID_HANDLE_VALUE) return false;
    dev = h;
    kind = k;
    inLen = inLen_;
    outLen = outLen_;
    bus = (inLen_ == 64) ? Bus::Usb : Bus::Bluetooth;   // USB input reports are 64 bytes, BT ones longer
    writable = w && outLen_ > 0;
    sentLeft = sentRight = 0;
    return true;
  }

  bool Scan() {
    GUID g;
    HidD_GetHidGuid(&g);
    HDEVINFO set = SetupDiGetClassDevsW(&g, nullptr, nullptr, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) return false;
    bool found = false;
    SP_DEVICE_INTERFACE_DATA ifd;
    ifd.cbSize = sizeof(ifd);
    for (DWORD i = 0; !found && SetupDiEnumDeviceInterfaces(set, nullptr, &g, i, &ifd); i++) {
      DWORD need = 0;
      SetupDiGetDeviceInterfaceDetailW(set, &ifd, nullptr, 0, &need, nullptr);
      if (need == 0) continue;
      std::vector<uint8_t> mem(need);
      auto* det = reinterpret_cast<SP_DEVICE_INTERFACE_DETAIL_DATA_W*>(mem.data());
      det->cbSize = sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W);
      if (!SetupDiGetDeviceInterfaceDetailW(set, &ifd, det, need, nullptr, nullptr)) continue;
      // Cheap filter before opening: Sony's vendor id in the path.
      std::wstring path(det->DevicePath);
      for (auto& c : path) c = (wchar_t)towlower(c);
      if (path.find(L"054c") == std::wstring::npos) continue;
      found = TryOpen(det->DevicePath);
    }
    SetupDiDestroyDeviceInfoList(set);
    return found;
  }

  Info MakeInfo() const {
    Info i;
    i.connected = dev != INVALID_HANDLE_VALUE;
    i.kind = kind;
    i.bus = bus;
    i.canRumble = writable;
    i.inLen = inLen;
    i.outLen = outLen;
    return i;
  }

  bool Write(uint8_t left, uint8_t right) {
    if (!writable) return false;
    std::vector<uint8_t> out(outLen > 0 ? outLen : 0);
    if (out.empty()) return false;
    size_t n = BuildRumble(kind, bus, left, right, seq, out.data(), out.size());
    seq = uint8_t((seq + 1) & 0x0F);
    if (n == 0) return false;
    OVERLAPPED ov = {};
    ResetEvent(writeEv);
    ov.hEvent = writeEv;
    DWORD done = 0;
    bool ok = WriteFile(dev, out.data(), DWORD(n), nullptr, &ov) != 0;
    if (!ok && GetLastError() == ERROR_IO_PENDING) {
      if (WaitForSingleObject(writeEv, WRITE_TIMEOUT_MS) == WAIT_OBJECT_0) {
        ok = GetOverlappedResult(dev, &ov, &done, FALSE) != 0;
      } else {
        CancelIoEx(dev, &ov);
        GetOverlappedResult(dev, &ov, &done, TRUE);
        ok = false;
      }
    } else if (ok) {
      GetOverlappedResult(dev, &ov, &done, TRUE);
    }
    if (!ok) ok = HidD_SetOutputReport(dev, out.data(), ULONG(n)) != 0;   // some BT stacks want the IOCTL
    return ok;
  }

  void Close() {
    if (dev != INVALID_HANDLE_VALUE) {
      if (sentLeft || sentRight) Write(0, 0);
      CloseHandle(dev);
    }
    dev = INVALID_HANDLE_VALUE;
    kind = Kind::None;
    bus = Bus::None;
    writable = false;
    inLen = outLen = 0;
    sentLeft = sentRight = 0;
    Publish(State(), Info());
  }

  void UpdateRumble() {
    AcquireSRWLockShared(&lock);
    uint8_t l = reqLeft, r = reqRight;
    ULONGLONG until = reqUntil;
    ReleaseSRWLockShared(&lock);
    if (GetTickCount64() >= until) l = r = 0;
    if (l == sentLeft && r == sentRight) return;
    if (Write(l, r)) { sentLeft = l; sentRight = r; }
    else if (l == 0 && r == 0) { sentLeft = sentRight = 0; }   // nothing to stop if the write failed anyway
  }

  // One open device: read reports until it goes away or we are told to stop. Returns false on stop.
  bool Pump() {
    std::vector<uint8_t> buf(inLen);
    State st;
    st.connected = true;
    Publish(st, MakeInfo());
    OVERLAPPED ov = {};
    ov.hEvent = readEv;
    bool pending = false;
    for (;;) {
      if (!pending) {
        ResetEvent(readEv);
        if (!ReadFile(dev, buf.data(), DWORD(buf.size()), nullptr, &ov) && GetLastError() != ERROR_IO_PENDING) {
          Close();
          return true;
        }
        pending = true;
      }
      HANDLE evs[3] = {readEv, stopEv, wakeEv};
      DWORD r = WaitForMultipleObjects(3, evs, FALSE, LOOP_MS);
      if (r == WAIT_OBJECT_0 + 1) {
        CancelIoEx(dev, &ov);
        DWORD n = 0;
        GetOverlappedResult(dev, &ov, &n, TRUE);
        Close();
        return false;
      }
      if (r == WAIT_OBJECT_0) {
        DWORD n = 0;
        pending = false;
        if (!GetOverlappedResult(dev, &ov, &n, FALSE)) { Close(); return true; }   // unplugged / BT lost
        if (ParseInput(kind, bus, buf.data(), n, st)) {
          AcquireSRWLockExclusive(&lock);
          state = st;
          ReleaseSRWLockExclusive(&lock);
        }
      }
      UpdateRumble();
    }
  }

  void Run() {
    for (;;) {
      if (Scan()) {
        if (!Pump()) return;
        continue;
      }
      // Only the stop event here: Rumble() calls must not trigger a device scan each.
      if (WaitForSingleObject(stopEv, RESCAN_MS) == WAIT_OBJECT_0) return;
    }
  }
};

Reader::Reader() : d(new Impl) {}
Reader::~Reader() { Stop(); delete d; }

bool Reader::Start() {
  if (d->thread) return true;
  d->stopEv = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  d->wakeEv = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  d->readEv = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  d->writeEv = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!d->stopEv || !d->wakeEv || !d->readEv || !d->writeEv) return false;
  d->thread = CreateThread(nullptr, 0, &Impl::ThreadMain, d, 0, nullptr);
  return d->thread != nullptr;
}

void Reader::Stop() {
  if (d->thread) {
    {
      AcquireSRWLockExclusive(&d->lock);
      d->reqLeft = d->reqRight = 0;
      d->reqUntil = 0;
      ReleaseSRWLockExclusive(&d->lock);
    }
    SetEvent(d->stopEv);
    WaitForSingleObject(d->thread, 3000);
    CloseHandle(d->thread);
    d->thread = nullptr;
  }
  for (HANDLE* h : {&d->stopEv, &d->wakeEv, &d->readEv, &d->writeEv}) {
    if (*h) { CloseHandle(*h); *h = nullptr; }
  }
}

State Reader::Get() const {
  AcquireSRWLockShared(&d->lock);
  State s = d->state;
  ReleaseSRWLockShared(&d->lock);
  return s;
}

Info Reader::GetInfo() const {
  AcquireSRWLockShared(&d->lock);
  Info i = d->info;
  ReleaseSRWLockShared(&d->lock);
  return i;
}

bool Reader::Rumble(int left, int right, double seconds) {
  auto clamp = [](int v) { return uint8_t(v < 0 ? 0 : v > 255 ? 255 : v); };
  if (!(seconds == seconds) || seconds < 0) seconds = 0;   // NaN / negative -> stop
  if (seconds > MAX_RUMBLE_S) seconds = MAX_RUMBLE_S;
  AcquireSRWLockExclusive(&d->lock);
  bool can = d->info.connected && d->info.canRumble;
  d->reqLeft = clamp(left);
  d->reqRight = clamp(right);
  d->reqUntil = GetTickCount64() + ULONGLONG(seconds * 1000.0 + 0.5);
  ReleaseSRWLockExclusive(&d->lock);
  if (d->wakeEv) SetEvent(d->wakeEv);
  return can;
}

}  // namespace spikepad
