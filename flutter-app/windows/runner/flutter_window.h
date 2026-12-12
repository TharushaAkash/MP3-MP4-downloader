#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

#include "bt_share_windows.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void AddTrayIcon();
  void RemoveTrayIcon();
  void UpdateTrayTooltip(const std::wstring& tooltip);
  void ShowTrayMenu();
  void HideToTray();
  void RestoreFromTray();
  void ExitFromTray();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native Win32 Drag & Drop channel for VeloShare.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;

  // Native Win32 System Tray channel for background tasks.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> tray_channel_;

  // Native Win32 Bluetooth RFCOMM channel for VeloShare Quick Radar.
  std::unique_ptr<BluetoothShareWindows> bt_share_;

  bool tray_added_ = false;
  bool tray_hint_shown_ = false;
  bool really_exiting_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
