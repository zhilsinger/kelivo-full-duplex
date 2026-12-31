import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'voice_avatar_modulation.dart';
import 'voice_avatar_robot.dart';

// Robot palette (original artwork; no third-party character).
const Color _bgTop = Color(0xFFFAFCFF);
const Color _bgBottom = Color(0xFFE3EDFF);
const Color _outline = Color(0xFF1B2B4F);
const Color _bodyLight = Color(0xFFEAF2FF);
const Color _bodyMid = Color(0xFFB7CDFF);
const Color _bodyDeep = Color(0xFF8FB0F5);
const Color _visor = Color(0xFF0B1830);
const Color _cyan = Color(0xFF3DE3FF);
const Color _blue = Color(0xFF2E69F5);
const Color _pink = Color(0xFFFF8BCB);
const Color _yellow = Color(0xFFFFD166);
const Color _green = Color(0xFF7CF2B0);
const Color _idleDim = Color(0xFF8C9AB5);

Color _a(Color color, double alpha) =>
    color.withValues(alpha: alpha.clamp(0.0, 1.0).toDouble());

void _glowCircle(
  Canvas canvas,
  Offset center,
  double radius,
  Color color,
  double alpha,
) {
  if (alpha <= 0.001 || radius <= 0) return;
  final paint = Paint()
    ..shader = RadialGradient(
      colors: <Color>[_a(color, alpha), _a(color, alpha * 0.4), _a(color, 0.0)],
      stops: const <double>[0.0, 0.55, 1.0],
    ).createShader(Rect.fromCircle(center: center, radius: radius));
  canvas.drawCircle(center, radius, paint);
}

/// Paints the original compact friendly robot avatar procedurally.
///
/// - Idle / uncertain: static pose with a subtle static chest/antenna glow
///   indicator; no time-dependent drawing at all.
/// - Talking: varied beat-selected dance, LED equalizer mouth driven by the
///   verified voice level, expressive eyes/antenna/arms.
/// - Thinking: distinct quick/deep/extreme animations (orbit rings, scanning
///   eyes, processing/scanning mouth, sparks) from [VoiceAvatarRobotPose].
void paintVoiceAvatarRobot(
  Canvas canvas,
  Size size,
  VoiceAvatarModulation mod,
) {
  if (size.isEmpty) return;
  final pose = resolveVoiceAvatarRobotPose(
    active: mod.active,
    timeSeconds: mod.elapsedSeconds,
    voiceLevel: mod.voiceLevel,
    thinkingLevel: mod.thinkingLevel,
    interruptEnergy: mod.interruptEnergy,
  );
  final time = mod.elapsedSeconds;

  final shortest = size.shortestSide;
  final scale = shortest / 100.0;
  canvas.save();
  canvas.translate(
    (size.width - 100 * scale) / 2,
    (size.height - 100 * scale) / 2,
  );
  canvas.scale(scale);
  final tile = RRect.fromRectAndRadius(
    const Rect.fromLTWH(0, 0, 100, 100),
    const Radius.circular(22),
  );
  canvas.clipRRect(tile);

  // Backdrop.
  final bgPaint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[_bgTop, _bgBottom],
    ).createShader(const Rect.fromLTWH(0, 0, 100, 100));
  canvas.drawRRect(tile, bgPaint);

  // Subtle static decorative dots.
  for (final dot in const <Offset>[
    Offset(11, 12),
    Offset(89, 12),
    Offset(10, 88),
    Offset(90, 88),
  ]) {
    canvas.drawCircle(dot, 1.4, Paint()..color = _a(_blue, 0.10));
  }

  final bodyDx = pose.bodyOffsetX * 100;
  final bodyDy = pose.bodyOffsetY * 100;
  final idle = pose.isIdle;

  // Soft backdrop glow behind the robot (static when idle).
  _glowCircle(
    canvas,
    Offset(50 + bodyDx, 50 + bodyDy),
    42,
    idle ? _idleDim : _cyan,
    idle ? 0.16 * pose.idleGlow : 0.10 + 0.22 * pose.glow,
  );

  // Ground shadow.
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(50 + bodyDx, 86 + bodyDy * 0.3),
      width: 34,
      height: 6,
    ),
    Paint()..color = _a(_outline, 0.10),
  );

  // Thinking orbit rings (behind the robot).
  final headCenter = Offset(50 + bodyDx, 31 + bodyDy);
  if (pose.orbitCount > 0) {
    canvas.save();
    canvas.translate(headCenter.dx, headCenter.dy);
    canvas.rotate(-0.35);
    for (var i = 0; i < pose.orbitCount; i++) {
      final rx = 30.0 + i * 4.5;
      final ry = 12.0 + i * 3.2;
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..color = _a(i.isEven ? _cyan : _blue, 0.20 + 0.10 * pose.orbitCount),
      );
    }
    canvas.restore();
  }

  // Everything that rides with the body (bounce/tilt).
  canvas.save();
  canvas.translate(bodyDx, bodyDy);
  canvas.translate(50, 68);
  canvas.rotate(pose.bodyTilt);
  canvas.translate(-50, -68);

  // Legs + feet.
  for (final side in const <double>[-1, 1]) {
    final x = 50 + side * 7.5;
    canvas.drawLine(
      Offset(x, 73),
      Offset(x, 80),
      Paint()
        ..color = _outline
        ..strokeWidth = 5.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(x, 73),
      Offset(x, 80),
      Paint()
        ..color = _bodyMid
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    final foot = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(x, 83), width: 10, height: 5.5),
      const Radius.circular(2.8),
    );
    canvas.drawRRect(foot, Paint()..color = _bodyLight);
    canvas.drawRRect(
      foot,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = _outline,
    );
  }

  // Torso.
  final torso = RRect.fromRectAndRadius(
    const Rect.fromLTWH(35, 49, 30, 26),
    const Radius.circular(9),
  );
  canvas.drawRRect(
    torso,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[_bodyLight, _bodyMid],
      ).createShader(const Rect.fromLTWH(35, 49, 30, 26)),
  );
  canvas.drawRRect(
    torso,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = _outline,
  );
  // Shoulder joints.
  for (final side in const <double>[-1, 1]) {
    canvas.drawCircle(
      Offset(50 + side * 14.5, 54),
      2.6,
      Paint()..color = _bodyDeep,
    );
    canvas.drawCircle(
      Offset(50 + side * 14.5, 54),
      2.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = _outline,
    );
  }

  // Chest panel + LEDs + core.
  final chest = RRect.fromRectAndRadius(
    const Rect.fromLTWH(43.5, 54, 13, 13.5),
    const Radius.circular(4),
  );
  canvas.drawRRect(chest, Paint()..color = _visor);
  canvas.drawRRect(
    chest,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = _a(_blue, 0.65),
  );
  final coreColor = idle ? _idleDim : _cyan;
  final coreGlow = idle ? 0.30 * pose.idleGlow : 0.35 + 0.55 * pose.chestGlow;
  _glowCircle(
    canvas,
    const Offset(50, 58.4),
    8.5,
    coreColor,
    idle ? 0.20 * pose.idleGlow : 0.25 + 0.40 * pose.chestGlow,
  );
  canvas.drawCircle(
    const Offset(50, 58.4),
    3.0,
    Paint()..color = _a(coreColor, 0.45 + 0.55 * coreGlow),
  );
  canvas.drawCircle(
    const Offset(50, 58.4),
    1.3,
    Paint()..color = _a(const Color(0xFFFFFFFF), idle ? 0.45 : 0.95),
  );
  final ledPulse = 0.65 + 0.35 * math.sin(time * 3.0);
  final ledAlpha = idle
      ? 0.30 * pose.idleGlow
      : 0.45 + 0.55 * pose.chestGlow * ledPulse;
  canvas.drawCircle(
    const Offset(46.6, 63.4),
    1.35,
    Paint()..color = _a(idle ? _idleDim : _pink, ledAlpha),
  );
  canvas.drawCircle(
    const Offset(53.4, 63.4),
    1.35,
    Paint()..color = _a(idle ? _idleDim : _yellow, ledAlpha),
  );
  canvas.drawCircle(
    const Offset(50, 63.4),
    1.15,
    Paint()..color = _a(idle ? _idleDim : _green, ledAlpha * 0.95),
  );

  // Neck.
  final neck = RRect.fromRectAndRadius(
    const Rect.fromLTWH(46.5, 44, 7, 6),
    const Radius.circular(2.2),
  );
  canvas.drawRRect(neck, Paint()..color = _bodyDeep);
  canvas.drawRRect(
    neck,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _outline,
  );

  // Head group (tilt around the neck).
  canvas.save();
  canvas.translate(50, 46);
  canvas.rotate(pose.headTilt);
  canvas.translate(-50, -46);

  // Antenna.
  final tip = Offset(
    50 + 15.0 * math.sin(pose.antennaTilt),
    18 - 11.5 * math.cos(pose.antennaTilt * 0.8),
  );
  final antennaColor = idle ? _idleDim : _cyan;
  _glowCircle(
    canvas,
    tip,
    9.0,
    idle ? _idleDim : (pose.sparkLevel > 0.5 ? _yellow : _cyan),
    idle ? 0.22 * pose.idleGlow : 0.25 + 0.55 * pose.antennaGlow,
  );
  canvas.drawLine(
    const Offset(50, 18),
    tip,
    Paint()
      ..color = _outline
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawLine(
    const Offset(50, 18),
    tip,
    Paint()
      ..color = _bodyMid
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round,
  );
  canvas.drawCircle(tip, 3.1, Paint()..color = antennaColor);
  canvas.drawCircle(
    tip,
    3.1,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _outline,
  );
  canvas.drawCircle(
    tip,
    1.2,
    Paint()..color = _a(const Color(0xFFFFFFFF), idle ? 0.35 : 0.9),
  );

  // Ear pods.
  for (final side in const <double>[-1, 1]) {
    final ear = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(50 + side * 21.5, 32),
        width: 5.5,
        height: 10.5,
      ),
      const Radius.circular(2.8),
    );
    canvas.drawRRect(ear, Paint()..color = _bodyDeep);
    canvas.drawRRect(
      ear,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = _outline,
    );
    canvas.drawCircle(
      Offset(50 + side * 21.5, 32),
      1.5,
      Paint()
        ..color = _a(
          idle ? _idleDim : (side < 0 ? _pink : _yellow),
          idle ? 0.35 * pose.idleGlow : 0.55 + 0.45 * pose.glow,
        ),
    );
  }

  // Head.
  final head = RRect.fromRectAndRadius(
    const Rect.fromLTWH(31, 17, 38, 30),
    const Radius.circular(11),
  );
  canvas.drawRRect(
    head,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[_bodyLight, _bodyMid],
      ).createShader(const Rect.fromLTWH(31, 17, 38, 30)),
  );
  canvas.drawRRect(
    head,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = _outline,
  );
  // Head highlight.
  canvas.drawLine(
    const Offset(38, 20.5),
    const Offset(52, 20.5),
    Paint()
      ..color = _a(const Color(0xFFFFFFFF), 0.65)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round,
  );

  // Visor.
  final visorRect = RRect.fromRectAndRadius(
    const Rect.fromLTWH(34.5, 22, 31, 19),
    const Radius.circular(7.5),
  );
  canvas.drawRRect(visorRect, Paint()..color = _visor);
  canvas.drawRRect(
    visorRect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = _a(_blue, 0.55),
  );

  _paintEyes(canvas, pose, idle);
  _paintMouth(canvas, pose, idle);

  // Cheek LEDs.
  canvas.drawCircle(
    const Offset(37.5, 38.5),
    1.0,
    Paint()
      ..color = _a(idle ? _idleDim : _pink, idle ? 0.3 : 0.6 + 0.4 * pose.glow),
  );
  canvas.drawCircle(
    const Offset(62.5, 38.5),
    1.0,
    Paint()
      ..color = _a(
        idle ? _idleDim : _yellow,
        idle ? 0.3 : 0.6 + 0.4 * pose.glow,
      ),
  );

  canvas.restore(); // head group

  // Arms (drawn after the head so raised hands stay visible near the chin).
  for (final side in const <double>[-1, 1]) {
    final angle = side < 0 ? pose.armLeftAngle : pose.armRightAngle;
    final shoulder = Offset(50 + side * 14.5, 54);
    final dir = Offset(-side * math.sin(angle), math.cos(angle));
    final hand = shoulder + dir * 14.5;
    final armColor = side < 0 ? _cyan : _blue;
    canvas.drawLine(
      shoulder,
      hand,
      Paint()
        ..color = _outline
        ..strokeWidth = 6.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      shoulder,
      hand,
      Paint()
        ..color = _bodyMid
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round,
    );
    // Wrist LED band.
    final wrist = shoulder + dir * 10.5;
    canvas.drawCircle(
      wrist,
      1.9,
      Paint()
        ..color = _a(
          idle ? _idleDim : armColor,
          idle ? 0.35 : 0.55 + 0.45 * pose.glow,
        ),
    );
    canvas.drawCircle(hand, 3.9, Paint()..color = _bodyLight);
    canvas.drawCircle(
      hand,
      3.9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = _outline,
    );
  }

  canvas.restore(); // body transform

  // Thinking orbit nodes (in front so they stay visible around the head).
  if (pose.orbitCount > 0) {
    canvas.save();
    canvas.translate(headCenter.dx, headCenter.dy);
    canvas.rotate(-0.35);
    for (var i = 0; i < pose.orbitCount; i++) {
      final rx = 30.0 + i * 4.5;
      final ry = 12.0 + i * 3.2;
      final angle = pose.orbitAngle + i * (2 * math.pi / pose.orbitCount);
      final node = Offset(math.cos(angle) * rx, math.sin(angle) * ry);
      final color = switch (i % 3) {
        0 => _cyan,
        1 => _blue,
        _ => _pink,
      };
      _glowCircle(canvas, node, 5.5, color, 0.45 + 0.25 * pose.glow);
      canvas.drawCircle(node, 1.8, Paint()..color = color);
      canvas.drawCircle(
        node,
        0.8,
        Paint()..color = _a(const Color(0xFFFFFFFF), 0.9),
      );
    }
    canvas.restore();
  }

  // Extreme-thinking sparks around the antenna/head.
  if (pose.sparkLevel > 0.01) {
    final sparkCount = 3 + (3 * pose.sparkLevel).round();
    for (var i = 0; i < sparkCount; i++) {
      final flicker = (0.5 + 0.5 * math.sin(time * (9 + i * 2.1) + i * 1.7))
          .clamp(0.0, 1.0);
      final angle = time * (2.2 + i * 0.7) + i * 2.1;
      final radius = 15.0 + 8.0 * (i % 3);
      final p = Offset(
        headCenter.dx + math.cos(angle) * radius,
        headCenter.dy - 12 + math.sin(angle) * radius * 0.75,
      );
      final alpha = pose.sparkLevel * flicker;
      _glowCircle(canvas, p, 4.5, _yellow, 0.55 * alpha);
      final r = 0.9 + 0.7 * flicker;
      canvas.drawLine(
        p.translate(-r, 0),
        p.translate(r, 0),
        Paint()
          ..color = _a(const Color(0xFFFFF3C4), alpha)
          ..strokeWidth = 0.8
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        p.translate(0, -r),
        p.translate(0, r),
        Paint()
          ..color = _a(const Color(0xFFFFF3C4), alpha)
          ..strokeWidth = 0.8
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  // Static idle indicator: a subtle dim ring/glow so inactive state is
  // readable without any motion.
  if (idle) {
    _glowCircle(
      canvas,
      const Offset(50, 61),
      20.0,
      _idleDim,
      0.10 * pose.idleGlow,
    );
    canvas.drawCircle(
      const Offset(50, 61),
      14.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = _a(_idleDim, 0.35 * pose.idleGlow),
    );
    canvas.drawCircle(
      const Offset(50, 61),
      1.2,
      Paint()..color = _a(_idleDim, 0.75 * pose.idleGlow),
    );
  }

  canvas.restore(); // scale/translate
}

void _paintEyes(Canvas canvas, VoiceAvatarRobotPose pose, bool idle) {
  final lookX = pose.eyeLook * 2.2;
  const left = Offset(43.5, 29.5);
  const right = Offset(56.5, 29.5);
  final openness = pose.eyeOpenness.clamp(0.0, 1.0).toDouble();
  final brightness = idle ? 0.55 : 0.75 + 0.25 * pose.glow;

  for (final base in const <Offset>[left, right]) {
    final center = base.translate(lookX, 0);
    final glowColor = idle ? _idleDim : _cyan;
    _glowCircle(
      canvas,
      center,
      6.0,
      glowColor,
      (idle ? 0.18 : 0.28) * brightness,
    );

    switch (pose.eyeMode) {
      case VoiceAvatarRobotEyeMode.happy:
        if (pose.blink > 0.55 || openness < 0.35) {
          canvas.drawLine(
            center.translate(-2.6, 0),
            center.translate(2.6, 0),
            Paint()
              ..color = _a(glowColor, brightness)
              ..strokeWidth = 1.5
              ..strokeCap = StrokeCap.round,
          );
        } else {
          final path = Path()
            ..moveTo(center.dx - 2.6, center.dy + 0.9)
            ..quadraticBezierTo(
              center.dx,
              center.dy - 2.5,
              center.dx + 2.6,
              center.dy + 0.9,
            );
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.7
              ..strokeCap = StrokeCap.round
              ..color = _a(glowColor, brightness),
          );
        }
      case VoiceAvatarRobotEyeMode.wide:
        canvas.drawCircle(
          center,
          3.2,
          Paint()..color = _a(glowColor, brightness),
        );
        canvas.drawCircle(
          center.translate(0.9, -1.0),
          1.15,
          Paint()..color = _a(const Color(0xFFFFFFFF), 0.95),
        );
        canvas.drawCircle(
          center.translate(-0.8, 1.1),
          0.65,
          Paint()..color = _a(_blue, 0.7),
        );
      case VoiceAvatarRobotEyeMode.focused:
        final h = (5.4 * (0.25 + 0.75 * openness)).clamp(1.2, 5.8);
        final eye = RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: 3.2, height: h),
          const Radius.circular(1.6),
        );
        canvas.drawRRect(eye, Paint()..color = _a(glowColor, brightness));
        canvas.drawCircle(
          center.translate(0, -h * 0.2),
          0.9,
          Paint()..color = _a(const Color(0xFFFFFFFF), 0.75),
        );
      case VoiceAvatarRobotEyeMode.scanning:
      case VoiceAvatarRobotEyeMode.calm:
        if (pose.blink > 0.55 || openness < 0.3) {
          canvas.drawLine(
            center.translate(-2.4, 0),
            center.translate(2.4, 0),
            Paint()
              ..color = _a(glowColor, brightness)
              ..strokeWidth = 1.5
              ..strokeCap = StrokeCap.round,
          );
        } else {
          final w = pose.eyeMode == VoiceAvatarRobotEyeMode.scanning
              ? 3.6
              : 4.0;
          final h = (5.4 * (0.2 + 0.8 * openness)).clamp(1.2, 5.6);
          final eye = RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: w, height: h),
            Radius.circular(w / 2),
          );
          canvas.drawRRect(eye, Paint()..color = _a(glowColor, brightness));
          canvas.drawCircle(
            center.translate(-0.6, -h * 0.18),
            0.85,
            Paint()..color = _a(const Color(0xFFFFFFFF), 0.8),
          );
        }
    }
  }
}

void _paintMouth(Canvas canvas, VoiceAvatarRobotPose pose, bool idle) {
  const centerX = 50.0;
  const mouthY = 35.8;

  switch (pose.mouthMode) {
    case VoiceAvatarRobotMouthMode.off:
      // Subtle idle dots (static).
      for (var i = 0; i < 5; i++) {
        canvas.drawCircle(
          Offset(44.5 + i * 2.75, mouthY),
          0.62,
          Paint()..color = _a(_idleDim, 0.40 * pose.idleGlow.clamp(0.6, 1.0)),
        );
      }
    case VoiceAvatarRobotMouthMode.smile:
      final path = Path()
        ..moveTo(45.5, mouthY - 0.8)
        ..quadraticBezierTo(50, mouthY + 2.4, 54.5, mouthY - 0.8);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..color = _a(_cyan, 0.85),
      );
    case VoiceAvatarRobotMouthMode.voice:
      final level = pose.mouthLevel.clamp(0.0, 1.0).toDouble();
      const pattern = <double>[0.45, 0.80, 1.00, 0.80, 0.45];
      for (var i = 0; i < 5; i++) {
        final barHeight = 0.7 + pattern[i] * level * 4.0;
        final bar = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(44.1 + i * 2.95, mouthY),
            width: 1.55,
            height: barHeight,
          ),
          const Radius.circular(0.8),
        );
        final alpha = 0.22 + 0.78 * (level <= 0.02 ? 0.0 : pattern[i]);
        canvas.drawRRect(
          bar,
          Paint()..color = _a(i.isEven ? _cyan : _blue, alpha.clamp(0.0, 1.0)),
        );
      }
      if (level > 0.05) {
        _glowCircle(
          canvas,
          const Offset(centerX, mouthY),
          7.0,
          _cyan,
          0.20 * level,
        );
      }
    case VoiceAvatarRobotMouthMode.processing:
      final phase = pose.mouthPhase.clamp(0.0, 1.0);
      final activeIndex = (phase * 3).floor() % 3;
      for (var i = 0; i < 3; i++) {
        final active = i == activeIndex;
        final alpha = active ? 0.95 : 0.32;
        final radius = active ? 1.25 : 0.95;
        canvas.drawCircle(
          Offset(46.4 + i * 3.6, mouthY),
          radius,
          Paint()..color = _a(active ? _cyan : _blue, alpha),
        );
      }
    case VoiceAvatarRobotMouthMode.scan:
      final phase = pose.mouthPhase.clamp(0.0, 1.0);
      final level = pose.mouthLevel.clamp(0.0, 1.0).toDouble();
      canvas.drawLine(
        const Offset(44, mouthY),
        const Offset(56, mouthY),
        Paint()
          ..color = _a(_blue, 0.45)
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round,
      );
      final x = 44 + 12 * phase;
      _glowCircle(canvas, Offset(x, mouthY), 5.0, _cyan, 0.35 + 0.35 * level);
      canvas.drawLine(
        Offset(x - 2.4, mouthY),
        Offset(x + 2.4, mouthY),
        Paint()
          ..color = _a(_cyan, 0.85 + 0.15 * level)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
  }
}
