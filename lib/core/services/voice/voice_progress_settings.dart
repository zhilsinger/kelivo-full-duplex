import 'voice_session_controller.dart';

/// How the full-duplex call surfaces the long-task six-cell progress indicator.
///
/// Persisted as [storageValue] in the existing business preferences store.
enum VoiceProgressDisplayMode {
  /// Never show the long-task progress indicator.
  off('off'),

  /// Show it as soon as the assistant starts working on a reply.
  always('always'),

  /// Show it only after the assistant has been working for
  /// [VoiceProgressSettings.delayKey] seconds (adjustable delay).
  afterDelay('after_delay');

  const VoiceProgressDisplayMode(this.storageValue);

  final String storageValue;

  static VoiceProgressDisplayMode fromStorage(String? value) {
    for (final mode in values) {
      if (mode.storageValue == value) return mode;
    }
    return VoiceProgressSettings.defaultMode;
  }
}

/// Keys, defaults and bounds for the full-duplex voice UI preferences.
abstract final class VoiceProgressSettings {
  /// `voice_progress_mode_v1`: Off | Always | After a delay.
  static const String modeKey = 'voice_progress_mode_v1';

  /// `voice_progress_delay_v1`: seconds of continuous assistant work before
  /// the indicator appears in [VoiceProgressDisplayMode.afterDelay].
  static const String delayKey = 'voice_progress_delay_v1';

  /// `voice_avatar_v1`: selected full-duplex avatar id (storage name).
  static const String avatarKey = 'voice_avatar_v1';

  static const VoiceProgressDisplayMode defaultMode =
      VoiceProgressDisplayMode.afterDelay;
  static const int defaultDelaySeconds = 5;
  static const int minDelaySeconds = 1;
  static const int maxDelaySeconds = 30;
  static const String defaultAvatarId = 'kelivo';

  static int clampDelay(int seconds) =>
      seconds.clamp(minDelaySeconds, maxDelaySeconds);
}

/// Long-task progress derived only from measured controller data.
///
/// Six cells, no percentage anywhere. The fill is
/// `elapsed / (elapsed + estimatedRemaining)` rounded to whole cells; the
/// estimate is the midpoint of the controller's measured remaining range and
/// is `null` until the controller has enough completed turns to measure one
/// (never invented). The mockup numbers (elapsed 25 s, estimate 12 s) resolve
/// to 4 of 6 filled cells.
class VoiceLongTaskProgress {
  const VoiceLongTaskProgress({
    required this.visible,
    required this.filledCells,
    required this.estimate,
  });

  static const int cellCount = 6;

  static const VoiceLongTaskProgress hidden = VoiceLongTaskProgress(
    visible: false,
    filledCells: 0,
    estimate: null,
  );

  /// Whether the indicator should be on screen right now.
  final bool visible;

  /// Filled cells, `0..cellCount`.
  final int filledCells;

  /// Midpoint of the measured remaining range, or null when unavailable.
  final Duration? estimate;

  bool get hasEstimate => estimate != null;

  factory VoiceLongTaskProgress.resolve({
    required VoiceCallState state,
    required VoiceTimingSnapshot? timing,
    required VoiceProgressDisplayMode mode,
    required int delaySeconds,
  }) {
    if (mode == VoiceProgressDisplayMode.off) return hidden;
    if (state != VoiceCallState.thinking || timing == null) return hidden;
    final workElapsed = timing.stateElapsed;
    final shouldShow = switch (mode) {
      VoiceProgressDisplayMode.off => false,
      VoiceProgressDisplayMode.always => true,
      VoiceProgressDisplayMode.afterDelay =>
        workElapsed >=
            Duration(seconds: VoiceProgressSettings.clampDelay(delaySeconds)),
    };
    if (!shouldShow) return hidden;

    final estimate = estimateFrom(timing.remainingRange);
    final elapsedMs = timing.elapsed.inMilliseconds;
    var filled = 0;
    if (estimate != null) {
      final total = elapsedMs + estimate.inMilliseconds;
      if (total > 0) {
        filled = (elapsedMs / total * cellCount).round().clamp(0, cellCount);
      }
    }
    return VoiceLongTaskProgress(
      visible: true,
      filledCells: filled,
      estimate: estimate,
    );
  }

  /// Midpoint of a measured remaining range, or null when the controller has
  /// not measured one yet.
  static Duration? estimateFrom(DurationRange? range) {
    if (range == null) return null;
    final min = range.min.inMilliseconds;
    final max = range.max.inMilliseconds;
    if (min < 0 || max < 0) return null;
    final mid = ((min + max) / 2).round();
    return Duration(milliseconds: mid);
  }
}
