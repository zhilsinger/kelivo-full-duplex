import 'package:flutter/widgets.dart';

import '../../../core/services/voice/full_duplex_audio_bridge.dart';
import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../core/services/voice/voice_session_controller.dart';
import '../../../icons/lucide_adapter.dart';
import '../avatars/voice_avatar_ref.dart';

/// Immutable snapshot the full-screen call and the minimized bar render from.
///
/// Built from the live [VoiceSessionController]; widgets stay pure functions of
/// this snapshot plus [VoiceCallActions], which keeps the layout testable at
/// reference geometry without platform channels.
class VoiceCallViewState {
  const VoiceCallViewState({
    required this.state,
    required this.elapsed,
    required this.partialTranscript,
    required this.finalTranscript,
    required this.transcriptHistory,
    required this.activities,
    required this.timing,
    required this.isMuted,
    required this.isSpeakerMuted,
    required this.isPaused,
    required this.aecStatus,
    required this.adaptiveTurnStatusLabel,
    required this.error,
    required this.completedTurns,
    required this.minTurnSamplesForEstimate,
  });

  factory VoiceCallViewState.fromController(VoiceSessionController controller) {
    return VoiceCallViewState(
      state: controller.state,
      elapsed: controller.elapsed,
      partialTranscript: controller.partialTranscript,
      finalTranscript: controller.finalTranscript,
      transcriptHistory: controller.transcriptHistory,
      activities: controller.activities,
      timing: controller.timing,
      isMuted: controller.isMuted,
      isSpeakerMuted: controller.isSpeakerMuted,
      isPaused: controller.isPaused,
      aecStatus: controller.aecStatus,
      adaptiveTurnStatusLabel: controller.adaptiveTurnStatusLabel,
      error: controller.error,
      completedTurns: controller.timing?.completedTurns ?? 0,
      minTurnSamplesForEstimate: controller.minTurnSamplesForEstimate,
    );
  }

  final VoiceCallState state;
  final Duration elapsed;
  final String partialTranscript;
  final String finalTranscript;

  /// Finalized user utterances, oldest first.
  final List<VoiceTranscriptEvent> transcriptHistory;

  /// Observable events, oldest first.
  final List<VoiceActivityEvent> activities;
  final VoiceTimingSnapshot? timing;
  final bool isMuted;
  final bool isSpeakerMuted;
  final bool isPaused;
  final FullDuplexAecStatus? aecStatus;
  final String adaptiveTurnStatusLabel;
  final String? error;
  final int completedTurns;
  final int minTurnSamplesForEstimate;

  String get stateLabel => VoiceSessionController.stateLabel(state);

  /// Observable events newest first (Activity card order).
  List<VoiceActivityEvent> get activitiesNewestFirst =>
      activities.reversed.toList(growable: false);

  /// What the collapsed Transcript card shows: the live partial, else the
  /// newest finalized utterance, else null (caller shows the hint).
  String? get newestTranscript {
    final partial = partialTranscript.trim();
    if (partial.isNotEmpty) return partial;
    if (transcriptHistory.isNotEmpty) {
      return transcriptHistory.last.text.trim();
    }
    final finalText = finalTranscript.trim();
    return finalText.isEmpty ? null : finalText;
  }

  bool get isPartialTranscript => partialTranscript.trim().isNotEmpty;

  /// Preserved echo-cancellation status line.
  String get echoStatusText {
    final status = aecStatus;
    if (status == null) return 'Cancelling echo with the device audio session';
    if (!status.supported) return 'Device has no echo canceller; expect echo';
    if (status.enabled) {
      return 'Echo cancellation active (${status.type ?? 'native'})';
    }
    return 'Echo cancellation unavailable; expect echo';
  }

  /// Avatars freeze at their current frame when inactive: only confirmed
  /// session activity (not paused, not idle/error) counts as active.
  ///
  /// Derived by the avatar subsystem's verified resolver so recency-weighted
  /// allowlisted tool activity boosts the workload; missing or uncertain
  /// signals hold the current frame.
  VoiceAvatarActivitySignal get avatarSignal =>
      const VoiceAvatarActivityResolver().resolve(
        state: state,
        isPaused: isPaused,
        activities: activities,
      );

  bool get avatarActive => avatarSignal.shouldAnimate;

  /// Verified workload intensity (0..1) derived from the live session state
  /// and recent allowlisted tool activity.
  VoiceAvatarActivity get avatarActivity {
    final signal = avatarSignal;
    if (!signal.shouldAnimate) return VoiceAvatarActivity.idle;
    return VoiceAvatarActivity(signal.intensity);
  }

  IconData get stateIcon => switch (state) {
    VoiceCallState.listening => Lucide.Mic,
    VoiceCallState.thinking => Lucide.Mic,
    VoiceCallState.transcribing => Lucide.AudioLines,
    VoiceCallState.speaking => Lucide.Volume2,
    VoiceCallState.starting => Lucide.AudioLines,
    VoiceCallState.paused => Lucide.Pause,
    VoiceCallState.error => Lucide.TriangleAlert,
    VoiceCallState.idle => Lucide.Mic,
  };

  VoiceLongTaskProgress longTaskProgress({
    required VoiceProgressDisplayMode mode,
    required int delaySeconds,
  }) {
    return VoiceLongTaskProgress.resolve(
      state: state,
      timing: timing,
      mode: mode,
      delaySeconds: delaySeconds,
    );
  }
}

/// Callbacks the call surfaces invoke. The page (or overlay) binds these to
/// the live [VoiceSessionController] / `VoiceCallHost`.
class VoiceCallActions {
  const VoiceCallActions({
    required this.onMinimize,
    required this.onEnd,
    required this.onPause,
    required this.onMute,
    required this.onSpeaker,
    required this.onStopSpeaking,
    this.onRetry,
  });

  final VoidCallback onMinimize;
  final VoidCallback onEnd;
  final VoidCallback onPause;
  final VoidCallback onMute;
  final VoidCallback onSpeaker;

  /// Clears provider playback and any Phonon PCM queued in the native bridge
  /// (passed to the reused `TtsFloatingPlayer.embedded`).
  final Future<void> Function() onStopSpeaking;
  final VoidCallback? onRetry;
}

/// Callbacks for the minimized bar (no pause control in the bar).
class VoiceCallBarActions {
  const VoiceCallBarActions({
    required this.onMute,
    required this.onSpeaker,
    required this.onExpand,
    required this.onEnd,
    required this.onStopSpeaking,
  });

  final VoidCallback onMute;
  final VoidCallback onSpeaker;
  final VoidCallback onExpand;
  final VoidCallback onEnd;
  final Future<void> Function() onStopSpeaking;
}
