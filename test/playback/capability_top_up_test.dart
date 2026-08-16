import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/capability_top_up.dart';
import 'package:moonfin/playback/codec_caps_repair.dart';
import 'package:moonfin/util/platform_detection.dart';

/// A full answer, so nothing about it invites another probe.
const _complete = {
  'supportsAvc': true,
  'avcMainLevel': 51,
  'supportsHevc': true,
  'hevcMainLevel': 153,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int probeCount;
  late Map<String, dynamic>? probeAnswer;

  setUp(() {
    probeCount = 0;
    probeAnswer = null;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(codecCapsChannel, (call) async {
          if (call.method != 'mediaCodecCapabilities') return null;
          probeCount++;
          return probeAnswer;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(codecCapsChannel, null);
    PlatformDetection.setMediaCodecCapabilities(null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('a complete codec list is left alone', () async {
    PlatformDetection.setMediaCodecCapabilities(_complete);

    await topUpPlaybackCapabilities();

    expect(probeCount, 0);
  });

  test('a list with no HEVC is asked about again', () async {
    PlatformDetection.setMediaCodecCapabilities({
      ..._complete,
      'supportsHevc': false,
    });
    probeAnswer = _complete;

    await topUpPlaybackCapabilities();

    expect(probeCount, 1);
    expect(PlatformDetection.supportsHevc, isTrue);
  });

  test('the AVC floor still counts as worth another look', () async {
    // What a probe that answered nothing leaves behind. It clears the AVC
    // check by construction, so only the missing HEVC gives it away.
    PlatformDetection.setMediaCodecCapabilities(withAvcFloor(const {}));
    probeAnswer = _complete;

    await topUpPlaybackCapabilities();

    expect(probeCount, 1);
    expect(PlatformDetection.avcMainLevel, 51);
  });

  test('a degenerate answer is not allowed to overwrite the floor', () async {
    PlatformDetection.setMediaCodecCapabilities(withAvcFloor(const {}));
    probeAnswer = const {'supportsAvc': false, 'avcMainLevel': 0};

    await topUpPlaybackCapabilities();

    expect(probeCount, 1);
    expect(PlatformDetection.supportsAvc, isTrue);
    expect(PlatformDetection.avcMainLevel, avcFloorLevel);
  });

  test('overlapping calls share the one run', () async {
    PlatformDetection.setMediaCodecCapabilities({
      ..._complete,
      'supportsHevc': false,
    });
    probeAnswer = _complete;

    await Future.wait([
      topUpPlaybackCapabilities(),
      topUpPlaybackCapabilities(),
    ]);

    expect(probeCount, 1);
  });
}
