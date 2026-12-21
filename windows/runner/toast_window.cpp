#include "toast_window.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>
#include <cstring>

namespace {

constexpr wchar_t kClassName[] = L"WaddonSyncToast";
constexpr UINT_PTR kFadeTimer = 1;
constexpr ULONGLONG kFadeMs = 180;  // same as the skeleton's Toast.cs

const flutter::EncodableValue* Arg(const flutter::EncodableMap& map,
                                   const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

int IntArg(const flutter::EncodableMap& map, const char* key) {
  const auto* v = Arg(map, key);
  if (!v) return 0;
  if (const auto* i = std::get_if<int32_t>(v)) return *i;
  if (const auto* l = std::get_if<int64_t>(v)) return static_cast<int>(*l);
  return 0;
}

bool BoolArg(const flutter::EncodableMap& map, const char* key) {
  const auto* v = Arg(map, key);
  const auto* b = v ? std::get_if<bool>(v) : nullptr;
  return b && *b;
}

}  // namespace

ToastWindow::ToastWindow(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "waddonsync/toast",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });
}

ToastWindow::~ToastWindow() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  if (hwnd_) DestroyWindow(hwnd_);
  if (mem_dc_) {
    if (old_bitmap_) SelectObject(mem_dc_, old_bitmap_);
    DeleteDC(mem_dc_);
  }
  if (bitmap_) DeleteObject(bitmap_);
}

double ToastWindow::PrimaryScale() {
  HMONITOR primary = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  UINT dpi = FlutterDesktopGetDpiForMonitor(primary);
  return dpi ? dpi / 96.0 : 1.0;
}

void ToastWindow::HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& name = call.method_name();
  if (name == "scale") {
    result->Success(flutter::EncodableValue(PrimaryScale()));
  } else if (name == "show") {
    const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!map) return result->Error("args", "show needs a map");
    const auto* px = Arg(*map, "pixels");
    const auto* bytes = px ? std::get_if<std::vector<uint8_t>>(px) : nullptr;
    int w = IntArg(*map, "width"), h = IntArg(*map, "height");
    if (!bytes || w <= 0 || h <= 0 ||
        bytes->size() < static_cast<size_t>(w) * h * 4) {
      return result->Error("args", "bad pixels");
    }
    hand_ = BoolArg(*map, "hand");
    Show(*bytes, w, h);
    result->Success();
  } else if (name == "hide") {
    if (visible_) StartFade(false);
    result->Success();
  } else if (name == "close") {
    if (hwnd_) {
      KillTimer(hwnd_, kFadeTimer);
      ShowWindow(hwnd_, SW_HIDE);
    }
    visible_ = false;
    tracking_ = false;
    alpha_ = 0;
    result->Success();
  } else {
    result->NotImplemented();
  }
}

bool ToastWindow::EnsureWindow() {
  if (hwnd_) return true;
  HINSTANCE instance = GetModuleHandle(nullptr);
  WNDCLASSEXW wc{sizeof(wc)};
  if (!GetClassInfoExW(instance, kClassName, &wc)) {
    wc = WNDCLASSEXW{sizeof(wc)};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.lpszClassName = kClassName;
    RegisterClassExW(&wc);
  }
  // Layered, on top, no taskbar button, never activated.
  hwnd_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kClassName, L"WaddonSync notification", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
      instance, this);
  return hwnd_ != nullptr;
}

void ToastWindow::Show(const std::vector<uint8_t>& rgba, int width,
                       int height) {
  if (!EnsureWindow()) return;
  if (!mem_dc_) mem_dc_ = CreateCompatibleDC(nullptr);
  if (width != width_ || height != height_ || !bitmap_) {
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = width;
    bi.bmiHeader.biHeight = -height;  // top-down
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP bmp =
        CreateDIBSection(mem_dc_, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bmp) return;
    HGDIOBJ prev = SelectObject(mem_dc_, bmp);
    if (!old_bitmap_) old_bitmap_ = prev;
    if (bitmap_) DeleteObject(bitmap_);
    bitmap_ = bmp;
    bits_ = static_cast<uint8_t*>(bits);
    width_ = width;
    height_ = height;
  }
  // Flutter gives premultiplied RGBA; GDI wants premultiplied BGRA.
  const uint8_t* src = rgba.data();
  uint8_t* dst = bits_;
  const size_t n = static_cast<size_t>(width) * height;
  for (size_t i = 0; i < n; ++i, src += 4, dst += 4) {
    dst[0] = src[2];
    dst[1] = src[1];
    dst[2] = src[0];
    dst[3] = src[3];
  }
  // Flush with the bottom-right corner of the primary work area: the card
  // inside the image keeps its own margin (its shadow is drawn there).
  RECT wa{};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &wa, 0);
  pos_ = POINT{wa.right - width, wa.bottom - height};

  if (!visible_) {
    alpha_ = 0;
    Apply(0);
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    visible_ = true;
    StartFade(true);
  } else {
    if (!fading_in_) StartFade(true);  // back from a fade-out
    Apply(static_cast<BYTE>(alpha_ * 255));
  }
}

void ToastWindow::StartFade(bool in) {
  fading_in_ = in;
  fade_from_ = GetTickCount64();
  fade_start_alpha_ = alpha_;
  SetTimer(hwnd_, kFadeTimer, 15, nullptr);
}

void ToastWindow::Apply(BYTE alpha) {
  if (!hwnd_ || !mem_dc_) return;
  SIZE size{width_, height_};
  POINT origin{0, 0};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, alpha, AC_SRC_ALPHA};
  UpdateLayeredWindow(hwnd_, nullptr, &pos_, &size, mem_dc_, &origin, 0,
                      &blend, ULW_ALPHA);
}

void ToastWindow::Send(const char* type, int button, int x, int y) {
  flutter::EncodableMap map{
      {flutter::EncodableValue("type"), flutter::EncodableValue(type)},
      {flutter::EncodableValue("button"), flutter::EncodableValue(button)},
      {flutter::EncodableValue("x"), flutter::EncodableValue(x)},
      {flutter::EncodableValue("y"), flutter::EncodableValue(y)},
  };
  channel_->InvokeMethod(
      "event", std::make_unique<flutter::EncodableValue>(std::move(map)));
}

LRESULT CALLBACK ToastWindow::WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                      LPARAM lparam) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(hwnd, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
  }
  auto* self =
      reinterpret_cast<ToastWindow*>(GetWindowLongPtr(hwnd, GWLP_USERDATA));
  if (self && self->hwnd_ == hwnd) return self->Handle(msg, wparam, lparam);
  return DefWindowProc(hwnd, msg, wparam, lparam);
}

LRESULT ToastWindow::Handle(UINT msg, WPARAM wparam, LPARAM lparam) {
  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_SETCURSOR:
      SetCursor(LoadCursor(nullptr, hand_ ? IDC_HAND : IDC_ARROW));
      return TRUE;
    case WM_MOUSEMOVE: {
      if (!tracking_) {
        TRACKMOUSEEVENT tme{sizeof(tme), TME_LEAVE, hwnd_, 0};
        TrackMouseEvent(&tme);
        tracking_ = true;
        Send("enter");
      }
      Send("move", 0, GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
      return 0;
    }
    case WM_MOUSELEAVE:
      tracking_ = false;
      Send("leave");
      return 0;
    case WM_LBUTTONUP:
    case WM_RBUTTONUP:
    case WM_MBUTTONUP: {
      int button = msg == WM_LBUTTONUP ? 1 : msg == WM_RBUTTONUP ? 2 : 3;
      Send("click", button, GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam));
      return 0;
    }
    case WM_TIMER: {
      if (wparam != kFadeTimer) break;
      double t = std::min(1.0, (GetTickCount64() - fade_from_) /
                                   static_cast<double>(kFadeMs));
      alpha_ = fading_in_ ? fade_start_alpha_ + (1 - fade_start_alpha_) * t
                          : fade_start_alpha_ * (1 - t);
      Apply(static_cast<BYTE>(alpha_ * 255));
      if (t >= 1) {
        KillTimer(hwnd_, kFadeTimer);
        if (!fading_in_) {
          ShowWindow(hwnd_, SW_HIDE);
          visible_ = false;
          tracking_ = false;
          Send("hidden");
        }
      }
      return 0;
    }
  }
  return DefWindowProc(hwnd_, msg, wparam, lparam);
}
