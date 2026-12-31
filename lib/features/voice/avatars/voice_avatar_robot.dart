import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'voice_avatar_dynamics.dart';

/// Expressive eye modes for the original robot avatar.
enum VoiceAvatarRobotEyeMode { calm, happy, focused, scanning, wide }

/// LED mouth modes for the original robot avatar.
enum VoiceAvatarRobotMouthMode { off, smile, voice, processing, scan }

/// Immutable procedural pose for the original robot avatar.
///
/// Every value is derived deterministically from verified dynamics and the
/// active animation clock; when the avatar is idle or the signal is uncertain
/// the pose is [VoiceAvatarRobotPose.idle] and is completely independent of
/// time (absolutely still, with only a subtle static idle glow).
@immutable
class VoiceAvatarRobotPose {
  const VoiceAvatarRobotPose({
    required this.active,
    required this.thinkingLevel,
    required this.bodyOffsetX,
    required this.bodyOffsetY,
    required this.bodyTilt,
    required this.headTilt,
    required this.armLeftAngle,
    required this.armRightAngle,
    required this.antennaTilt,
    required this.eyeOpenness,
    required this.eyeLook,
    required this.eyeMode,
    required this.mouthMode,
    required this.mouthLevel,
    required this.mouthPhase,
    required this.antennaGlow,
    required this.chestGlow,
    required this.glow,
    required this.orbitAngle,
    required this.orbitCount,
    required this.sparkLevel,
    required this.idleGlow,
    required this.interruptAck,
    required this.danceMove,
    required this.blink,
  });

  /// Completely static idle pose (no time-dependent values at all).
  static const VoiceAvatarRobotPose idle = VoiceAvatarRobotPose(
    active: false,
    thinkingLevel: VoiceAvatarThinkingLevel.none,
    bodyOffsetX: 0.0,
    bodyOffsetY: 0.0,
    bodyTilt: 0.0,
    headTilt: 0.0,
    armLeftAngle: 0.30,
    armRightAngle: 0.30,
    antennaTilt: 0.0,
    eyeOpenness: 0.92,
    eyeLook: 0.0,
    eyeMode: VoiceAvatarRobotEyeMode.calm,
    mouthMode: VoiceAvatarRobotMouthMode.off,
    mouthLevel: 0.0,
    mouthPhase: 0.0,
    antennaGlow: 0.16,
    chestGlow: 0.14,
    glow: 0.10,
    orbitAngle: 0.0,
    orbitCount: 0,
    sparkLevel: 0.0,
    idleGlow: 0.80,
    interruptAck: 0.0,
    danceMove: -1,
    blink: 0.0,
  );

  final bool active;
  final VoiceAvatarThinkingLevel thinkingLevel;

  /// Body offsets in normalised tile units (`1.0 == full tile`).
  final double bodyOffsetX;
  final double bodyOffsetY;

  /// Tilt angles in radians.
  final double bodyTilt;
  final double headTilt;
  final double armLeftAngle;
  final double armRightAngle;
  final double antennaTilt;

  /// Eye/mouth expression state.
  final double eyeOpenness;
  final double eyeLook;
  final VoiceAvatarRobotEyeMode eyeMode;
  final VoiceAvatarRobotMouthMode mouthMode;
  final double mouthLevel;
  final double mouthPhase;

  /// Emissive strengths `0..1`.
  final double antennaGlow;
  final double chestGlow;
  final double glow;

  /// Thinking orbit ring state.
  final double orbitAngle;
  final int orbitCount;
  final double sparkLevel;

  /// Static idle indication `0..1`.
  final double idleGlow;
  final double interruptAck;
  final int danceMove;
  final double blink;

  bool get isIdle => !active;
  bool get isDancing =>
      active && thinkingLevel == VoiceAvatarThinkingLevel.none;
}

class _DanceSample {
  const _DanceSample({
    required this.bodyX,
    required this.bodyY,
    required this.tilt,
    required this.head,
    required this.armLeft,
    required this.armRight,
    required this.antenna,
  });

  final double bodyX;
  final double bodyY;
  final double tilt;
  final double head;
  final double armLeft;
  final double armRight;
  final double antenna;
}

int _hashInt(int value) {
  var x = (value * 0x45d9f3b) & 0x7fffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0x7fffffff;
  x = (x ^ (x >> 16)) & 0x7fffffff;
  return x;
}

_DanceSample _danceSample(int move, double frac, double energy) {
  final p = 2 * math.pi * frac;
  final q = 4 * math.pi * frac;
  switch (move % 8) {
    case 0: // bounce
      return _DanceSample(
        bodyX: 0,
        bodyY: -0.055 * math.sin(math.pi * frac) * energy,
        tilt: 0.02 * math.sin(p) * energy,
        head: 0.07 * math.sin(p) * energy,
        armLeft: 0.45 + 0.65 * math.sin(p) * energy,
        armRight: 0.45 + 0.65 * math.sin(p + math.pi) * energy,
        antenna: 0.18 * math.sin(p) * energy,
      );
    case 1: // side sway
      return _DanceSample(
        bodyX: 0.045 * math.sin(p) * energy,
        bodyY: 0,
        tilt: 0.11 * math.sin(p) * energy,
        head: -0.08 * math.sin(p) * energy,
        armLeft: 0.55 + 0.35 * math.sin(p) * energy,
        armRight: 0.95 - 0.35 * math.sin(p) * energy,
        antenna: 0.25 * math.sin(p + 0.5) * energy,
      );
    case 2: // arm wave
      return _DanceSample(
        bodyX: 0,
        bodyY: -0.02 * math.sin(p) * energy,
        tilt: 0.04 * math.sin(p) * energy,
        head: 0.05 * math.sin(p) * energy,
        armLeft: 1.45 + 0.55 * math.sin(p) * energy,
        armRight: 1.45 + 0.55 * math.sin(p + math.pi) * energy,
        antenna: 0.20 * math.sin(p) * energy,
      );
    case 3: // head bob
      return _DanceSample(
        bodyX: 0,
        bodyY: -0.04 * math.sin(q) * energy,
        tilt: 0,
        head: 0.16 * math.sin(q) * energy,
        armLeft: 0.35 + 0.30 * math.sin(q) * energy,
        armRight: 0.35 + 0.30 * math.sin(q + math.pi) * energy,
        antenna: 0.30 * math.sin(q) * energy,
      );
    case 4: // two-step
      return _DanceSample(
        bodyX: 0.055 * math.sin(q) * energy,
        bodyY: -0.02 * math.sin(q).abs() * energy,
        tilt: 0.09 * math.sin(q) * energy,
        head: 0.05 * math.sin(q) * energy,
        armLeft: 0.75 + 0.40 * math.sin(q) * energy,
        armRight: 0.75 - 0.40 * math.sin(q) * energy,
        antenna: 0.22 * math.sin(q + 1) * energy,
      );
    case 5: // antenna groove
      return _DanceSample(
        bodyX: 0,
        bodyY: 0.015 * math.sin(q) * energy,
        tilt: 0.06 * math.sin(p) * energy,
        head: 0.06 * math.sin(p) * energy,
        armLeft: 0.65 + 0.20 * math.sin(p) * energy,
        armRight: 0.65 - 0.20 * math.sin(p) * energy,
        antenna: 0.55 * math.sin(q) * energy,
      );
    case 6: // shrug groove
      return _DanceSample(
        bodyX: 0,
        bodyY: 0.02 * math.sin(p) * energy,
        tilt: 0.03 * math.sin(p) * energy,
        head: 0.09 * math.sin(p + 0.4) * energy,
        armLeft: 0.85 + 0.45 * math.sin(p) * energy,
        armRight: 0.85 + 0.45 * math.sin(p) * energy,
        antenna: 0.20 * math.sin(p) * energy,
      );
    default: // twist
      return _DanceSample(
        bodyX: 0,
        bodyY: -0.03 * math.sin(q).abs() * energy,
        tilt: 0.13 * math.sin(q) * energy,
        head: -0.09 * math.sin(q) * energy,
        armLeft: 0.75 + 0.45 * math.sin(q) * energy,
        armRight: 0.45 - 0.45 * math.sin(q) * energy,
        antenna: 0.30 * math.sin(q) * energy,
      );
  }
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

double _smoothstep(double t) {
  final c = t.clamp(0.0, 1.0).toDouble();
  return c * c * (3 - 2 * c);
}

VoiceAvatarRobotPose _applyInterruptAck(VoiceAvatarRobotPose base, double ack) {
  if (ack <= 0.001) return base;
  final wide = ack.clamp(0.0, 1.0).toDouble();
  return VoiceAvatarRobotPose(
    active: base.active,
    thinkingLevel: base.thinkingLevel,
    bodyOffsetX: base.bodyOffsetX,
    // Friendly little hop, never angry.
    bodyOffsetY: base.bodyOffsetY - 0.045 * wide,
    bodyTilt: base.bodyTilt,
    headTilt: base.headTilt - 0.06 * wide,
    armLeftAngle: base.armLeftAngle + 0.35 * wide,
    armRightAngle: base.armRightAngle + 0.35 * wide,
    // Perked antenna.
    antennaTilt: base.antennaTilt - 0.22 * wide,
    eyeOpenness: 1.0,
    eyeLook: 0.0,
    eyeMode: VoiceAvatarRobotEyeMode.wide,
    mouthMode: base.thinkingLevel == VoiceAvatarThinkingLevel.none
        ? VoiceAvatarRobotMouthMode.smile
        : base.mouthMode,
    mouthLevel: math.max(base.mouthLevel, 0.25 * wide),
    mouthPhase: base.mouthPhase,
    antennaGlow: math.max(base.antennaGlow, 0.55 + 0.45 * wide),
    chestGlow: math.max(base.chestGlow, 0.55 + 0.45 * wide),
    glow: math.max(base.glow, 0.65 + 0.35 * wide),
    orbitAngle: base.orbitAngle,
    orbitCount: base.orbitCount,
    sparkLevel: base.sparkLevel,
    idleGlow: base.idleGlow,
    interruptAck: wide,
    danceMove: base.danceMove,
    blink: 0.0,
  );
}

/// Resolves the original robot's pose from verified dynamics.
///
/// - `active == false` (idle/inactive or uncertain signal): returns the
///   static [VoiceAvatarRobotPose.idle] pose with a subtle idle glow; nothing
///   depends on [timeSeconds], so the robot is absolutely still.
/// - `active == true` with [VoiceAvatarThinkingLevel.none]: varied talking /
///   dancing choreography selected per beat from eight hand-authored moves
///   with smooth transitions and incommensurate micro-sway, so the motion does
///   not visibly repeat the same loop. LED mouth level follows [voiceLevel].
/// - `active == true` with quick/deep/extreme thinking: three progressively
///   more intense/complex procedural thinking animations (orbit rings,
///   scanning eyes, processing/scanning mouth, arm activity, sparks).
/// - [interruptEnergy] > 0 layers a brief, non-angry acknowledgment (wide
///   friendly eyes, perked antenna, small hop, open arms) on any active pose.
VoiceAvatarRobotPose resolveVoiceAvatarRobotPose({
  required bool active,
  required double timeSeconds,
  required double voiceLevel,
  required VoiceAvatarThinkingLevel thinkingLevel,
  required double interruptEnergy,
}) {
  if (!active || !timeSeconds.isFinite) {
    return VoiceAvatarRobotPose.idle;
  }
  final t = timeSeconds < 0 ? 0.0 : timeSeconds;
  final voice = voiceLevel.isFinite
      ? voiceLevel.clamp(0.0, 1.0).toDouble()
      : 0.0;
  final ack = interruptEnergy.isFinite
      ? interruptEnergy.clamp(0.0, 1.0).toDouble()
      : 0.0;

  VoiceAvatarRobotPose pose = switch (thinkingLevel) {
    VoiceAvatarThinkingLevel.quick => _quickThinkingPose(t),
    VoiceAvatarThinkingLevel.deep => _deepThinkingPose(t),
    VoiceAvatarThinkingLevel.extreme => _extremeThinkingPose(t),
    VoiceAvatarThinkingLevel.none => _talkingPose(t, voice),
  };
  pose = _applyInterruptAck(pose, ack);
  return pose;
}

VoiceAvatarRobotPose _quickThinkingPose(double t) {
  return VoiceAvatarRobotPose(
    active: true,
    thinkingLevel: VoiceAvatarThinkingLevel.quick,
    bodyOffsetX: 0,
    bodyOffsetY: 0.004 * math.sin(t * 1.4),
    bodyTilt: 0.015 * math.sin(t * 1.0),
    headTilt: 0.10 + 0.07 * math.sin(t * 1.6),
    armLeftAngle: 0.45 + 0.06 * math.sin(t * 1.3),
    armRightAngle: 2.05 + 0.10 * math.sin(t * 1.9),
    antennaTilt: 0.12 * math.sin(t * 1.1),
    eyeOpenness: 0.74,
    eyeLook: 0.35,
    eyeMode: VoiceAvatarRobotEyeMode.focused,
    mouthMode: VoiceAvatarRobotMouthMode.processing,
    mouthLevel: 0.35 + 0.10 * math.sin(t * 2.6),
    mouthPhase: (t * 0.55) % 1.0,
    antennaGlow: 0.50,
    chestGlow: 0.45,
    glow: 0.45,
    orbitAngle: t * 1.6,
    orbitCount: 1,
    sparkLevel: 0.0,
    idleGlow: 0.0,
    interruptAck: 0.0,
    danceMove: -1,
    blink: 0.0,
  );
}

VoiceAvatarRobotPose _deepThinkingPose(double t) {
  final scan = math.sin(t * 1.5);
  return VoiceAvatarRobotPose(
    active: true,
    thinkingLevel: VoiceAvatarThinkingLevel.deep,
    bodyOffsetX: 0.006 * math.sin(t * 0.8),
    bodyOffsetY: -0.012 + 0.010 * math.sin(t * 1.7),
    bodyTilt: 0.045 * math.sin(t * 0.9),
    headTilt: 0.03 + 0.16 * scan,
    armLeftAngle: 0.58 + 0.12 * math.sin(t * 1.3),
    armRightAngle: 2.25 + 0.18 * math.sin(t * 2.2),
    antennaTilt: 0.32 * math.sin(t * 1.9),
    eyeOpenness: 0.68,
    eyeLook: 0.85 * scan,
    eyeMode: VoiceAvatarRobotEyeMode.scanning,
    mouthMode: VoiceAvatarRobotMouthMode.processing,
    mouthLevel: 0.55 + 0.18 * math.sin(t * 3.7),
    mouthPhase: (t * 0.9) % 1.0,
    antennaGlow: 0.75,
    chestGlow: 0.70,
    glow: 0.70,
    orbitAngle: t * 2.6,
    orbitCount: 2,
    sparkLevel: 0.15,
    idleGlow: 0.0,
    interruptAck: 0.0,
    danceMove: -1,
    blink: 0.0,
  );
}

VoiceAvatarRobotPose _extremeThinkingPose(double t) {
  final scan = math.sin(t * 4.4) + 0.35 * math.sin(t * 7.9);
  return VoiceAvatarRobotPose(
    active: true,
    thinkingLevel: VoiceAvatarThinkingLevel.extreme,
    bodyOffsetX: 0.010 * math.sin(t * 6.2),
    bodyOffsetY: -0.022 + 0.016 * math.sin(t * 5.3) + 0.006 * math.sin(t * 8.1),
    bodyTilt: 0.06 * math.sin(t * 3.1),
    headTilt: 0.20 * math.sin(t * 4.2) + 0.07 * math.sin(t * 7.4),
    armLeftAngle: 0.85 + 0.45 * math.sin(t * 7.8),
    armRightAngle: 1.95 + 0.45 * math.sin(t * 8.6 + 0.7),
    antennaTilt: 0.45 * math.sin(t * 5.0),
    eyeOpenness: 0.94,
    eyeLook: scan.clamp(-1.0, 1.0),
    eyeMode: VoiceAvatarRobotEyeMode.scanning,
    mouthMode: VoiceAvatarRobotMouthMode.scan,
    mouthLevel: 0.85 + 0.15 * math.sin(t * 10.0),
    mouthPhase: (t * 2.4) % 1.0,
    antennaGlow: 1.0,
    chestGlow: 1.0,
    glow: 1.0,
    orbitAngle: t * 4.8,
    orbitCount: 3,
    sparkLevel: 0.90,
    idleGlow: 0.0,
    interruptAck: 0.0,
    danceMove: -1,
    blink: 0.0,
  );
}

VoiceAvatarRobotPose _talkingPose(double t, double voice) {
  final beatHz = 1.65 + 1.15 * voice;
  final beat = t * beatHz;
  final beatIndex = beat.floor();
  final frac = beat - beatIndex;
  final moveA = _hashInt(beatIndex) % 8;
  final moveB = _hashInt(beatIndex + 1) % 8;
  final energy = 0.55 + 0.45 * voice;
  final blend = _smoothstep((frac - 0.78) / 0.22);
  final a = _danceSample(moveA, frac, energy);
  final b = _danceSample(moveB, frac, energy);

  final blinkPhase = t % 3.4;
  var blink = 0.0;
  if (blinkPhase >= 3.22 && blinkPhase < 3.4) {
    blink = math.sin(math.pi * (blinkPhase - 3.22) / 0.18).clamp(0.0, 1.0);
  }
  final eyeOpen = (1.0 - 0.92 * blink).clamp(0.0, 1.0).toDouble();
  final antennaGlow = (0.35 + 0.65 * voice + 0.08 * math.sin(t * 5.2)).clamp(
    0.0,
    1.0,
  );

  return VoiceAvatarRobotPose(
    active: true,
    thinkingLevel: VoiceAvatarThinkingLevel.none,
    bodyOffsetX: _lerp(a.bodyX, b.bodyX, blend),
    bodyOffsetY:
        _lerp(a.bodyY, b.bodyY, blend) + 0.006 * math.sin(t * 2.3 + 0.6),
    bodyTilt: _lerp(a.tilt, b.tilt, blend),
    headTilt: _lerp(a.head, b.head, blend) + 0.012 * math.sin(t * 1.7),
    armLeftAngle: _lerp(a.armLeft, b.armLeft, blend),
    armRightAngle: _lerp(a.armRight, b.armRight, blend),
    antennaTilt: _lerp(a.antenna, b.antenna, blend) + 0.05 * math.sin(t * 1.3),
    eyeOpenness: eyeOpen,
    eyeLook: 0.35 * math.sin(t * 0.9),
    eyeMode: VoiceAvatarRobotEyeMode.happy,
    mouthMode: VoiceAvatarRobotMouthMode.voice,
    mouthLevel: voice,
    mouthPhase: (t * (1.4 + 1.6 * voice)) % 1.0,
    antennaGlow: antennaGlow,
    chestGlow: (0.35 + 0.65 * voice).clamp(0.0, 1.0).toDouble(),
    glow: (0.35 + 0.50 * voice).clamp(0.0, 1.0).toDouble(),
    orbitAngle: 0,
    orbitCount: 0,
    sparkLevel: 0.0,
    idleGlow: 0.0,
    interruptAck: 0.0,
    danceMove: moveA,
    blink: blink,
  );
}
