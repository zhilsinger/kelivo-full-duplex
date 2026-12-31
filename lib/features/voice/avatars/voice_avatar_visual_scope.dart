import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../../core/services/voice/voice_visual_signal.dart';
import 'voice_avatar_dynamics.dart';

/// Avatar-facing projection of a verified [VoiceVisualSignal].
///
/// Adapter between the voice-reactive signal layer and avatar rendering
/// (voice-reactive dynamics / robot work). Values are normalized `0..1` and
/// only derived from verified data; missing/uncertain signals map to calm
/// zero energy and [VoiceThinkingLevel.none].
///
/// [VoiceAvatarView] reads this frame from the nearest
/// [VoiceAvatarVisualScope] when no explicit `dynamics`/per-field override is
/// passed and maps it through [VoiceAvatarVisualFrameDynamics.toDynamics] onto
/// the avatar dynamics props (`voiceLevel`, `thinkingLevel`,
/// `interruptPulse`). Callers that pass explicit dynamics keep full control.
@immutable
class VoiceAvatarVisualFrame {
  const VoiceAvatarVisualFrame({
    required this.active,
    required this.listening,
    required this.speaking,
    required this.thinking,
    required this.micLevel,
    required this.assistantLevel,
    required this.thinkingLevel,
    required this.interruptPulse,
  });

  const VoiceAvatarVisualFrame.silent()
    : active = false,
      listening = false,
      speaking = false,
      thinking = false,
      micLevel = 0,
      assistantLevel = 0,
      thinkingLevel = VoiceThinkingLevel.none,
      interruptPulse = 0;

  factory VoiceAvatarVisualFrame.fromSignal(VoiceVisualSignal signal) {
    final active = signal.active;
    return VoiceAvatarVisualFrame(
      active: active,
      listening: active && signal.listening,
      speaking: active && signal.speaking,
      thinking: active && signal.thinking,
      micLevel: active ? _safeLevel(signal.micLevel) : 0,
      assistantLevel: active ? _safeLevel(signal.assistantLevel) : 0,
      thinkingLevel: active ? signal.thinkingLevel : VoiceThinkingLevel.none,
      interruptPulse: signal.interruptPulse,
    );
  }

  /// Assistant voice is rendered gentler than user speech; matches
  /// `VoiceWaveLineStyle.assistantGain`.
  static const double assistantGain = 0.42;

  static double _safeLevel(double value) {
    if (!value.isFinite || value.isNegative) return 0;
    return value.clamp(0.0, 1.0).toDouble();
  }

  final bool active;
  final bool listening;
  final bool speaking;
  final bool thinking;
  final double micLevel;
  final double assistantLevel;
  final VoiceThinkingLevel thinkingLevel;
  final int interruptPulse;

  /// Combined verified energy (`0..1`) for avatar dynamics: user voice fully,
  /// assistant voice gentler.
  double get energy => math.min(1.0, micLevel + assistantLevel * assistantGain);

  @override
  bool operator ==(Object other) =>
      other is VoiceAvatarVisualFrame &&
      other.active == active &&
      other.listening == listening &&
      other.speaking == speaking &&
      other.thinking == thinking &&
      other.micLevel == micLevel &&
      other.assistantLevel == assistantLevel &&
      other.thinkingLevel == thinkingLevel &&
      other.interruptPulse == interruptPulse;

  @override
  int get hashCode => Object.hash(
    active,
    listening,
    speaking,
    thinking,
    micLevel,
    assistantLevel,
    thinkingLevel,
    interruptPulse,
  );
}

/// Maps the voice-reactive signal frame onto the avatar dynamics model.
///
/// This is the single adapter between [VoiceVisualSignal] (wave line) and
/// `VoiceAvatarView` dynamics:
/// - `voiceLevel`: combined verified energy [VoiceAvatarVisualFrame.energy]
///   (user microphone fully, assistant playback gently); calm `0` when no
///   verified level is available.
/// - `thinkingLevel`: the deterministic thinking-depth band, same four steps.
/// - `interruptPulse`: a `0..1` barge-in acknowledgment pulse supplied by the
///   caller. `VoiceVisualSignal.interruptPulse` is a monotonic counter, so the
///   live widget adapts each counter increment into a one-frame rising edge
///   instead of passing the raw counter value.
extension VoiceAvatarVisualFrameDynamics on VoiceAvatarVisualFrame {
  /// Avatar thinking-depth band equivalent to [VoiceThinkingLevel].
  VoiceAvatarThinkingLevel get avatarThinkingLevel => switch (thinkingLevel) {
    VoiceThinkingLevel.none => VoiceAvatarThinkingLevel.none,
    VoiceThinkingLevel.quick => VoiceAvatarThinkingLevel.quick,
    VoiceThinkingLevel.deep => VoiceAvatarThinkingLevel.deep,
    VoiceThinkingLevel.extreme => VoiceAvatarThinkingLevel.extreme,
  };

  /// Builds the live [VoiceAvatarDynamics] for this frame.
  ///
  /// [interruptPulse] defaults to `0` because the source signal exposes a
  /// monotonic counter rather than a decayed `0..1` level; pass a value in
  /// `0..1` (or a rising edge) when an interruption acknowledgment is due.
  VoiceAvatarDynamics toDynamics({double interruptPulse = 0}) {
    return VoiceAvatarDynamics(
      voiceLevel: energy,
      thinkingLevel: avatarThinkingLevel,
      interruptPulse: interruptPulse,
    );
  }
}

/// Provides the live [VoiceVisualSignal] to avatar widgets without changing the
/// existing `VoiceAvatarView` constructor.
///
/// Callers wrap avatar slots with this scope; avatar implementations that
/// consume voice dynamics read [maybeFrameOf] / [maybeSignalOf] and rebuild
/// when the signal notifies (InheritedNotifier). When no scope is mounted
/// (pure UI tests, pickers), lookups return null and avatars behave as before.
class VoiceAvatarVisualScope
    extends InheritedNotifier<ValueListenable<VoiceVisualSignal>> {
  const VoiceAvatarVisualScope({
    super.key,
    required ValueListenable<VoiceVisualSignal> signal,
    required super.child,
  }) : super(notifier: signal);

  /// Live signal source when mounted, registering a rebuild dependency.
  static ValueListenable<VoiceVisualSignal>? maybeSignalOf(
    BuildContext context,
  ) {
    return context
        .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>()
        ?.notifier;
  }

  /// Current avatar-facing frame when mounted, registering a dependency.
  static VoiceAvatarVisualFrame? maybeFrameOf(BuildContext context) {
    final signal = maybeSignalOf(context);
    if (signal == null) return null;
    return VoiceAvatarVisualFrame.fromSignal(signal.value);
  }

  /// Current avatar-facing frame, or the silent frame when no scope is mounted.
  static VoiceAvatarVisualFrame frameOf(BuildContext context) =>
      maybeFrameOf(context) ?? const VoiceAvatarVisualFrame.silent();
}
