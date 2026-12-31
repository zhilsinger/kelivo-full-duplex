import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' show ColorFilter, RadialGradient;

import 'voice_avatar_id.dart';
import 'voice_avatar_modulation.dart';

/// Deterministic 0..1 pseudo-random value (no `Random()`, no platform state).
double _hash01(int index, int salt) {
  var x = (index * 374761393 + salt * 668265263) & 0x7fffffff;
  x = ((x ^ (x >> 13)) * 1274126177) & 0x7fffffff;
  x = (x ^ (x >> 16)) & 0x7fffffff;
  return x / 0x7fffffff;
}

Color _withAlpha(Color color, double alpha) =>
    color.withValues(alpha: alpha.clamp(0.0, 1.0).toDouble());

void _radialGlow(
  Canvas canvas,
  Offset center,
  double radius,
  Color color,
  double alpha,
) {
  if (alpha <= 0.001 || radius <= 0) return;
  final paint = Paint()
    ..shader = RadialGradient(
      colors: <Color>[
        _withAlpha(color, alpha),
        _withAlpha(color, alpha * 0.45),
        _withAlpha(color, 0.0),
      ],
      stops: const <double>[0.0, 0.55, 1.0],
    ).createShader(Rect.fromCircle(center: center, radius: radius));
  canvas.drawCircle(center, radius, paint);
}

/// Subtle saturation/brightness "colour pop" colour filter for active bloom,
/// lava and iris artwork. Returns `null` for zero/uncertain pop so inactive
/// frames are drawn byte-for-byte with the approved artwork colours.
ColorFilter? voiceAvatarColorPopFilter(double pop) {
  if (!pop.isFinite || pop <= 0.001) return null;
  final p = pop.clamp(0.0, 1.0).toDouble();
  final saturation = 1.0 + 0.30 * p;
  final brightness = 1.0 + 0.07 * p;
  const lr = 0.2126;
  const lg = 0.7152;
  const lb = 0.0722;
  final inv = 1.0 - saturation;
  final sr = inv * lr;
  final sg = inv * lg;
  final sb = inv * lb;
  return ColorFilter.matrix(<double>[
    (sr + saturation) * brightness,
    sg * brightness,
    sb * brightness,
    0,
    0,
    sr * brightness,
    (sg + saturation) * brightness,
    sb * brightness,
    0,
    0,
    sr * brightness,
    sg * brightness,
    (sb + saturation) * brightness,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);
}

/// Paints per-avatar live modulation accents in the un-scaled footprint
/// coordinate space. All values come from [mod] (verified signals + UI clock)
/// and are deterministic; nothing is drawn when the modulation is idle.
void paintVoiceAvatarEffects(
  Canvas canvas,
  Size size,
  Rect artRect,
  VoiceAvatarId avatar,
  VoiceAvatarModulation mod,
) {
  if (!mod.engaged) return;
  switch (avatar) {
    case VoiceAvatarId.sun:
      _paintSun(canvas, artRect, mod);
    case VoiceAvatarId.lavenderLotus:
    case VoiceAvatarId.coralBlossom:
      _paintBlossom(canvas, artRect, avatar, mod);
    case VoiceAvatarId.galaxy:
      _paintGalaxy(canvas, artRect, mod);
    case VoiceAvatarId.plasmaGlobe:
      _paintPlasma(canvas, artRect, mod);
    case VoiceAvatarId.lavaLamp:
      _paintLava(canvas, artRect, mod);
    case VoiceAvatarId.kelivo:
      _paintKelivo(canvas, artRect, mod);
    case VoiceAvatarId.earth:
      _paintEarth(canvas, artRect, mod);
    case VoiceAvatarId.deepseek:
      _paintDeepseek(canvas, artRect, mod);
    case VoiceAvatarId.robot:
      break;
  }
}

void _paintSun(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  if (mod.sunFlareCount <= 0) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  final sphereRadius = shortest * 0.33;
  final speed = mod.sunFlareSpeed;
  final workload = mod.effectiveActivity.clamp(0.0, 1.0).toDouble();

  // Diffuse halo around the sphere, stronger while thinking hard.
  final haloAlpha = 0.08 + 0.16 * (speed / 3.2).clamp(0.0, 1.0);
  final halo = Paint()
    ..shader = RadialGradient(
      colors: <Color>[
        _withAlpha(const Color(0xFFFFD36A), 0.0),
        _withAlpha(const Color(0xFFFFC13C), haloAlpha * 0.55),
        _withAlpha(const Color(0xFFFFB52E), haloAlpha),
        _withAlpha(const Color(0xFFFFD36A), 0.0),
      ],
      stops: const <double>[0.0, 0.56, 0.80, 1.0],
    ).createShader(Rect.fromCircle(center: center, radius: shortest * 0.5));
  canvas.drawCircle(center, shortest * 0.5, halo);

  // Short breaking sunflares: more numerous and faster with harder work.
  final count = mod.sunFlareCount;
  for (var i = 0; i < count; i++) {
    final baseAngle = i * 2.399963229728653 + _hash01(i, 11) * 0.65;
    final direction = i.isEven ? 1.0 : -1.0;
    final angle = baseAngle + mod.elapsedSeconds * speed * direction * 0.28;
    final pulse =
        0.5 +
        0.5 *
            math.sin(
              mod.elapsedSeconds * speed * (1.1 + _hash01(i, 5)) * 2 * math.pi +
                  i * 1.7,
            );
    final length =
        shortest *
        (0.065 + 0.075 * pulse) *
        (0.65 + 0.45 * workload) *
        (0.55 + 0.45 * _hash01(i, 6));
    final inner = sphereRadius + shortest * 0.012;
    final dir = Offset(math.cos(angle), math.sin(angle));
    final start = center + dir * inner;
    final end = center + dir * (inner + length);
    final color = i.isEven ? const Color(0xFFFFB52E) : const Color(0xFFFFE08A);
    final stroke = Paint()
      ..color = _withAlpha(color, 0.40 + 0.50 * pulse)
      ..strokeWidth = shortest * (0.010 + 0.006 * pulse)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(start, end, stroke);
    // A short breaking segment at the tip, angled slightly off the ray.
    final breakAngle = angle + (i.isEven ? 0.35 : -0.35);
    final tip = end;
    final breakEnd =
        tip +
        Offset(math.cos(breakAngle), math.sin(breakAngle)) *
            (length * 0.45 * pulse);
    canvas.drawLine(
      tip,
      breakEnd,
      Paint()
        ..color = _withAlpha(const Color(0xFFFFF1C2), 0.35 + 0.55 * pulse)
        ..strokeWidth = shortest * 0.007
        ..strokeCap = StrokeCap.round,
    );
  }
}

void _paintBlossom(
  Canvas canvas,
  Rect artRect,
  VoiceAvatarId avatar,
  VoiceAvatarModulation mod,
) {
  if (mod.bloom <= 0.001) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  final primary = avatar == VoiceAvatarId.lavenderLotus
      ? const Color(0xFFB59CFF)
      : const Color(0xFFFF8FA3);
  _radialGlow(
    canvas,
    center,
    shortest * 0.42,
    primary,
    0.10 + 0.20 * mod.bloom,
  );

  final count = mod.pollenCount;
  if (count <= 0) return;
  final speed = 0.16 + 0.55 * mod.bloom + 0.55 * mod.voiceLevel;
  for (var i = 0; i < count; i++) {
    final phase =
        (_hash01(i, 21) +
            mod.elapsedSeconds * speed * (0.7 + 0.6 * _hash01(i, 22))) %
        1.0;
    final angle =
        _hash01(i, 23) * 2 * math.pi + mod.elapsedSeconds * speed * 0.9;
    final orbit = shortest * (0.15 + 0.24 * _hash01(i, 24));
    final rise = shortest * (0.05 + 0.10 * _hash01(i, 25));
    final pos =
        center +
        Offset(
          math.cos(angle) * orbit,
          math.sin(angle) * orbit * 0.78 -
              rise * (phase * 2 - 1) +
              shortest * 0.020 * math.sin(phase * 2 * math.pi),
        );
    final radius = shortest * (0.011 + 0.010 * _hash01(i, 26));
    final alpha =
        (0.20 + 0.65 * math.sin(math.pi * phase)) *
        (0.5 + 0.5 * mod.bloom) *
        (0.75 + 0.25 * mod.voiceLevel);
    final color = switch (i % 3) {
      0 => const Color(0xFFFFFFFF),
      1 => primary,
      _ => const Color(0xFFFFE08A),
    };
    canvas.drawCircle(pos, radius, Paint()..color = _withAlpha(color, alpha));
  }
}

void _paintGalaxy(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  if (mod.starCount <= 0) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  canvas.save();
  canvas.clipPath(
    Path()..addOval(Rect.fromCircle(center: center, radius: shortest * 0.44)),
  );
  final speed = 0.35 + 0.90 * mod.effectiveActivity + 0.50 * mod.voiceLevel;
  for (var i = 0; i < mod.starCount; i++) {
    final t =
        (_hash01(i, 31) +
            mod.elapsedSeconds * speed * (0.50 + 0.70 * _hash01(i, 32))) %
        1.0;
    final x = center.dx + shortest * (0.43 - 0.86 * t);
    final y = center.dy - shortest * (0.34 - 0.68 * t);
    final len =
        shortest *
        (0.045 + 0.075 * _hash01(i, 33)) *
        (0.65 + 0.55 * t) *
        (0.8 + 0.4 * mod.effectiveActivity);
    final start = Offset(x, y);
    final end = Offset(x - len * 0.75, y + len * 0.75);
    final alpha = (0.80 * math.sin(math.pi * t)).clamp(0.0, 0.85);
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = _withAlpha(const Color(0xFFEAF4FF), alpha)
        ..strokeWidth = shortest * (0.007 + 0.005 * _hash01(i, 34))
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      end,
      shortest * 0.009,
      Paint()..color = _withAlpha(const Color(0xFFFFFFFF), alpha),
    );
  }
  canvas.restore();
}

void _paintPlasma(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  if (mod.filamentBoost <= 0.001) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  canvas.save();
  canvas.clipPath(
    Path()..addOval(Rect.fromCircle(center: center, radius: shortest * 0.44)),
  );
  final count = 3 + (3 * mod.filamentBoost).round();
  final speed = 0.8 + 1.6 * mod.filamentBoost;
  for (var i = 0; i < count; i++) {
    final direction = i.isEven ? 1.0 : -1.0;
    final angle =
        _hash01(i, 41) * 2 * math.pi +
        mod.elapsedSeconds * speed * direction * 0.6;
    final rim = shortest * (0.30 + 0.10 * _hash01(i, 42));
    final wobble = direction * (0.35 + 0.3 * _hash01(i, 43));
    final end = center + Offset(math.cos(angle), math.sin(angle)) * rim;
    final mid =
        center +
        Offset(math.cos(angle + wobble), math.sin(angle + wobble)) * rim * 0.55;
    final path = Path()
      ..moveTo(center.dx, center.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);
    final flicker =
        0.65 +
        0.35 *
            math.sin(mod.elapsedSeconds * (3 + _hash01(i, 44) * 3) + i * 1.9);
    final alpha = (0.14 + 0.26 * mod.filamentBoost) * flicker;
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = shortest * (0.007 + 0.004 * _hash01(i, 45))
        ..strokeCap = StrokeCap.round
        ..color = _withAlpha(const Color(0xFF8BE9FF), alpha),
    );
  }
  canvas.restore();
}

void _paintLava(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  if (mod.lavaHeat <= 0.001) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  canvas.save();
  canvas.clipRect(artRect);
  final heatColor = Color.lerp(
    const Color(0xFF4CC9FF),
    const Color(0xFFFFB15C),
    mod.lavaHeat,
  )!;
  _radialGlow(
    canvas,
    center,
    shortest * 0.50,
    heatColor,
    0.06 + 0.10 * mod.lavaHeat,
  );
  final count = 2 + (4 * mod.lavaHeat).round();
  final speed = 0.05 + 0.08 * mod.lavaHeat;
  for (var i = 0; i < count; i++) {
    final t =
        (_hash01(i, 51) +
            mod.elapsedSeconds * speed * (0.70 + 0.50 * _hash01(i, 52))) %
        1.0;
    final x = artRect.left + artRect.width * (0.24 + 0.52 * _hash01(i, 53));
    final y = artRect.bottom - artRect.height * (0.10 + 0.74 * t);
    final radius = shortest * (0.012 + 0.010 * _hash01(i, 54));
    final alpha = (0.34 * math.sin(math.pi * t) * (0.5 + 0.5 * mod.lavaHeat))
        .clamp(0.0, 0.5);
    canvas.drawCircle(
      Offset(x, y),
      radius,
      Paint()..color = _withAlpha(const Color(0xFFFFF1D6), alpha),
    );
  }
  canvas.restore();
}

void _paintKelivo(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  if (mod.orbitBoost <= 0.001 && mod.glow <= 0.001) return;
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  _radialGlow(
    canvas,
    center,
    shortest * 0.46,
    const Color(0xFF4D8DFF),
    0.05 + 0.12 * mod.orbitBoost,
  );
  final angle =
      mod.elapsedSeconds * (0.8 + 2.6 * mod.orbitBoost) * 2 * math.pi * 0.4;
  final radius = shortest * 0.34;
  final pos = center + Offset(math.cos(angle), math.sin(angle)) * radius;
  final shimmer = 0.5 + 0.5 * math.sin(mod.elapsedSeconds * 4.2);
  _radialGlow(
    canvas,
    pos,
    shortest * 0.055,
    const Color(0xFF8FD0FF),
    0.18 + 0.30 * shimmer * (0.4 + 0.6 * mod.orbitBoost),
  );
}

void _paintEarth(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  final shortest = artRect.shortestSide;
  final center = artRect.center;
  final alpha = (0.06 + 0.16 * mod.effectiveActivity).clamp(0.0, 0.28);
  canvas.drawCircle(
    center,
    shortest * 0.41,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = shortest * 0.020
      ..color = _withAlpha(const Color(0xFF6FB6FF), alpha),
  );
}

void _paintDeepseek(Canvas canvas, Rect artRect, VoiceAvatarModulation mod) {
  final shortest = artRect.shortestSide;
  final energy = (mod.effectiveActivity + 0.3 * mod.voiceLevel).clamp(0.0, 1.0);
  final count = 2 + (2 * energy).round();
  final speed = 0.12 + 0.20 * energy + 0.25 * mod.voiceLevel;
  for (var i = 0; i < count; i++) {
    final t =
        (_hash01(i, 61) +
            mod.elapsedSeconds * speed * (0.7 + 0.5 * _hash01(i, 62))) %
        1.0;
    final x = artRect.left + artRect.width * (0.24 + 0.52 * _hash01(i, 63));
    final y = artRect.bottom - artRect.height * (0.18 + 0.62 * t);
    final radius = shortest * (0.010 + 0.010 * _hash01(i, 64));
    final alpha = (0.42 * math.sin(math.pi * t)).clamp(0.0, 0.5);
    canvas.drawCircle(
      Offset(x, y),
      radius,
      Paint()..color = _withAlpha(const Color(0xFFBFE9FF), alpha),
    );
  }
}

/// Brief, non-angry interruption acknowledgment drawn across the active
/// avatar: a soft cool glow plus two expanding ripple rings. Tied only to
/// [VoiceAvatarModulation.interruptEnergy] (derived from a real barge-in
/// event); nothing is drawn when no acknowledgment is active.
void paintVoiceAvatarInterruptAck(
  Canvas canvas,
  Size size,
  VoiceAvatarModulation mod,
) {
  final energy = mod.interruptEnergy;
  if (energy <= 0.001) return;
  final t = mod.interruptProgress.clamp(0.0, 1.0).toDouble();
  final shortest = size.shortestSide;
  final center = size.center(Offset.zero);
  final glow = Paint()
    ..shader = RadialGradient(
      colors: <Color>[
        _withAlpha(const Color(0xFF7FD8FF), 0.30 * energy),
        _withAlpha(const Color(0xFF2E69F5), 0.16 * energy),
        _withAlpha(const Color(0xFF2E69F5), 0.0),
      ],
      stops: const <double>[0.0, 0.55, 1.0],
    ).createShader(Rect.fromCircle(center: center, radius: shortest * 0.5));
  canvas.drawCircle(center, shortest * 0.5, glow);
  for (var i = 0; i < 2; i++) {
    final tt = (t + i * 0.35) % 1.0;
    final alpha = ((1.0 - tt) * energy * 0.85).clamp(0.0, 0.9);
    if (alpha <= 0.01) continue;
    final radius = shortest * (0.16 + 0.32 * tt);
    final color = i == 0 ? const Color(0xFF5FB8FF) : const Color(0xFFB9E6FF);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = shortest * (0.022 * (1 - 0.4 * tt))
        ..color = _withAlpha(color, alpha),
    );
  }
}
