import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'voice_avatar_dynamics.dart';
import 'voice_avatar_id.dart';
import 'voice_avatar_playback.dart';

/// Immutable snapshot of the live, signal-driven visual modulation applied on
/// top of (and to) an avatar's approved artwork.
///
/// Everything here is derived from verified inputs (`activity`, `voiceLevel`,
/// `thinkingLevel`, `interruptPulse`) and the UI clock. There is no randomness
/// and no motion while the avatar is holding.
@immutable
class VoiceAvatarModulation {
  const VoiceAvatarModulation({
    required this.active,
    required this.engaged,
    required this.pulseScale,
    required this.pulseAmplitude,
    required this.pulsePhase,
    required this.effectiveActivity,
    required this.voiceLevel,
    required this.thinkingLevel,
    required this.interruptEnergy,
    required this.interruptProgress,
    required this.elapsedSeconds,
    required this.colorPop,
    required this.glow,
    required this.sunFlareCount,
    required this.sunFlareSpeed,
    required this.bloom,
    required this.pollenCount,
    required this.starCount,
    required this.filamentBoost,
    required this.lavaHeat,
    required this.orbitBoost,
  });

  /// Neutral snapshot for a never-active avatar: exact approved frame, no
  /// scale change and no overlays.
  static const VoiceAvatarModulation idle = VoiceAvatarModulation(
    active: false,
    engaged: false,
    pulseScale: 1.0,
    pulseAmplitude: 0.0,
    pulsePhase: 0.0,
    effectiveActivity: 0.0,
    voiceLevel: 0.0,
    thinkingLevel: VoiceAvatarThinkingLevel.none,
    interruptEnergy: 0.0,
    interruptProgress: 0.0,
    elapsedSeconds: 0.0,
    colorPop: 0.0,
    glow: 0.0,
    sunFlareCount: 0,
    sunFlareSpeed: 0.0,
    bloom: 0.0,
    pollenCount: 0,
    starCount: 0,
    filamentBoost: 0.0,
    lavaHeat: 0.0,
    orbitBoost: 0.0,
  );

  /// Whether a certain active signal is currently present.
  final bool active;

  /// Whether the avatar has ever received a certain active signal. When false,
  /// painters must draw the exact approved frame with no transforms/overlays.
  final bool engaged;

  /// Whole-artwork breathing/pulse scale (1.0 = exact approved footprint).
  /// All artwork layers scale together; a mid-activity freeze keeps the exact
  /// last value so the visual freezes on the exact current frame.
  final double pulseScale;

  /// Amplitude of the pulse (few percent; stronger with activity/voice).
  final double pulseAmplitude;

  /// Current pulse phase in cycles `0..1`.
  final double pulsePhase;

  /// Effective workload in `0..1` (verified activity + voice/thinking gains).
  final double effectiveActivity;

  /// Smoothed last verified voice level `0..1`.
  final double voiceLevel;

  /// Verified thinking-depth band.
  final VoiceAvatarThinkingLevel thinkingLevel;

  /// Decaying 0..1 interruption acknowledgment energy (1 at the barge-in
  /// edge, 0 after [VoiceAvatarModulationModel.interruptDuration]).
  final double interruptEnergy;

  /// Interruption acknowledgment progress `0..1`.
  final double interruptProgress;

  /// Unwrapped seconds of active animation time (frozen while holding).
  final double elapsedSeconds;

  /// 0..1 colour pop strength (saturation/brightness) for bloom/lava/iris
  /// artwork; `0` means no colour filter.
  final double colorPop;

  /// Generic glow strength `0..1`.
  final double glow;

  /// Sun: number of short breaking sunflares drawn (0 when never engaged).
  final int sunFlareCount;

  /// Sun: flare break speed multiplier.
  final double sunFlareSpeed;

  /// Lotus/Coral: petal bloom/flutter intensity `0..1` (0 when never engaged).
  final double bloom;

  /// Lotus/Coral: pollen/sparkle particle count.
  final int pollenCount;

  /// Galaxy: extra shooting-star count.
  final int starCount;

  /// Plasma globe: filament energy boost `0..1`.
  final double filamentBoost;

  /// Lava lamp: heat activity `0..1`.
  final double lavaHeat;

  /// Kelivo iris: orbital speed/glow boost `0..1`.
  final double orbitBoost;

  /// Whether any visible modulation is engaged at all.
  bool get hasVisibleEffects => engaged;
}

/// Pure, deterministic modulation clock for one avatar.
///
/// It never runs a timer or touches audio: the widget's UI ticker calls
/// [advance] only while the verified signal is active and certain. When the
/// signal is inactive or uncertain ([isHolding]), every visual field is frozen
/// at its exact current value so the avatar freezes (including the pulse scale
/// and any overlays) and resumes from the same point.
class VoiceAvatarModulationModel {
  VoiceAvatarModulationModel({required this.avatar});

  /// How long a single interruption acknowledgment lasts.
  static const Duration interruptDuration = Duration(milliseconds: 700);

  final VoiceAvatarId avatar;

  bool _active = false;
  bool _certain = false;
  bool _engaged = false;
  double _rawActivity = 0.0;
  double _effectiveActivity = 0.0;
  VoiceAvatarDynamics _dynamics = VoiceAvatarDynamics.idle;
  double _elapsedSeconds = 0.0;
  double _pulsePhase = 0.0;
  double _interruptElapsedMs = -1.0;
  double _interruptStartEnergy = 0.0;
  double _lastInterruptInput = 0.0;

  /// Whether the modulation clock must hold (inactive or uncertain).
  bool get isHolding => !(_active && _certain);

  /// Whether a certain active signal is present.
  bool get active => _active && _certain;

  /// Whether the avatar has ever been engaged by a certain active signal.
  bool get engaged => _engaged;

  /// Last accepted raw verified activity `0..1`.
  double get rawActivity => _rawActivity;

  /// Last accepted effective activity (verified + dynamics gains).
  double get effectiveActivity => _effectiveActivity;

  /// Last accepted dynamics input.
  VoiceAvatarDynamics get dynamics => _dynamics;

  /// Unwrapped active animation time in seconds (frozen while holding).
  double get elapsedSeconds => _elapsedSeconds;

  /// Current pulse phase in cycles `0..1`.
  double get pulsePhase => _pulsePhase;

  /// Current interpolation pulse scale (1.0 when never engaged).
  double get pulseScale => modulation.pulseScale;

  /// Current 0..1 interruption acknowledgment energy.
  double get interruptEnergy => modulation.interruptEnergy;

  /// Whether an interruption acknowledgment is currently animating.
  bool get isInterruptAcknowledging => _interruptElapsedMs >= 0;

  /// Applies the verified signal + optional dynamics.
  ///
  /// Returns `true` when the visible modulation changed and the widget needs
  /// an immediate repaint. An uncertain signal (`activity` NaN/infinite/
  /// negative or non-finite/negative dynamics) or `active == false` holds and
  /// freezes every value without mutating the visual state.
  bool applySignal({
    required bool active,
    double activity = 0.0,
    VoiceAvatarDynamics dynamics = VoiceAvatarDynamics.idle,
  }) {
    final sanitized = sanitizeVoiceAvatarActivity(activity);
    final certain = !sanitized.isNaN && dynamics.isCertain;
    final wasActive = _active && _certain;
    final wasEngaged = _engaged;
    final previousEffective = _effectiveActivity;
    final previousVoice = _dynamics.safeVoiceLevel;
    final previousThinking = _dynamics.thinkingLevel;

    _active = active;
    _certain = certain;
    if (!certain || !active) {
      // Freeze: never mutate animation phase, pulse scale, overlays or the
      // interruption state while the signal is inactive/uncertain.
      return false;
    }

    _engaged = true;
    _rawActivity = sanitized;
    _effectiveActivity = effectiveVoiceAvatarActivity(
      avatar: avatar,
      activity: sanitized,
      dynamics: dynamics,
    );
    _dynamics = dynamics;

    final pulse = dynamics.safeInterruptPulse;
    var interruptTriggered = false;
    // Rising-edge trigger so a steady/held input acknowledges exactly once;
    // a decaying resolver pulse (1 -> 0) or a fresh edge still triggers.
    if (pulse > 0 &&
        (pulse > _lastInterruptInput + 1e-6 || _lastInterruptInput <= 0)) {
      _interruptElapsedMs = 0.0;
      _interruptStartEnergy = pulse;
      interruptTriggered = true;
    }
    _lastInterruptInput = pulse;

    final nextActive = _active && _certain;
    final valuesChanged =
        !wasEngaged ||
        interruptTriggered ||
        _effectiveActivity != previousEffective ||
        dynamics.safeVoiceLevel != previousVoice ||
        dynamics.thinkingLevel != previousThinking ||
        // The robot switches between its still idle pose and active pose as
        // soon as the verified call becomes active.
        (avatar == VoiceAvatarId.robot && nextActive != wasActive);
    return valuesChanged;
  }

  /// Advances the modulation clock. Call only from the UI ticker while the
  /// avatar is not holding. Returns `true` when the clock moved.
  bool advance(Duration delta) {
    if (delta <= Duration.zero || isHolding) return false;
    final dt = delta.inMicroseconds / 1e6;
    _elapsedSeconds += dt;
    final liveliness = _liveliness;
    _pulsePhase = (_pulsePhase + dt * _pulseHz(liveliness)) % 1.0;
    if (_interruptElapsedMs >= 0) {
      _interruptElapsedMs += dt * 1000.0;
      if (_interruptElapsedMs >= interruptDuration.inMilliseconds) {
        _interruptElapsedMs = -1.0;
        _interruptStartEnergy = 0.0;
      }
    }
    return true;
  }

  double get _liveliness {
    if (!_engaged) return 0.0;
    final thinking = _dynamics.thinkingLevel.intensity;
    final voice = _dynamics.safeVoiceLevel;
    return math
        .max(_effectiveActivity, math.max(voice, thinking * 0.9))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  double _pulseHz(double liveliness) {
    final voice = _dynamics.safeVoiceLevel;
    return switch (avatar) {
      VoiceAvatarId.sun => 0.85 + 1.75 * liveliness + 0.45 * voice,
      VoiceAvatarId.earth => 0.28 + 0.34 * liveliness,
      VoiceAvatarId.lavaLamp => 0.36 + 0.62 * liveliness + 0.20 * voice,
      VoiceAvatarId.kelivo => 0.60 + 1.10 * liveliness + 0.35 * voice,
      VoiceAvatarId.robot => 0.0,
      _ => 0.55 + 0.95 * liveliness + 0.40 * voice,
    };
  }

  double _pulseAmplitude(double liveliness, double voice) {
    return switch (avatar) {
      VoiceAvatarId.sun => 0.020 + 0.032 * liveliness + 0.010 * voice,
      VoiceAvatarId.earth => 0.008 + 0.010 * liveliness + 0.003 * voice,
      VoiceAvatarId.lavaLamp => 0.010 + 0.016 * liveliness + 0.005 * voice,
      VoiceAvatarId.robot => 0.0,
      _ => 0.012 + 0.020 * liveliness + 0.007 * voice,
    };
  }

  double _colorPopFactor(VoiceAvatarId id) => switch (id) {
    VoiceAvatarId.lavenderLotus => 1.0,
    VoiceAvatarId.coralBlossom => 1.0,
    VoiceAvatarId.lavaLamp => 0.75,
    VoiceAvatarId.sun => 0.60,
    VoiceAvatarId.deepseek => 0.55,
    VoiceAvatarId.kelivo => 0.50,
    VoiceAvatarId.plasmaGlobe => 0.50,
    VoiceAvatarId.galaxy => 0.40,
    VoiceAvatarId.earth => 0.25,
    VoiceAvatarId.robot => 0.0,
  };

  /// Builds the immutable modulation snapshot for painting/tests.
  VoiceAvatarModulation get modulation {
    if (!_engaged) return VoiceAvatarModulation.idle;
    final thinking = _dynamics.thinkingLevel;
    final thinkingIntensity = thinking.intensity;
    final voice = _dynamics.safeVoiceLevel;
    final liveliness = _liveliness;
    final amplitude = _pulseAmplitude(liveliness, voice);

    var interruptEnergy = 0.0;
    var interruptProgress = 0.0;
    if (_interruptElapsedMs >= 0) {
      final duration = interruptDuration.inMilliseconds.toDouble();
      final t = (_interruptElapsedMs / duration).clamp(0.0, 1.0).toDouble();
      interruptProgress = t;
      interruptEnergy =
          _interruptStartEnergy * math.pow(1.0 - t, 1.4).toDouble();
    }

    final sine = math.sin(2 * math.pi * _pulsePhase);
    final pulseScale = 1.0 + amplitude * sine + 0.028 * interruptEnergy;

    final sunWorkload = math
        .max(_effectiveActivity, math.max(thinkingIntensity, voice * 0.5))
        .clamp(0.0, 1.0)
        .toDouble();
    final isSun = avatar == VoiceAvatarId.sun;
    final isBlossom =
        avatar == VoiceAvatarId.lavenderLotus ||
        avatar == VoiceAvatarId.coralBlossom;

    final bloom = isBlossom
        ? (0.30 +
                  0.70 *
                      math
                          .max(
                            _effectiveActivity,
                            math.max(voice, thinkingIntensity),
                          )
                          .clamp(0.0, 1.0))
              .toDouble()
        : 0.0;
    final popBase =
        (0.50 * voice + 0.35 * thinkingIntensity + 0.30 * _effectiveActivity)
            .clamp(0.0, 1.0)
            .toDouble();
    final pop = (popBase * _colorPopFactor(avatar)).clamp(0.0, 1.0).toDouble();

    return VoiceAvatarModulation(
      active: _active && _certain,
      engaged: true,
      pulseScale: pulseScale,
      pulseAmplitude: amplitude,
      pulsePhase: _pulsePhase,
      effectiveActivity: _effectiveActivity,
      voiceLevel: voice,
      thinkingLevel: thinking,
      interruptEnergy: interruptEnergy,
      interruptProgress: interruptProgress,
      elapsedSeconds: _elapsedSeconds,
      colorPop: pop,
      glow: (0.25 * liveliness + 0.40 * voice + 0.50 * interruptEnergy)
          .clamp(0.0, 1.0)
          .toDouble(),
      sunFlareCount: isSun ? (2 + (8 * sunWorkload).round()) : 0,
      sunFlareSpeed: isSun ? 0.55 + 2.30 * sunWorkload + 0.35 * voice : 0.0,
      bloom: bloom,
      pollenCount: isBlossom ? (3 + (7 * bloom).round()) : 0,
      starCount: avatar == VoiceAvatarId.galaxy
          ? (1 +
                (7 * (_effectiveActivity + 0.30 * voice).clamp(0.0, 1.0))
                    .round())
          : 0,
      filamentBoost: avatar == VoiceAvatarId.plasmaGlobe
          ? (0.25 + 0.75 * liveliness).clamp(0.0, 1.0).toDouble()
          : 0.0,
      lavaHeat: avatar == VoiceAvatarId.lavaLamp
          ? math.max(_effectiveActivity, voice * 0.8).clamp(0.0, 1.0).toDouble()
          : 0.0,
      orbitBoost: avatar == VoiceAvatarId.kelivo
          ? _effectiveActivity.clamp(0.0, 1.0).toDouble()
          : 0.0,
    );
  }
}
