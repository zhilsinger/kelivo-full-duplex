import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

List<Object> _poseSignature(VoiceAvatarRobotPose p) => <Object>[
  p.active,
  p.thinkingLevel,
  p.bodyOffsetX,
  p.bodyOffsetY,
  p.bodyTilt,
  p.headTilt,
  p.armLeftAngle,
  p.armRightAngle,
  p.antennaTilt,
  p.eyeOpenness,
  p.eyeLook,
  p.eyeMode,
  p.mouthMode,
  p.mouthLevel,
  p.mouthPhase,
  p.antennaGlow,
  p.chestGlow,
  p.glow,
  p.orbitAngle,
  p.orbitCount,
  p.sparkLevel,
  p.idleGlow,
  p.interruptAck,
  p.danceMove,
  p.blink,
];

VoiceAvatarRobotPose _pose({
  bool active = true,
  double time = 0.5,
  double voice = 0.0,
  VoiceAvatarThinkingLevel thinking = VoiceAvatarThinkingLevel.none,
  double interrupt = 0.0,
}) => resolveVoiceAvatarRobotPose(
  active: active,
  timeSeconds: time,
  voiceLevel: voice,
  thinkingLevel: thinking,
  interruptEnergy: interrupt,
);

VoiceAvatarModulation _idleModulationAt(double elapsed) =>
    VoiceAvatarModulation(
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
      elapsedSeconds: elapsed,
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

VoiceAvatarModulation _modelModulation({
  required double activity,
  double seconds = 0.0,
  VoiceAvatarDynamics dynamics = VoiceAvatarDynamics.idle,
}) {
  final model = VoiceAvatarModulationModel(avatar: VoiceAvatarId.robot);
  model.applySignal(active: true, activity: activity, dynamics: dynamics);
  const step = Duration(milliseconds: 16);
  var elapsed = Duration.zero;
  final target = Duration(milliseconds: (seconds * 1000).round());
  while (elapsed < target) {
    model.advance(step);
    elapsed += step;
  }
  return model.modulation;
}

Future<Uint8List> _renderRobot(
  VoiceAvatarModulation mod, {
  int size = 96,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  paintVoiceAvatarRobot(canvas, Size(size.toDouble(), size.toDouble()), mod);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

double _meanAbsDiff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

List<double> _meanRgb(Uint8List rgba) {
  var r = 0.0;
  var g = 0.0;
  var b = 0.0;
  var n = 0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] == 0) continue;
    r += rgba[i];
    g += rgba[i + 1];
    b += rgba[i + 2];
    n++;
  }
  return <double>[r / n, g / n, b / n];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('robot pose', () {
    test('idle is absolutely still with a static glow indicator', () {
      final a = _pose(active: false, time: 0.0);
      final b = _pose(active: false, time: 12.7);
      final c = _pose(
        active: false,
        time: 3.1,
        voice: 1.0,
        thinking: VoiceAvatarThinkingLevel.extreme,
        interrupt: 1.0,
      );
      expect(_poseSignature(a), _poseSignature(VoiceAvatarRobotPose.idle));
      expect(_poseSignature(b), _poseSignature(VoiceAvatarRobotPose.idle));
      expect(_poseSignature(c), _poseSignature(VoiceAvatarRobotPose.idle));
      expect(a.isIdle, isTrue);
      expect(a.active, isFalse);
      expect(a.idleGlow, greaterThan(0.0));
      expect(a.thinkingLevel, VoiceAvatarThinkingLevel.none);
      expect(a.orbitCount, 0);
      expect(a.sparkLevel, 0.0);
      expect(a.mouthMode, VoiceAvatarRobotMouthMode.off);
      expect(a.danceMove, -1);
      expect(a.blink, 0.0);
    });

    test(
      'talking varies its dance across beats without repeating one loop',
      () {
        final moves = <int>{};
        final signatures = <String>{};
        var beatChanges = 0;
        int? previousMove;
        for (var i = 0; i < 600; i++) {
          final t = i * 0.05;
          final pose = _pose(time: t, voice: 0.6);
          expect(pose.active, isTrue);
          expect(pose.mouthMode, VoiceAvatarRobotMouthMode.voice);
          expect(pose.mouthLevel, closeTo(0.6, 1e-12));
          expect(pose.eyeMode, VoiceAvatarRobotEyeMode.happy);
          expect(pose.orbitCount, 0);
          expect(pose.sparkLevel, 0.0);
          expect(pose.danceMove, inInclusiveRange(0, 7));
          moves.add(pose.danceMove);
          signatures.add(
            '${pose.danceMove}|${pose.armLeftAngle}|${pose.armRightAngle}',
          );
          if (previousMove != null && previousMove != pose.danceMove) {
            beatChanges++;
          }
          previousMove = pose.danceMove;
        }
        expect(moves.length, greaterThanOrEqualTo(6));
        expect(signatures.length, greaterThan(100));
        expect(beatChanges, greaterThan(20));
      },
    );

    test('varying voice changes the LED mouth level, glow and beat rate', () {
      final quiet = _pose(time: 0.4, voice: 0.0);
      final loud = _pose(time: 0.4, voice: 1.0);
      expect(quiet.mouthLevel, 0.0);
      expect(loud.mouthLevel, 1.0);
      expect(loud.mouthMode, VoiceAvatarRobotMouthMode.voice);
      expect(loud.antennaGlow, greaterThan(quiet.antennaGlow));
      expect(loud.chestGlow, greaterThan(quiet.chestGlow));
      expect(loud.glow, greaterThan(quiet.glow));

      int countChanges(double voice) {
        var changes = 0;
        int? previous;
        for (var i = 0; i < 400; i++) {
          final pose = _pose(time: i * 0.01, voice: voice);
          if (previous != null && previous != pose.danceMove) changes++;
          previous = pose.danceMove;
        }
        return changes;
      }

      expect(countChanges(1.0), greaterThan(countChanges(0.0)));
    });

    test('talking blinks occasionally (deterministic, not random)', () {
      var maxBlink = 0.0;
      for (var i = 0; i < 400; i++) {
        final pose = _pose(time: i * 0.01, voice: 0.5);
        if (pose.blink > maxBlink) maxBlink = pose.blink;
        expect(pose.eyeOpenness, inInclusiveRange(0.0, 1.0));
      }
      expect(maxBlink, greaterThan(0.9));
      // Same inputs give exactly the same pose.
      expect(
        _poseSignature(_pose(time: 1.37, voice: 0.42)),
        _poseSignature(_pose(time: 1.37, voice: 0.42)),
      );
    });

    test('quick, deep and extreme thinking are distinct and progressive', () {
      final quick = _pose(time: 0.6, thinking: VoiceAvatarThinkingLevel.quick);
      final deep = _pose(time: 0.6, thinking: VoiceAvatarThinkingLevel.deep);
      final extreme = _pose(
        time: 0.6,
        thinking: VoiceAvatarThinkingLevel.extreme,
      );

      expect(
        <List<Object>>{
          _poseSignature(quick),
          _poseSignature(deep),
          _poseSignature(extreme),
        }.length,
        3,
      );
      expect(quick.orbitCount, 1);
      expect(deep.orbitCount, 2);
      expect(extreme.orbitCount, 3);
      expect(quick.sparkLevel, 0.0);
      expect(deep.sparkLevel, greaterThan(0.0));
      expect(extreme.sparkLevel, greaterThan(deep.sparkLevel));
      expect(quick.glow, lessThan(deep.glow));
      expect(deep.glow, lessThan(extreme.glow));
      expect(quick.antennaGlow, lessThan(deep.antennaGlow));
      expect(deep.antennaGlow, lessThan(extreme.antennaGlow));
      expect(quick.eyeMode, VoiceAvatarRobotEyeMode.focused);
      expect(deep.eyeMode, VoiceAvatarRobotEyeMode.scanning);
      expect(extreme.eyeMode, VoiceAvatarRobotEyeMode.scanning);
      expect(quick.mouthMode, VoiceAvatarRobotMouthMode.processing);
      expect(deep.mouthMode, VoiceAvatarRobotMouthMode.processing);
      expect(extreme.mouthMode, VoiceAvatarRobotMouthMode.scan);
      expect(quick.mouthPhase, isNot(deep.mouthPhase));
      expect(quick.orbitAngle, lessThan(deep.orbitAngle));
      expect(deep.orbitAngle, lessThan(extreme.orbitAngle));
      for (final pose in <VoiceAvatarRobotPose>[quick, deep, extreme]) {
        expect(pose.active, isTrue);
        expect(pose.danceMove, -1);
        expect(pose.idleGlow, 0.0);
      }
      expect(quick.isDancing, isFalse);
      expect(_pose(time: 0.0).isDancing, isTrue);
    });

    test('thinking intensity grows with richer motion, not just constants', () {
      double armRange(VoiceAvatarThinkingLevel level) {
        var min = double.infinity;
        var max = double.negativeInfinity;
        for (var i = 0; i < 200; i++) {
          final pose = _pose(time: i * 0.02, thinking: level);
          if (pose.armLeftAngle < min) min = pose.armLeftAngle;
          if (pose.armLeftAngle > max) max = pose.armLeftAngle;
        }
        return max - min;
      }

      final quick = armRange(VoiceAvatarThinkingLevel.quick);
      final deep = armRange(VoiceAvatarThinkingLevel.deep);
      final extreme = armRange(VoiceAvatarThinkingLevel.extreme);
      expect(deep, greaterThan(quick));
      expect(extreme, greaterThan(deep));
    });

    test('interrupt acknowledgment is a friendly, non-angry reaction', () {
      final base = _pose(time: 0.4, voice: 0.6);
      final ack = _pose(time: 0.4, voice: 0.6, interrupt: 0.8);
      expect(ack.interruptAck, closeTo(0.8, 1e-12));
      expect(ack.eyeMode, VoiceAvatarRobotEyeMode.wide);
      expect(ack.eyeOpenness, 1.0);
      expect(ack.blink, 0.0);
      // A little hop upward, perked antenna, open arms, friendly smile.
      expect(ack.bodyOffsetY, lessThan(base.bodyOffsetY));
      expect(ack.antennaTilt, lessThan(base.antennaTilt));
      expect(ack.armLeftAngle, greaterThan(base.armLeftAngle));
      expect(ack.armRightAngle, greaterThan(base.armRightAngle));
      expect(ack.mouthMode, VoiceAvatarRobotMouthMode.smile);
      expect(ack.mouthLevel, greaterThanOrEqualTo(base.mouthLevel));
      expect(ack.mouthLevel, greaterThan(0.2));
      expect(ack.glow, greaterThanOrEqualTo(0.65 + 0.35 * 0.8 - 1e-9));
      expect(ack.antennaGlow, greaterThan(base.antennaGlow));
      expect(ack.chestGlow, greaterThan(base.chestGlow));

      // No acknowledgment energy leaves the pose untouched.
      expect(
        _poseSignature(_pose(time: 0.4, voice: 0.6, interrupt: 0.0)),
        _poseSignature(base),
      );
      // Thinking keeps its task expression but acknowledges the barge-in.
      final thinking = _pose(
        time: 0.4,
        thinking: VoiceAvatarThinkingLevel.deep,
        interrupt: 0.5,
      );
      expect(thinking.eyeMode, VoiceAvatarRobotEyeMode.wide);
      expect(thinking.mouthMode, VoiceAvatarRobotMouthMode.processing);
      expect(thinking.thinkingLevel, VoiceAvatarThinkingLevel.deep);
    });
  });

  group('robot painter', () {
    testWidgets('idle pixels are identical across time and show a glow', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final idle = await _renderRobot(VoiceAvatarModulation.idle);
        final later = await _renderRobot(_idleModulationAt(7.5));
        expect(_meanAbsDiff(idle, later), 0.0);

        // Idle is a visible, non-empty tile with a subtle blue-grey glow and
        // no motion; average colour is cool (non-angry, blue/cyan palette).
        final rgb = _meanRgb(idle);
        expect(rgb[2], greaterThan(rgb[0]));
        expect(rgb[1], greaterThan(rgb[0] * 0.9));
        var nonBackground = 0;
        for (var i = 0; i + 3 < idle.length; i += 4) {
          final r = idle[i];
          final g = idle[i + 1];
          final b = idle[i + 2];
          // Background gradient is near-white/very light blue (>= 210);
          // darker robot/glow pixels prove the robot and indicator render.
          if (r < 190 || g < 200 || b < 235) nonBackground++;
        }
        expect(nonBackground, greaterThan(1600));
      });
    });

    testWidgets('active talking changes over time and differs from idle', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final idle = await _renderRobot(VoiceAvatarModulation.idle);
        final talkingA = await _renderRobot(
          _modelModulation(
            activity: 0.5,
            seconds: 0.2,
            dynamics: const VoiceAvatarDynamics(voiceLevel: 0.7),
          ),
        );
        final talkingB = await _renderRobot(
          _modelModulation(
            activity: 0.5,
            seconds: 1.1,
            dynamics: const VoiceAvatarDynamics(voiceLevel: 0.7),
          ),
        );
        expect(_meanAbsDiff(idle, talkingA), greaterThan(0.2));
        expect(_meanAbsDiff(talkingA, talkingB), greaterThan(0.2));
      });
    });

    testWidgets('quick, deep and extreme thinking render differently', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final quick = await _renderRobot(
          _modelModulation(
            activity: 0.33,
            seconds: 0.5,
            dynamics: const VoiceAvatarDynamics(
              thinkingLevel: VoiceAvatarThinkingLevel.quick,
            ),
          ),
        );
        final deep = await _renderRobot(
          _modelModulation(
            activity: 0.66,
            seconds: 0.5,
            dynamics: const VoiceAvatarDynamics(
              thinkingLevel: VoiceAvatarThinkingLevel.deep,
            ),
          ),
        );
        final extreme = await _renderRobot(
          _modelModulation(
            activity: 1.0,
            seconds: 0.5,
            dynamics: const VoiceAvatarDynamics(
              thinkingLevel: VoiceAvatarThinkingLevel.extreme,
            ),
          ),
        );
        expect(_meanAbsDiff(quick, deep), greaterThan(0.15));
        expect(_meanAbsDiff(deep, extreme), greaterThan(0.15));
        expect(_meanAbsDiff(quick, extreme), greaterThan(0.2));
      });
    });

    testWidgets('interrupt acknowledgment changes the active robot pixels', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final base = await _renderRobot(
          _modelModulation(
            activity: 0.4,
            seconds: 0.16,
            dynamics: const VoiceAvatarDynamics(voiceLevel: 0.5),
          ),
        );
        final ack = await _renderRobot(
          _modelModulation(
            activity: 0.4,
            seconds: 0.0,
            dynamics: const VoiceAvatarDynamics(
              voiceLevel: 0.5,
              interruptPulse: 1.0,
            ),
          ),
        );
        expect(_meanAbsDiff(base, ack), greaterThan(0.2));
        final rgb = _meanRgb(ack);
        expect(rgb[2], greaterThan(rgb[0]));
      });
    });

    testWidgets('paints without exceptions at tiny and large sizes', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final size in <int>[16, 48, 160]) {
          final mod = _modelModulation(
            activity: 1.0,
            seconds: 0.3,
            dynamics: const VoiceAvatarDynamics(
              voiceLevel: 0.9,
              thinkingLevel: VoiceAvatarThinkingLevel.extreme,
              interruptPulse: 1.0,
            ),
          );
          final bytes = await _renderRobot(mod, size: size);
          expect(bytes.length, size * size * 4);
        }
      });
    });
  });
}
