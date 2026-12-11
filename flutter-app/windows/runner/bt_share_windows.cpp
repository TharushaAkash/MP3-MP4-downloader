#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <winsock2.h>
#include <ws2bth.h>
#include <bluetoothapis.h>

#include "bt_share_windows.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace {

// Matches Android BluetoothShareManager UUID: 8e3d5a91-4b2c-4f6d-9c1e-7a2f5b8d0e41
const GUID kVeloShareServiceGuid = {
    0x8e3d5a91,
    0x4b2c,
    0x4f6d,
    {0x9c, 0x1e, 0x7a, 0x2f, 0x5b, 0x8d, 0x0e, 0x41}};

constexpr uint32_t kMaxFrameBytes = 512 * 1024;
constexpr size_t kChunkSize = 64 * 1024;

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  int needed = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                   static_cast<int>(wide.size()), nullptr, 0,
                                   nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      &out[0], needed, nullptr, nullptr);
  return out;
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  int needed = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                   static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &out[0], needed);
  return out;
}

std::string FormatBtAddr(BTH_ADDR addr) {
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%02X:%02X:%02X:%02X:%02X:%02X",
                static_cast<unsigned>((addr >> 40) & 0xFF),
                static_cast<unsigned>((addr >> 32) & 0xFF),
                static_cast<unsigned>((addr >> 24) & 0xFF),
                static_cast<unsigned>((addr >> 16) & 0xFF),
                static_cast<unsigned>((addr >> 8) & 0xFF),
                static_cast<unsigned>(addr & 0xFF));
  return std::string(buf);
}

bool ParseBtAddr(const std::string& mac, BTH_ADDR* out) {
  unsigned b[6] = {0};
  if (sscanf_s(mac.c_str(), "%2x:%2x:%2x:%2x:%2x:%2x", &b[0], &b[1], &b[2],
               &b[3], &b[4], &b[5]) != 6) {
    return false;
  }
  BTH_ADDR val = 0;
  for (int i = 0; i < 6; ++i) {
    val = (val << 8) | static_cast<BTH_ADDR>(b[i] & 0xFF);
  }
  *out = val;
  return true;
}

std::string JsonEscape(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 8);
  for (unsigned char c : s) {
    switch (c) {
      case '"':
        out += "\\\"";
        break;
      case '\\':
        out += "\\\\";
        break;
      case '\b':
        out += "\\b";
        break;
      case '\f':
        out += "\\f";
        break;
      case '\n':
        out += "\\n";
        break;
      case '\r':
        out += "\\r";
        break;
      case '\t':
        out += "\\t";
        break;
      default:
        if (c < 0x20) {
          char hex[8];
          std::snprintf(hex, sizeof(hex), "\\u%04x", static_cast<unsigned>(c));
          out += hex;
        } else {
          out.push_back(static_cast<char>(c));
        }
        break;
    }
  }
  return out;
}

bool SkipWs(const std::string& s, size_t& pos) {
  while (pos < s.size() &&
         (s[pos] == ' ' || s[pos] == '\t' || s[pos] == '\r' || s[pos] == '\n')) {
    ++pos;
  }
  return pos < s.size();
}

bool ParseJsonStringAt(const std::string& s, size_t& pos, std::string& out) {
  if (pos >= s.size() || s[pos] != '"') return false;
  ++pos;
  out.clear();
  while (pos < s.size()) {
    char c = s[pos++];
    if (c == '"') return true;
    if (c == '\\' && pos < s.size()) {
      char esc = s[pos++];
      switch (esc) {
        case '"':
          out.push_back('"');
          break;
        case '\\':
          out.push_back('\\');
          break;
        case '/':
          out.push_back('/');
          break;
        case 'b':
          out.push_back('\b');
          break;
        case 'f':
          out.push_back('\f');
          break;
        case 'n':
          out.push_back('\n');
          break;
        case 'r':
          out.push_back('\r');
          break;
        case 't':
          out.push_back('\t');
          break;
        case 'u': {
          if (pos + 4 <= s.size()) {
            unsigned code = 0;
            sscanf_s(s.substr(pos, 4).c_str(), "%4x", &code);
            pos += 4;
            if (code < 0x80) {
              out.push_back(static_cast<char>(code));
            } else if (code < 0x800) {
              out.push_back(static_cast<char>(0xC0 | (code >> 6)));
              out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
            } else {
              out.push_back(static_cast<char>(0xE0 | (code >> 12)));
              out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3F)));
              out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
            }
          }
          break;
        }
        default:
          out.push_back(esc);
          break;
      }
    } else {
      out.push_back(c);
    }
  }
  return false;
}

bool FindJsonKey(const std::string& json, const std::string& key, size_t start,
                 size_t* value_pos) {
  std::string needle = "\"" + key + "\"";
  size_t idx = json.find(needle, start);
  while (idx != std::string::npos) {
    size_t p = idx + needle.size();
    SkipWs(json, p);
    if (p < json.size() && json[p] == ':') {
      ++p;
      SkipWs(json, p);
      *value_pos = p;
      return true;
    }
    idx = json.find(needle, idx + needle.size());
  }
  return false;
}

std::string ExtractJsonString(const std::string& json, const std::string& key,
                              const std::string& fallback = "") {
  size_t pos = 0;
  if (!FindJsonKey(json, key, 0, &pos)) return fallback;
  std::string val;
  if (ParseJsonStringAt(json, pos, val)) return val;
  return fallback;
}

bool ExtractJsonBool(const std::string& json, const std::string& key,
                     bool fallback = false) {
  size_t pos = 0;
  if (!FindJsonKey(json, key, 0, &pos)) return fallback;
  if (json.compare(pos, 4, "true") == 0) return true;
  if (json.compare(pos, 5, "false") == 0) return false;
  return fallback;
}

struct FileMeta {
  std::string name;
  int64_t size = 0;
};

std::vector<FileMeta> ExtractFilesArray(const std::string& json) {
  std::vector<FileMeta> out;
  size_t pos = 0;
  if (!FindJsonKey(json, "files", 0, &pos) || pos >= json.size() ||
      json[pos] != '[') {
    return out;
  }
  size_t end_arr = json.find(']', pos);
  if (end_arr == std::string::npos) return out;
  size_t cur = pos + 1;
  while (cur < end_arr) {
    size_t obj_start = json.find('{', cur);
    if (obj_start == std::string::npos || obj_start >= end_arr) break;
    size_t obj_end = json.find('}', obj_start);
    if (obj_end == std::string::npos || obj_end > end_arr) break;
    std::string obj = json.substr(obj_start, obj_end - obj_start + 1);
    FileMeta fm;
    fm.name = ExtractJsonString(obj, "name", "file.bin");
    size_t sz_pos = 0;
    if (FindJsonKey(obj, "size", 0, &sz_pos)) {
      fm.size = std::strtoll(obj.c_str() + sz_pos, nullptr, 10);
      if (fm.size < 0) fm.size = 0;
    }
    out.push_back(fm);
    cur = obj_end + 1;
  }
  return out;
}

bool RecvAll(SOCKET s, char* buf, size_t len) {
  size_t done = 0;
  while (done < len) {
    int n = recv(s, buf + done, static_cast<int>(len - done), 0);
    if (n <= 0) return false;
    done += static_cast<size_t>(n);
  }
  return true;
}

bool SendAll(SOCKET s, const char* buf, size_t len) {
  size_t done = 0;
  while (done < len) {
    int n = send(s, buf + done, static_cast<int>(len - done), 0);
    if (n <= 0) return false;
    done += static_cast<size_t>(n);
  }
  return true;
}

bool SendJsonFrame(SOCKET s, const std::string& json) {
  uint32_t len = static_cast<uint32_t>(json.size());
  unsigned char hdr[4] = {
      static_cast<unsigned char>((len >> 24) & 0xFF),
      static_cast<unsigned char>((len >> 16) & 0xFF),
      static_cast<unsigned char>((len >> 8) & 0xFF),
      static_cast<unsigned char>(len & 0xFF),
  };
  return SendAll(s, reinterpret_cast<const char*>(hdr), 4) &&
         SendAll(s, json.data(), json.size());
}

bool RecvJsonFrame(SOCKET s, std::string& out) {
  unsigned char hdr[4] = {0};
  if (!RecvAll(s, reinterpret_cast<char*>(hdr), 4)) return false;
  uint32_t len = (static_cast<uint32_t>(hdr[0]) << 24) |
                 (static_cast<uint32_t>(hdr[1]) << 16) |
                 (static_cast<uint32_t>(hdr[2]) << 8) |
                 static_cast<uint32_t>(hdr[3]);
  if (len == 0 || len > kMaxFrameBytes) return false;
  out.resize(len);
  return RecvAll(s, &out[0], len);
}

std::string SanitizeFilename(const std::string& raw) {
  std::filesystem::path p(Utf8ToWide(raw));
  std::string base = WideToUtf8(p.filename().wstring());
  for (char& c : base) {
    if (c == '\\' || c == '/' || c == ':' || c == '*' || c == '?' ||
        c == '"' || c == '<' || c == '>' || c == '|' ||
        static_cast<unsigned char>(c) < 0x20) {
      c = '_';
    }
  }
  if (base.empty() || base == "." || base == "..") {
    return "VeloShare_bt.bin";
  }
  return base;
}

std::filesystem::path ResolveUniquePath(const std::filesystem::path& dir,
                                        const std::string& safe_name) {
  std::filesystem::path candidate = dir / Utf8ToWide(safe_name);
  if (!std::filesystem::exists(candidate)) return candidate;
  std::filesystem::path p_name(Utf8ToWide(safe_name));
  std::wstring stem = p_name.stem().wstring();
  std::wstring ext = p_name.extension().wstring();
  for (int i = 1; i <= 999; ++i) {
    candidate = dir / (stem + L" (" + std::to_wstring(i) + L")" + ext);
    if (!std::filesystem::exists(candidate)) return candidate;
  }
  auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::system_clock::now().time_since_epoch())
                .count();
  return dir / (stem + L"_" + std::to_wstring(ms) + ext);
}

std::string GetStringArg(const flutter::EncodableMap& map,
                         const std::string& key,
                         const std::string& fallback = "") {
  auto it = map.find(flutter::EncodableValue(key));
  if (it != map.end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) {
      return *s;
    }
  }
  return fallback;
}

}  // namespace

BluetoothShareWindows::BluetoothShareWindows(
    HWND hwnd,
    flutter::BinaryMessenger* messenger)
    : hwnd_(hwnd) {
  WSADATA wsa{};
  if (WSAStartup(MAKEWORD(2, 2), &wsa) == 0) {
    wsa_ready_ = true;
  }

  channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.tharusha.mediadownloader/bt_share",
          &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

BluetoothShareWindows::~BluetoothShareWindows() {
  Shutdown();
  if (wsa_ready_) {
    WSACleanup();
    wsa_ready_ = false;
  }
}

void BluetoothShareWindows::Shutdown() {
  shutting_down_ = true;
  HandleStopServer();
  channel_ = nullptr;
}

void BluetoothShareWindows::PostToUi(std::function<void()> task) {
  if (shutting_down_) return;
  {
    std::lock_guard<std::mutex> lock(ui_mu_);
    ui_tasks_.push(std::move(task));
  }
  if (hwnd_) {
    PostMessageW(hwnd_, kUiDispatchMessage, 0, 0);
  }
}

void BluetoothShareWindows::DrainUiTasks() {
  std::queue<std::function<void()>> local;
  {
    std::lock_guard<std::mutex> lock(ui_mu_);
    std::swap(local, ui_tasks_);
  }
  while (!local.empty()) {
    auto fn = std::move(local.front());
    local.pop();
    if (fn && !shutting_down_) {
      fn();
    }
  }
}

void BluetoothShareWindows::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  if (method == "getStatus") {
    HandleGetStatus(std::move(result));
    return;
  }
  if (method == "scanDevices") {
    HandleScanDevices(std::move(result));
    return;
  }
  if (method == "stopServer") {
    HandleStopServer();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (!args) {
    result->Error("INVALID_ARGS", "Map arguments required");
    return;
  }

  if (method == "startServer") {
    HandleStartServer(GetStringArg(*args, "outputDir"), std::move(result));
    return;
  }
  if (method == "respondIncoming") {
    std::string req_id = GetStringArg(*args, "requestId");
    bool accepted = false;
    auto it = args->find(flutter::EncodableValue("accepted"));
    if (it != args->end()) {
      if (const auto* b = std::get_if<bool>(&it->second)) accepted = *b;
    }
    HandleRespondIncoming(req_id, accepted);
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "sendFiles") {
    std::vector<std::string> paths;
    auto it = args->find(flutter::EncodableValue("filePaths"));
    if (it != args->end()) {
      if (const auto* list = std::get_if<flutter::EncodableList>(&it->second)) {
        for (const auto& v : *list) {
          if (const auto* s = std::get_if<std::string>(&v)) paths.push_back(*s);
        }
      }
    }
    HandleSendFiles(GetStringArg(*args, "address"),
                    GetStringArg(*args, "senderName", "Windows PC"),
                    GetStringArg(*args, "senderPlatform", "windows"),
                    GetStringArg(*args, "pin", "0000"), paths,
                    std::move(result));
    return;
  }
  if (method == "sendClipboard") {
    HandleSendClipboard(GetStringArg(*args, "address"),
                        GetStringArg(*args, "senderName", "Windows PC"),
                        GetStringArg(*args, "senderPlatform", "windows"),
                        GetStringArg(*args, "pin", "0000"),
                        GetStringArg(*args, "text"), std::move(result));
    return;
  }

  result->NotImplemented();
}

void BluetoothShareWindows::HandleGetStatus(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  BLUETOOTH_FIND_RADIO_PARAMS params{};
  params.dwSize = sizeof(params);
  HANDLE radio = nullptr;
  HBLUETOOTH_RADIO_FIND hfind = BluetoothFindFirstRadio(&params, &radio);
  bool supported = false;
  bool enabled = false;
  std::string name = "Windows PC";

  if (hfind != nullptr) {
    supported = true;
    enabled = true;
    BLUETOOTH_RADIO_INFO info{};
    info.dwSize = sizeof(info);
    if (BluetoothGetRadioInfo(radio, &info) == ERROR_SUCCESS) {
      name = WideToUtf8(info.szName);
    }
    CloseHandle(radio);
    BluetoothFindRadioClose(hfind);
  }

  flutter::EncodableMap map;
  map[flutter::EncodableValue("supported")] = flutter::EncodableValue(supported);
  map[flutter::EncodableValue("enabled")] = flutter::EncodableValue(enabled);
  map[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
  result->Success(flutter::EncodableValue(map));
}

void BluetoothShareWindows::HandleScanDevices(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto shared_res =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
          std::move(result));
  std::thread([this, shared_res]() {
    BLUETOOTH_FIND_RADIO_PARAMS rparams{};
    rparams.dwSize = sizeof(rparams);
    HANDLE radio = nullptr;
    HBLUETOOTH_RADIO_FIND rfind = BluetoothFindFirstRadio(&rparams, &radio);
    if (rfind == nullptr) {
      PostToUi([shared_res]() {
        shared_res->Error("BT_DISABLED",
                          "No active Bluetooth adapter found. Please turn on Bluetooth in Windows Settings.");
      });
      return;
    }
    CloseHandle(radio);
    BluetoothFindRadioClose(rfind);

    BLUETOOTH_DEVICE_SEARCH_PARAMS sparams{};
    sparams.dwSize = sizeof(sparams);
    sparams.fReturnAuthenticated = TRUE;
    sparams.fReturnRemembered = TRUE;
    sparams.fReturnConnected = TRUE;
    sparams.fReturnUnknown = FALSE;
    sparams.fIssueInquiry = FALSE;
    sparams.cTimeoutMultiplier = 1;

    BLUETOOTH_DEVICE_INFO dinfo{};
    dinfo.dwSize = sizeof(dinfo);
    HBLUETOOTH_DEVICE_FIND dfind = BluetoothFindFirstDevice(&sparams, &dinfo);
    flutter::EncodableList devices;
    if (dfind != nullptr) {
      do {
        ULONG major = (dinfo.ulClassofDevice >> 8) & 0x1F;
        std::string platform = "other";
        if (major == 0x02) {
          platform = "android";
        } else if (major == 0x01) {
          platform = "windows";
        }
        flutter::EncodableMap dev;
        dev[flutter::EncodableValue("name")] =
            flutter::EncodableValue(WideToUtf8(dinfo.szName));
        dev[flutter::EncodableValue("address")] =
            flutter::EncodableValue(FormatBtAddr(dinfo.Address.ullLong));
        dev[flutter::EncodableValue("platform")] =
            flutter::EncodableValue(platform);
        dev[flutter::EncodableValue("paired")] =
            flutter::EncodableValue(dinfo.fAuthenticated != FALSE);
        devices.emplace_back(dev);
      } while (BluetoothFindNextDevice(dfind, &dinfo));
      BluetoothFindDeviceClose(dfind);
    }

    PostToUi([shared_res, devices = std::move(devices)]() mutable {
      shared_res->Success(flutter::EncodableValue(devices));
    });
  }).detach();
}

void BluetoothShareWindows::HandleStartServer(
    const std::string& output_dir,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!wsa_ready_) {
    result->Error("BT_WSA_ERROR", "Windows Sockets not initialized.");
    return;
  }
  HandleStopServer();

  SOCKET sock = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (sock == INVALID_SOCKET) {
    result->Error("BT_DISABLED",
                  "Bluetooth adapter is unavailable or turned off.");
    return;
  }

  SOCKADDR_BTH addr{};
  addr.addressFamily = AF_BTH;
  addr.port = BT_PORT_ANY;
  if (bind(sock, reinterpret_cast<SOCKADDR*>(&addr), sizeof(addr)) ==
      SOCKET_ERROR) {
    closesocket(sock);
    result->Error("BT_BIND_ERROR", "Failed to bind Windows Bluetooth RFCOMM socket.");
    return;
  }

  int addr_len = sizeof(addr);
  if (getsockname(sock, reinterpret_cast<SOCKADDR*>(&addr), &addr_len) ==
      SOCKET_ERROR) {
    closesocket(sock);
    result->Error("BT_SOCK_ERROR", "Failed to query Bluetooth RFCOMM port.");
    return;
  }

  if (listen(sock, 4) == SOCKET_ERROR) {
    closesocket(sock);
    result->Error("BT_LISTEN_ERROR", "Failed to listen on Bluetooth RFCOMM.");
    return;
  }

  CSADDR_INFO csaddr{};
  csaddr.LocalAddr.lpSockaddr = reinterpret_cast<LPSOCKADDR>(&addr);
  csaddr.LocalAddr.iSockaddrLength = sizeof(addr);
  csaddr.RemoteAddr.lpSockaddr = reinterpret_cast<LPSOCKADDR>(&addr);
  csaddr.RemoteAddr.iSockaddrLength = sizeof(addr);
  csaddr.iSocketType = SOCK_STREAM;
  csaddr.iProtocol = BTHPROTO_RFCOMM;

  WSAQUERYSETW qset{};
  qset.dwSize = sizeof(qset);
  wchar_t svc_name[] = L"VeloShare Quick Radar";
  wchar_t svc_desc[] = L"VeloGrab Offline Bluetooth File & Clipboard Share";
  GUID svc_guid = kVeloShareServiceGuid;
  qset.lpszServiceInstanceName = svc_name;
  qset.lpServiceClassId = &svc_guid;
  qset.lpszComment = svc_desc;
  qset.dwNameSpace = NS_BTH;
  qset.dwNumberOfCsAddrs = 1;
  qset.lpcsaBuffer = &csaddr;

  if (WSASetServiceW(&qset, RNRSERVICE_REGISTER, 0) == SOCKET_ERROR) {
    closesocket(sock);
    result->Error("BT_SDP_ERROR", "Failed to advertise VeloShare Bluetooth service.");
    return;
  }

  listen_socket_ = static_cast<uintptr_t>(sock);
  server_running_ = true;
  server_thread_ = std::thread(&BluetoothShareWindows::ServerAcceptLoop, this,
                               listen_socket_, output_dir);
  result->Success(flutter::EncodableValue(true));
}

void BluetoothShareWindows::HandleStopServer() {
  server_running_ = false;
  {
    std::lock_guard<std::mutex> lock(approval_mu_);
    for (auto& kv : pending_approvals_) {
      std::lock_guard<std::mutex> alock(kv.second->mu);
      kv.second->resolved = true;
      kv.second->accepted = false;
      kv.second->cv.notify_all();
    }
    pending_approvals_.clear();
  }
  if (listen_socket_ != static_cast<uintptr_t>(INVALID_SOCKET)) {
    closesocket(static_cast<SOCKET>(listen_socket_));
    listen_socket_ = static_cast<uintptr_t>(INVALID_SOCKET);
  }
  if (server_thread_.joinable()) {
    server_thread_.join();
  }
}

void BluetoothShareWindows::HandleRespondIncoming(
    const std::string& request_id,
    bool accepted) {
  std::shared_ptr<PendingApproval> pending;
  {
    std::lock_guard<std::mutex> lock(approval_mu_);
    auto it = pending_approvals_.find(request_id);
    if (it != pending_approvals_.end()) {
      pending = it->second;
      pending_approvals_.erase(it);
    }
  }
  if (pending) {
    std::lock_guard<std::mutex> lock(pending->mu);
    pending->resolved = true;
    pending->accepted = accepted;
    pending->cv.notify_all();
  }
}

void BluetoothShareWindows::ServerAcceptLoop(uintptr_t listen_sock,
                                             std::string output_dir) {
  SOCKET srv = static_cast<SOCKET>(listen_sock);
  while (server_running_ && !shutting_down_) {
    SOCKADDR_BTH remote{};
    int rlen = sizeof(remote);
    SOCKET client = accept(srv, reinterpret_cast<SOCKADDR*>(&remote), &rlen);
    if (client == INVALID_SOCKET) {
      break;
    }
    std::thread(&BluetoothShareWindows::HandleIncomingClient, this,
                static_cast<uintptr_t>(client), output_dir)
        .detach();
  }
}

void BluetoothShareWindows::HandleIncomingClient(uintptr_t client_sock,
                                                 std::string output_dir) {
  SOCKET sock = static_cast<SOCKET>(client_sock);
  try {
    std::string header;
    if (!RecvJsonFrame(sock, header)) {
      closesocket(sock);
      return;
    }

    std::string kind = ExtractJsonString(header, "kind", "files");
    std::string sender_name =
        ExtractJsonString(header, "senderName", "Bluetooth Device");
    std::string sender_platform =
        ExtractJsonString(header, "senderPlatform", "android");
    std::string pin = ExtractJsonString(header, "pin", "0000");
    std::string clip_text = ExtractJsonString(header, "text", "");
    auto files = ExtractFilesArray(header);

    int64_t total_bytes = 0;
    flutter::EncodableList file_names_enc;
    for (const auto& fm : files) {
      total_bytes += fm.size;
      file_names_enc.emplace_back(SanitizeFilename(fm.name));
    }

    auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::system_clock::now().time_since_epoch())
                  .count();
    std::string req_id = "bt_win_" + std::to_string(ms);
    auto approval = std::make_shared<PendingApproval>();
    {
      std::lock_guard<std::mutex> lock(approval_mu_);
      pending_approvals_[req_id] = approval;
    }

    std::string clip_preview =
        clip_text.size() > 100 ? (clip_text.substr(0, 100) + "...") : clip_text;

    PostToUi([this, req_id, sender_name, sender_platform, kind, pin,
              file_names_enc = std::move(file_names_enc), total_bytes,
              clip_preview]() mutable {
      if (!channel_) return;
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("requestId")] =
          flutter::EncodableValue(req_id);
      payload[flutter::EncodableValue("senderName")] =
          flutter::EncodableValue(sender_name);
      payload[flutter::EncodableValue("senderPlatform")] =
          flutter::EncodableValue(sender_platform);
      payload[flutter::EncodableValue("kind")] = flutter::EncodableValue(kind);
      payload[flutter::EncodableValue("pin")] = flutter::EncodableValue(pin);
      payload[flutter::EncodableValue("fileNames")] =
          flutter::EncodableValue(file_names_enc);
      payload[flutter::EncodableValue("totalBytes")] =
          flutter::EncodableValue(total_bytes);
      payload[flutter::EncodableValue("clipboardPreview")] =
          flutter::EncodableValue(clip_preview);
      channel_->InvokeMethod(
          "onBtIncomingRequest",
          std::make_unique<flutter::EncodableValue>(payload));
    });

    bool accepted = false;
    {
      std::unique_lock<std::mutex> lock(approval->mu);
      approval->cv.wait_for(lock, std::chrono::seconds(60),
                            [&]() { return approval->resolved; });
      accepted = approval->accepted;
    }
    {
      std::lock_guard<std::mutex> lock(approval_mu_);
      pending_approvals_.erase(req_id);
    }

    if (!accepted) {
      SendJsonFrame(sock, "{\"accepted\":false,\"reason\":\"Declined by user\"}");
      closesocket(sock);
      return;
    }

    if (!SendJsonFrame(sock, "{\"accepted\":true}")) {
      closesocket(sock);
      return;
    }

    if (kind == "clipboard") {
      SendJsonFrame(sock, "{\"done\":true}");
      PostToUi([this, clip_text]() {
        if (!channel_) return;
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("kind")] =
            flutter::EncodableValue("clipboard");
        payload[flutter::EncodableValue("text")] =
            flutter::EncodableValue(clip_text);
        channel_->InvokeMethod(
            "onBtReceived", std::make_unique<flutter::EncodableValue>(payload));
      });
      closesocket(sock);
      return;
    }

    std::filesystem::path dir(Utf8ToWide(output_dir));
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);

    std::vector<char> buf(kChunkSize);
    int64_t received_all = 0;
    auto start_tp = std::chrono::steady_clock::now();
    auto last_emit = start_tp;

    for (size_t i = 0; i < files.size(); ++i) {
      std::string safe = SanitizeFilename(files[i].name);
      int64_t expected = files[i].size;
      std::filesystem::path out_path = ResolveUniquePath(dir, safe);
      std::ofstream ofs(out_path, std::ios::binary);
      if (!ofs) {
        throw std::runtime_error("Cannot create output file: " + safe);
      }

      int64_t remaining = expected;
      while (remaining > 0) {
        size_t to_read = static_cast<size_t>(
            std::min<int64_t>(static_cast<int64_t>(buf.size()), remaining));
        int n = recv(sock, buf.data(), static_cast<int>(to_read), 0);
        if (n <= 0) {
          ofs.close();
          std::filesystem::remove(out_path, ec);
          throw std::runtime_error("Bluetooth connection closed while receiving " + safe);
        }
        ofs.write(buf.data(), n);
        remaining -= n;
        received_all += n;

        auto now = std::chrono::steady_clock::now();
        if (std::chrono::duration_cast<std::chrono::milliseconds>(now - last_emit)
                .count() >= 160) {
          last_emit = now;
          double sec = std::max(
              0.05,
              std::chrono::duration<double>(now - start_tp).count());
          EmitProgress(true, "Receiving " + safe + " (Bluetooth)...",
                       received_all, total_bytes, received_all / sec,
                       static_cast<int>(i), static_cast<int>(files.size()));
        }
      }
      ofs.flush();
      ofs.close();

      std::string utf8_path = WideToUtf8(out_path.wstring());
      PostToUi([this, utf8_path, expected]() {
        if (!channel_) return;
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("kind")] =
            flutter::EncodableValue("file");
        payload[flutter::EncodableValue("filePath")] =
            flutter::EncodableValue(utf8_path);
        payload[flutter::EncodableValue("sizeBytes")] =
            flutter::EncodableValue(expected);
        channel_->InvokeMethod(
            "onBtReceived", std::make_unique<flutter::EncodableValue>(payload));
      });
    }

    double total_sec = std::max(
        0.05,
        std::chrono::duration<double>(std::chrono::steady_clock::now() - start_tp)
            .count());
    EmitProgress(false,
                 "Received " + std::to_string(files.size()) +
                     " file(s) via Bluetooth",
                 received_all, total_bytes, received_all / total_sec,
                 static_cast<int>(files.size()),
                 static_cast<int>(files.size()));
    SendJsonFrame(sock, "{\"done\":true}");
  } catch (const std::exception& ex) {
    std::string msg = ex.what();
    PostToUi([this, msg]() {
      if (!channel_) return;
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("message")] =
          flutter::EncodableValue(msg);
      channel_->InvokeMethod(
          "onBtError", std::make_unique<flutter::EncodableValue>(payload));
    });
  }
  closesocket(sock);
}

void BluetoothShareWindows::HandleSendFiles(
    const std::string& address,
    const std::string& sender_name,
    const std::string& sender_platform,
    const std::string& pin,
    const std::vector<std::string>& file_paths,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto shared_res =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
          std::move(result));
  std::thread([this, address, sender_name, sender_platform, pin, file_paths,
               shared_res]() {
    BTH_ADDR bth_addr = 0;
    if (!ParseBtAddr(address, &bth_addr)) {
      PostToUi([shared_res]() {
        shared_res->Error("BT_INVALID_ADDR", "Invalid Bluetooth MAC address.");
      });
      return;
    }

    struct LocalFile {
      std::filesystem::path path;
      std::string name;
      int64_t size = 0;
    };
    std::vector<LocalFile> valid;
    int64_t total_bytes = 0;
    for (const auto& fp : file_paths) {
      std::filesystem::path p(Utf8ToWide(fp));
      std::error_code ec;
      if (std::filesystem::is_regular_file(p, ec)) {
        int64_t sz = static_cast<int64_t>(std::filesystem::file_size(p, ec));
        valid.push_back({p, WideToUtf8(p.filename().wstring()), sz});
        total_bytes += sz;
      }
    }
    if (valid.empty()) {
      PostToUi([shared_res]() {
        shared_res->Error("NO_FILES", "No valid files selected to send.");
      });
      return;
    }

    EmitProgress(true, "Connecting via Bluetooth (PIN " + pin + ")...", 0,
                 total_bytes, 0.0, 0, static_cast<int>(valid.size()));

    SOCKET sock = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
    if (sock == INVALID_SOCKET) {
      EmitProgress(false, "Bluetooth unavailable", 0, total_bytes, 0.0, 0,
                   static_cast<int>(valid.size()));
      PostToUi([shared_res]() {
        shared_res->Error("BT_DISABLED", "Bluetooth adapter is turned off.");
      });
      return;
    }

    SOCKADDR_BTH remote{};
    remote.addressFamily = AF_BTH;
    remote.btAddr = bth_addr;
    remote.serviceClassId = kVeloShareServiceGuid;
    remote.port = 0;

    if (connect(sock, reinterpret_cast<SOCKADDR*>(&remote), sizeof(remote)) ==
        SOCKET_ERROR) {
      int err = WSAGetLastError();
      closesocket(sock);
      EmitProgress(false, "Bluetooth connection failed", 0, total_bytes, 0.0, 0,
                   static_cast<int>(valid.size()));
      PostToUi([shared_res, err]() {
        shared_res->Error(
            "BT_CONNECT_FAILED",
            "Could not connect over Bluetooth RFCOMM (WSA " +
                std::to_string(err) +
                "). Ensure Quick Radar Receive is ON on the target device.");
      });
      return;
    }

    std::ostringstream oss;
    oss << "{\"v\":1,\"kind\":\"files\",\"senderName\":\""
        << JsonEscape(sender_name) << "\",\"senderPlatform\":\""
        << JsonEscape(sender_platform) << "\",\"pin\":\"" << JsonEscape(pin)
        << "\",\"files\":[";
    for (size_t i = 0; i < valid.size(); ++i) {
      if (i > 0) oss << ",";
      oss << "{\"name\":\"" << JsonEscape(valid[i].name)
          << "\",\"size\":" << valid[i].size << "}";
    }
    oss << "]}";

    EmitProgress(true, "Waiting for receiver to accept (PIN " + pin + ")...", 0,
                 total_bytes, 0.0, 0, static_cast<int>(valid.size()));
    if (!SendJsonFrame(sock, oss.str())) {
      closesocket(sock);
      PostToUi([shared_res]() {
        shared_res->Error("BT_SEND_ERROR", "Failed to send Bluetooth offer.");
      });
      return;
    }

    std::string consent;
    if (!RecvJsonFrame(sock, consent) ||
        !ExtractJsonBool(consent, "accepted", false)) {
      std::string reason =
          ExtractJsonString(consent, "reason", "Transfer was declined by user");
      closesocket(sock);
      EmitProgress(false, reason, 0, total_bytes, 0.0, 0,
                   static_cast<int>(valid.size()));
      PostToUi([shared_res, reason]() {
        shared_res->Error("BT_DECLINED", reason);
      });
      return;
    }

    std::vector<char> buf(kChunkSize);
    int64_t sent_all = 0;
    auto start_tp = std::chrono::steady_clock::now();
    auto last_emit = start_tp;

    for (size_t i = 0; i < valid.size(); ++i) {
      std::ifstream ifs(valid[i].path, std::ios::binary);
      if (!ifs) {
        closesocket(sock);
        PostToUi([shared_res]() {
          shared_res->Error("FILE_ERROR", "Cannot read source file.");
        });
        return;
      }
      while (ifs) {
        ifs.read(buf.data(), static_cast<std::streamsize>(buf.size()));
        std::streamsize n = ifs.gcount();
        if (n <= 0) break;
        if (!SendAll(sock, buf.data(), static_cast<size_t>(n))) {
          closesocket(sock);
          EmitProgress(false, "Bluetooth connection dropped", sent_all,
                       total_bytes, 0.0, static_cast<int>(i),
                       static_cast<int>(valid.size()));
          PostToUi([shared_res]() {
            shared_res->Error("BT_SEND_ERROR",
                              "Bluetooth connection dropped mid-transfer.");
          });
          return;
        }
        sent_all += n;
        auto now = std::chrono::steady_clock::now();
        if (std::chrono::duration_cast<std::chrono::milliseconds>(now - last_emit)
                .count() >= 160) {
          last_emit = now;
          double sec = std::max(
              0.05,
              std::chrono::duration<double>(now - start_tp).count());
          EmitProgress(true,
                       "Sending " + valid[i].name + " (" +
                           std::to_string(i + 1) + "/" +
                           std::to_string(valid.size()) + ") via Bluetooth...",
                       sent_all, total_bytes, sent_all / sec,
                       static_cast<int>(i), static_cast<int>(valid.size()));
        }
      }
    }

    std::string ack;
    RecvJsonFrame(sock, ack);
    closesocket(sock);

    double sec = std::max(
        0.05,
        std::chrono::duration<double>(std::chrono::steady_clock::now() - start_tp)
            .count());
    EmitProgress(false,
                 "Sent " + std::to_string(valid.size()) +
                     " file(s) via Bluetooth",
                 sent_all, total_bytes, sent_all / sec,
                 static_cast<int>(valid.size()),
                 static_cast<int>(valid.size()));
    PostToUi([shared_res]() {
      shared_res->Success(flutter::EncodableValue(true));
    });
  }).detach();
}

void BluetoothShareWindows::HandleSendClipboard(
    const std::string& address,
    const std::string& sender_name,
    const std::string& sender_platform,
    const std::string& pin,
    const std::string& text,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  auto shared_res =
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(
          std::move(result));
  std::thread([this, address, sender_name, sender_platform, pin, text,
               shared_res]() {
    BTH_ADDR bth_addr = 0;
    if (!ParseBtAddr(address, &bth_addr)) {
      PostToUi([shared_res]() {
        shared_res->Error("BT_INVALID_ADDR", "Invalid Bluetooth MAC address.");
      });
      return;
    }

    SOCKET sock = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
    if (sock == INVALID_SOCKET) {
      PostToUi([shared_res]() {
        shared_res->Error("BT_DISABLED", "Bluetooth adapter is turned off.");
      });
      return;
    }

    SOCKADDR_BTH remote{};
    remote.addressFamily = AF_BTH;
    remote.btAddr = bth_addr;
    remote.serviceClassId = kVeloShareServiceGuid;
    remote.port = 0;

    if (connect(sock, reinterpret_cast<SOCKADDR*>(&remote), sizeof(remote)) ==
        SOCKET_ERROR) {
      int err = WSAGetLastError();
      closesocket(sock);
      PostToUi([shared_res, err]() {
        shared_res->Error(
            "BT_CONNECT_FAILED",
            "Could not connect over Bluetooth RFCOMM (WSA " +
                std::to_string(err) + ").");
      });
      return;
    }

    std::string payload =
        "{\"v\":1,\"kind\":\"clipboard\",\"senderName\":\"" +
        JsonEscape(sender_name) + "\",\"senderPlatform\":\"" +
        JsonEscape(sender_platform) + "\",\"pin\":\"" + JsonEscape(pin) +
        "\",\"text\":\"" + JsonEscape(text) + "\"}";

    if (!SendJsonFrame(sock, payload)) {
      closesocket(sock);
      PostToUi([shared_res]() {
        shared_res->Error("BT_SEND_ERROR", "Failed to send clipboard frame.");
      });
      return;
    }

    std::string consent;
    if (!RecvJsonFrame(sock, consent) ||
        !ExtractJsonBool(consent, "accepted", false)) {
      std::string reason =
          ExtractJsonString(consent, "reason", "Transfer was declined by user");
      closesocket(sock);
      PostToUi([shared_res, reason]() {
        shared_res->Error("BT_DECLINED", reason);
      });
      return;
    }

    std::string ack;
    RecvJsonFrame(sock, ack);
    closesocket(sock);
    PostToUi([shared_res]() {
      shared_res->Success(flutter::EncodableValue(true));
    });
  }).detach();
}

void BluetoothShareWindows::EmitProgress(bool active,
                                         const std::string& label,
                                         int64_t bytes_transferred,
                                         int64_t total_bytes,
                                         double bytes_per_second,
                                         int completed_files,
                                         int total_files) {
  PostToUi([this, active, label, bytes_transferred, total_bytes,
            bytes_per_second, completed_files, total_files]() {
    if (!channel_) return;
    flutter::EncodableMap map;
    map[flutter::EncodableValue("active")] = flutter::EncodableValue(active);
    map[flutter::EncodableValue("label")] = flutter::EncodableValue(label);
    map[flutter::EncodableValue("bytesTransferred")] =
        flutter::EncodableValue(bytes_transferred);
    map[flutter::EncodableValue("totalBytes")] =
        flutter::EncodableValue(total_bytes);
    map[flutter::EncodableValue("bytesPerSecond")] =
        flutter::EncodableValue(bytes_per_second);
    map[flutter::EncodableValue("completedFiles")] =
        flutter::EncodableValue(completed_files);
    map[flutter::EncodableValue("totalFiles")] =
        flutter::EncodableValue(total_files);
    channel_->InvokeMethod("onBtProgress",
                           std::make_unique<flutter::EncodableValue>(map));
  });
}
