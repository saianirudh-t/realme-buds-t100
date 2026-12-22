import 'dart:typed_data';

import '../models/buds_models.dart';

/// Wire codec for the OPPO / OnePlus / realme Buds RFCOMM & BLE protocol.
///
/// Verified against real `realme TechLife Buds T100` (98:34:8C:36:F8:BD) RX captures:
/// ```text
/// RX 0x8103: AA 0B 04 00 03 81 01 04 00 00 20 00 06
/// RX 0x8107: AA 0D 04 00 07 81 02 06 00 00 02 01 01 02 00
/// ```
/// Frame layout:
/// ```text
/// [0xAA] [LenAfter2] [Flags] [0x00] [CmdLo] [CmdHi] [Seq] [PayLenLo] [PayLenHi] [Payload...]
/// ```
/// Where `LenAfter2 = (headerLength + payload.length) - 2 = 7 + payload.length`.
class OppoBudsProtocol {
  static const int sofByte = 0xAA;
  static const int headerLength = 9;
  static const int maxFrameSize = 2048;

  // Service UUIDs advertised by realme TechLife Buds T100 (JieLi JL_SPP).
  static const String serviceUuid = '0000079A-D102-11E1-9B23-00025B00A5A5';
  static const String jlSppUuid = 'FE010000-1234-5678-ABCD-00805F9B34FB';
  static const String standardSppUuid = '00001101-0000-1000-8000-00805F9B34FB';

  // Command IDs (little-endian on the wire).
  static const int cmdGetDeviceInfo = 0x0101;
  static const int cmdGetProductId = 0x0103;
  static const int cmdGetCapabilities = 0x0104;
  static const int cmdGetState = 0x0105;
  static const int cmdGetBattery = 0x0106;
  static const int cmdGetFirmware = 0x0107;
  static const int cmdEvtBatteryReport = 0x0204;
  static const int cmdSetFeatureSwitch = 0x0403;
  static const int cmdSetTouchControl = 0x0405;
  static const int cmdSetSoundEffect = 0x0407;
  static const int cmdFindEarbuds = 0x0408;

  // Feature switch IDs inside cmdSetFeatureSwitch (0x0403).
  static const int featureGameMode = 0x28;
  static const int featureVolumeEnhancer = 0x02;

  static Uint8List encodeFrame({
    required int command,
    required int sequence,
    int flags = 0x00,
    List<int> payload = const [],
  }) {
    final lenAfterPrefix = (headerLength - 2) + payload.length;
    final bytes = BytesBuilder(copy: false);
    bytes.addByte(sofByte);
    bytes.addByte(lenAfterPrefix & 0xFF);
    bytes.addByte(flags & 0xFF);
    bytes.addByte(0x00);
    bytes.addByte(command & 0xFF);
    bytes.addByte((command >> 8) & 0xFF);
    bytes.addByte(sequence & 0xFF);
    bytes.addByte(payload.length & 0xFF);
    bytes.addByte((payload.length >> 8) & 0xFF);
    if (payload.isNotEmpty) {
      bytes.add(payload);
    }
    return bytes.toBytes();
  }

  static Uint8List buildHelloFrame({required int sequence}) {
    return Uint8List.fromList([
      0xAA,
      0x07,
      0x00,
      0x00,
      0x00,
      0x01,
      sequence & 0xFF,
      0x00,
      0x00,
      0x12,
    ]);
  }

  static Uint8List buildGetDeviceInfo({required int sequence}) =>
      encodeFrame(command: cmdGetDeviceInfo, sequence: sequence);

  static Uint8List buildGetProductId({required int sequence}) =>
      encodeFrame(command: cmdGetProductId, sequence: sequence);

  static Uint8List buildGetCapabilities({required int sequence}) =>
      encodeFrame(command: cmdGetCapabilities, sequence: sequence);

  static Uint8List buildGetState({required int sequence}) =>
      encodeFrame(command: cmdGetState, sequence: sequence);

  static Uint8List buildGetBattery({required int sequence}) =>
      encodeFrame(command: cmdGetBattery, sequence: sequence);

  static Uint8List buildGetFirmware({required int sequence}) =>
      encodeFrame(command: cmdGetFirmware, sequence: sequence);

  static Uint8List buildSetGameMode({
    required int sequence,
    required bool enabled,
  }) =>
      encodeFrame(
        command: cmdSetFeatureSwitch,
        sequence: sequence,
        payload: [featureGameMode, enabled ? 0x01 : 0x00],
      );

  static Uint8List buildSetVolumeEnhancer({
    required int sequence,
    required bool enabled,
  }) =>
      encodeFrame(
        command: cmdSetFeatureSwitch,
        sequence: sequence,
        payload: [featureVolumeEnhancer, enabled ? 0x01 : 0x00],
      );

  static Uint8List buildSetSoundPreset({
    required int sequence,
    required SoundPreset preset,
  }) =>
      encodeFrame(
        command: cmdSetSoundEffect,
        sequence: sequence,
        payload: [preset.code],
      );

  static Uint8List buildSetTouchAction({
    required int sequence,
    required int earbudSide, // 0x01 Left, 0x02 Right, 0x03 Both
    required int gestureId, // 0x02 Double tap, 0x03 Triple tap, 0x04 Hold
    required TouchAction action,
  }) =>
      encodeFrame(
        command: cmdSetTouchControl,
        sequence: sequence,
        payload: [earbudSide, gestureId, action.code],
      );

  static Uint8List buildFindEarbuds({
    required int sequence,
    required int earbudSide, // 0x01 Left, 0x02 Right
    required bool ring,
  }) =>
      encodeFrame(
        command: cmdFindEarbuds,
        sequence: sequence,
        payload: [earbudSide, ring ? 0x01 : 0x00],
      );

  /// Parses battery bytes from either `0x8106` (response) or `0x0204` (push event).
  ///
  /// Supports:
  /// - Tagged pairs: `[id, rawLevel, id, rawLevel, ...]` (0x01=L, 0x02=R, 0x03=Case)
  /// - Header + count + tagged pairs: `[0x00|0x01, count, id, rawLevel, ...]`
  /// - Direct 3-byte: `[L, R, Case]` or `[0x00, L, R, Case]`
  /// Bit 7 (`0x80`) indicates charging, bits 0–6 (`0x7F`) are 0–100%.
  static BatteryStatus? parseBatteryPayload(Uint8List payload) {
    if (payload.isEmpty) return null;

    int? left;
    int? right;
    int? caseLevel;
    var leftCharging = false;
    var rightCharging = false;
    var caseCharging = false;

    void applyPair(int id, int raw) {
      final charging = (raw & 0x80) != 0;
      final level = raw & 0x7F;
      if (level > 100) return;
      if (id == 0x01) {
        left = level;
        leftCharging = charging;
      } else if (id == 0x02) {
        right = level;
        rightCharging = charging;
      } else if (id == 0x03) {
        caseLevel = level;
        caseCharging = charging;
      }
    }

    // Variant A: Header (0x00 status or 0x01 event) + count + tagged pairs
    if (payload.length >= 4 &&
        (payload[0] == 0x00 || payload[0] == 0x01) &&
        payload[1] >= 1 &&
        payload[1] <= 4 &&
        payload.length >= 2 + payload[1] * 2) {
      final count = payload[1];
      final firstId = payload[2];
      if (firstId == 0x01 || firstId == 0x02 || firstId == 0x03) {
        for (var i = 0; i < count; i++) {
          final idx = 2 + i * 2;
          applyPair(payload[idx], payload[idx + 1]);
        }
        if (left != null || right != null || caseLevel != null) {
          return BatteryStatus(
            left: left,
            right: right,
            caseLevel: caseLevel,
            leftCharging: leftCharging,
            rightCharging: rightCharging,
            caseCharging: caseCharging,
            source: 'Buds Protocol',
          );
        }
      }
    }

    // Variant B: Tagged pairs directly [id, rawLevel, id, rawLevel, ...]
    if (payload.length >= 4 &&
        payload.length.isEven &&
        (payload[0] == 0x01 || payload[0] == 0x02 || payload[0] == 0x03) &&
        (payload[2] == 0x01 || payload[2] == 0x02 || payload[2] == 0x03)) {
      for (var i = 0; i + 1 < payload.length; i += 2) {
        applyPair(payload[i], payload[i + 1]);
      }
      if (left != null || right != null || caseLevel != null) {
        return BatteryStatus(
          left: left,
          right: right,
          caseLevel: caseLevel,
          leftCharging: leftCharging,
          rightCharging: rightCharging,
          caseCharging: caseCharging,
          source: 'Buds Protocol',
        );
      }
    }

    // Variant C: Direct 3-byte [L, R, Case] (optional 0x00 status byte at index 0)
    final offset = (payload.length >= 4 && payload[0] == 0x00) ? 1 : 0;
    if (payload.length >= offset + 3) {
      final rawL = payload[offset];
      final rawR = payload[offset + 1];
      final rawC = payload[offset + 2];
      final lvlL = rawL & 0x7F;
      final lvlR = rawR & 0x7F;
      final lvlC = rawC & 0x7F;
      if (lvlL <= 100 && lvlR <= 100 && lvlC <= 100) {
        return BatteryStatus(
          left: lvlL,
          right: lvlR,
          caseLevel: lvlC,
          leftCharging: (rawL & 0x80) != 0,
          rightCharging: (rawR & 0x80) != 0,
          caseCharging: (rawC & 0x80) != 0,
          source: 'Buds Protocol',
        );
      }
    }

    return null;
  }

  /// Formats binary firmware payload cleanly (e.g., `00 02 01 01 02 00` from `0x8107`).
  static String? formatFirmwarePayload(Uint8List payload) {
    if (payload.isEmpty) return null;
    final printable = payload.where((b) => b >= 32 && b <= 126).toList();
    if (printable.length >= 4 && printable.length >= payload.length - 1) {
      final s = String.fromCharCodes(printable).trim();
      return s.startsWith('v') ? s : 'v$s';
    }
    return bytesToHex(payload);
  }

  static String commandName(int command) {
    switch (command) {
      case cmdGetDeviceInfo:
        return 'GET_DEVICE_INFO';
      case 0x8101:
        return 'RSP_DEVICE_INFO';
      case cmdGetProductId:
        return 'GET_PRODUCT_ID';
      case 0x8103:
        return 'RSP_PRODUCT_ID';
      case cmdGetCapabilities:
        return 'GET_CAPABILITIES';
      case 0x8104:
        return 'RSP_CAPABILITIES';
      case cmdGetState:
        return 'GET_STATE';
      case 0x8105:
        return 'RSP_STATE';
      case cmdGetBattery:
        return 'GET_BATTERY';
      case 0x8106:
        return 'RSP_BATTERY';
      case cmdGetFirmware:
        return 'GET_FIRMWARE';
      case 0x8107:
        return 'RSP_FIRMWARE';
      case cmdEvtBatteryReport:
        return 'EVT_BATTERY_REPORT';
      case cmdSetFeatureSwitch:
        return 'SET_FEATURE_SWITCH';
      case 0x8403:
        return 'ACK_FEATURE_SWITCH';
      case cmdSetTouchControl:
        return 'SET_TOUCH_CONTROL';
      case 0x8405:
        return 'ACK_TOUCH_CONTROL';
      case cmdSetSoundEffect:
        return 'SET_SOUND_EFFECT';
      case 0x8407:
        return 'ACK_SOUND_EFFECT';
      case cmdFindEarbuds:
        return 'FIND_EARBUDS';
      case 0x8408:
        return 'ACK_FIND_EARBUDS';
      default:
        return 'CMD_0x${command.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    }
  }

  static String bytesToHex(List<int> bytes) {
    return bytes
        .map((b) => b.toRadixString(16).toUpperCase().padLeft(2, '0'))
        .join(' ');
  }

  static Uint8List? parseHexString(String input) {
    final cleaned = input.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (cleaned.isEmpty || cleaned.length.isOdd) return null;
    final out = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < cleaned.length; i += 2) {
      out[i ~/ 2] = int.parse(cleaned.substring(i, i + 2), radix: 16);
    }
    return out;
  }
}

class OppoFrame {
  const OppoFrame({
    required this.command,
    required this.sequence,
    required this.payload,
    required this.rawBytes,
  });

  final int command;
  final int sequence;
  final Uint8List payload;
  final Uint8List rawBytes;
}

/// Streaming frame decoder synchronizing on `0xAA` and accepting both:
/// - `byte[1] == expectedTotal - 2` (verified on realme TechLife Buds T100)
/// - `byte[1] == expectedTotal` (variant seen on other OPPO/OnePlus models)
class OppoFrameDecoder {
  final List<int> _buffer = [];

  List<OppoFrame> addBytes(List<int> chunk) {
    _buffer.addAll(chunk);
    final frames = <OppoFrame>[];

    while (_buffer.length >= OppoBudsProtocol.headerLength) {
      final sofIndex = _buffer.indexOf(OppoBudsProtocol.sofByte);
      if (sofIndex == -1) {
        _buffer.clear();
        break;
      }
      if (sofIndex > 0) {
        _buffer.removeRange(0, sofIndex);
      }
      if (_buffer.length < OppoBudsProtocol.headerLength) {
        break;
      }

      final payloadLength = _buffer[7] | (_buffer[8] << 8);
      final expectedTotal = OppoBudsProtocol.headerLength + payloadLength;
      final declaredLen = _buffer[1];

      final lengthValid = expectedTotal <= OppoBudsProtocol.maxFrameSize &&
          (declaredLen == (expectedTotal - 2) || declaredLen == expectedTotal);

      if (!lengthValid) {
        _buffer.removeAt(0);
        continue;
      }

      if (_buffer.length < expectedTotal) {
        break;
      }

      final raw = Uint8List.fromList(_buffer.sublist(0, expectedTotal));
      final command = raw[4] | (raw[5] << 8);
      final seq = raw[6];
      final payload = Uint8List.fromList(
        raw.sublist(OppoBudsProtocol.headerLength, expectedTotal),
      );
      _buffer.removeRange(0, expectedTotal);

      frames.add(
        OppoFrame(
          command: command,
          sequence: seq,
          payload: payload,
          rawBytes: raw,
        ),
      );
    }

    return frames;
  }

  void clear() => _buffer.clear();
}
