#include "flutter_window.h"

#include <shellapi.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayIconMessage = WM_USER + 202;
constexpr UINT kTrayIconId = 1001;
constexpr UINT_PTR kCmdTrayOpen = 41001;
constexpr UINT_PTR kCmdTrayExtract = 41002;
constexpr UINT_PTR kCmdTrayDownloads = 41003;
constexpr UINT_PTR kCmdTrayShare = 41004;
constexpr UINT_PTR kCmdTrayExit = 41009;

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  int size_needed = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                        static_cast<int>(wide.size()), nullptr,
                                        0, nullptr, nullptr);
  if (size_needed <= 0) return {};
  std::string result(size_needed, 0);
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      &result[0], size_needed, nullptr, nullptr);
  return result;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  int size_needed = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                        static_cast<int>(utf8.size()), nullptr,
                                        0);
  if (size_needed <= 0) return {};
  std::wstring result(size_needed, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &result[0], size_needed);
  return result;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  RemoveTrayIcon();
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

  // Enable native Windows Drag & Drop onto the VeloGrab window for VeloShare.
  DragAcceptFiles(GetHandle(), TRUE);
  drop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.tharusha.mediadownloader/desktop_drop",
          &flutter::StandardMethodCodec::GetInstance());

  // Register native Windows System Tray icon & channel for background execution.
  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.tharusha.mediadownloader/desktop_tray",
          &flutter::StandardMethodCodec::GetInstance());
  tray_channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        const auto& method = call.method_name();
        if (method == "showWindow") {
          RestoreFromTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "hideToTray") {
          HideToTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "exitApp") {
          result->Success(flutter::EncodableValue(true));
          ExitFromTray();
        } else if (method == "updateTooltip") {
          if (const auto* s = std::get_if<std::string>(call.arguments())) {
            UpdateTrayTooltip(Utf8ToWide(*s));
          }
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
  AddTrayIcon();

  // Register native Windows Bluetooth RFCOMM Quick Share channel.
  bt_share_ = std::make_unique<BluetoothShareWindows>(
      GetHandle(), flutter_controller_->engine()->messenger());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::AddTrayIcon() {
  if (tray_added_ || !GetHandle()) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid.uCallbackMessage = kTrayIconMessage;
  nid.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(nid.szTip, L"VeloGrab — Running in Background", _TRUNCATE);
  if (Shell_NotifyIconW(NIM_ADD, &nid)) {
    tray_added_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_ || !GetHandle()) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = kTrayIconId;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  tray_added_ = false;
}

void FlutterWindow::UpdateTrayTooltip(const std::wstring& tooltip) {
  if (!tray_added_ || !GetHandle() || tooltip.empty()) return;
  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_TIP;
  wcsncpy_s(nid.szTip, tooltip.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &nid);
}

void FlutterWindow::HideToTray() {
  if (!GetHandle()) return;
  if (!tray_added_) {
    AddTrayIcon();
  }
  ShowWindow(GetHandle(), SW_HIDE);
  if (!tray_hint_shown_ && tray_added_) {
    tray_hint_shown_ = true;
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(nid);
    nid.hWnd = GetHandle();
    nid.uID = kTrayIconId;
    nid.uFlags = NIF_INFO;
    nid.dwInfoFlags = NIIF_INFO;
    wcsncpy_s(nid.szInfoTitle, L"VeloGrab minimized to System Tray", _TRUNCATE);
    wcsncpy_s(nid.szInfo,
              L"Downloads, scheduled tasks, and Desktop Bridge continue running in the background. Right-click the tray icon to Exit.",
              _TRUNCATE);
    Shell_NotifyIconW(NIM_MODIFY, &nid);
  }
}

void FlutterWindow::RestoreFromTray() {
  if (!GetHandle()) return;
  ShowWindow(GetHandle(), SW_SHOW);
  if (IsIconic(GetHandle())) {
    ShowWindow(GetHandle(), SW_RESTORE);
  }
  SetForegroundWindow(GetHandle());
}

void FlutterWindow::ExitFromTray() {
  really_exiting_ = true;
  RemoveTrayIcon();
  if (GetHandle()) {
    DestroyWindow(GetHandle());
  }
}

void FlutterWindow::ShowTrayMenu() {
  if (!GetHandle()) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  AppendMenuW(menu, MF_STRING, kCmdTrayOpen, L"Open VeloGrab");
  SetMenuDefaultItem(menu, static_cast<UINT>(kCmdTrayOpen), FALSE);
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdTrayExtract, L"Extract Media");
  AppendMenuW(menu, MF_STRING, kCmdTrayDownloads, L"Download Center");
  AppendMenuW(menu, MF_STRING, kCmdTrayShare, L"VeloShare");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdTrayExit, L"Exit VeloGrab");

  POINT pt{};
  GetCursorPos(&pt);
  SetForegroundWindow(GetHandle());
  TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN | TPM_LEFTALIGN,
                 pt.x, pt.y, 0, GetHandle(), nullptr);
  PostMessageW(GetHandle(), WM_NULL, 0, 0);
  DestroyMenu(menu);
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (bt_share_) {
    bt_share_->Shutdown();
    bt_share_ = nullptr;
  }
  tray_channel_ = nullptr;
  drop_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == BluetoothShareWindows::kUiDispatchMessage && bt_share_) {
    bt_share_->DrainUiTasks();
    return 0;
  }

  if (message == kTrayIconMessage) {
    if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
      RestoreFromTray();
      return 0;
    }
    if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayMenu();
      return 0;
    }
  }

  if (message == WM_COMMAND) {
    UINT_PTR cmd = LOWORD(wparam);
    if (cmd == kCmdTrayOpen) {
      RestoreFromTray();
      return 0;
    }
    if (cmd == kCmdTrayExtract || cmd == kCmdTrayDownloads ||
        cmd == kCmdTrayShare) {
      RestoreFromTray();
      int target_tab = (cmd == kCmdTrayExtract)
                           ? 0
                           : (cmd == kCmdTrayDownloads ? 1 : 2);
      if (tray_channel_) {
        tray_channel_->InvokeMethod(
            "onTrayNavigate",
            std::make_unique<flutter::EncodableValue>(target_tab));
      }
      return 0;
    }
    if (cmd == kCmdTrayExit) {
      ExitFromTray();
      return 0;
    }
  }

  if (message == WM_QUERYENDSESSION || message == WM_ENDSESSION) {
    really_exiting_ = true;
  }

  if (message == WM_CLOSE && !really_exiting_ && tray_added_) {
    HideToTray();
    return 0;
  }

  if (message == WM_DROPFILES && drop_channel_) {
    HDROP hdrop = reinterpret_cast<HDROP>(wparam);
    UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
    flutter::EncodableList dropped_paths;
    for (UINT i = 0; i < count; ++i) {
      UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
      if (len > 0) {
        std::wstring buf(len + 1, L'\0');
        DragQueryFileW(hdrop, i, &buf[0], len + 1);
        buf.resize(len);
        std::string utf8 = WideToUtf8(buf);
        if (!utf8.empty()) {
          dropped_paths.emplace_back(utf8);
        }
      }
    }
    DragFinish(hdrop);
    if (!dropped_paths.empty()) {
      RestoreFromTray();
      drop_channel_->InvokeMethod(
          "onFilesDropped",
          std::make_unique<flutter::EncodableValue>(dropped_paths));
    }
    return 0;
  }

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
