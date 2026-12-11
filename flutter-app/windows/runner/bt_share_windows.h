#ifndef RUNNER_BT_SHARE_WINDOWS_H_
#define RUNNER_BT_SHARE_WINDOWS_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <condition_variable>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>
#include <vector>

class BluetoothShareWindows {
 public:
  static constexpr UINT kUiDispatchMessage = WM_USER + 201;

  BluetoothShareWindows(HWND hwnd, flutter::BinaryMessenger* messenger);
  ~BluetoothShareWindows();

  // Must be called from FlutterWindow::MessageHandler when message == kUiDispatchMessage.
  void DrainUiTasks();

  // Stops background server & disconnects before window destruction.
  void Shutdown();

 private:
  struct PendingApproval {
    std::mutex mu;
    std::condition_variable cv;
    bool resolved = false;
    bool accepted = false;
  };

  void PostToUi(std::function<void()> task);
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void HandleGetStatus(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleScanDevices(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleStartServer(
      const std::string& output_dir,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleStopServer();
  void HandleRespondIncoming(const std::string& request_id, bool accepted);
  void HandleSendFiles(
      const std::string& address,
      const std::string& sender_name,
      const std::string& sender_platform,
      const std::string& pin,
      const std::vector<std::string>& file_paths,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleSendClipboard(
      const std::string& address,
      const std::string& sender_name,
      const std::string& sender_platform,
      const std::string& pin,
      const std::string& text,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void ServerAcceptLoop(uintptr_t listen_sock, std::string output_dir);
  void HandleIncomingClient(uintptr_t client_sock, std::string output_dir);

  void EmitProgress(bool active,
                    const std::string& label,
                    int64_t bytes_transferred,
                    int64_t total_bytes,
                    double bytes_per_second,
                    int completed_files,
                    int total_files);

  HWND hwnd_ = nullptr;
  bool wsa_ready_ = false;
  std::atomic<bool> shutting_down_{false};
  std::atomic<bool> server_running_{false};
  uintptr_t listen_socket_ = static_cast<uintptr_t>(~0ULL);
  std::thread server_thread_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::mutex ui_mu_;
  std::queue<std::function<void()>> ui_tasks_;

  std::mutex approval_mu_;
  std::map<std::string, std::shared_ptr<PendingApproval>> pending_approvals_;
};

#endif  // RUNNER_BT_SHARE_WINDOWS_H_
