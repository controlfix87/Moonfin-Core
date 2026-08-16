import 'dart:async';

import '../util/platform_detection.dart';
import 'audio_capability_probe.dart';
import 'codec_caps_repair.dart';

Future<void>? _running;

/// Asks again for whatever the launch probes couldn't pin down.
///
/// A first launch is the worst moment to enumerate codecs and audio routes,
/// since the device is still settling, and what the probes miss is expensive:
/// a codec list without HEVC transcodes an entire library, and an audio
/// profile that never arrived leaves the fallback claiming stereo. Audio has
/// no recovery of its own beyond a route change, and the codec retries can
/// still be running when playback starts.
///
/// The setup wizard is time the viewer is already spending, so it is the one
/// window where asking again costs nothing. Best effort, and nothing waits on
/// it. Callers overlapping with the launch retries share the one run.
Future<void> topUpPlaybackCapabilities() =>
    _running ??= _topUp().whenComplete(() => _running = null);

Future<void> _topUp() async {
  await Future.wait([_topUpCodecs(), _topUpAudio()]);
}

/// Re-probes the codec list when it reports no usable H264, or H264 without
/// HEVC. Neither proves anything on its own, so an answer that is itself
/// degenerate is dropped rather than allowed to overwrite the floor.
Future<void> _topUpCodecs() async {
  if (!PlatformDetection.isAndroid) return;
  final usableAvc =
      PlatformDetection.supportsAvc && PlatformDetection.avcMainLevel > 0;
  if (usableAvc && PlatformDetection.supportsHevc) return;
  try {
    final caps = await queryCodecCaps();
    if (caps == null || codecCapsLookDegenerate(caps)) return;
    PlatformDetection.setMediaCodecCapabilities(caps);
  } catch (_) {}
}

/// Re-probes the audio route when nothing was ever applied. The launch attempt
/// gives up after about half a second, which a busy first boot can outlast.
Future<void> _topUpAudio() async {
  if (!AudioCapabilityProbe.isSupported) return;
  if (PlatformDetection.hasAudioCapabilities) return;
  try {
    AudioCapabilityProbe.apply(await AudioCapabilityProbe.queryWithRetry());
  } catch (_) {}
}
