#ifndef RUNNER_TOAST_WINDOW_H_
#define RUNNER_TOAST_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <vector>

// The desktop toast, like the windows-app skeleton's Toast.cs: one layered
// window in the bottom-right corner of the primary screen's work area,
// always on top, never activated, fading in and out. Dart draws the card
// (lib/ui/toast.dart) and sends its pixels; this window only shows them and
// reports the mouse back (enter, leave, click with button and position).
//
// Channel "waddonsync/toast":
//   scale()                        -> primary monitor scale (1.0 = 96 dpi)
//   show({pixels, width, height})  premultiplied RGBA; fades in if hidden
//   hide()                         fades out
//   close()                        hides at once
// Events sent to Dart through "event": {type: enter|leave|click, button, x, y}
// with x, y in the image's pixels.
class ToastWindow {
 public:
  explicit ToastWindow(flutter::BinaryMessenger* messenger);
  ~ToastWindow();

 private:
  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                  LPARAM lparam);
  LRESULT Handle(UINT msg, WPARAM wparam, LPARAM lparam);
  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool EnsureWindow();
  void Show(const std::vector<uint8_t>& rgba, int width, int height);
  void StartFade(bool in);
  void Apply(BYTE alpha);
  void Send(const char* type, int button = 0, int x = 0, int y = 0);
  static double PrimaryScale();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND hwnd_ = nullptr;
  HDC mem_dc_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ old_bitmap_ = nullptr;
  int width_ = 0, height_ = 0;
  POINT pos_{0, 0};
  uint8_t* bits_ = nullptr;
  bool visible_ = false, tracking_ = false, fading_in_ = true, hand_ = false;
  double alpha_ = 0;  // 0..1
  ULONGLONG fade_from_ = 0;
  double fade_start_alpha_ = 0;
};

#endif  // RUNNER_TOAST_WINDOW_H_
