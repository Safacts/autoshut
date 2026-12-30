#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <optional>
#include <utility>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::optional<DWORD> IdleMilliseconds() {
  LASTINPUTINFO input = {sizeof(input), 0};
  if (!GetLastInputInfo(&input)) {
    return std::nullopt;
  }
  // The input timestamp is a 32-bit tick count. Unsigned subtraction wraps
  // correctly when the system tick count crosses that boundary.
  return static_cast<DWORD>(GetTickCount64()) - input.dwTime;
}

bool WarningVisible(HWND window) {
  return window && IsWindowVisible(window) && !IsIconic(window) &&
         GetForegroundWindow() == window;
}

void HandleIdleCall(
    HWND window, const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "presentShutdownWarning") {
    if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
    ShowWindow(window, SW_SHOW);
    SetForegroundWindow(window);
    result->Success();
    return;
  }
  if (call.method_name() == "isShutdownWarningVisible") {
    result->Success(flutter::EncodableValue(WarningVisible(window)));
    return;
  }
  if (call.method_name() != "idleMilliseconds" &&
      call.method_name() != "shutdownIfStillIdle") {
    result->NotImplemented();
    return;
  }

  if (call.method_name() == "idleMilliseconds") {
    const auto idle = IdleMilliseconds();
    if (idle) {
      result->Success(flutter::EncodableValue(static_cast<int64_t>(*idle)));
    } else {
      result->Error("idle_unavailable", "GetLastInputInfo failed.");
    }
    return;
  }

  const auto* arguments = call.arguments();
  if (!arguments || (!std::holds_alternative<int32_t>(*arguments) &&
                     !std::holds_alternative<int64_t>(*arguments))) {
    result->Error("invalid_idle", "Expected a Windows idle time.");
    return;
  }
  const auto expected_idle = arguments->LongValue();
  if (expected_idle < 1000 || expected_idle > MAXDWORD) {
    result->Error("invalid_idle", "Idle time is outside the supported range.");
    return;
  }

  HANDLE token = nullptr;
  TOKEN_PRIVILEGES privileges = {};
  privileges.PrivilegeCount = 1;
  privileges.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
  if (!LookupPrivilegeValue(nullptr, SE_SHUTDOWN_NAME,
                            &privileges.Privileges[0].Luid) ||
      !OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY,
                        &token)) {
    result->Error("shutdown_failed", "Unable to open the shutdown privilege.");
    return;
  }

  TOKEN_PRIVILEGES previous = {};
  DWORD previous_size = 0;
  const BOOL adjusted = AdjustTokenPrivileges(
      token, FALSE, &privileges, sizeof(previous), &previous, &previous_size);
  if (!adjusted || GetLastError() != ERROR_SUCCESS) {
    CloseHandle(token);
    result->Error("shutdown_failed", "The shutdown privilege is unavailable.");
    return;
  }

  // Recheck immediately before requesting shutdown so input received after
  // the Flutter sample still cancels the pending shutdown.
  const auto idle = IdleMilliseconds();
  const bool still_idle = idle && WarningVisible(window) &&
                          static_cast<int64_t>(*idle) >= expected_idle;
  const bool accepted =
      still_idle && ExitWindowsEx(
                        EWX_POWEROFF,
                        SHTDN_REASON_MAJOR_APPLICATION |
                            SHTDN_REASON_MINOR_MAINTENANCE |
                            SHTDN_REASON_FLAG_PLANNED);
  AdjustTokenPrivileges(token, FALSE, &previous, 0, nullptr, nullptr);
  CloseHandle(token);

  if (!idle || (still_idle && !accepted)) {
    result->Error("shutdown_failed", "Windows rejected the shutdown request.");
  } else {
    result->Success(flutter::EncodableValue(accepted));
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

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
  idle_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "autoshut/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  idle_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleIdleCall(GetHandle(), call, std::move(result));
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (idle_channel_) {
    idle_channel_->SetMethodCallHandler(nullptr);
    idle_channel_.reset();
  }
  flutter_controller_.reset();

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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
