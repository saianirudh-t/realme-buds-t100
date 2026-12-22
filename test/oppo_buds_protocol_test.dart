import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:realme_buds_t100/models/buds_models.dart';
import 'package:realme_buds_t100/protocol/oppo_buds_protocol.dart';

void main() {
  group('OppoBudsProtocol', () {
    test('encodes battery query frame with 0xAA header and len-after-2', () {
      final frame = OppoBudsProtocol.buildGetBattery(sequence: 0x05);
      expect(
        frame,
        equals(Uint8List.fromList([
          0xAA,
          0x07, // 9 - 2 = 7 (matches real Buds T100 wire format)
          0x00,
          0x00,
          0x06,
          0x01,
          0x05,
          0x00,
          0x00,
        ])),
      );
    });

    test('encodes game mode switch frame correctly', () {
      final frame = OppoBudsProtocol.buildSetGameMode(
        sequence: 0x02,
        enabled: true,
      );
      expect(frame.length, 11);
      expect(frame[0], 0xAA);
      expect(frame[1], 9); // 11 - 2 = 9
      expect(frame[4] | (frame[5] << 8), OppoBudsProtocol.cmdSetFeatureSwitch);
      expect(frame[7], 2);
      expect(frame[9], OppoBudsProtocol.featureGameMode);
      expect(frame[10], 0x01);
    });

    test('decodes real captured Buds T100 0x8103 and 0x8107 RX frames', () {
      final decoder = OppoFrameDecoder();
      final rxProductId = Uint8List.fromList([
        0xAA, 0x0B, 0x04, 0x00, 0x03, 0x81, 0x01, 0x04, 0x00, 0x00, 0x20, 0x00, 0x06,
      ]);
      final rxFirmware = Uint8List.fromList([
        0xAA, 0x0D, 0x04, 0x00, 0x07, 0x81, 0x02, 0x06, 0x00, 0x00, 0x02, 0x01, 0x01, 0x02, 0x00,
      ]);

      final frames = decoder.addBytes([...rxProductId, ...rxFirmware]);
      expect(frames.length, 2);
      expect(frames[0].command, 0x8103);
      expect(frames[0].payload, equals([0x00, 0x20, 0x00, 0x06]));
      expect(frames[1].command, 0x8107);
      expect(frames[1].payload, equals([0x00, 0x02, 0x01, 0x01, 0x02, 0x00]));
    });

    test('decodes fragmented stream and skips noise bytes', () {
      final decoder = OppoFrameDecoder();
      final full = OppoBudsProtocol.encodeFrame(
        command: 0x8106,
        sequence: 0x07,
        payload: [0x01, 0x5A, 0x02, 0xD5, 0x03, 0x46],
      );

      final firstChunk = [0x00, 0xFF, 0x13, ...full.sublist(0, 5)];
      final secondChunk = full.sublist(5);

      expect(decoder.addBytes(firstChunk), isEmpty);
      final frames = decoder.addBytes(secondChunk);
      expect(frames.length, 1);
      expect(frames.first.command, 0x8106);
      expect(frames.first.sequence, 0x07);

      final battery = OppoBudsProtocol.parseBatteryPayload(frames.first.payload);
      expect(battery, isNotNull);
      expect(battery!.left, 90);
      expect(battery.leftCharging, isFalse);
      expect(battery.right, 85); // 0xD5 & 0x7F == 85
      expect(battery.rightCharging, isTrue); // 0xD5 & 0x80 != 0
      expect(battery.caseLevel, 70);
    });

    test('parses direct 3-byte battery payload variant', () {
      final battery = OppoBudsProtocol.parseBatteryPayload(
        Uint8List.fromList([80, 75, 0x80 | 60]),
      );
      expect(battery, isNotNull);
      expect(battery!.left, 80);
      expect(battery.right, 75);
      expect(battery.caseLevel, 60);
      expect(battery.caseCharging, isTrue);
    });

    test('parses status + count + tagged-pair battery payload variant', () {
      final battery = OppoBudsProtocol.parseBatteryPayload(
        Uint8List.fromList([0x00, 0x03, 0x01, 95, 0x02, 0x80 | 90, 0x03, 55]),
      );
      expect(battery, isNotNull);
      expect(battery!.left, 95);
      expect(battery.leftCharging, isFalse);
      expect(battery.right, 90);
      expect(battery.rightCharging, isTrue);
      expect(battery.caseLevel, 55);
    });

    test('parses 0x0204 event header + count + tagged pairs', () {
      final battery = OppoBudsProtocol.parseBatteryPayload(
        Uint8List.fromList([0x01, 0x03, 0x01, 88, 0x02, 92, 0x03, 0x80 | 45]),
      );
      expect(battery, isNotNull);
      expect(battery!.left, 88);
      expect(battery.right, 92);
      expect(battery.caseLevel, 45);
      expect(battery.caseCharging, isTrue);
    });

    test('encodes sound preset codes', () {
      final bright = OppoBudsProtocol.buildSetSoundPreset(
        sequence: 1,
        preset: SoundPreset.bright,
      );
      expect(bright.last, SoundPreset.bright.code);
    });

    test('parses valid hex strings and rejects odd-length input', () {
      expect(
        OppoBudsProtocol.parseHexString('AA 09 00'),
        equals(Uint8List.fromList([0xAA, 0x09, 0x00])),
      );
      expect(OppoBudsProtocol.parseHexString('ABC'), isNull);
    });
  });
}
