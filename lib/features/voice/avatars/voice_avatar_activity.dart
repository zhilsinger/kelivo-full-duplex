import 'package:flutter/foundation.dart';

import '../../../core/services/voice/voice_session_controller.dart';

/// Verified workload band accepted anywhere a `double activity` 0..1 value is
/// accepted (it is a [double] subtype, so `VoiceAvatarView(activity: ...)`
/// takes either a raw `double` or one of the named bands).
///
/// The band values line up with the approved three-speed Kelivo reference:
/// - [idle] / [low] (intensity 0.0): light work, 4.8 s orbit, Earth 128 s rev,
///   lava blue, plasma sparse, 1x loop rate;
/// - [moderate] (intensity 1/3): active work, 2.4 s orbit, lava green,
///   plasma medium;
/// - [high] (intensity 1.0): intense work, 1.2 s orbit, lava red, plasma
///   dense, 2x galaxy shooting-star density.
extension type const VoiceAvatarActivity(double intensity) implements double {
  /// Idle / no confirmed work (with `active: false` this holds the frame).
  static const VoiceAvatarActivity idle = VoiceAvatarActivity(0.0);

  /// Listening / light work.
  static const VoiceAvatarActivity low = VoiceAvatarActivity(0.0);

  /// Transcribing / thinking — medium workload.
  static const VoiceAvatarActivity moderate = VoiceAvatarActivity(1 / 3);

  /// Speaking / heavy work — highest intensity.
  static const VoiceAvatarActivity high = VoiceAvatarActivity(1.0);

  /// Clamp an arbitrary 0-3 workload level into an activity band.
  static VoiceAvatarActivity fromLevel(int level) =>
      switch (level.clamp(0, 3)) {
        0 => idle,
        1 => low,
        2 => moderate,
        _ => high,
      };

  /// Coarse 0-3 band index for a numeric intensity.
  int get level => intensity >= 0.99
      ? 3
      : intensity >= 0.3
      ? 2
      : intensity > 0
      ? 1
      : 0;
}

/// Verified avatar activity signal derived from real session state.
///
/// [isActive] is `true` only while the call is in a verified active state
/// (never while idle, paused, errored, or when the controller is absent).
/// [intensity] is a 0..1 workload value used to scale animation speed /
/// intensity; it is never a fabricated progress percentage.
/// [isCertain] is `false` when the signal is missing or uncertain, in which
/// case the avatar must hold its current frame.
@immutable
class VoiceAvatarActivitySignal {
  const VoiceAvatarActivitySignal({
    required this.isActive,
    required this.intensity,
    required this.isCertain,
  });

  /// Missing / unavailable signal: hold the current frame.
  const VoiceAvatarActivitySignal.unknown()
    : isActive = false,
      intensity = 0.0,
      isCertain = false;

  /// Confirmed inactive state (idle / paused / error / ended): freeze.
  const VoiceAvatarActivitySignal.inactive()
    : isActive = false,
      intensity = 0.0,
      isCertain = true;

  final bool isActive;
  final double intensity;
  final bool isCertain;

  /// Whether the signal is certain and safe to animate with.
  bool get shouldAnimate =>
      isActive && isCertain && intensity.isFinite && intensity >= 0;

  @override
  bool operator ==(Object other) =>
      other is VoiceAvatarActivitySignal &&
      other.isActive == isActive &&
      other.intensity == intensity &&
      other.isCertain == isCertain;

  @override
  int get hashCode => Object.hash(isActive, intensity, isCertain);

  @override
  String toString() =>
      'VoiceAvatarActivitySignal(active: $isActive, '
      'intensity: ${intensity.toStringAsFixed(3)}, certain: $isCertain)';
}

/// Derives a [VoiceAvatarActivitySignal] from the verified
/// [VoiceSessionController] state and its sanitized activity events.
///
/// This never invents progress: the signal is only active in live call states
/// (`starting`, `listening`, `transcribing`, `thinking`, `speaking`) and the
/// intensity combines a small state base with recency-weighted, allowlisted
/// tool activity reported through [VoiceSessionController.reportToolActivity].
class VoiceAvatarActivityResolver {
  const VoiceAvatarActivityResolver({
    this.toolActivityWindow = const Duration(seconds: 20),
    this.maxToolContribution = 0.45,
    this.clock = DateTime.now,
  });

  /// How long a reported tool activity keeps boosting workload.
  final Duration toolActivityWindow;

  /// Upper bound of the additive tool-activity boost.
  final double maxToolContribution;

  /// Clock used when the caller does not pass `now`.
  final DateTime Function() clock;

  /// Base intensity for each verified call state. States absent from this
  /// table (`idle`, `paused`, `error`) are inactive and freeze the avatar.
  static const Map<VoiceCallState, double> stateBaseIntensity =
      <VoiceCallState, double>{
        VoiceCallState.starting: 0.0,
        VoiceCallState.listening: 0.0,
        VoiceCallState.transcribing: 1 / 3,
        VoiceCallState.thinking: 1 / 3,
        VoiceCallState.speaking: 1.0,
      };

  /// Recency-weighted boost per allowlisted tool activity key. Other keys
  /// (including state labels) do not boost workload.
  static const Map<String, double> toolActivityWeights = <String, double>{
    'calling_tool': 0.30,
    'acting': 0.30,
    'searching': 0.22,
    'correcting': 0.14,
    'reading': 0.08,
    'waiting_for_tool': 0.04,
  };

  /// Resolves from a live [controller]. A missing controller is an uncertain
  /// signal (hold the current frame).
  VoiceAvatarActivitySignal fromController(
    VoiceSessionController? controller, {
    DateTime? now,
  }) {
    if (controller == null) return const VoiceAvatarActivitySignal.unknown();
    return resolve(
      state: controller.state,
      isPaused: controller.isPaused,
      activities: controller.activities,
      now: now,
    );
  }

  /// Resolves from explicit verified inputs.
  VoiceAvatarActivitySignal resolve({
    required VoiceCallState state,
    required bool isPaused,
    required List<VoiceActivityEvent> activities,
    DateTime? now,
  }) {
    if (isPaused || state == VoiceCallState.paused) {
      return const VoiceAvatarActivitySignal.inactive();
    }
    final base = stateBaseIntensity[state];
    if (base == null) return const VoiceAvatarActivitySignal.inactive();

    final at = now ?? clock();
    var boost = 0.0;
    for (final event in activities) {
      final weight = toolActivityWeights[event.key];
      if (weight == null) continue;
      var age = at.difference(event.at);
      if (age.isNegative) age = Duration.zero;
      if (age >= toolActivityWindow) continue;
      final remaining =
          1.0 - age.inMicroseconds / toolActivityWindow.inMicroseconds;
      boost += weight * remaining;
    }
    if (boost > maxToolContribution) boost = maxToolContribution;

    return VoiceAvatarActivitySignal(
      isActive: true,
      intensity: (base + boost).clamp(0.0, 1.0),
      isCertain: true,
    );
  }
}
