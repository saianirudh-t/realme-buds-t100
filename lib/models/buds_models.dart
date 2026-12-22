import 'package:flutter/material.dart';

/// Official realme Buds T100 colorways.
enum BudsColorway {
  popWhite(
    id: 'pop_white',
    label: 'Pop White',
    shellColor: Color(0xFFF7F7F5),
    shellShade: Color(0xFFE0E2E6),
    caseOuter: Color(0xFFF4F4F2),
    caseInner: Color(0xFFF7D44C),
    accentDot: Color(0xFFFFC915),
    stemShadow: Color(0xFFD2D5DC),
  ),
  punkBlack(
    id: 'punk_black',
    label: 'Punk Black',
    shellColor: Color(0xFF282B30),
    shellShade: Color(0xFF17191C),
    caseOuter: Color(0xFF23262B),
    caseInner: Color(0xFF3E3520),
    accentDot: Color(0xFFFFC915),
    stemShadow: Color(0xFF0E0F12),
  ),
  jazzBlue(
    id: 'jazz_blue',
    label: 'Jazz Blue',
    shellColor: Color(0xFF4F78A8),
    shellShade: Color(0xFF355880),
    caseOuter: Color(0xFF436A96),
    caseInner: Color(0xFF2E496B),
    accentDot: Color(0xFF9AC5F4),
    stemShadow: Color(0xFF243B57),
  ),
  rockinRed(
    id: 'rockin_red',
    label: 'Rockin\' Red',
    shellColor: Color(0xFFC84646),
    shellShade: Color(0xFF9B2F2F),
    caseOuter: Color(0xFFBD3C3C),
    caseInner: Color(0xFF7D2424),
    accentDot: Color(0xFFFFB5B5),
    stemShadow: Color(0xFF6B1E1E),
  );

  const BudsColorway({
    required this.id,
    required this.label,
    required this.shellColor,
    required this.shellShade,
    required this.caseOuter,
    required this.caseInner,
    required this.accentDot,
    required this.stemShadow,
  });

  final String id;
  final String label;
  final Color shellColor;
  final Color shellShade;
  final Color caseOuter;
  final Color caseInner;
  final Color accentDot;
  final Color stemShadow;

  static BudsColorway fromId(String? id) {
    return BudsColorway.values.firstWhere(
      (c) => c.id == id,
      orElse: () => BudsColorway.popWhite,
    );
  }
}

/// Sound Effects presets available in realme Link for Buds T100.
enum SoundPreset {
  bassBoostPlus(
    id: 'bass_boost_plus',
    code: 0x01,
    title: 'Bass Boost+',
    subtitle: 'Deeper punchy bass from the 10mm dynamic drivers',
    curvePoints: [0.85, 0.90, 0.72, 0.50, 0.48, 0.52, 0.56],
  ),
  balanced(
    id: 'balanced',
    code: 0x00,
    title: 'Balanced',
    subtitle: 'Natural, well-rounded audio across all frequencies',
    curvePoints: [0.54, 0.56, 0.54, 0.52, 0.54, 0.55, 0.54],
  ),
  bright(
    id: 'bright',
    code: 0x02,
    title: 'Bright',
    subtitle: 'Crisper vocals and elevated treble detail',
    curvePoints: [0.42, 0.44, 0.50, 0.62, 0.74, 0.84, 0.88],
  );

  const SoundPreset({
    required this.id,
    required this.code,
    required this.title,
    required this.subtitle,
    required this.curvePoints,
  });

  final String id;
  final int code;
  final String title;
  final String subtitle;

  /// Normalized 7-band preview curve (0.0 bottom to 1.0 top).
  final List<double> curvePoints;

  static SoundPreset fromId(String? id) {
    return SoundPreset.values.firstWhere(
      (p) => p.id == id,
      orElse: () => SoundPreset.bassBoostPlus,
    );
  }

  static SoundPreset? fromCode(int code) {
    for (final p in SoundPreset.values) {
      if (p.code == code) return p;
    }
    return null;
  }
}

/// Customizable touch gesture actions matching realme Link.
enum TouchAction {
  playPause('play_pause', 0x01, 'Play / Pause'),
  nextTrack('next_track', 0x02, 'Next Track'),
  previousTrack('previous_track', 0x03, 'Previous Track'),
  voiceAssistant('voice_assistant', 0x04, 'Voice Assistant'),
  gameMode('game_mode', 0x05, 'Toggle Game Mode'),
  volumeUp('volume_up', 0x06, 'Volume Up'),
  volumeDown('volume_down', 0x07, 'Volume Down'),
  switchEq('switch_eq', 0x08, 'Switch EQ Mode'),
  rejectCall('reject_call', 0x09, 'Reject Incoming Call'),
  none('none', 0x00, 'None');

  const TouchAction(this.id, this.code, this.label);

  final String id;
  final int code;
  final String label;

  static TouchAction fromId(String? id, {TouchAction fallback = TouchAction.none}) {
    return TouchAction.values.firstWhere(
      (a) => a.id == id,
      orElse: () => fallback,
    );
  }
}

class TouchControlsConfig {
  const TouchControlsConfig({
    this.leftDoubleTap = TouchAction.playPause,
    this.rightDoubleTap = TouchAction.playPause,
    this.leftTripleTap = TouchAction.nextTrack,
    this.rightTripleTap = TouchAction.nextTrack,
    this.leftHold = TouchAction.rejectCall,
    this.rightHold = TouchAction.rejectCall,
    this.bothHold = TouchAction.gameMode,
  });

  final TouchAction leftDoubleTap;
  final TouchAction rightDoubleTap;
  final TouchAction leftTripleTap;
  final TouchAction rightTripleTap;
  final TouchAction leftHold;
  final TouchAction rightHold;
  final TouchAction bothHold;

  TouchControlsConfig copyWith({
    TouchAction? leftDoubleTap,
    TouchAction? rightDoubleTap,
    TouchAction? leftTripleTap,
    TouchAction? rightTripleTap,
    TouchAction? leftHold,
    TouchAction? rightHold,
    TouchAction? bothHold,
  }) {
    return TouchControlsConfig(
      leftDoubleTap: leftDoubleTap ?? this.leftDoubleTap,
      rightDoubleTap: rightDoubleTap ?? this.rightDoubleTap,
      leftTripleTap: leftTripleTap ?? this.leftTripleTap,
      rightTripleTap: rightTripleTap ?? this.rightTripleTap,
      leftHold: leftHold ?? this.leftHold,
      rightHold: rightHold ?? this.rightHold,
      bothHold: bothHold ?? this.bothHold,
    );
  }

  Map<String, String> toMap() => {
        'leftDoubleTap': leftDoubleTap.id,
        'rightDoubleTap': rightDoubleTap.id,
        'leftTripleTap': leftTripleTap.id,
        'rightTripleTap': rightTripleTap.id,
        'leftHold': leftHold.id,
        'rightHold': rightHold.id,
        'bothHold': bothHold.id,
      };

  static TouchControlsConfig fromMap(Map<String, String?> map) {
    return TouchControlsConfig(
      leftDoubleTap: TouchAction.fromId(map['leftDoubleTap'], fallback: TouchAction.playPause),
      rightDoubleTap: TouchAction.fromId(map['rightDoubleTap'], fallback: TouchAction.playPause),
      leftTripleTap: TouchAction.fromId(map['leftTripleTap'], fallback: TouchAction.nextTrack),
      rightTripleTap: TouchAction.fromId(map['rightTripleTap'], fallback: TouchAction.nextTrack),
      leftHold: TouchAction.fromId(map['leftHold'], fallback: TouchAction.rejectCall),
      rightHold: TouchAction.fromId(map['rightHold'], fallback: TouchAction.rejectCall),
      bothHold: TouchAction.fromId(map['bothHold'], fallback: TouchAction.gameMode),
    );
  }
}

class BatteryStatus {
  const BatteryStatus({
    this.left,
    this.right,
    this.caseLevel,
    this.leftCharging = false,
    this.rightCharging = false,
    this.caseCharging = false,
    this.source = 'Unavailable',
  });

  final int? left;
  final int? right;
  final int? caseLevel;
  final bool leftCharging;
  final bool rightCharging;
  final bool caseCharging;
  final String source;

  BatteryStatus copyWith({
    int? left,
    int? right,
    int? caseLevel,
    bool? leftCharging,
    bool? rightCharging,
    bool? caseCharging,
    String? source,
  }) {
    return BatteryStatus(
      left: left ?? this.left,
      right: right ?? this.right,
      caseLevel: caseLevel ?? this.caseLevel,
      leftCharging: leftCharging ?? this.leftCharging,
      rightCharging: rightCharging ?? this.rightCharging,
      caseCharging: caseCharging ?? this.caseCharging,
      source: source ?? this.source,
    );
  }

  static const demo = BatteryStatus(
    left: 90,
    right: 85,
    caseLevel: 70,
    leftCharging: false,
    rightCharging: false,
    caseCharging: true,
    source: 'Demo Simulation',
  );
}

class PairedBluetoothDevice {
  const PairedBluetoothDevice({
    required this.name,
    required this.address,
    this.bonded = true,
    this.connected = false,
    this.hfpBattery = -1,
    this.type = 0,
  });

  final String name;
  final String address;
  final bool bonded;
  final bool connected;
  final int hfpBattery;
  final int type;

  bool get isLikelyBudsT100 {
    final lower = name.toLowerCase();
    return lower.contains('t100') ||
        lower.contains('realme buds') ||
        lower.contains('techlife buds');
  }

  factory PairedBluetoothDevice.fromMap(Map<dynamic, dynamic> map) {
    return PairedBluetoothDevice(
      name: (map['name'] as String?) ?? 'Unknown Device',
      address: (map['address'] as String?) ?? '',
      bonded: (map['bonded'] as bool?) ?? true,
      connected: (map['connected'] as bool?) ?? false,
      hfpBattery: (map['hfpBattery'] as int?) ?? -1,
      type: (map['type'] as int?) ?? 0,
    );
  }
}

enum TransportMode {
  rfcomm('RFCOMM SPP'),
  ble('BLE GATT'),
  demo('Demo Mode');

  const TransportMode(this.label);
  final String label;
}

enum ConnectionStatus {
  disconnected,
  connecting,
  connected,
}

enum LogDirection { tx, rx, sys }

class ProtocolLogEntry {
  const ProtocolLogEntry({
    required this.timestamp,
    required this.direction,
    required this.title,
    required this.hex,
    this.note,
  });

  final DateTime timestamp;
  final LogDirection direction;
  final String title;
  final String hex;
  final String? note;
}
