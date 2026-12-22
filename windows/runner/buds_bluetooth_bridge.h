#ifndef RUNNER_BUDS_BLUETOOTH_BRIDGE_H_
#define RUNNER_BUDS_BLUETOOTH_BRIDGE_H_

// Must include winsock2 before windows.h to avoid winsock v1 conflicts.
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <winsock2.h>
#include <ws2bth.h>
#include <windows.h>
#include <bluetoothapis.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>
#include <vector>

constexpr UINT WM_BUDS_BT_CALLBACK = WM_APP + 101;
constexpr UINT WM_TRAY_ICON = WM_APP + 102;
constexpr UINT WM_SHOW_EXISTING_WINDOW = WM_APP + 103;

// Native Windows Classic Bluetooth RFCOMM/SPP bridge for realme Buds T100.
// Mirrors Android's BudsBluetoothBridge.kt channel contract exactly:
//   MethodChannel: com.realmebuds.t100/bluetooth
//   EventChannel : com.realmebuds.t100/bluetooth_events
class BudsBluetoothBridge {
 public:
  BudsBluetoothBridge(HWND hwnd, flutter::BinaryMessenger* messenger);
  ~BudsBluetoothBridge();

  BudsBluetoothBridge(const BudsBluetoothBridge&) = delete;
  BudsBluetoothBridge& operator=(const BudsBluetoothBridge&) = delete;

  // Must be invoked on the UI thread when WM_BUDS_BT_CALLBACK arrives.
  void ProcessPendingCallbacks();

 private:
  using MethodCall = flutter::MethodCall<flutter::EncodableValue>;
  using MethodResult = flutter::MethodResult<flutter::EncodableValue>;

  void HandleMethodCall(const MethodCall& call,
                        std::unique_ptr<MethodResult> result);

  void HandleCheckState(std::unique_ptr<MethodResult> result);
  void HandleGetBondedDevices(std::unique_ptr<MethodResult> result);
  void HandleConnectRfcomm(const std::string& address,
                           const std::string& uuid_str,
                           std::unique_ptr<MethodResult> result);
  void HandleWriteBytes(const std::vector<uint8_t>& bytes,
                        std::unique_ptr<MethodResult> result);
  std::string HandleStartLocateTone(int side);
  void HandleStopLocateTone();
  void HandleEnableBluetooth(std::unique_ptr<MethodResult> result);
  void HandleSetAudioConnection(const std::string& address, bool connect,
                                std::unique_ptr<MethodResult> result);
  void HandleStartPeerServer(std::unique_ptr<MethodResult> result);
  void HandleConnectPeerBt(std::unique_ptr<MethodResult> result);
  void HandleSendPeerBtMessage(const std::string& message,
                               std::unique_ptr<MethodResult> result);
  void StartPeerReader(SOCKET sock, const std::string& name,
                       const std::string& addr);
  void ClosePeerSocket(bool notify);
  void DisconnectInternal(bool notify, const std::string& reason);

  void StartReaderThread(SOCKET sock);
  void EnqueueUiTask(std::function<void()> task);
  void EmitEvent(const flutter::EncodableMap& payload);

  static bool ParseMacAddress(const std::string& mac, BTH_ADDR* out_addr);
  static bool ParseGuidString(const std::string& uuid_str, GUID* out_guid);
  static std::string FormatMacAddress(BTH_ADDR addr);
  static std::string StripMacSeparators(const std::string& mac);
  static std::string WideToUtf8(const std::wstring& wide);
  static bool HasBluetoothRadio();
  static void QueryPnpBluetoothStatus(const std::string& mac,
                                      bool* out_connected,
                                      int* out_battery);

  HWND hwnd_;
  bool wsa_initialized_ = false;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      method_channel_;
  std::unique_ptr<flutter::EventChannel<flutter::EncodableValue>>
      event_channel_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> event_sink_;

  std::mutex socket_mutex_;
  SOCKET rfcomm_socket_ = INVALID_SOCKET;
  std::atomic<bool> stop_reader_{false};
  std::thread reader_thread_;
  std::thread connect_thread_;

  std::string connected_address_;
  std::string active_transport_ = "none";

  std::mutex queue_mutex_;
  std::queue<std::function<void()>> ui_queue_;

  // Dedicated waveOut handle targeted exclusively at realme Buds T100 (never PC speakers).
  std::vector<int16_t> locate_pcm_buffer_;
  void* locate_wave_out_ = nullptr;
  void* locate_wave_hdr_ = nullptr;

  // Peer-to-peer Bluetooth RFCOMM link (PC <-> Mobile app remote switching).
  std::mutex peer_mutex_;
  SOCKET peer_listen_socket_ = INVALID_SOCKET;
  SOCKET peer_socket_ = INVALID_SOCKET;
  std::atomic<bool> stop_peer_{false};
  std::thread peer_accept_thread_;
  std::thread peer_reader_thread_;
  std::thread peer_connect_thread_;
  std::string peer_address_;
  std::string last_known_buds_address_;
  std::atomic<int64_t> release_hold_until_ms_{0};

  // Native background helpers so remote switching works even when the UI window is hidden.
  void SendPeerLineRaw(const std::string& message);
  void SendNativeStatusToPeer();
  void ExecuteNativeRelease(int req_id);
  void ExecuteNativeTakeover(int req_id);
  void SetAudioConnectionSync(const std::string& address, bool connect);
  bool EnableBluetoothSync();
  std::string FindBudsAddressSync();
  bool IsBudsConnectedSync(const std::string& address);
};

#endif  // RUNNER_BUDS_BLUETOOTH_BRIDGE_H_
