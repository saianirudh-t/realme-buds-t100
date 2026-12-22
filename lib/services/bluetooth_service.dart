import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/buds_models.dart';
import '../protocol/oppo_buds_protocol.dart';

class BluetoothStateSnapshot {
  const BluetoothStateSnapshot({
    required this.supported,
    required this.enabled,
    required this.hasPermission,
    this.connectedAddress,
    this.transport = 'none',
    this.backendLabel = 'Unavailable',
  });

  final bool supported;
  final bool enabled;
  final bool hasPermission;
  final String? connectedAddress;
  final String transport;
  final String backendLabel;

  static const unsupported = BluetoothStateSnapshot(
    supported: false,
    enabled: false,
    hasPermission: false,
  );
}

/// Native Bluetooth service for realme Buds T100.
/// - **Android**: native Kotlin RFCOMM/SPP + BLE GATT + HFP battery bridge
/// - **Windows PC**: native C++ Win32 RFCOMM/SPP + PnP battery bridge
class BudsBluetoothService {
  static const MethodChannel _methodChannel =
      MethodChannel('com.realmebuds.t100/bluetooth');
  static const EventChannel _eventChannel =
      EventChannel('com.realmebuds.t100/bluetooth_events');

  Stream<Map<dynamic, dynamic>>? _events;

  bool get isNativeSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  bool get isWindowsNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  bool get isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String get activeBackendLabel {
    if (isAndroidNative) return 'Android Bluetooth';
    if (isWindowsNative) return 'Windows Bluetooth';
    return 'Demo Mode';
  }

  Stream<Map<dynamic, dynamic>> get events {
    if (!isNativeSupported) {
      return const Stream.empty();
    }
    _events ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
    return _events!;
  }

  Future<BluetoothStateSnapshot> checkState() async {
    if (!isNativeSupported) return BluetoothStateSnapshot.unsupported;
    try {
      final res = await _methodChannel
          .invokeMapMethod<String, dynamic>('checkBluetoothState');
      if (res == null) return BluetoothStateSnapshot.unsupported;
      return BluetoothStateSnapshot(
        supported: (res['supported'] as bool?) ?? false,
        enabled: (res['enabled'] as bool?) ?? false,
        hasPermission: (res['hasPermission'] as bool?) ?? false,
        connectedAddress: res['connectedAddress'] as String?,
        transport: (res['transport'] as String?) ?? 'none',
        backendLabel: activeBackendLabel,
      );
    } on PlatformException {
      return BluetoothStateSnapshot.unsupported;
    } on MissingPluginException {
      return BluetoothStateSnapshot.unsupported;
    }
  }

  Future<bool> requestPermissions() async {
    if (!isNativeSupported) return false;
    try {
      final granted =
          await _methodChannel.invokeMethod<bool>('requestPermissions');
      return granted ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> openBluetoothSettings() async {
    if (!isNativeSupported) return;
    await _methodChannel.invokeMethod<void>('openBluetoothSettings');
  }

  /// Automatically turns on Bluetooth if disabled.
  /// - Windows: WinRT `Windows.Devices.Radios.Radio`
  /// - Android <=12: direct `adapter.enable()`; Android 13+: system enable dialog
  Future<bool> enableBluetooth() async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>('enableBluetooth');
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> connectAudio(String address) async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'connectAudio',
        {'address': address},
      );
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> disconnectAudio(String address) async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'disconnectAudio',
        {'address': address},
      );
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<List<PairedBluetoothDevice>> getBondedDevices() async {
    if (!isNativeSupported) return const [];
    final list =
        await _methodChannel.invokeListMethod<dynamic>('getBondedDevices');
    if (list == null) return const [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(PairedBluetoothDevice.fromMap)
        .toList();
  }

  Future<Map<String, dynamic>> connectRfcomm({
    required String address,
    String uuid = OppoBudsProtocol.serviceUuid,
  }) async {
    final res = await _methodChannel.invokeMapMethod<String, dynamic>(
      'connectRfcomm',
      {'address': address, 'uuid': uuid},
    );
    return res ?? <String, dynamic>{};
  }

  Future<Map<String, dynamic>> connectBle({required String address}) async {
    final res = await _methodChannel.invokeMapMethod<String, dynamic>(
      'connectBle',
      {'address': address},
    );
    return res ?? <String, dynamic>{};
  }

  Future<void> disconnect() async {
    if (!isNativeSupported) return;
    await _methodChannel.invokeMethod<void>('disconnect');
  }

  Future<bool> writeBytes(Uint8List bytes) async {
    if (!isNativeSupported) return false;
    final ok = await _methodChannel.invokeMethod<bool>(
      'writeBytes',
      {'bytes': bytes},
    );
    return ok ?? false;
  }

  Future<int> getHfpBattery(String address) async {
    if (!isNativeSupported) return -1;
    final level = await _methodChannel.invokeMethod<int>(
      'getConnectedHfpBattery',
      {'address': address},
    );
    return level ?? -1;
  }

  /// Plays a repeating stereo-panned locating chime directly to the earbuds:
  /// `side`: 1 = Left only, 2 = Right only, 3 = Both.
  Future<void> startLocateTone({required int side}) async {
    if (!isNativeSupported) return;
    await _methodChannel.invokeMethod<void>(
      'startLocateTone',
      {'side': side},
    );
  }

  Future<void> stopLocateTone() async {
    if (!isNativeSupported) return;
    await _methodChannel.invokeMethod<void>('stopLocateTone');
  }

  /// Starts the Bluetooth RFCOMM peer server (`A1B2C3D4-E5F6-4711-8899-001122334455`)
  /// so the PC and Mobile apps can switch earbuds directly over Bluetooth without Wi-Fi.
  Future<bool> startPeerServer() async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>('startPeerServer');
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> connectPeerBt() async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>('connectPeerBt');
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> sendPeerBtMessage(String message) async {
    if (!isNativeSupported) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'sendPeerBtMessage',
        {'message': message},
      );
      return ok ?? false;
    } on PlatformException {
      return false;
    }
  }

  void dispose() {}
}
