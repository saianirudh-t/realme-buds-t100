#include "buds_bluetooth_bridge.h"

#include <shellapi.h>
#include <setupapi.h>
#include <mmsystem.h>
#include <winioctl.h>
#include <initguid.h>
#include <devpkey.h>
#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <sstream>

#include <flutter/event_stream_handler_functions.h>

namespace {
constexpr const char* kMethodChannel = "com.realmebuds.t100/bluetooth";
constexpr const char* kEventChannel = "com.realmebuds.t100/bluetooth_events";
constexpr const char* kOppoServiceUuid = "0000079A-D102-11E1-9B23-00025B00A5A5";
constexpr const char* kStandardSppUuid = "00001101-0000-1000-8000-00805F9B34FB";
constexpr const char* kJlSppUuid = "FE010000-1234-5678-ABCD-00805F9B34FB";
constexpr const char* kPeerSwitchUuid = "A1B2C3D4-E5F6-4711-8899-001122334455";
// Official Windows Bluetooth IOCTL to drop an ACL link immediately so another host can connect.
constexpr DWORD kIoctlBthDisconnectDevice = 0x0041000C;

int64_t NowEpochMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

std::string ExtractJsonString(const std::string& json, const std::string& key) {
  const std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return {};
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return {};
  pos = json.find('"', pos + 1);
  if (pos == std::string::npos) return {};
  size_t end = json.find('"', pos + 1);
  if (end == std::string::npos) return {};
  return json.substr(pos + 1, end - pos - 1);
}

int ExtractJsonInt(const std::string& json, const std::string& key, int fallback = -1) {
  const std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return fallback;
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return fallback;
  ++pos;
  while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t')) ++pos;
  if (pos >= json.size() || !(std::isdigit(static_cast<unsigned char>(json[pos])) || json[pos] == '-')) {
    return fallback;
  }
  return std::atoi(json.c_str() + pos);
}

// Windows Bluetooth battery property: {104EA319-6EE2-4701-BD47-8DDBF425BBE5}, 2
DEFINE_DEVPROPKEY(kDevPkeyBluetoothBattery, 0x104ea319, 0x6ee2, 0x4701, 0xbd,
                  0x47, 0x8d, 0xdb, 0xf4, 0x25, 0xbb, 0xe5, 2);

// Windows PnP live connected property: {83DA6326-97A6-4088-9453-A1923F573B29}, 15
DEFINE_DEVPROPKEY(kDevPkeyDeviceIsConnected, 0x83da6326, 0x97a6, 0x4088, 0x94,
                  0x53, 0xa1, 0x92, 0x3f, 0x57, 0x3b, 0x29, 15);

std::string ToLowerAscii(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) {
    return static_cast<char>(std::tolower(c));
  });
  return s;
}

bool IsLikelyBudsT100Name(const std::string& name) {
  const std::string lower = ToLowerAscii(name);
  return lower.find("t100") != std::string::npos ||
         lower.find("realme") != std::string::npos ||
         lower.find("techlife") != std::string::npos;
}

std::string WsaErrorString(int err) {
  LPSTR buffer = nullptr;
  const DWORD len = ::FormatMessageA(
      FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
          FORMAT_MESSAGE_IGNORE_INSERTS,
      nullptr, static_cast<DWORD>(err),
      MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
      reinterpret_cast<LPSTR>(&buffer), 0, nullptr);
  std::string msg =
      (len > 0 && buffer != nullptr) ? std::string(buffer, len) : "WSA error";
  if (buffer != nullptr) {
    ::LocalFree(buffer);
  }
  while (!msg.empty() && (msg.back() == '\r' || msg.back() == '\n')) {
    msg.pop_back();
  }
  return msg + " (" + std::to_string(err) + ")";
}
}  // namespace

BudsBluetoothBridge::BudsBluetoothBridge(HWND hwnd,
                                         flutter::BinaryMessenger* messenger)
    : hwnd_(hwnd) {
  WSADATA wsa_data{};
  if (::WSAStartup(MAKEWORD(2, 2), &wsa_data) == 0) {
    wsa_initialized_ = true;
  }

  method_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kMethodChannel,
          &flutter::StandardMethodCodec::GetInstance());

  method_channel_->SetMethodCallHandler(
      [this](const MethodCall& call, std::unique_ptr<MethodResult> result) {
        HandleMethodCall(call, std::move(result));
      });

  event_channel_ =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          messenger, kEventChannel,
          &flutter::StandardMethodCodec::GetInstance());

  auto handler = std::make_unique<
      flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue* /*arguments*/,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
                 events)
          -> std::unique_ptr<
              flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_ = std::move(events);
        return nullptr;
      },
      [this](const flutter::EncodableValue* /*arguments*/)
          -> std::unique_ptr<
              flutter::StreamHandlerError<flutter::EncodableValue>> {
        event_sink_.reset();
        return nullptr;
      });

  event_channel_->SetStreamHandler(std::move(handler));
}

BudsBluetoothBridge::~BudsBluetoothBridge() {
  stop_peer_ = true;
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    if (peer_listen_socket_ != INVALID_SOCKET) {
      ::closesocket(peer_listen_socket_);
      peer_listen_socket_ = INVALID_SOCKET;
    }
  }
  ClosePeerSocket(false);
  if (peer_accept_thread_.joinable()) {
    peer_accept_thread_.join();
  }
  if (peer_connect_thread_.joinable()) {
    peer_connect_thread_.join();
  }
  if (peer_reader_thread_.joinable()) {
    peer_reader_thread_.join();
  }
  HandleStopLocateTone();
  DisconnectInternal(false, "");
  if (connect_thread_.joinable()) {
    connect_thread_.join();
  }
  if (reader_thread_.joinable()) {
    reader_thread_.join();
  }
  if (wsa_initialized_) {
    ::WSACleanup();
    wsa_initialized_ = false;
  }
}

void BudsBluetoothBridge::EnqueueUiTask(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(queue_mutex_);
    ui_queue_.push(std::move(task));
  }
  if (hwnd_ != nullptr) {
    ::PostMessageW(hwnd_, WM_BUDS_BT_CALLBACK, 0, 0);
  }
}

void BudsBluetoothBridge::ProcessPendingCallbacks() {
  std::queue<std::function<void()>> local_queue;
  {
    std::lock_guard<std::mutex> lock(queue_mutex_);
    std::swap(local_queue, ui_queue_);
  }
  while (!local_queue.empty()) {
    auto task = std::move(local_queue.front());
    local_queue.pop();
    if (task) {
      task();
    }
  }
}

void BudsBluetoothBridge::EmitEvent(const flutter::EncodableMap& payload) {
  EnqueueUiTask([this, payload]() {
    if (event_sink_) {
      event_sink_->Success(flutter::EncodableValue(payload));
    }
  });
}

void BudsBluetoothBridge::HandleMethodCall(
    const MethodCall& call, std::unique_ptr<MethodResult> result) {
  const std::string& method = call.method_name();

  if (method == "checkBluetoothState") {
    HandleCheckState(std::move(result));
  } else if (method == "requestPermissions") {
    // Windows desktop apps do not require runtime Bluetooth permission prompts.
    result->Success(flutter::EncodableValue(true));
  } else if (method == "openBluetoothSettings") {
    ::ShellExecuteW(nullptr, L"open", L"ms-settings:bluetooth", nullptr, nullptr,
                    SW_SHOWNORMAL);
    result->Success(flutter::EncodableValue(true));
  } else if (method == "getBondedDevices") {
    HandleGetBondedDevices(std::move(result));
  } else if (method == "connectRfcomm") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("INVALID_ARG", "Expected map arguments");
      return;
    }
    std::string address;
    std::string uuid_str = kOppoServiceUuid;
    auto addr_it = args->find(flutter::EncodableValue("address"));
    if (addr_it != args->end() &&
        std::holds_alternative<std::string>(addr_it->second)) {
      address = std::get<std::string>(addr_it->second);
    }
    auto uuid_it = args->find(flutter::EncodableValue("uuid"));
    if (uuid_it != args->end() &&
        std::holds_alternative<std::string>(uuid_it->second)) {
      uuid_str = std::get<std::string>(uuid_it->second);
    }
    if (address.empty()) {
      result->Error("INVALID_ARG", "Bluetooth address is required");
      return;
    }
    HandleConnectRfcomm(address, uuid_str, std::move(result));
  } else if (method == "connectBle") {
    result->Error(
        "BLE_UNSUPPORTED",
        "Use RFCOMM SPP on Windows desktop (or enable BLE via the PC Bridge).");
  } else if (method == "disconnect") {
    DisconnectInternal(true, "Disconnected by user");
    result->Success(flutter::EncodableValue(true));
  } else if (method == "writeBytes") {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("INVALID_ARG", "Expected map arguments");
      return;
    }
    auto bytes_it = args->find(flutter::EncodableValue("bytes"));
    if (bytes_it == args->end() ||
        !std::holds_alternative<std::vector<uint8_t>>(bytes_it->second)) {
      result->Error("INVALID_ARG", "bytes payload is required");
      return;
    }
    HandleWriteBytes(std::get<std::vector<uint8_t>>(bytes_it->second),
                     std::move(result));
  } else if (method == "getConnectedHfpBattery") {
    std::string address;
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args != nullptr) {
      auto it = args->find(flutter::EncodableValue("address"));
      if (it != args->end() &&
          std::holds_alternative<std::string>(it->second)) {
        address = std::get<std::string>(it->second);
      }
    }
    int battery = -1;
    bool connected = false;
    if (!address.empty()) {
      QueryPnpBluetoothStatus(address, &connected, &battery);
    }
    result->Success(flutter::EncodableValue(battery));
  } else if (method == "startLocateTone") {
    int side = 3;
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args != nullptr) {
      auto it = args->find(flutter::EncodableValue("side"));
      if (it != args->end() && std::holds_alternative<int>(it->second)) {
        side = std::get<int>(it->second);
      }
    }
    const std::string err = HandleStartLocateTone(side);
    if (err.empty()) {
      result->Success(flutter::EncodableValue(true));
    } else {
      result->Error("NO_BUDS_AUDIO", err);
    }
  } else if (method == "stopLocateTone") {
    HandleStopLocateTone();
    result->Success(flutter::EncodableValue(true));
  } else if (method == "enableBluetooth") {
    HandleEnableBluetooth(std::move(result));
  } else if (method == "connectAudio" || method == "disconnectAudio") {
    std::string address;
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args != nullptr) {
      auto it = args->find(flutter::EncodableValue("address"));
      if (it != args->end() &&
          std::holds_alternative<std::string>(it->second)) {
        address = std::get<std::string>(it->second);
      }
    }
    if (address.empty()) {
      result->Error("INVALID_ARG", "Bluetooth address is required");
      return;
    }
    HandleSetAudioConnection(address, method == "connectAudio",
                             std::move(result));
  } else if (method == "startPeerServer") {
    HandleStartPeerServer(std::move(result));
  } else if (method == "connectPeerBt") {
    HandleConnectPeerBt(std::move(result));
  } else if (method == "sendPeerBtMessage") {
    std::string msg;
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (args != nullptr) {
      auto it = args->find(flutter::EncodableValue("message"));
      if (it != args->end() &&
          std::holds_alternative<std::string>(it->second)) {
        msg = std::get<std::string>(it->second);
      }
    }
    HandleSendPeerBtMessage(msg, std::move(result));
  } else {
    result->NotImplemented();
  }
}

bool BudsBluetoothBridge::HasBluetoothRadio() {
  BLUETOOTH_FIND_RADIO_PARAMS params{};
  params.dwSize = sizeof(BLUETOOTH_FIND_RADIO_PARAMS);
  HANDLE radio = nullptr;
  HBLUETOOTH_RADIO_FIND hfind = ::BluetoothFindFirstRadio(&params, &radio);
  if (hfind != nullptr) {
    if (radio != nullptr) {
      ::CloseHandle(radio);
    }
    ::BluetoothFindRadioClose(hfind);
    return true;
  }
  return false;
}

void BudsBluetoothBridge::HandleCheckState(
    std::unique_ptr<MethodResult> result) {
  const bool has_radio = HasBluetoothRadio();
  flutter::EncodableMap state;
  state[flutter::EncodableValue("supported")] =
      flutter::EncodableValue(has_radio);
  state[flutter::EncodableValue("enabled")] =
      flutter::EncodableValue(has_radio);
  state[flutter::EncodableValue("hasPermission")] =
      flutter::EncodableValue(true);
  if (!connected_address_.empty()) {
    state[flutter::EncodableValue("connectedAddress")] =
        flutter::EncodableValue(connected_address_);
  }
  state[flutter::EncodableValue("transport")] =
      flutter::EncodableValue(active_transport_);
  result->Success(flutter::EncodableValue(state));
}

void BudsBluetoothBridge::HandleGetBondedDevices(
    std::unique_ptr<MethodResult> result) {
  if (!HasBluetoothRadio()) {
    result->Error("BT_DISABLED",
                  "No active Bluetooth adapter found on this PC.");
    return;
  }

  BLUETOOTH_DEVICE_SEARCH_PARAMS search_params{};
  search_params.dwSize = sizeof(BLUETOOTH_DEVICE_SEARCH_PARAMS);
  search_params.fReturnAuthenticated = TRUE;
  search_params.fReturnRemembered = TRUE;
  search_params.fReturnConnected = TRUE;
  search_params.fReturnUnknown = FALSE;
  search_params.fIssueInquiry = FALSE;
  search_params.cTimeoutMultiplier = 0;

  BLUETOOTH_DEVICE_INFO dev_info{};
  dev_info.dwSize = sizeof(BLUETOOTH_DEVICE_INFO);

  struct DeviceEntry {
    std::string name;
    std::string address;
    bool connected;
    int battery;
  };
  std::vector<DeviceEntry> entries;

  HBLUETOOTH_DEVICE_FIND hfind =
      ::BluetoothFindFirstDevice(&search_params, &dev_info);
  if (hfind != nullptr) {
    do {
      DeviceEntry entry;
      entry.name = WideToUtf8(std::wstring(dev_info.szName));
      if (entry.name.empty()) entry.name = "Unknown Device";
      entry.address = FormatMacAddress(dev_info.Address.ullLong);
      bool pnp_connected = false;
      int pnp_battery = -1;
      QueryPnpBluetoothStatus(entry.address, &pnp_connected, &pnp_battery);
      entry.connected = (dev_info.fConnected != FALSE) || pnp_connected;
      entry.battery = pnp_battery;
      entries.push_back(std::move(entry));
    } while (::BluetoothFindNextDevice(hfind, &dev_info));
    ::BluetoothFindDeviceClose(hfind);
  }

  std::sort(entries.begin(), entries.end(),
            [](const DeviceEntry& a, const DeviceEntry& b) {
              const bool a_buds = IsLikelyBudsT100Name(a.name);
              const bool b_buds = IsLikelyBudsT100Name(b.name);
              if (a_buds != b_buds) return a_buds > b_buds;
              if (a.connected != b.connected) return a.connected > b.connected;
              return ToLowerAscii(a.name) < ToLowerAscii(b.name);
            });

  flutter::EncodableList list;
  list.reserve(entries.size());
  for (const auto& e : entries) {
    flutter::EncodableMap map;
    map[flutter::EncodableValue("name")] = flutter::EncodableValue(e.name);
    map[flutter::EncodableValue("address")] =
        flutter::EncodableValue(e.address);
    map[flutter::EncodableValue("bonded")] = flutter::EncodableValue(true);
    map[flutter::EncodableValue("connected")] =
        flutter::EncodableValue(e.connected);
    map[flutter::EncodableValue("type")] = flutter::EncodableValue(1);
    map[flutter::EncodableValue("hfpBattery")] =
        flutter::EncodableValue(e.battery);
    list.push_back(flutter::EncodableValue(map));
  }

  result->Success(flutter::EncodableValue(list));
}

void BudsBluetoothBridge::HandleConnectRfcomm(
    const std::string& address, const std::string& uuid_str,
    std::unique_ptr<MethodResult> result) {
  if (!wsa_initialized_) {
    result->Error("WSA_ERROR", "Winsock2 failed to initialize.");
    return;
  }

  BTH_ADDR bth_addr = 0;
  if (!ParseMacAddress(address, &bth_addr)) {
    result->Error("INVALID_ADDR", "Invalid Bluetooth MAC address format.");
    return;
  }

  GUID primary_guid{};
  if (!ParseGuidString(uuid_str, &primary_guid)) {
    result->Error("INVALID_UUID", "Invalid RFCOMM service UUID.");
    return;
  }

  DisconnectInternal(false, "");
  if (connect_thread_.joinable()) {
    connect_thread_.join();
  }

  auto shared_result = std::shared_ptr<MethodResult>(std::move(result));

  connect_thread_ = std::thread([this, address, bth_addr, primary_guid,
                                 shared_result]() {
    auto try_connect = [&](const GUID& guid, int& out_err) -> SOCKET {
      SOCKET s = ::socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
      if (s == INVALID_SOCKET) {
        out_err = ::WSAGetLastError();
        return INVALID_SOCKET;
      }

      SOCKADDR_BTH sa{};
      sa.addressFamily = AF_BTH;
      sa.btAddr = bth_addr;
      sa.serviceClassId = guid;
      sa.port = 0;

      if (::connect(s, reinterpret_cast<SOCKADDR*>(&sa), sizeof(sa)) ==
          SOCKET_ERROR) {
        out_err = ::WSAGetLastError();
        ::closesocket(s);
        return INVALID_SOCKET;
      }
      out_err = 0;
      return s;
    };

    int err = 0;
    SOCKET sock = try_connect(primary_guid, err);
    std::string used_uuid = kOppoServiceUuid;

    const char* fallback_uuids[] = {kJlSppUuid, kStandardSppUuid};
    for (const char* fb_str : fallback_uuids) {
      if (sock != INVALID_SOCKET) break;
      GUID fb_guid{};
      if (ParseGuidString(fb_str, &fb_guid)) {
        int fb_err = 0;
        sock = try_connect(fb_guid, fb_err);
        if (sock != INVALID_SOCKET) {
          used_uuid = fb_str;
        } else {
          err = fb_err;
        }
      }
    }

    if (sock == INVALID_SOCKET) {
      const std::string err_msg =
          "RFCOMM connection failed: " + WsaErrorString(err);
      EnqueueUiTask([shared_result, err_msg]() {
        shared_result->Error("CONNECT_FAILED", err_msg);
      });
      flutter::EncodableMap evt;
      evt[flutter::EncodableValue("type")] = flutter::EncodableValue("error");
      evt[flutter::EncodableValue("message")] =
          flutter::EncodableValue(err_msg);
      EmitEvent(evt);
      return;
    }

    {
      std::lock_guard<std::mutex> lock(socket_mutex_);
      rfcomm_socket_ = sock;
      connected_address_ = address;
      active_transport_ = "rfcomm";
      stop_reader_ = false;
    }

    StartReaderThread(sock);

    bool pnp_connected = false;
    int hfp_battery = -1;
    QueryPnpBluetoothStatus(address, &pnp_connected, &hfp_battery);

    EnqueueUiTask([shared_result, address, used_uuid, hfp_battery]() {
      flutter::EncodableMap resp;
      resp[flutter::EncodableValue("connected")] =
          flutter::EncodableValue(true);
      resp[flutter::EncodableValue("address")] =
          flutter::EncodableValue(address);
      resp[flutter::EncodableValue("transport")] =
          flutter::EncodableValue("rfcomm");
      resp[flutter::EncodableValue("uuid")] =
          flutter::EncodableValue(used_uuid);
      resp[flutter::EncodableValue("hfpBattery")] =
          flutter::EncodableValue(hfp_battery);
      shared_result->Success(flutter::EncodableValue(resp));
    });

    flutter::EncodableMap evt;
    evt[flutter::EncodableValue("type")] = flutter::EncodableValue("connected");
    evt[flutter::EncodableValue("address")] = flutter::EncodableValue(address);
    evt[flutter::EncodableValue("transport")] =
        flutter::EncodableValue("rfcomm");
    evt[flutter::EncodableValue("hfpBattery")] =
        flutter::EncodableValue(hfp_battery);
    EmitEvent(evt);
  });
}

void BudsBluetoothBridge::StartReaderThread(SOCKET sock) {
  if (reader_thread_.joinable()) {
    reader_thread_.join();
  }
  reader_thread_ = std::thread([this, sock]() {
    std::vector<uint8_t> buffer(1024);
    while (!stop_reader_) {
      const int received = ::recv(sock, reinterpret_cast<char*>(buffer.data()),
                                  static_cast<int>(buffer.size()), 0);
      if (received > 0) {
        std::vector<uint8_t> packet(buffer.begin(), buffer.begin() + received);
        flutter::EncodableMap evt;
        evt[flutter::EncodableValue("type")] = flutter::EncodableValue("data");
        evt[flutter::EncodableValue("bytes")] =
            flutter::EncodableValue(packet);
        evt[flutter::EncodableValue("transport")] =
            flutter::EncodableValue("rfcomm");
        EmitEvent(evt);
      } else {
        if (!stop_reader_) {
          DisconnectInternal(true, received == 0 ? "Remote closed connection"
                                                 : "RFCOMM read error");
        }
        break;
      }
    }
  });
}

void BudsBluetoothBridge::HandleWriteBytes(
    const std::vector<uint8_t>& bytes, std::unique_ptr<MethodResult> result) {
  SOCKET sock = INVALID_SOCKET;
  {
    std::lock_guard<std::mutex> lock(socket_mutex_);
    sock = rfcomm_socket_;
  }
  if (sock == INVALID_SOCKET) {
    result->Error("NOT_CONNECTED", "RFCOMM socket is not connected.");
    return;
  }

  size_t total_sent = 0;
  while (total_sent < bytes.size()) {
    const int sent = ::send(
        sock, reinterpret_cast<const char*>(bytes.data() + total_sent),
        static_cast<int>(bytes.size() - total_sent), 0);
    if (sent == SOCKET_ERROR) {
      result->Error("WRITE_FAILED",
                    "RFCOMM write failed: " + WsaErrorString(::WSAGetLastError()));
      return;
    }
    total_sent += static_cast<size_t>(sent);
  }
  result->Success(flutter::EncodableValue(true));
}

std::string BudsBluetoothBridge::HandleStartLocateTone(int side) {
  HandleStopLocateTone();

  // Locate ONLY the realme Buds T100 Windows waveOut device (never fall back to PC speakers).
  UINT target_dev_id = WAVE_MAPPER;
  bool found_buds = false;
  const UINT num_devs = ::waveOutGetNumDevs();
  for (UINT i = 0; i < num_devs; ++i) {
    WAVEOUTCAPSW caps{};
    if (::waveOutGetDevCapsW(i, &caps, sizeof(caps)) == MMSYSERR_NOERROR) {
      const std::string dev_name =
          ToLowerAscii(WideToUtf8(std::wstring(caps.szPname)));
      if (dev_name.find("t100") != std::string::npos ||
          dev_name.find("realme") != std::string::npos ||
          dev_name.find("techlife") != std::string::npos) {
        target_dev_id = i;
        found_buds = true;
        break;
      }
    }
  }
  if (!found_buds) {
    return "realme Buds T100 audio output not found on this PC.";
  }

  // Generate a 1.0s stereo 16-bit PCM locating chime panned strictly to L, R, or Both.
  constexpr uint32_t kSampleRate = 44100;
  constexpr uint16_t kChannels = 2;
  constexpr uint16_t kBitsPerSample = 16;
  constexpr uint32_t kDurationSamples = kSampleRate;  // 1.0s loop
  constexpr double kTwoPi = 6.283185307179586;

  locate_pcm_buffer_.assign(kDurationSamples * kChannels, 0);
  const double left_gain = (side == 1 || side == 3) ? 0.92 : 0.0;
  const double right_gain = (side == 2 || side == 3) ? 0.92 : 0.0;

  for (uint32_t i = 0; i < kDurationSamples; ++i) {
    const double t = static_cast<double>(i) / static_cast<double>(kSampleRate);
    double env = 0.0;
    double freq = 0.0;

    if (t < 0.16) {
      freq = 1850.0;
      const double local = t / 0.16;
      env = std::min(1.0, std::min(local / 0.08, (1.0 - local) / 0.12));
    } else if (t >= 0.22 && t < 0.44) {
      freq = 2650.0;
      const double local = (t - 0.22) / 0.22;
      env = std::min(1.0, std::min(local / 0.06, (1.0 - local) / 0.12));
    }

    const double sample =
        env * (0.75 * std::sin(kTwoPi * freq * t) +
               0.25 * std::sin(kTwoPi * freq * 2.0 * t));
    locate_pcm_buffer_[i * 2] =
        static_cast<int16_t>(std::clamp(sample * left_gain, -1.0, 1.0) * 32767.0);
    locate_pcm_buffer_[i * 2 + 1] =
        static_cast<int16_t>(std::clamp(sample * right_gain, -1.0, 1.0) * 32767.0);
  }

  WAVEFORMATEX wfx{};
  wfx.wFormatTag = WAVE_FORMAT_PCM;
  wfx.nChannels = kChannels;
  wfx.nSamplesPerSec = kSampleRate;
  wfx.wBitsPerSample = kBitsPerSample;
  wfx.nBlockAlign = (kChannels * kBitsPerSample) / 8;
  wfx.nAvgBytesPerSec = kSampleRate * wfx.nBlockAlign;

  HWAVEOUT hwo = nullptr;
  if (::waveOutOpen(&hwo, target_dev_id, &wfx, 0, 0, CALLBACK_NULL) !=
      MMSYSERR_NOERROR) {
    locate_pcm_buffer_.clear();
    return "Could not open realme Buds T100 audio device.";
  }

  auto* hdr = new WAVEHDR{};
  hdr->lpData = reinterpret_cast<LPSTR>(locate_pcm_buffer_.data());
  hdr->dwBufferLength =
      static_cast<DWORD>(locate_pcm_buffer_.size() * sizeof(int16_t));
  hdr->dwFlags = WHDR_BEGINLOOP | WHDR_ENDLOOP;
  hdr->dwLoops = 0xFFFFFFFF;

  if (::waveOutPrepareHeader(hwo, hdr, sizeof(WAVEHDR)) != MMSYSERR_NOERROR ||
      ::waveOutWrite(hwo, hdr, sizeof(WAVEHDR)) != MMSYSERR_NOERROR) {
    ::waveOutUnprepareHeader(hwo, hdr, sizeof(WAVEHDR));
    ::waveOutClose(hwo);
    delete hdr;
    locate_pcm_buffer_.clear();
    return "Could not start locating chime on realme Buds T100.";
  }

  locate_wave_out_ = hwo;
  locate_wave_hdr_ = hdr;
  return {};
}

void BudsBluetoothBridge::HandleStopLocateTone() {
  if (locate_wave_out_ != nullptr) {
    HWAVEOUT hwo = reinterpret_cast<HWAVEOUT>(locate_wave_out_);
    auto* hdr = reinterpret_cast<WAVEHDR*>(locate_wave_hdr_);
    ::waveOutReset(hwo);
    if (hdr != nullptr) {
      ::waveOutUnprepareHeader(hwo, hdr, sizeof(WAVEHDR));
      delete hdr;
    }
    ::waveOutClose(hwo);
    locate_wave_out_ = nullptr;
    locate_wave_hdr_ = nullptr;
  }
  locate_pcm_buffer_.clear();
}

void BudsBluetoothBridge::HandleEnableBluetooth(
    std::unique_ptr<MethodResult> result) {
  if (HasBluetoothRadio()) {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  auto shared_result = std::shared_ptr<MethodResult>(std::move(result));
  std::thread([this, shared_result]() {
    // Use WinRT Windows.Devices.Radios.Radio via hidden PowerShell to turn Bluetooth radio ON.
    const wchar_t* cmd =
        L"powershell.exe -NoProfile -WindowStyle Hidden -Command \""
        L"Add-Type -AssemblyName System.Runtime.WindowsRuntime; "
        L"$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | "
        L"Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 "
        L"-and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]; "
        L"Function Await($op, $t) { "
        L"$net = $asTask.MakeGenericMethod($t).Invoke($null, @($op)); "
        L"$net.Wait(-1) | Out-Null; $net.Result }; "
        L"[Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null; "
        L"[Windows.Devices.Radios.RadioAccessStatus,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null; "
        L"Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) "
        L"([Windows.Devices.Radios.RadioAccessStatus]) | Out-Null; "
        L"$radios = Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) "
        L"([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]); "
        L"$bt = $radios | Where-Object { $_.Kind -eq 'Bluetooth' }; "
        L"foreach ($r in $bt) { "
        L"Await ($r.SetStateAsync([Windows.Devices.Radios.RadioState]::On)) "
        L"([Windows.Devices.Radios.RadioAccessStatus]) | Out-Null }\"";

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    PROCESS_INFORMATION pi{};
    std::wstring mutable_cmd(cmd);
    if (::CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr, FALSE,
                         CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
      ::WaitForSingleObject(pi.hProcess, 12000);
      ::CloseHandle(pi.hProcess);
      ::CloseHandle(pi.hThread);
    }

    // Give Windows Bluetooth stack a moment to bring up the radio.
    bool enabled = false;
    for (int i = 0; i < 10; ++i) {
      if (HasBluetoothRadio()) {
        enabled = true;
        break;
      }
      ::Sleep(300);
    }

    EnqueueUiTask([shared_result, enabled]() {
      shared_result->Success(flutter::EncodableValue(enabled));
    });
  }).detach();
}

void BudsBluetoothBridge::HandleSetAudioConnection(
    const std::string& address, bool connect,
    std::unique_ptr<MethodResult> result) {
  BTH_ADDR bth_addr = 0;
  if (!ParseMacAddress(address, &bth_addr)) {
    result->Error("INVALID_ADDR", "Invalid Bluetooth MAC address.");
    return;
  }

  auto shared_result = std::shared_ptr<MethodResult>(std::move(result));
  std::thread([this, bth_addr, connect, shared_result]() {
    HANDLE radio = nullptr;
    BLUETOOTH_FIND_RADIO_PARAMS rparams{};
    rparams.dwSize = sizeof(rparams);
    HBLUETOOTH_RADIO_FIND hfind = ::BluetoothFindFirstRadio(&rparams, &radio);
    if (hfind != nullptr) {
      ::BluetoothFindRadioClose(hfind);
    }

    BLUETOOTH_DEVICE_INFO dev_info{};
    dev_info.dwSize = sizeof(dev_info);
    dev_info.Address.ullLong = bth_addr;

    DWORD rc1 = ERROR_INVALID_HANDLE;
    DWORD rc2 = ERROR_INVALID_HANDLE;

    if (radio != nullptr) {
      // Audio Sink (A2DP) = 0000110B, Handsfree (HFP) = 0000111E
      GUID a2dp{};
      GUID hfp{};
      ParseGuidString("0000110B-0000-1000-8000-00805F9B34FB", &a2dp);
      ParseGuidString("0000111E-0000-1000-8000-00805F9B34FB", &hfp);

      if (!connect) {
        // First disable A2DP/HFP services, then issue IOCTL_BTH_DISCONNECT_DEVICE
        // so Windows immediately drops the ACL link and frees the earbuds for Mobile.
        rc1 = ::BluetoothSetServiceState(radio, &dev_info, &a2dp,
                                         BLUETOOTH_SERVICE_DISABLE);
        rc2 = ::BluetoothSetServiceState(radio, &dev_info, &hfp,
                                         BLUETOOTH_SERVICE_DISABLE);
        DWORD bytes_returned = 0;
        ULONGLONG raw_addr = static_cast<ULONGLONG>(bth_addr);
        BOOL ioctl_ok = ::DeviceIoControl(
            radio, kIoctlBthDisconnectDevice, &raw_addr, sizeof(raw_addr),
            nullptr, 0, &bytes_returned, nullptr);
        if (ioctl_ok) {
          rc1 = ERROR_SUCCESS;
        }
      } else {
        // Re-enable A2DP/HFP services to pull the earbuds onto Windows.
        rc1 = ::BluetoothSetServiceState(radio, &dev_info, &a2dp,
                                         BLUETOOTH_SERVICE_ENABLE);
        rc2 = ::BluetoothSetServiceState(radio, &dev_info, &hfp,
                                         BLUETOOTH_SERVICE_ENABLE);
        if (rc1 != ERROR_SUCCESS && rc2 != ERROR_SUCCESS) {
          // Force reconnect cycle if Windows considers the services already enabled.
          ::BluetoothSetServiceState(radio, &dev_info, &a2dp,
                                     BLUETOOTH_SERVICE_DISABLE);
          ::BluetoothSetServiceState(radio, &dev_info, &hfp,
                                     BLUETOOTH_SERVICE_DISABLE);
          ::Sleep(250);
          rc1 = ::BluetoothSetServiceState(radio, &dev_info, &a2dp,
                                           BLUETOOTH_SERVICE_ENABLE);
          rc2 = ::BluetoothSetServiceState(radio, &dev_info, &hfp,
                                           BLUETOOTH_SERVICE_ENABLE);
        }
      }
      ::CloseHandle(radio);
    }

    const bool ok = (rc1 == ERROR_SUCCESS || rc2 == ERROR_SUCCESS);
    EnqueueUiTask([shared_result, ok]() {
      shared_result->Success(flutter::EncodableValue(ok));
    });
  }).detach();
}

void BudsBluetoothBridge::HandleStartPeerServer(
    std::unique_ptr<MethodResult> result) {
  if (!wsa_initialized_ || !HasBluetoothRadio()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    if (peer_listen_socket_ != INVALID_SOCKET) {
      result->Success(flutter::EncodableValue(true));
      return;
    }
  }

  GUID peer_guid{};
  if (!ParseGuidString(kPeerSwitchUuid, &peer_guid)) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  SOCKET listen_sock = ::socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (listen_sock == INVALID_SOCKET) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  SOCKADDR_BTH sa{};
  sa.addressFamily = AF_BTH;
  sa.port = BT_PORT_ANY;
  if (::bind(listen_sock, reinterpret_cast<SOCKADDR*>(&sa), sizeof(sa)) ==
      SOCKET_ERROR) {
    ::closesocket(listen_sock);
    result->Success(flutter::EncodableValue(false));
    return;
  }

  int addr_len = sizeof(sa);
  if (::getsockname(listen_sock, reinterpret_cast<SOCKADDR*>(&sa), &addr_len) ==
      SOCKET_ERROR) {
    ::closesocket(listen_sock);
    result->Success(flutter::EncodableValue(false));
    return;
  }

  // Register SDP record so the paired Android phone finds us by kPeerSwitchUuid.
  CSADDR_INFO cs_addr{};
  cs_addr.LocalAddr.lpSockaddr = reinterpret_cast<LPSOCKADDR>(&sa);
  cs_addr.LocalAddr.iSockaddrLength = sizeof(sa);
  cs_addr.iSocketType = SOCK_STREAM;
  cs_addr.iProtocol = BTHPROTO_RFCOMM;

  WSAQUERYSETW wsa_qs{};
  wsa_qs.dwSize = sizeof(wsa_qs);
  wsa_qs.lpszServiceInstanceName = const_cast<LPWSTR>(L"RealmeBudsT100Switch");
  wsa_qs.lpServiceClassId = &peer_guid;
  wsa_qs.lpszComment = const_cast<LPWSTR>(L"PC <-> Mobile Switch");
  wsa_qs.dwNameSpace = NS_BTH;
  wsa_qs.dwNumberOfCsAddrs = 1;
  wsa_qs.lpcsaBuffer = &cs_addr;
  ::WSASetServiceW(&wsa_qs, RNRSERVICE_REGISTER, 0);

  if (::listen(listen_sock, 2) == SOCKET_ERROR) {
    ::closesocket(listen_sock);
    result->Success(flutter::EncodableValue(false));
    return;
  }

  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    stop_peer_ = false;
    peer_listen_socket_ = listen_sock;
  }

  if (peer_accept_thread_.joinable()) {
    peer_accept_thread_.join();
  }
  peer_accept_thread_ = std::thread([this, listen_sock]() {
    while (!stop_peer_) {
      SOCKADDR_BTH remote{};
      int rlen = sizeof(remote);
      SOCKET client = ::accept(listen_sock,
                               reinterpret_cast<SOCKADDR*>(&remote), &rlen);
      if (client == INVALID_SOCKET) {
        if (stop_peer_) break;
        ::Sleep(200);
        continue;
      }
    const std::string addr = FormatMacAddress(remote.btAddr);
      {
        std::lock_guard<std::mutex> lock(peer_mutex_);
        if (peer_socket_ != INVALID_SOCKET) {
          // Keep existing healthy peer socket instead of dropping an in-flight RPC.
          ::closesocket(client);
          continue;
        }
      }
      StartPeerReader(client, "Mobile Peer", addr);
    }
  });

  result->Success(flutter::EncodableValue(true));
}

void BudsBluetoothBridge::HandleConnectPeerBt(
    std::unique_ptr<MethodResult> result) {
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    if (peer_socket_ != INVALID_SOCKET) {
      result->Success(flutter::EncodableValue(true));
      return;
    }
  }
  if (!wsa_initialized_ || !HasBluetoothRadio()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  auto shared_result = std::shared_ptr<MethodResult>(std::move(result));
  if (peer_connect_thread_.joinable()) {
    peer_connect_thread_.join();
  }
  peer_connect_thread_ = std::thread([this, shared_result]() {
    GUID peer_guid{};
    if (!ParseGuidString(kPeerSwitchUuid, &peer_guid)) {
      EnqueueUiTask([shared_result]() {
        shared_result->Success(flutter::EncodableValue(false));
      });
      return;
    }

    BLUETOOTH_DEVICE_SEARCH_PARAMS sp{};
    sp.dwSize = sizeof(sp);
    sp.fReturnAuthenticated = TRUE;
    sp.fReturnRemembered = TRUE;
    sp.fReturnConnected = TRUE;
    sp.fReturnUnknown = FALSE;
    sp.fIssueInquiry = FALSE;

    BLUETOOTH_DEVICE_INFO info{};
    info.dwSize = sizeof(info);
    HBLUETOOTH_DEVICE_FIND hfind = ::BluetoothFindFirstDevice(&sp, &info);
    bool connected = false;
    if (hfind != nullptr) {
      do {
        const std::string name = WideToUtf8(std::wstring(info.szName));
        if (IsLikelyBudsT100Name(name) ||
            ToLowerAscii(name).find("tws") != std::string::npos ||
            ToLowerAscii(name).find("buds") != std::string::npos) {
          continue;
        }
        SOCKET s = ::socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
        if (s == INVALID_SOCKET) continue;
        SOCKADDR_BTH sa{};
        sa.addressFamily = AF_BTH;
        sa.btAddr = info.Address.ullLong;
        sa.serviceClassId = peer_guid;
        sa.port = 0;
        if (::connect(s, reinterpret_cast<SOCKADDR*>(&sa), sizeof(sa)) == 0) {
          const std::string addr = FormatMacAddress(info.Address.ullLong);
          StartPeerReader(s, name.empty() ? "Mobile Peer" : name, addr);
          connected = true;
          break;
        }
        ::closesocket(s);
      } while (::BluetoothFindNextDevice(hfind, &info));
      ::BluetoothFindDeviceClose(hfind);
    }

    EnqueueUiTask([shared_result, connected]() {
      shared_result->Success(flutter::EncodableValue(connected));
    });
  });
}

void BudsBluetoothBridge::SendPeerLineRaw(const std::string& message) {
  SOCKET sock = INVALID_SOCKET;
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    sock = peer_socket_;
  }
  if (sock == INVALID_SOCKET || message.empty()) return;
  const std::string line = message.back() == '\n' ? message : (message + "\n");
  ::send(sock, line.data(), static_cast<int>(line.size()), 0);
}

std::string BudsBluetoothBridge::FindBudsAddressSync() {
  if (!last_known_buds_address_.empty()) return last_known_buds_address_;
  if (!HasBluetoothRadio()) return {};

  BLUETOOTH_DEVICE_SEARCH_PARAMS sp{};
  sp.dwSize = sizeof(sp);
  sp.fReturnAuthenticated = TRUE;
  sp.fReturnRemembered = TRUE;
  sp.fReturnConnected = TRUE;
  sp.fReturnUnknown = FALSE;
  sp.fIssueInquiry = FALSE;

  BLUETOOTH_DEVICE_INFO info{};
  info.dwSize = sizeof(info);
  HBLUETOOTH_DEVICE_FIND hfind = ::BluetoothFindFirstDevice(&sp, &info);
  if (hfind != nullptr) {
    do {
      const std::string name = WideToUtf8(std::wstring(info.szName));
      if (IsLikelyBudsT100Name(name)) {
        last_known_buds_address_ = FormatMacAddress(info.Address.ullLong);
        break;
      }
    } while (::BluetoothFindNextDevice(hfind, &info));
    ::BluetoothFindDeviceClose(hfind);
  }
  return last_known_buds_address_;
}

bool BudsBluetoothBridge::IsBudsConnectedSync(const std::string& address) {
  if (address.empty()) return false;
  bool pnp_conn = false;
  int pnp_bat = -1;
  QueryPnpBluetoothStatus(address, &pnp_conn, &pnp_bat);
  return pnp_conn || !connected_address_.empty();
}

bool BudsBluetoothBridge::EnableBluetoothSync() {
  if (HasBluetoothRadio()) return true;
  const wchar_t* cmd =
      L"powershell.exe -NoProfile -WindowStyle Hidden -Command \""
      L"Add-Type -AssemblyName System.Runtime.WindowsRuntime; "
      L"$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | "
      L"Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 "
      L"-and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]; "
      L"Function Await($op, $t) { "
      L"$net = $asTask.MakeGenericMethod($t).Invoke($null, @($op)); "
      L"$net.Wait(-1) | Out-Null; $net.Result }; "
      L"[Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null; "
      L"[Windows.Devices.Radios.RadioAccessStatus,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null; "
      L"Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) "
      L"([Windows.Devices.Radios.RadioAccessStatus]) | Out-Null; "
      L"$radios = Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) "
      L"([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]); "
      L"$bt = $radios | Where-Object { $_.Kind -eq 'Bluetooth' }; "
      L"foreach ($r in $bt) { "
      L"Await ($r.SetStateAsync([Windows.Devices.Radios.RadioState]::On)) "
      L"([Windows.Devices.Radios.RadioAccessStatus]) | Out-Null }\"";

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi{};
  std::wstring mutable_cmd(cmd);
  if (::CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    ::WaitForSingleObject(pi.hProcess, 12000);
    ::CloseHandle(pi.hProcess);
    ::CloseHandle(pi.hThread);
  }
  for (int i = 0; i < 10; ++i) {
    if (HasBluetoothRadio()) return true;
    ::Sleep(300);
  }
  return false;
}

void BudsBluetoothBridge::SetAudioConnectionSync(const std::string& address,
                                                 bool connect) {
  BTH_ADDR bth_addr = 0;
  if (!ParseMacAddress(address, &bth_addr)) return;
  HANDLE radio = nullptr;
  BLUETOOTH_FIND_RADIO_PARAMS rparams{};
  rparams.dwSize = sizeof(rparams);
  HBLUETOOTH_RADIO_FIND hfind = ::BluetoothFindFirstRadio(&rparams, &radio);
  if (hfind != nullptr) ::BluetoothFindRadioClose(hfind);
  if (radio == nullptr) return;

  BLUETOOTH_DEVICE_INFO dev_info{};
  dev_info.dwSize = sizeof(dev_info);
  dev_info.Address.ullLong = bth_addr;

  GUID a2dp{};
  GUID hfp{};
  ParseGuidString("0000110B-0000-1000-8000-00805F9B34FB", &a2dp);
  ParseGuidString("0000111E-0000-1000-8000-00805F9B34FB", &hfp);

  if (!connect) {
    ::BluetoothSetServiceState(radio, &dev_info, &a2dp, BLUETOOTH_SERVICE_DISABLE);
    ::BluetoothSetServiceState(radio, &dev_info, &hfp, BLUETOOTH_SERVICE_DISABLE);
    DWORD bytes_returned = 0;
    ULONGLONG raw_addr = static_cast<ULONGLONG>(bth_addr);
    ::DeviceIoControl(radio, kIoctlBthDisconnectDevice, &raw_addr,
                      sizeof(raw_addr), nullptr, 0, &bytes_returned, nullptr);
  } else {
    DWORD rc1 = ::BluetoothSetServiceState(radio, &dev_info, &a2dp,
                                           BLUETOOTH_SERVICE_ENABLE);
    DWORD rc2 = ::BluetoothSetServiceState(radio, &dev_info, &hfp,
                                           BLUETOOTH_SERVICE_ENABLE);
    if (rc1 != ERROR_SUCCESS && rc2 != ERROR_SUCCESS) {
      ::BluetoothSetServiceState(radio, &dev_info, &a2dp, BLUETOOTH_SERVICE_DISABLE);
      ::BluetoothSetServiceState(radio, &dev_info, &hfp, BLUETOOTH_SERVICE_DISABLE);
      ::Sleep(250);
      ::BluetoothSetServiceState(radio, &dev_info, &a2dp, BLUETOOTH_SERVICE_ENABLE);
      ::BluetoothSetServiceState(radio, &dev_info, &hfp, BLUETOOTH_SERVICE_ENABLE);
    }
  }
  ::CloseHandle(radio);
}

void BudsBluetoothBridge::SendNativeStatusToPeer() {
  const std::string addr = FindBudsAddressSync();
  const bool bt_on = HasBluetoothRadio();
  const bool conn = bt_on && IsBudsConnectedSync(addr);
  std::ostringstream oss;
  oss << "{\"type\":\"status\",\"role\":\"pc\",\"connected\":"
      << (conn ? "true" : "false")
      << ",\"btEnabled\":" << (bt_on ? "true" : "false") << "}";
  SendPeerLineRaw(oss.str());
}

void BudsBluetoothBridge::ExecuteNativeRelease(int req_id) {
  release_hold_until_ms_.store(NowEpochMs() + 25000);
  HandleStopLocateTone();
  DisconnectInternal(true, "Switched to Mobile");
  const std::string addr = FindBudsAddressSync();
  if (!addr.empty()) {
    SetAudioConnectionSync(addr, false);
  }
  if (req_id >= 0) {
    std::ostringstream oss;
    oss << "{\"type\":\"reply\",\"id\":" << req_id
        << ",\"ok\":true,\"released\":true,\"connected\":false}";
    SendPeerLineRaw(oss.str());
  }
  SendNativeStatusToPeer();
  flutter::EncodableMap evt;
  evt[flutter::EncodableValue("type")] =
      flutter::EncodableValue("nativeReleased");
  EmitEvent(evt);
}

void BudsBluetoothBridge::ExecuteNativeTakeover(int req_id) {
  release_hold_until_ms_.store(0);
  const bool bt_on = EnableBluetoothSync();
  const std::string addr = FindBudsAddressSync();
  bool connected = false;
  if (bt_on && !addr.empty()) {
    SetAudioConnectionSync(addr, true);
    for (int i = 0; i < 8; ++i) {
      ::Sleep(400);
      if (IsBudsConnectedSync(addr)) {
        connected = true;
        break;
      }
    }
  }
  if (req_id >= 0) {
    std::ostringstream oss;
    oss << "{\"type\":\"reply\",\"id\":" << req_id
        << ",\"ok\":true,\"connected\":" << (connected ? "true" : "false")
        << ",\"btEnabled\":" << (bt_on ? "true" : "false") << "}";
    SendPeerLineRaw(oss.str());
  }
  SendNativeStatusToPeer();
  flutter::EncodableMap evt;
  evt[flutter::EncodableValue("type")] =
      flutter::EncodableValue("nativeTakenOver");
  evt[flutter::EncodableValue("address")] = flutter::EncodableValue(addr);
  EmitEvent(evt);
}

void BudsBluetoothBridge::StartPeerReader(SOCKET sock, const std::string& name,
                                          const std::string& addr) {
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    peer_socket_ = sock;
    peer_address_ = addr;
  }

  flutter::EncodableMap evt;
  evt[flutter::EncodableValue("type")] =
      flutter::EncodableValue("peerBtConnected");
  evt[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
  evt[flutter::EncodableValue("address")] = flutter::EncodableValue(addr);
  EmitEvent(evt);

  // Immediately push live PC status to phone upon Bluetooth link up.
  std::thread([this]() { SendNativeStatusToPeer(); }).detach();

  if (peer_reader_thread_.joinable()) {
    peer_reader_thread_.detach();
  }
  peer_reader_thread_ = std::thread([this, sock]() {
    std::string accum;
    char buf[1024];
    while (!stop_peer_) {
      const int n = ::recv(sock, buf, sizeof(buf), 0);
      if (n <= 0) break;
      accum.append(buf, static_cast<size_t>(n));
      size_t pos = 0;
      while ((pos = accum.find('\n')) != std::string::npos) {
        std::string line = accum.substr(0, pos);
        accum.erase(0, pos + 1);
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.empty()) continue;

        // Handle `release` and `takeover` directly in native C++ so switching
        // works INSTANTLY even when the Windows window is hidden in the tray!
        const std::string type = ExtractJsonString(line, "type");
        if (type == "cmd") {
          const std::string action = ExtractJsonString(line, "action");
          const int id = ExtractJsonInt(line, "id", -1);
          if (action == "release") {
            std::thread([this, id]() { ExecuteNativeRelease(id); }).detach();
            continue;
          }
          if (action == "takeover") {
            std::thread([this, id]() { ExecuteNativeTakeover(id); }).detach();
            continue;
          }
        }

        flutter::EncodableMap mevt;
        mevt[flutter::EncodableValue("type")] =
            flutter::EncodableValue("peerBtMessage");
        mevt[flutter::EncodableValue("message")] =
            flutter::EncodableValue(line);
        EmitEvent(mevt);
      }
    }
    bool was_current = false;
    {
      std::lock_guard<std::mutex> lock(peer_mutex_);
      if (peer_socket_ == sock) {
        peer_socket_ = INVALID_SOCKET;
        peer_address_.clear();
        was_current = true;
      }
    }
    ::closesocket(sock);
    if (was_current && !stop_peer_) {
      flutter::EncodableMap devt;
      devt[flutter::EncodableValue("type")] =
          flutter::EncodableValue("peerBtDisconnected");
      EmitEvent(devt);
    }
  });
}

void BudsBluetoothBridge::ClosePeerSocket(bool notify) {
  SOCKET to_close = INVALID_SOCKET;
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    to_close = peer_socket_;
    peer_socket_ = INVALID_SOCKET;
    peer_address_.clear();
  }
  if (to_close != INVALID_SOCKET) {
    ::shutdown(to_close, SD_BOTH);
    ::closesocket(to_close);
    if (notify) {
      flutter::EncodableMap evt;
      evt[flutter::EncodableValue("type")] =
          flutter::EncodableValue("peerBtDisconnected");
      EmitEvent(evt);
    }
  }
}

void BudsBluetoothBridge::HandleSendPeerBtMessage(
    const std::string& message, std::unique_ptr<MethodResult> result) {
  SOCKET sock = INVALID_SOCKET;
  {
    std::lock_guard<std::mutex> lock(peer_mutex_);
    sock = peer_socket_;
  }
  if (sock == INVALID_SOCKET || message.empty()) {
    result->Success(flutter::EncodableValue(false));
    return;
  }
  const std::string line =
      message.back() == '\n' ? message : (message + "\n");
  const int sent =
      ::send(sock, line.data(), static_cast<int>(line.size()), 0);
  result->Success(flutter::EncodableValue(sent == static_cast<int>(line.size())));
}

void BudsBluetoothBridge::DisconnectInternal(bool notify,
                                             const std::string& reason) {
  SOCKET to_close = INVALID_SOCKET;
  std::string old_addr;
  {
    std::lock_guard<std::mutex> lock(socket_mutex_);
    stop_reader_ = true;
    to_close = rfcomm_socket_;
    rfcomm_socket_ = INVALID_SOCKET;
    old_addr = connected_address_;
    connected_address_.clear();
    active_transport_ = "none";
  }

  if (to_close != INVALID_SOCKET) {
    ::shutdown(to_close, SD_BOTH);
    ::closesocket(to_close);
  }

  if (notify && !old_addr.empty()) {
    flutter::EncodableMap evt;
    evt[flutter::EncodableValue("type")] =
        flutter::EncodableValue("disconnected");
    evt[flutter::EncodableValue("address")] = flutter::EncodableValue(old_addr);
    evt[flutter::EncodableValue("reason")] = flutter::EncodableValue(reason);
    EmitEvent(evt);
  }
}

bool BudsBluetoothBridge::ParseMacAddress(const std::string& mac,
                                          BTH_ADDR* out_addr) {
  unsigned int b[6]{};
  if (sscanf_s(mac.c_str(), "%2x:%2x:%2x:%2x:%2x:%2x", &b[0], &b[1], &b[2],
               &b[3], &b[4], &b[5]) != 6 &&
      sscanf_s(mac.c_str(), "%2x-%2x-%2x-%2x-%2x-%2x", &b[0], &b[1], &b[2],
               &b[3], &b[4], &b[5]) != 6) {
    return false;
  }
  BTH_ADDR addr = 0;
  for (int i = 0; i < 6; ++i) {
    addr = (addr << 8) | static_cast<BTH_ADDR>(b[i] & 0xFF);
  }
  *out_addr = addr;
  return true;
}

bool BudsBluetoothBridge::ParseGuidString(const std::string& uuid_str,
                                          GUID* out_guid) {
  unsigned long d1 = 0;
  unsigned int d2 = 0, d3 = 0;
  unsigned int d4[8]{};
  if (sscanf_s(uuid_str.c_str(),
               "%8lx-%4x-%4x-%2x%2x-%2x%2x%2x%2x%2x%2x", &d1, &d2, &d3,
               &d4[0], &d4[1], &d4[2], &d4[3], &d4[4], &d4[5], &d4[6],
               &d4[7]) != 11) {
    return false;
  }
  out_guid->Data1 = static_cast<unsigned long>(d1);
  out_guid->Data2 = static_cast<unsigned short>(d2);
  out_guid->Data3 = static_cast<unsigned short>(d3);
  for (int i = 0; i < 8; ++i) {
    out_guid->Data4[i] = static_cast<unsigned char>(d4[i] & 0xFF);
  }
  return true;
}

std::string BudsBluetoothBridge::FormatMacAddress(BTH_ADDR addr) {
  char buf[18]{};
  std::snprintf(buf, sizeof(buf), "%02X:%02X:%02X:%02X:%02X:%02X",
                static_cast<unsigned int>((addr >> 40) & 0xFF),
                static_cast<unsigned int>((addr >> 32) & 0xFF),
                static_cast<unsigned int>((addr >> 24) & 0xFF),
                static_cast<unsigned int>((addr >> 16) & 0xFF),
                static_cast<unsigned int>((addr >> 8) & 0xFF),
                static_cast<unsigned int>(addr & 0xFF));
  return std::string(buf);
}

std::string BudsBluetoothBridge::StripMacSeparators(const std::string& mac) {
  std::string out;
  out.reserve(12);
  for (unsigned char c : mac) {
    if (std::isxdigit(c)) {
      out.push_back(static_cast<char>(std::toupper(c)));
    }
  }
  return out;
}

void BudsBluetoothBridge::QueryPnpBluetoothStatus(const std::string& mac,
                                                  bool* out_connected,
                                                  int* out_battery) {
  *out_connected = false;
  *out_battery = -1;

  const std::string target_hex = StripMacSeparators(mac);
  if (target_hex.size() != 12) return;

  HDEVINFO hdev = ::SetupDiGetClassDevsW(
      nullptr, nullptr, nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
  if (hdev == INVALID_HANDLE_VALUE) return;

  SP_DEVINFO_DATA dev_data{};
  dev_data.cbSize = sizeof(SP_DEVINFO_DATA);

  for (DWORD idx = 0; ::SetupDiEnumDeviceInfo(hdev, idx, &dev_data); ++idx) {
    wchar_t id_buf[512]{};
    DWORD required = 0;
    if (!::SetupDiGetDeviceInstanceIdW(hdev, &dev_data, id_buf, 512,
                                       &required)) {
      continue;
    }

    std::string instance_id = ToLowerAscii(WideToUtf8(std::wstring(id_buf)));
    const std::string target_lower = ToLowerAscii(target_hex);
    bool matches = instance_id.find(target_lower) != std::string::npos;

    // BTHHFENUM\BTHHFPAUDIO child nodes don't contain the MAC directly; check DEVPKEY_Device_Parent.
    if (!matches && instance_id.find("bthhfenum\\") != std::string::npos) {
      DEVPROPTYPE ptype = 0;
      wchar_t parent_buf[512]{};
      if (::SetupDiGetDevicePropertyW(
              hdev, &dev_data, &DEVPKEY_Device_Parent, &ptype,
              reinterpret_cast<PBYTE>(parent_buf), sizeof(parent_buf),
              &required, 0)) {
        const std::string parent =
            ToLowerAscii(WideToUtf8(std::wstring(parent_buf)));
        matches = parent.find(target_lower) != std::string::npos;
      }
    }

    if (!matches) continue;

    // Check DEVPKEY_Device_IsConnected
    DEVPROPTYPE prop_type = 0;
    DEVPROP_BOOLEAN is_conn = DEVPROP_FALSE;
    if (::SetupDiGetDevicePropertyW(
            hdev, &dev_data, &kDevPkeyDeviceIsConnected, &prop_type,
            reinterpret_cast<PBYTE>(&is_conn), sizeof(is_conn), &required, 0) &&
        prop_type == DEVPROP_TYPE_BOOLEAN && is_conn != DEVPROP_FALSE) {
      *out_connected = true;
    }

    // Check DEVPKEY_Bluetooth_Battery (BYTE 0..100)
    BYTE bat = 0;
    if (*out_battery < 0 &&
        ::SetupDiGetDevicePropertyW(
            hdev, &dev_data, &kDevPkeyBluetoothBattery, &prop_type, &bat,
            sizeof(bat), &required, 0) &&
        prop_type == DEVPROP_TYPE_BYTE && bat <= 100) {
      *out_battery = static_cast<int>(bat);
    }
  }

  ::SetupDiDestroyDeviceInfoList(hdev);
}

std::string BudsBluetoothBridge::WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return {};
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                         static_cast<int>(wide.size()), nullptr,
                                         0, nullptr, nullptr);
  if (size <= 0) return {};
  std::string out(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                        out.data(), size, nullptr, nullptr);
  return out;
}
