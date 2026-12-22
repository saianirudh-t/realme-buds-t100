import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/buds_models.dart';
import '../protocol/oppo_buds_protocol.dart';
import '../services/bluetooth_service.dart';
import '../services/handoff_service.dart';

class BudsController extends ChangeNotifier {
  BudsController({BudsBluetoothService? bluetoothService})
      : _bt = bluetoothService ?? BudsBluetoothService() {
    _init();
  }

  final BudsBluetoothService _bt;
  final OppoFrameDecoder _decoder = OppoFrameDecoder();
  late final HandoffService _handoff;
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;
  Timer? _batteryPollTimer;
  Timer? _statusPollTimer;
  DateTime? _lastAutoConnectAttempt;
  DateTime? _releaseHoldUntil;

  static const int _maxLogs = 150;
  static const String _prefColorway = 'colorway';
  static const String _prefSoundPreset = 'sound_preset';
  static const String _prefGameMode = 'game_mode';
  static const String _prefVolumeEnhancer = 'volume_enhancer';
  static const String _prefVolumeWarnAck = 'volume_warn_ack';
  static const String _prefDarkMode = 'dark_mode';
  static const String _prefLastAddress = 'last_address';
  static const String _prefLastName = 'last_name';

  SharedPreferences? _prefs;
  int _seq = 1;

  // Device & Connection state
  ConnectionStatus connectionStatus = ConnectionStatus.disconnected;
  TransportMode transportMode = TransportMode.rfcomm;
  bool demoModeActive = false;
  bool osConnected = false;
  bool rfcommConnected = false;
  String deviceName = 'realme Buds T100';
  String? deviceAddress;
  String firmwareVersion = 'Unknown';
  String latestFirmwareVersion = 'v1.1.0.24';
  String? productId;
  String? statusMessage;
  bool isBusy = false;
  bool isSwitchingHost = false;
  String? switchingLabel;

  // Bluetooth environment
  BluetoothStateSnapshot btState = BluetoothStateSnapshot.unsupported;
  List<PairedBluetoothDevice> pairedDevices = const [];

  // Buds T100 settings
  BudsColorway colorway = BudsColorway.popWhite;
  BatteryStatus battery = const BatteryStatus(source: 'Not connected');
  DateTime? lastBatteryUpdate;
  SoundPreset soundPreset = SoundPreset.bassBoostPlus;
  bool gameMode = false;
  bool volumeEnhancer = false;
  bool volumeWarningAcknowledged = false;
  bool darkMode = false;
  TouchControlsConfig touchControls = const TouchControlsConfig();

  // Find my earbuds
  bool ringingLeft = false;
  bool ringingRight = false;

  // Firmware check
  bool checkingFirmware = false;
  DateTime? lastFirmwareCheck;

  // Protocol Inspector logs
  final List<ProtocolLogEntry> logs = [];

  bool get isNativeBluetoothAvailable => _bt.isNativeSupported;
  bool get isWindowsNative => _bt.isWindowsNative;
  bool get isAndroidNative => _bt.isAndroidNative;
  String get activeBackendLabel => _bt.activeBackendLabel;
  bool get isDemoMode => demoModeActive;
  String get localHostRole => _handoff.localRole;
  bool get hasPeerOnline => _handoff.hasAnyPeer;
  bool get peerRadioEnabled => _handoff.peerRadioEnabled;
  String get oppositeRole => _handoff.oppositeRole;

  /// Returns `'pc'`, `'mobile'`, or `null` depending on which device currently holds the buds.
  String? get activeHostRole {
    if (isConnected && !demoModeActive) return _handoff.localRole;
    if (_handoff.peerHoldsBuds) return _handoff.oppositeRole;
    return null;
  }

  bool get isConnected =>
      demoModeActive || osConnected || rfcommConnected ||
      connectionStatus == ConnectionStatus.connected;

  String get connectionLabel {
    if (demoModeActive) return 'Demo Mode';
    if (rfcommConnected) return 'Connected · ${transportMode.label}';
    if (osConnected) return 'Connected · $activeBackendLabel';
    if (connectionStatus == ConnectionStatus.connecting) return 'Connecting...';
    return 'Disconnected';
  }

  int _nextSeq() {
    _seq = (_seq + 1) & 0xFF;
    if (_seq == 0) _seq = 1;
    return _seq;
  }

  Future<void> _init() async {
    _handoff = HandoffService(
      onRemoteRelease: _handleRemoteRelease,
      onRemoteTakeover: _handleRemoteTakeover,
      getLocalStatus: () => {
        'connected': !demoModeActive && (rfcommConnected || osConnected),
        'btEnabled': btState.enabled,
      },
      onPeersChanged: notifyListeners,
      sendBtMessage: _bt.sendPeerBtMessage,
    );

    _prefs = await SharedPreferences.getInstance();
    _loadPrefs();
    _eventSub = _bt.events.listen(_handleNativeEvent);

    if (!_bt.isNativeSupported) {
      // On Web / platforms without native Bluetooth, start in Demo Mode.
      enableDemoMode(silent: true);
      return;
    }

    await refreshBluetoothState(autoAttach: true);
    await _handoff.start();
    if (btState.enabled && btState.hasPermission) {
      unawaited(_bt.startPeerServer());
      unawaited(_bt.connectPeerBt());
    }
    _startOsStatusMonitor();
    notifyListeners();
  }

  void _loadPrefs() {
    final p = _prefs;
    if (p == null) return;
    colorway = BudsColorway.fromId(p.getString(_prefColorway));
    soundPreset = SoundPreset.fromId(p.getString(_prefSoundPreset));
    gameMode = p.getBool(_prefGameMode) ?? false;
    volumeEnhancer = p.getBool(_prefVolumeEnhancer) ?? false;
    volumeWarningAcknowledged = p.getBool(_prefVolumeWarnAck) ?? false;
    darkMode = p.getBool(_prefDarkMode) ?? false;
    deviceAddress = p.getString(_prefLastAddress);
    final savedName = p.getString(_prefLastName);
    if (savedName != null && savedName.isNotEmpty) {
      deviceName = savedName;
    }

    touchControls = TouchControlsConfig.fromMap({
      'leftDoubleTap': p.getString('tc_l_double'),
      'rightDoubleTap': p.getString('tc_r_double'),
      'leftTripleTap': p.getString('tc_l_triple'),
      'rightTripleTap': p.getString('tc_r_triple'),
      'leftHold': p.getString('tc_l_hold'),
      'rightHold': p.getString('tc_r_hold'),
      'bothHold': p.getString('tc_both_hold'),
    });
  }

  Future<void> _saveTouchControls() async {
    final p = _prefs;
    if (p == null) return;
    await p.setString('tc_l_double', touchControls.leftDoubleTap.id);
    await p.setString('tc_r_double', touchControls.rightDoubleTap.id);
    await p.setString('tc_l_triple', touchControls.leftTripleTap.id);
    await p.setString('tc_r_triple', touchControls.rightTripleTap.id);
    await p.setString('tc_l_hold', touchControls.leftHold.id);
    await p.setString('tc_r_hold', touchControls.rightHold.id);
    await p.setString('tc_both_hold', touchControls.bothHold.id);
  }

  void _addLog(
    LogDirection direction,
    String title,
    String hex, {
    String? note,
  }) {
    logs.insert(
      0,
      ProtocolLogEntry(
        timestamp: DateTime.now(),
        direction: direction,
        title: title,
        hex: hex,
        note: note,
      ),
    );
    if (logs.length > _maxLogs) {
      logs.removeRange(_maxLogs, logs.length);
    }
  }

  void _startOsStatusMonitor() {
    _statusPollTimer?.cancel();
    var tick = 0;
    _statusPollTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) {
        if (!demoModeActive && !isBusy && _bt.isNativeSupported) {
          refreshBluetoothState(autoAttach: true, silent: true);
          tick++;
          // Periodically retry Bluetooth RFCOMM peer link if offline (every ~9s).
          if (tick % 3 == 0 &&
              btState.enabled &&
              btState.hasPermission &&
              !_handoff.btPeerConnected) {
            unawaited(_bt.startPeerServer());
            unawaited(_bt.connectPeerBt());
          }
        }
      },
    );
  }

  PairedBluetoothDevice? _findTargetDevice(List<PairedBluetoothDevice> list) {
    if (list.isEmpty) return null;
    if (deviceAddress != null && deviceAddress!.isNotEmpty) {
      for (final d in list) {
        if (d.address.toUpperCase() == deviceAddress!.toUpperCase()) {
          return d;
        }
      }
    }
    for (final d in list) {
      if (d.isLikelyBudsT100) return d;
    }
    return null;
  }

  Future<void> refreshBluetoothState({
    bool autoAttach = false,
    bool silent = false,
  }) async {
    btState = await _bt.checkState();
    if (btState.supported && btState.enabled && btState.hasPermission) {
      try {
        pairedDevices = await _bt.getBondedDevices();
        _syncWithOsDevice(autoAttach: autoAttach);
      } catch (e) {
        if (!silent) statusMessage = e.toString();
      }
    }
    notifyListeners();
  }

  void _resetDisconnectedState({String source = 'Disconnected'}) {
    _batteryPollTimer?.cancel();
    _decoder.clear();
    osConnected = false;
    rfcommConnected = false;
    connectionStatus = ConnectionStatus.disconnected;
    battery = BatteryStatus(source: source);
    lastBatteryUpdate = null;
    if (ringingLeft || ringingRight) {
      ringingLeft = false;
      ringingRight = false;
      unawaited(_bt.stopLocateTone());
    }
  }

  void _syncWithOsDevice({required bool autoAttach}) {
    if (demoModeActive) return;

    final target = _findTargetDevice(pairedDevices);
    if (target == null) {
      if (!rfcommConnected) {
        _resetDisconnectedState(source: 'Not paired');
      }
      return;
    }

    deviceName = target.name;
    deviceAddress = target.address;
    final wasConnected = osConnected || rfcommConnected;
    osConnected = target.connected;

    // Immediately clear stale battery & live status whenever earbuds disconnect.
    if (!target.connected && !rfcommConnected) {
      if (wasConnected ||
          battery.left != null ||
          battery.right != null ||
          battery.caseLevel != null ||
          lastBatteryUpdate != null) {
        _resetDisconnectedState(source: 'Disconnected');
        _addLog(
          LogDirection.sys,
          'OS_DISCONNECTED',
          target.address,
          note: 'Earbuds disconnected from $activeBackendLabel',
        );
      } else {
        connectionStatus = ConnectionStatus.disconnected;
        battery = const BatteryStatus(source: 'Disconnected');
        lastBatteryUpdate = null;
      }
      return;
    }

    // Only read OS/PnP battery when the earbuds are actually connected (avoids stale cached %).
    if (target.connected && target.hfpBattery >= 0 && target.hfpBattery <= 100) {
      if (battery.source != 'Buds Protocol' ||
          (battery.left == null && battery.right == null)) {
        battery = BatteryStatus(
          left: target.hfpBattery,
          right: target.hfpBattery,
          caseLevel: battery.caseLevel,
          source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
        );
        lastBatteryUpdate = DateTime.now();
      }
    } else if (osConnected && battery.source != 'Buds Protocol') {
      battery = BatteryStatus(
        left: battery.left,
        right: battery.right,
        caseLevel: battery.caseLevel,
        source: rfcommConnected
            ? 'Waiting for Buds battery reply...'
            : 'Connecting control channel...',
      );
    }

    connectionStatus = ConnectionStatus.connected;

    // Auto-connect (and auto-reconnect) RFCOMM whenever the earbuds are online,
    // UNLESS this device intentionally released them to the peer recently.
    final now = DateTime.now();
    final holdingRelease =
        _releaseHoldUntil != null && now.isBefore(_releaseHoldUntil!);
    final canRetry = _lastAutoConnectAttempt == null ||
        now.difference(_lastAutoConnectAttempt!) > const Duration(seconds: 8);
    if (autoAttach && osConnected && !rfcommConnected && !holdingRelease && canRetry) {
      _lastAutoConnectAttempt = now;
      unawaited(connectToDevice(target, mode: TransportMode.rfcomm, quiet: true));
    }
  }

  /// Manual one-tap reconnect from the Home Page (no separate Connect screen).
  Future<void> reconnectNow() async {
    if (isBusy) return;
    demoModeActive = false;
    _lastAutoConnectAttempt = null;
    await refreshBluetoothState(autoAttach: false);

    if (!_bt.isNativeSupported) {
      enableDemoMode();
      return;
    }

    if (!btState.hasPermission) {
      final granted = await requestBluetoothPermissions();
      if (!granted) return;
    }

    if (!btState.enabled) {
      await openBluetoothSettings();
      return;
    }

    final target = _findTargetDevice(pairedDevices);
    if (target == null) {
      await openBluetoothSettings();
      return;
    }

    _lastAutoConnectAttempt = DateTime.now();
    await connectToDevice(target, mode: TransportMode.rfcomm, quiet: false);
  }

  /// Toggles the earbuds connection between **PC** and **Mobile**.
  /// Automatically turns Bluetooth ON if it is currently disabled on the target device!
  /// Returns an optional user-facing status/error message.
  Future<String?> switchConnectionTo(String targetRole) async {
    if (isSwitchingHost) return null;
    isSwitchingHost = true;
    final targetLabel = targetRole == 'pc' ? 'PC' : 'Mobile';
    switchingLabel = 'Switching to $targetLabel...';
    notifyListeners();

    try {
      if (targetRole == _handoff.localRole) {
        // Pulling earbuds TO this device: release peer first (BT or Wi-Fi), then pull here!
        demoModeActive = false;
        if (_handoff.hasAnyPeer) {
          final fromName = _handoff.oppositeRole == 'pc' ? 'PC' : 'Mobile';
          switchingLabel = 'Disconnecting from $fromName (Bluetooth)...';
          notifyListeners();
          await _handoff.sendRelease();
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }

        final ok = await _enableBtAndPullHere();
        _handoff.broadcastStatusNow();
        return ok
            ? 'Connected on $targetLabel'
            : (statusMessage ?? 'Could not connect earbuds on $targetLabel.');
      } else {
        // Pushing earbuds TO the peer device over Bluetooth!
        switchingLabel = 'Disconnecting local earbuds...';
        notifyListeners();
        await _releaseLocalAudioAndRfcomm();
        _handoff.broadcastStatusNow();

        if (!_handoff.hasAnyPeer) {
          return 'Released locally. Pair PC & phone via Bluetooth to switch $targetLabel automatically.';
        }

        switchingLabel = 'Connecting $targetLabel (Bluetooth)...';
        notifyListeners();
        final res = await _handoff.sendTakeover();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await refreshBluetoothState(autoAttach: false, silent: true);

        if (res != null && res['connected'] == true) {
          return 'Switched to $targetLabel';
        }
        return (res?['message'] as String?) ??
            'Handed off to $targetLabel.';
      }
    } finally {
      isSwitchingHost = false;
      switchingLabel = null;
      notifyListeners();
    }
  }

  Future<bool> _enableBtAndPullHere() async {
    // Clear any release hold so auto-attach is allowed again on this device.
    _releaseHoldUntil = null;
    btState = await _bt.checkState();
    if (!_bt.isNativeSupported) return false;

    if (!btState.hasPermission) {
      final granted = await requestBluetoothPermissions();
      if (!granted) {
        statusMessage = 'Bluetooth permission denied.';
        return false;
      }
    }

    if (!btState.enabled) {
      switchingLabel = 'Turning on Bluetooth...';
      notifyListeners();
      final turnedOn = await _bt.enableBluetooth();
      if (!turnedOn) {
        statusMessage = 'Please allow turning on Bluetooth to switch.';
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }

    await refreshBluetoothState(autoAttach: false);
    final target = _findTargetDevice(pairedDevices);
    if (target == null) {
      statusMessage = 'realme Buds T100 is not paired on this device.';
      return false;
    }

    // Actively pull A2DP/HFP audio connection first.
    switchingLabel = 'Connecting earbuds audio...';
    notifyListeners();
    await _bt.connectAudio(target.address);

    // Wait briefly for OS audio link to come up, then attach RFCOMM.
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await refreshBluetoothState(autoAttach: false, silent: true);
      if (osConnected) break;
    }

    _lastAutoConnectAttempt = DateTime.now();
    return await connectToDevice(
      target,
      mode: TransportMode.rfcomm,
      quiet: true,
    );
  }

  Future<void> _releaseLocalAudioAndRfcomm() async {
    // Prevent our 3s status monitor from stealing the earbuds right back!
    _releaseHoldUntil = DateTime.now().add(const Duration(seconds: 25));
    _batteryPollTimer?.cancel();
    _decoder.clear();
    final addr = deviceAddress;
    if (_bt.isNativeSupported) {
      await _bt.stopLocateTone();
      await _bt.disconnect();
      if (addr != null && addr.isNotEmpty) {
        await _bt.disconnectAudio(addr);
      }
    }
    _resetDisconnectedState(source: 'Switched away');
    notifyListeners();
  }

  Future<Map<String, dynamic>> _handleRemoteRelease() async {
    await _releaseLocalAudioAndRfcomm();
    return {'released': true, 'connected': false};
  }

  Future<Map<String, dynamic>> _handleRemoteTakeover() async {
    final ok = await _enableBtAndPullHere();
    return {
      'connected': ok || osConnected || rfcommConnected,
      'btEnabled': btState.enabled,
      'message': statusMessage,
    };
  }

  Future<bool> requestBluetoothPermissions() async {
    final granted = await _bt.requestPermissions();
    await refreshBluetoothState(autoAttach: true);
    return granted;
  }

  Future<void> openBluetoothSettings() => _bt.openBluetoothSettings();

  void enableDemoMode({bool silent = false}) {
    _batteryPollTimer?.cancel();
    _decoder.clear();
    demoModeActive = true;
    osConnected = false;
    rfcommConnected = false;
    transportMode = TransportMode.demo;
    connectionStatus = ConnectionStatus.connected;
    deviceName = 'realme Buds T100';
    battery = BatteryStatus.demo;
    firmwareVersion = 'v1.1.0.24';
    productId = 'T100-DEMO';
    statusMessage = silent ? null : 'Demo Mode active (simulated telemetry)';
    _addLog(
      LogDirection.sys,
      'DEMO_MODE',
      '—',
      note: 'Simulated realme Buds T100 connected.',
    );
    notifyListeners();
  }

  Future<bool> connectToDevice(
    PairedBluetoothDevice device, {
    TransportMode mode = TransportMode.rfcomm,
    bool quiet = false,
  }) async {
    if (mode == TransportMode.demo) {
      enableDemoMode();
      return true;
    }

    demoModeActive = false;
    isBusy = true;
    transportMode = mode;
    deviceName = device.name;
    deviceAddress = device.address;
    osConnected = device.connected;
    connectionStatus = osConnected
        ? ConnectionStatus.connected
        : ConnectionStatus.connecting;
    statusMessage = 'Connecting via ${mode.label}...';
    notifyListeners();

    try {
      Map<String, dynamic> res;
      if (mode == TransportMode.rfcomm) {
        res = await _bt.connectRfcomm(address: device.address);
      } else {
        res = await _bt.connectBle(address: device.address);
      }

      rfcommConnected = true;
      osConnected = true;
      connectionStatus = ConnectionStatus.connected;
      statusMessage = 'Connected via ${mode.label}';

      final hfp = (res['hfpBattery'] as int?) ?? device.hfpBattery;
      if (hfp >= 0 && hfp <= 100) {
        battery = BatteryStatus(
          left: hfp,
          right: hfp,
          caseLevel: null,
          source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
        );
        lastBatteryUpdate = DateTime.now();
      } else {
        battery = const BatteryStatus(source: 'Polling Buds...');
      }

      await _prefs?.setString(_prefLastAddress, device.address);
      await _prefs?.setString(_prefLastName, device.name);

      _addLog(
        LogDirection.sys,
        'CONNECTED',
        device.address,
        note: 'Transport: ${mode.label} (${res['uuid'] ?? OppoBudsProtocol.serviceUuid})',
      );

      await _performHandshake();
      _startBatteryPolling();
      return true;
    } catch (e) {
      rfcommConnected = false;
      // Do NOT falsely show Disconnected if the earbuds are still connected via OS audio/HFP.
      connectionStatus =
          osConnected ? ConnectionStatus.connected : ConnectionStatus.disconnected;
      if (osConnected) {
        final hfp = await _bt.getHfpBattery(device.address);
        if (hfp >= 0 && hfp <= 100) {
          battery = BatteryStatus(
            left: hfp,
            right: hfp,
            source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
          );
        } else {
          battery = const BatteryStatus(
            source: 'Audio connected (RFCOMM control unavailable)',
          );
        }
      }
      statusMessage = quiet
          ? null
          : e.toString().replaceFirst('PlatformException(', '').replaceAll(')', '');
      _addLog(
        LogDirection.sys,
        'CONNECT_ERROR',
        device.address,
        note: e.toString(),
      );
      return osConnected;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    demoModeActive = false;
    _resetDisconnectedState(source: 'Disconnected');
    if (_bt.isNativeSupported) {
      await _bt.disconnect();
      await refreshBluetoothState(autoAttach: false, silent: true);
    }
    statusMessage = 'Disconnected';
    _addLog(LogDirection.sys, 'DISCONNECTED', '—');
    notifyListeners();
  }

  Future<void> _performHandshake() async {
    if (transportMode == TransportMode.ble) {
      await sendFrame(
        OppoBudsProtocol.buildHelloFrame(sequence: _nextSeq()),
        label: 'HELLO_HANDSHAKE',
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    await requestDeviceInfo();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await requestProductId();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await requestFirmware();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await requestBattery();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await requestState();
  }

  void _startBatteryPolling() {
    _batteryPollTimer?.cancel();
    // Real-time battery polling every 3 seconds (silent TX logging to avoid spamming the inspector).
    _batteryPollTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) async {
        if (demoModeActive) return;
        if (rfcommConnected) {
          await requestBattery(silent: true);
        } else if (osConnected && deviceAddress != null) {
          final hfp = await _bt.getHfpBattery(deviceAddress!);
          if (hfp >= 0 && hfp <= 100) {
            battery = BatteryStatus(
              left: hfp,
              right: hfp,
              caseLevel: battery.caseLevel,
              source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
            );
            lastBatteryUpdate = DateTime.now();
            notifyListeners();
          }
        }
      },
    );
  }

  Future<void> refreshBatteryNow() async {
    if (demoModeActive) return;
    if (deviceAddress != null && deviceAddress!.isNotEmpty) {
      final hfp = await _bt.getHfpBattery(deviceAddress!);
      if (hfp >= 0 && hfp <= 100 && battery.source != 'Buds Protocol') {
        battery = BatteryStatus(
          left: hfp,
          right: hfp,
          caseLevel: battery.caseLevel,
          source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
        );
        lastBatteryUpdate = DateTime.now();
        notifyListeners();
      }
    }
    if (rfcommConnected) {
      await requestBattery();
    } else {
      await refreshBluetoothState(autoAttach: false);
    }
  }

  Future<void> requestDeviceInfo() async {
    final frame = OppoBudsProtocol.buildGetDeviceInfo(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_DEVICE_INFO (0x0101)');
  }

  Future<void> requestCapabilities() async {
    final frame = OppoBudsProtocol.buildGetCapabilities(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_CAPABILITIES (0x0104)');
  }

  Future<void> requestState() async {
    final frame = OppoBudsProtocol.buildGetState(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_STATE (0x0105)');
  }

  Future<void> requestBattery({bool silent = false}) async {
    final frame = OppoBudsProtocol.buildGetBattery(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_BATTERY (0x0106)', logTx: !silent);
  }

  Future<void> requestProductId() async {
    final frame = OppoBudsProtocol.buildGetProductId(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_PRODUCT_ID (0x0103)');
  }

  Future<void> requestFirmware() async {
    final frame = OppoBudsProtocol.buildGetFirmware(sequence: _nextSeq());
    await sendFrame(frame, label: 'GET_FIRMWARE (0x0107)');
  }

  Future<void> setColorway(BudsColorway next) async {
    colorway = next;
    await _prefs?.setString(_prefColorway, next.id);
    notifyListeners();
  }

  Future<void> setDarkMode(bool enabled) async {
    darkMode = enabled;
    await _prefs?.setBool(_prefDarkMode, enabled);
    notifyListeners();
  }

  Future<void> setSoundPreset(SoundPreset preset) async {
    soundPreset = preset;
    await _prefs?.setString(_prefSoundPreset, preset.id);
    final frame = OppoBudsProtocol.buildSetSoundPreset(
      sequence: _nextSeq(),
      preset: preset,
    );
    await sendFrame(frame, label: 'SET_EQ (${preset.title})');
    notifyListeners();
  }

  Future<void> setGameMode(bool enabled) async {
    gameMode = enabled;
    await _prefs?.setBool(_prefGameMode, enabled);
    final frame = OppoBudsProtocol.buildSetGameMode(
      sequence: _nextSeq(),
      enabled: enabled,
    );
    await sendFrame(frame, label: 'SET_GAME_MODE (${enabled ? "ON" : "OFF"})');
    notifyListeners();
  }

  Future<void> acknowledgeVolumeWarning() async {
    volumeWarningAcknowledged = true;
    await _prefs?.setBool(_prefVolumeWarnAck, true);
  }

  Future<void> setVolumeEnhancer(bool enabled) async {
    volumeEnhancer = enabled;
    await _prefs?.setBool(_prefVolumeEnhancer, enabled);
    final frame = OppoBudsProtocol.buildSetVolumeEnhancer(
      sequence: _nextSeq(),
      enabled: enabled,
    );
    await sendFrame(
      frame,
      label: 'SET_VOLUME_ENHANCER (${enabled ? "102dB ON" : "OFF"})',
    );
    notifyListeners();
  }

  Future<void> updateTouchControl({
    required int earbudSide,
    required int gestureId,
    required TouchAction action,
  }) async {
    if (earbudSide == 1 && gestureId == 2) {
      touchControls = touchControls.copyWith(leftDoubleTap: action);
    } else if (earbudSide == 2 && gestureId == 2) {
      touchControls = touchControls.copyWith(rightDoubleTap: action);
    } else if (earbudSide == 1 && gestureId == 3) {
      touchControls = touchControls.copyWith(leftTripleTap: action);
    } else if (earbudSide == 2 && gestureId == 3) {
      touchControls = touchControls.copyWith(rightTripleTap: action);
    } else if (earbudSide == 1 && gestureId == 4) {
      touchControls = touchControls.copyWith(leftHold: action);
    } else if (earbudSide == 2 && gestureId == 4) {
      touchControls = touchControls.copyWith(rightHold: action);
    } else if (earbudSide == 3 && gestureId == 4) {
      touchControls = touchControls.copyWith(bothHold: action);
    }

    await _saveTouchControls();
    final frame = OppoBudsProtocol.buildSetTouchAction(
      sequence: _nextSeq(),
      earbudSide: earbudSide,
      gestureId: gestureId,
      action: action,
    );
    await sendFrame(frame, label: 'SET_TOUCH (${action.label})');
    notifyListeners();
  }

  Future<void> resetTouchControls() async {
    touchControls = const TouchControlsConfig();
    await _saveTouchControls();
    await sendFrame(
      OppoBudsProtocol.buildSetTouchAction(
        sequence: _nextSeq(),
        earbudSide: 1,
        gestureId: 2,
        action: touchControls.leftDoubleTap,
      ),
      label: 'RESET_TOUCH_DEFAULT',
    );
    notifyListeners();
  }

  Future<String?> toggleFindEarbud({required bool left}) async {
    if (left) {
      ringingLeft = !ringingLeft;
      await sendFrame(
        OppoBudsProtocol.buildFindEarbuds(
          sequence: _nextSeq(),
          earbudSide: 0x01,
          ring: ringingLeft,
        ),
        label: 'FIND_LEFT (${ringingLeft ? "RING" : "STOP"})',
      );
    } else {
      ringingRight = !ringingRight;
      await sendFrame(
        OppoBudsProtocol.buildFindEarbuds(
          sequence: _nextSeq(),
          earbudSide: 0x02,
          ring: ringingRight,
        ),
        label: 'FIND_RIGHT (${ringingRight ? "RING" : "STOP"})',
      );
    }
    final err = await _syncLocateToneAudio();
    if (err != null) {
      if (left) {
        ringingLeft = false;
      } else {
        ringingRight = false;
      }
    }
    notifyListeners();
    return err;
  }

  Future<void> stopAllFindEarbuds() async {
    if (!ringingLeft && !ringingRight) return;
    ringingLeft = false;
    ringingRight = false;
    await _bt.stopLocateTone();
    notifyListeners();
  }

  Future<String?> _syncLocateToneAudio() async {
    final side = (ringingLeft ? 1 : 0) | (ringingRight ? 2 : 0);
    try {
      if (side == 0) {
        await _bt.stopLocateTone();
      } else {
        await _bt.startLocateTone(side: side);
      }
      return null;
    } catch (e) {
      final msg = e.toString().replaceFirst(RegExp(r'^PlatformException\([^,]+,\s*'), '').replaceFirst(RegExp(r',.*\)$'), '');
      _addLog(
        LogDirection.sys,
        'LOCATE_AUDIO_ERR',
        '—',
        note: msg,
      );
      return msg;
    }
  }

  Future<void> checkFirmwareUpdate() async {
    checkingFirmware = true;
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    lastFirmwareCheck = DateTime.now();
    checkingFirmware = false;
    notifyListeners();
  }

  Future<void> sendRawHex(String hexInput) async {
    final bytes = OppoBudsProtocol.parseHexString(hexInput);
    if (bytes == null) {
      _addLog(
        LogDirection.sys,
        'INVALID_HEX',
        hexInput,
        note: 'Enter an even number of hexadecimal digits.',
      );
      notifyListeners();
      return;
    }
    await sendFrame(bytes, label: 'RAW_TX');
    notifyListeners();
  }

  Future<void> sendFrame(
    Uint8List bytes, {
    required String label,
    bool logTx = true,
  }) async {
    final hex = OppoBudsProtocol.bytesToHex(bytes);
    if (demoModeActive || !rfcommConnected) {
      if (logTx) {
        _addLog(
          LogDirection.tx,
          label,
          hex,
          note: demoModeActive
              ? 'Simulated (Demo Mode)'
              : 'RFCOMM channel not open',
        );
        notifyListeners();
      }
      return;
    }

    if (logTx) {
      _addLog(LogDirection.tx, label, hex);
    }
    try {
      await _bt.writeBytes(bytes);
    } catch (e) {
      _addLog(LogDirection.sys, 'TX_ERROR', hex, note: e.toString());
    }
    if (logTx) {
      notifyListeners();
    }
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }

  void _handleNativeEvent(Map<dynamic, dynamic> event) {
    final type = event['type'] as String?;
    switch (type) {
      case 'connected':
        if (!demoModeActive) {
          rfcommConnected = true;
          osConnected = true;
          connectionStatus = ConnectionStatus.connected;
          final hfp = event['hfpBattery'] as int?;
          if (hfp != null && hfp >= 0 && hfp <= 100) {
            battery = BatteryStatus(
              left: hfp,
              right: hfp,
              source: _bt.isWindowsNative ? 'Windows Bluetooth' : 'Android HFP',
            );
          }
          notifyListeners();
        }
        break;
      case 'data':
        final raw = event['bytes'];
        if (raw is Uint8List) {
          _onBytesReceived(raw);
        } else if (raw is List<int>) {
          _onBytesReceived(Uint8List.fromList(raw));
        }
        break;
      case 'hfpBattery':
        final level = event['level'] as int?;
        final addr = event['address'] as String?;
        if (level != null && level >= 0 && level <= 100) {
          if (addr == deviceAddress || deviceAddress == null) {
            if (battery.source != 'Buds Protocol') {
              battery = battery.copyWith(
                left: level,
                right: level,
                source: _bt.isWindowsNative
                    ? 'Windows Bluetooth'
                    : 'Android HFP',
              );
              lastBatteryUpdate = DateTime.now();
              _addLog(
                LogDirection.rx,
                'HFP_BATTERY',
                '$level%',
                note: 'Received from OS Bluetooth stack',
              );
              notifyListeners();
            }
          }
        }
        break;
      case 'disconnected':
        if (!demoModeActive) {
          _resetDisconnectedState(source: 'Disconnected');
          statusMessage = (event['reason'] as String?) ?? 'Disconnected';
          _addLog(
            LogDirection.sys,
            'DISCONNECTED',
            '—',
            note: statusMessage,
          );
          unawaited(refreshBluetoothState(autoAttach: false, silent: true));
          notifyListeners();
        }
        break;
      case 'peerBtConnected':
        _handoff.onBtPeerConnected((event['name'] as String?) ?? 'Peer');
        _addLog(
          LogDirection.sys,
          'PEER_BT_ONLINE',
          (event['address'] as String?) ?? '—',
          note: 'Remote switching ready over Bluetooth',
        );
        notifyListeners();
        break;
      case 'peerBtDisconnected':
        _handoff.onBtPeerDisconnected();
        _addLog(LogDirection.sys, 'PEER_BT_OFFLINE', '—');
        notifyListeners();
        break;
      case 'peerBtMessage':
        final msg = event['message'] as String?;
        if (msg != null && msg.isNotEmpty) {
          unawaited(_handoff.onBtPeerMessage(msg));
        }
        break;
      case 'nativeReleased':
        if (!demoModeActive) {
          _releaseHoldUntil = DateTime.now().add(const Duration(seconds: 25));
          _resetDisconnectedState(source: 'Switched away');
          _addLog(
            LogDirection.sys,
            'REMOTE_RELEASE',
            '—',
            note: 'Peer pulled earbuds away over Bluetooth',
          );
          notifyListeners();
        }
        break;
      case 'nativeTakenOver':
        if (!demoModeActive) {
          _releaseHoldUntil = null;
          _lastAutoConnectAttempt = null;
          _addLog(
            LogDirection.sys,
            'REMOTE_TAKEOVER',
            (event['address'] as String?) ?? '—',
            note: 'Peer switched earbuds to this device',
          );
          unawaited(refreshBluetoothState(autoAttach: true, silent: true));
        }
        break;
      case 'error':
        _addLog(
          LogDirection.sys,
          'BT_ERROR',
          '—',
          note: event['message'] as String?,
        );
        notifyListeners();
        break;
      default:
        break;
    }
  }

  void _onBytesReceived(Uint8List chunk) {
    final frames = _decoder.addBytes(chunk);
    if (frames.isEmpty) {
      _addLog(
        LogDirection.rx,
        'RAW_CHUNK',
        OppoBudsProtocol.bytesToHex(chunk),
        note: 'Non-framed / buffered bytes',
      );
      notifyListeners();
      return;
    }

    for (final frame in frames) {
      final cmdName = OppoBudsProtocol.commandName(frame.command);
      _addLog(
        LogDirection.rx,
        cmdName,
        OppoBudsProtocol.bytesToHex(frame.rawBytes),
      );

      if (frame.command == 0x8106 ||
          frame.command == OppoBudsProtocol.cmdEvtBatteryReport) {
        final parsed = OppoBudsProtocol.parseBatteryPayload(frame.payload);
        if (parsed != null) {
          battery = parsed;
          lastBatteryUpdate = DateTime.now();
        }
      } else if (frame.command == 0x8103 && frame.payload.isNotEmpty) {
        productId = OppoBudsProtocol.bytesToHex(frame.payload);
      } else if (frame.command == 0x8107 && frame.payload.isNotEmpty) {
        final formatted = OppoBudsProtocol.formatFirmwarePayload(frame.payload);
        if (formatted != null) {
          firmwareVersion = formatted;
        }
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _statusPollTimer?.cancel();
    _batteryPollTimer?.cancel();
    _eventSub?.cancel();
    _handoff.dispose();
    if (ringingLeft || ringingRight) {
      unawaited(_bt.stopLocateTone());
    }
    _bt.dispose();
    super.dispose();
  }
}
