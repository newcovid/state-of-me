#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr UINT kWmWakeExistingInstance = WM_APP + 1;
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             HANDLE wake_event,
                             bool start_hidden)
    : project_(project),
      wake_event_(wake_event),
      wake_wait_handle_(nullptr),
      start_hidden_(start_hidden) {}

FlutterWindow::~FlutterWindow() {
  if (wake_wait_handle_ != nullptr) {
    ::UnregisterWaitEx(wake_wait_handle_, INVALID_HANDLE_VALUE);
    wake_wait_handle_ = nullptr;
  }
}

VOID CALLBACK FlutterWindow::OnWakeEvent(PVOID context,
                                         BOOLEAN timer_or_wait_fired) {
  HWND hwnd = static_cast<HWND>(context);
  if (hwnd != nullptr && ::IsWindow(hwnd)) {
    ::PostMessageW(hwnd, kWmWakeExistingInstance, 0, 0);
  }
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  if (wake_event_ != nullptr) {
    ::RegisterWaitForSingleObject(&wake_wait_handle_, wake_event_, OnWakeEvent,
                                  GetHandle(), INFINITE, WT_EXECUTEDEFAULT);
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (wake_wait_handle_ != nullptr) {
    ::UnregisterWaitEx(wake_wait_handle_, INVALID_HANDLE_VALUE);
    wake_wait_handle_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case kWmWakeExistingInstance:
      if (::IsIconic(hwnd)) {
        ::ShowWindow(hwnd, SW_RESTORE);
      } else {
        ::ShowWindow(hwnd, SW_SHOW);
      }
      ::SetForegroundWindow(hwnd);
      return 0;
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
