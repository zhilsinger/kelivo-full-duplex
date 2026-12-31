import 'package:flutter/foundation.dart';

import '../../../core/services/voice/voice_session_controller.dart';
import 'voice_avatar_id.dart';

/// Verified thinking-depth bands for the responsive avatars.
///
/// The bands are derived only from real app signals (thinking state,
/// reasoning / Deep Thinking active, allowlisted tool activity, and extended
/// work duration). They are never selected by a timer or random value.
///
/// - [none]: the assistant is not working on a reply.
/// - [quick]: a short, single-step reply (thinking state with no extra work
///   signals).
/// - [deep]: reasoning / Deep Thinking is active, a tool call was reported, or
///   the thinking step has run for at least
///   `VoiceAvatarDynamicsResolver.deepThinkingAfter` (8 s by default).
/// - [extreme]: deep work with multi-step evidence: reasoning plus a tool call,
///   at least three recent tool events, at least two distinct tool keys, or a
///   thinking step lasting at least
///   `VoiceAvatarDynamicsResolver.extremeThinkingAfter` (20 s by default).
enum VoiceAvatarThinkingLevel { none, quick, deep, extreme }

/// Numeric helpers for [VoiceAvatarThinkingLevel].
extension VoiceAvatarThinkingLevelX on VoiceAvatarThinkingLevel {
  /// Normalised 0..1 depth used to scale avatar intensity.
  double get intensity => switch (this) {
    VoiceAvatarThinkingLevel.none => 0.0,
    VoiceAvatarThinkingLevel.quick => 1 / 3,
    VoiceAvatarThinkingLevel.deep => 2 / 3,
    VoiceAvatarThinkingLevel.extreme => 1.0,
  };

  /// Whether the assistant is thinking at all.
  bool get isThinking => this != VoiceAvatarThinkingLevel.none;

  /// Human-readable label for diagnostics/tests.
  String get label => switch (this) {
    VoiceAvatarThinkingLevel.none => 'none',
    VoiceAvatarThinkingLevel.quick => 'quick',
    VoiceAvatarThinkingLevel.deep => 'deep',
    VoiceAvatarThinkingLevel.extreme => 'extreme',
  };
}

/// Optional live dynamics passed to `VoiceAvatarView`.
///
/// All fields are additive optional inputs; existing callers that only pass
/// `active`/`activity` keep working with the defaults (`0`, `none`, `0`).
///
/// - [voiceLevel]: verified 0..1 microphone / assistant voice level. Used for
///   the robot LED mouth, petal/pollen flutter, pulse strength and glow.
///   Non-finite or negative values mark the dynamics signal as uncertain, so
///   the avatar holds its current frame.
/// - [thinkingLevel]: verified thinking-depth band (see
///   [VoiceAvatarThinkingLevel]).
/// - [interruptPulse]: 0..1 barge-in acknowledgment trigger. A rising edge
///   starts one short, non-angry visual acknowledgment (pulse/ripple/glow);
///   `VoiceAvatarDynamicsResolver` derives a decaying pulse from the real
///   `interrupted` activity event.
@immutable
class VoiceAvatarDynamics {
  const VoiceAvatarDynamics({
    this.voiceLevel = 0.0,
    this.thinkingLevel = VoiceAvatarThinkingLevel.none,
    this.interruptPulse = 0.0,
  });

  /// Neutral dynamics: no voice input, no thinking, no interruption.
  static const VoiceAvatarDynamics idle = VoiceAvatarDynamics();

  /// Verified voice activity level in `0..1`.
  final double voiceLevel;

  /// Verified thinking-depth band.
  final VoiceAvatarThinkingLevel thinkingLevel;

  /// 0..1 interruption acknowledgment trigger (edge-triggered by the widget).
  final double interruptPulse;

  /// Whether every supplied dynamics value is a certain, valid signal.
  ///
  /// `false` means the signal is missing/uncertain and the avatar must hold
  /// its current frame, matching the existing `activity: NaN` rule.
  bool get isCertain =>
      voiceLevel.isFinite &&
      voiceLevel >= 0 &&
      interruptPulse.isFinite &&
      interruptPulse >= 0;

  /// Whether the caller supplied any non-default dynamics.
  bool get hasSignal =>
      voiceLevel != 0 ||
      thinkingLevel != VoiceAvatarThinkingLevel.none ||
      interruptPulse != 0;

  /// Clamped voice level, safe to read even when [isCertain] is false.
  double get safeVoiceLevel =>
      voiceLevel.isFinite ? voiceLevel.clamp(0.0, 1.0).toDouble() : 0.0;

  /// Clamped interruption pulse, safe to read even when [isCertain] is false.
  double get safeInterruptPulse =>
      interruptPulse.isFinite ? interruptPulse.clamp(0.0, 1.0).toDouble() : 0.0;

  /// Returns a copy with the non-null arguments replaced.
  VoiceAvatarDynamics copyWith({
    double? voiceLevel,
    VoiceAvatarThinkingLevel? thinkingLevel,
    double? interruptPulse,
  }) => VoiceAvatarDynamics(
    voiceLevel: voiceLevel ?? this.voiceLevel,
    thinkingLevel: thinkingLevel ?? this.thinkingLevel,
    interruptPulse: interruptPulse ?? this.interruptPulse,
  );

  @override
  bool operator ==(Object other) =>
      other is VoiceAvatarDynamics &&
      other.voiceLevel == voiceLevel &&
      other.thinkingLevel == thinkingLevel &&
      other.interruptPulse == interruptPulse;

  @override
  int get hashCode => Object.hash(voiceLevel, thinkingLevel, interruptPulse);

  @override
  String toString() =>
      'VoiceAvatarDynamics(voiceLevel: $voiceLevel, '
      'thinkingLevel: ${thinkingLevel.name}, interruptPulse: $interruptPulse)';
}

/// Derives [VoiceAvatarDynamics] from the verified
/// [VoiceSessionController] state and sanitized activity events.
///
/// Nothing here invents progress or randomness: thinking depth only escalates
/// from the verified `thinking` state plus allowlisted tool events, explicit
/// reasoning/Deep Thinking state (passed by the caller from the live signal),
/// or measured thinking duration. Interruption acknowledgment only fires for a
/// recent `interrupted` activity event published by the controller when the
/// engine's speech epoch changes (real barge-in).
class VoiceAvatarDynamicsResolver {
  const VoiceAvatarDynamicsResolver({
    this.toolActivityWindow = const Duration(seconds: 20),
    this.interruptWindow = const Duration(milliseconds: 750),
    this.deepThinkingAfter = const Duration(seconds: 8),
    this.extremeThinkingAfter = const Duration(seconds: 20),
    this.clock = DateTime.now,
  });

  /// How long a reported allowlisted tool activity counts as current work.
  final Duration toolActivityWindow;

  /// How long the interruption acknowledgment lasts after a barge-in event.
  final Duration interruptWindow;

  /// Thinking duration after which a quick step escalates to [deep].
  final Duration deepThinkingAfter;

  /// Thinking duration after which the step escalates to [extreme].
  final Duration extremeThinkingAfter;

  /// Clock used when the caller does not pass `now`.
  final DateTime Function() clock;

  /// Allowlisted tool activity keys (same verified allowlist as the activity
  /// resolver).
  static const Set<String> toolActivityKeys = <String>{
    'calling_tool',
    'acting',
    'searching',
    'correcting',
    'reading',
    'waiting_for_tool',
  };

  /// Resolves from a live [controller]. A missing controller is an uncertain
  /// signal (the avatar holds its current frame).
  ///
  /// [voiceLevel] is the verified microphone / assistant output level from the
  /// live audio pipeline (`0..1`; pass `NaN` when unavailable so the avatar
  /// holds). [reasoningActive] is the verified Deep Thinking / reasoning
  /// indicator for the current reply.
  VoiceAvatarDynamics fromController(
    VoiceSessionController? controller, {
    DateTime? now,
    double voiceLevel = 0.0,
    bool reasoningActive = false,
  }) {
    if (controller == null) {
      return const VoiceAvatarDynamics(voiceLevel: double.nan);
    }
    return resolve(
      state: controller.state,
      isPaused: controller.isPaused,
      activities: controller.activities,
      now: now,
      voiceLevel: voiceLevel,
      reasoningActive: reasoningActive,
    );
  }

  /// Resolves from explicit verified inputs.
  VoiceAvatarDynamics resolve({
    required VoiceCallState state,
    required bool isPaused,
    required List<VoiceActivityEvent> activities,
    DateTime? now,
    double voiceLevel = 0.0,
    bool reasoningActive = false,
    Duration? thinkingElapsed,
  }) {
    final at = now ?? clock();
    final live =
        !isPaused &&
        state != VoiceCallState.paused &&
        state != VoiceCallState.idle &&
        state != VoiceCallState.error;
    if (!live) {
      // Inactive states freeze the avatar: no thinking pose and no pulse.
      return VoiceAvatarDynamics(voiceLevel: voiceLevel);
    }

    var interruptPulse = 0.0;
    var toolEvents = 0;
    final toolKeys = <String>{};
    DateTime? lastThinkingStartedAt;
    for (final event in activities) {
      var age = at.difference(event.at);
      if (age.isNegative) age = Duration.zero;
      if (event.key == 'interrupted' && age < interruptWindow) {
        final remaining =
            1.0 - age.inMicroseconds / interruptWindow.inMicroseconds;
        if (remaining > interruptPulse) interruptPulse = remaining;
      }
      if (event.key == 'thinking' || event.key == 'transcribing') {
        if (lastThinkingStartedAt == null ||
            event.at.isAfter(lastThinkingStartedAt)) {
          lastThinkingStartedAt = event.at;
        }
      }
      if (toolActivityKeys.contains(event.key) && age < toolActivityWindow) {
        toolEvents++;
        toolKeys.add(event.key);
      }
    }

    var level = VoiceAvatarThinkingLevel.none;
    if (state == VoiceCallState.thinking) {
      Duration? elapsed = thinkingElapsed;
      if (elapsed == null && lastThinkingStartedAt != null) {
        elapsed = at.difference(lastThinkingStartedAt);
        if (elapsed.isNegative) elapsed = Duration.zero;
      }
      level = VoiceAvatarThinkingLevel.quick;
      final deep =
          reasoningActive ||
          toolEvents >= 1 ||
          (elapsed != null && elapsed >= deepThinkingAfter);
      if (deep) level = VoiceAvatarThinkingLevel.deep;
      final extreme =
          (reasoningActive && toolEvents >= 1) ||
          toolEvents >= 3 ||
          toolKeys.length >= 2 ||
          (elapsed != null && elapsed >= extremeThinkingAfter);
      if (extreme) level = VoiceAvatarThinkingLevel.extreme;
    }

    return VoiceAvatarDynamics(
      voiceLevel: voiceLevel,
      thinkingLevel: level,
      interruptPulse: interruptPulse,
    );
  }
}

/// Per-avatar response weights for converting verified dynamics into effective
/// workload/playback intensity.
@immutable
class VoiceAvatarDynamicsTuning {
  const VoiceAvatarDynamicsTuning({
    required this.voiceGain,
    required this.thinkingGain,
  });

  /// Max additive activity contributed by a full-scale voice level.
  final double voiceGain;

  /// Max additive activity contributed by extreme thinking depth.
  final double thinkingGain;
}

const Map<VoiceAvatarId, VoiceAvatarDynamicsTuning> _voiceAvatarDynamicsTuning =
    <VoiceAvatarId, VoiceAvatarDynamicsTuning>{
      VoiceAvatarId.kelivo: VoiceAvatarDynamicsTuning(
        voiceGain: 0.18,
        thinkingGain: 0.30,
      ),
      VoiceAvatarId.deepseek: VoiceAvatarDynamicsTuning(
        voiceGain: 0.14,
        thinkingGain: 0.22,
      ),
      VoiceAvatarId.lavenderLotus: VoiceAvatarDynamicsTuning(
        voiceGain: 0.22,
        thinkingGain: 0.28,
      ),
      VoiceAvatarId.coralBlossom: VoiceAvatarDynamicsTuning(
        voiceGain: 0.22,
        thinkingGain: 0.28,
      ),
      VoiceAvatarId.earth: VoiceAvatarDynamicsTuning(
        voiceGain: 0.06,
        thinkingGain: 0.16,
      ),
      VoiceAvatarId.sun: VoiceAvatarDynamicsTuning(
        voiceGain: 0.16,
        thinkingGain: 0.42,
      ),
      VoiceAvatarId.galaxy: VoiceAvatarDynamicsTuning(
        voiceGain: 0.14,
        thinkingGain: 0.30,
      ),
      VoiceAvatarId.plasmaGlobe: VoiceAvatarDynamicsTuning(
        voiceGain: 0.12,
        thinkingGain: 0.30,
      ),
      VoiceAvatarId.lavaLamp: VoiceAvatarDynamicsTuning(
        voiceGain: 0.12,
        thinkingGain: 0.30,
      ),
      VoiceAvatarId.robot: VoiceAvatarDynamicsTuning(
        voiceGain: 0.15,
        thinkingGain: 0.25,
      ),
    };

/// Returns the dynamics tuning for [avatar].
VoiceAvatarDynamicsTuning voiceAvatarDynamicsTuning(VoiceAvatarId avatar) =>
    _voiceAvatarDynamicsTuning[avatar] ??
    const VoiceAvatarDynamicsTuning(voiceGain: 0.15, thinkingGain: 0.25);

/// Combines verified workload with optional voice/thinking dynamics.
///
/// With the default [VoiceAvatarDynamics.idle] this returns the sanitized
/// `activity` unchanged, so every approved baseline speed/band is preserved.
double effectiveVoiceAvatarActivity({
  required VoiceAvatarId avatar,
  required double activity,
  required VoiceAvatarDynamics dynamics,
}) {
  final base = activity.isFinite ? activity.clamp(0.0, 1.0).toDouble() : 0.0;
  if (!dynamics.isCertain) return base;
  final tuning = voiceAvatarDynamicsTuning(avatar);
  final voiceBoost = dynamics.safeVoiceLevel * tuning.voiceGain;
  final thinkingBoost = dynamics.thinkingLevel.intensity * tuning.thinkingGain;
  return (base + voiceBoost + thinkingBoost).clamp(0.0, 1.0).toDouble();
}
