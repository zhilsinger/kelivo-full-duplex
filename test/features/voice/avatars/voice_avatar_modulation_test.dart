import 'dart:math' as math;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter_test/flutter_test.dart';

VoiceAvatarModulationModel _model(VoiceAvatarId avatar) =>
    VoiceAvatarModulationModel(avatar: avatar);

void _advance(VoiceAvatarModulationModel model, Duration total) {
  const step = Duration(milliseconds: 16);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    model.advance(step);
    elapsed += step;
  }
}

void _expectModulationEqual(
  VoiceAvatarModulation a,
  VoiceAvatarModulation b, {
  String? reason,
}) {
  expect(a.engaged, b.engaged, reason: reason);
  expect(a.pulseScale, b.pulseScale, reason: reason);
  expect(a.pulseAmplitude, b.pulseAmplitude, reason: reason);
  expect(a.pulsePhase, b.pulsePhase, reason: reason);
  expect(a.effectiveActivity, b.effectiveActivity, reason: reason);
  expect(a.voiceLevel, b.voiceLevel, reason: reason);
  expect(a.thinkingLevel, b.thinkingLevel, reason: reason);
  expect(a.interruptEnergy, b.interruptEnergy, reason: reason);
  expect(a.interruptProgress, b.interruptProgress, reason: reason);
  expect(a.elapsedSeconds, b.elapsedSeconds, reason: reason);
  expect(a.colorPop, b.colorPop, reason: reason);
  expect(a.glow, b.glow, reason: reason);
  expect(a.sunFlareCount, b.sunFlareCount, reason: reason);
  expect(a.sunFlareSpeed, b.sunFlareSpeed, reason: reason);
  expect(a.bloom, b.bloom, reason: reason);
  expect(a.pollenCount, b.pollenCount, reason: reason);
  expect(a.starCount, b.starCount, reason: reason);
  expect(a.filamentBoost, b.filamentBoost, reason: reason);
  expect(a.lavaHeat, b.lavaHeat, reason: reason);
  expect(a.orbitBoost, b.orbitBoost, reason: reason);
}

void main() {
  group('sun modulation', () {
    test('pulse amplitude, flare count and flare speed grow with work', () {
      final calm = _model(VoiceAvatarId.sun);
      final busy = _model(VoiceAvatarId.sun);
      final extreme = _model(VoiceAvatarId.sun);

      calm.applySignal(active: true, activity: 0.0);
      busy.applySignal(active: true, activity: 0.8);
      extreme.applySignal(
        active: true,
        activity: 1.0,
        dynamics: const VoiceAvatarDynamics(
          voiceLevel: 1.0,
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
        ),
      );

      final calmMod = calm.modulation;
      final busyMod = busy.modulation;
      final extremeMod = extreme.modulation;

      expect(calmMod.engaged, isTrue);
      expect(calmMod.pulseAmplitude, greaterThan(0.0));
      expect(busyMod.pulseAmplitude, greaterThan(calmMod.pulseAmplitude));
      expect(extremeMod.pulseAmplitude, greaterThan(busyMod.pulseAmplitude));
      expect(calmMod.sunFlareCount, greaterThanOrEqualTo(2));
      expect(busyMod.sunFlareCount, greaterThan(calmMod.sunFlareCount));
      expect(
        extremeMod.sunFlareCount,
        greaterThanOrEqualTo(busyMod.sunFlareCount),
      );
      expect(extremeMod.sunFlareCount, lessThanOrEqualTo(10));
      expect(busyMod.sunFlareSpeed, greaterThan(calmMod.sunFlareSpeed));
      expect(extremeMod.sunFlareSpeed, greaterThan(busyMod.sunFlareSpeed));
      expect(calmMod.effectiveActivity, 0.0);
      // Sun pulse stays a subtle few-percent breathing scale.
      expect(extremeMod.pulseAmplitude, lessThan(0.08));
      // Non-sun avatars never produce sun flares.
      final lotus = _model(VoiceAvatarId.lavenderLotus);
      lotus.applySignal(active: true, activity: 1.0);
      expect(lotus.modulation.sunFlareCount, 0);
      expect(lotus.modulation.sunFlareSpeed, 0.0);
    });

    test('sun flares respond to thinking depth, not just activity', () {
      final light = _model(VoiceAvatarId.sun);
      final deep = _model(VoiceAvatarId.sun);
      final hard = _model(VoiceAvatarId.sun);
      light.applySignal(active: true, activity: 0.2);
      deep.applySignal(
        active: true,
        activity: 0.2,
        dynamics: const VoiceAvatarDynamics(
          thinkingLevel: VoiceAvatarThinkingLevel.deep,
        ),
      );
      hard.applySignal(
        active: true,
        activity: 0.2,
        dynamics: const VoiceAvatarDynamics(
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
        ),
      );
      expect(deep.modulation.thinkingLevel, VoiceAvatarThinkingLevel.deep);
      expect(
        deep.modulation.sunFlareCount,
        greaterThan(light.modulation.sunFlareCount),
      );
      expect(
        hard.modulation.sunFlareCount,
        greaterThan(deep.modulation.sunFlareCount),
      );
      expect(
        hard.modulation.sunFlareSpeed,
        greaterThan(deep.modulation.sunFlareSpeed),
      );
    });

    test('the round sphere pulse scale visibly oscillates over time', () {
      final model = _model(VoiceAvatarId.sun);
      model.applySignal(active: true, activity: 0.6);
      var min = double.infinity;
      var max = double.negativeInfinity;
      for (var i = 0; i < 120; i++) {
        model.advance(const Duration(milliseconds: 16));
        final scale = model.pulseScale;
        if (scale < min) min = scale;
        if (scale > max) max = scale;
      }
      expect(max - min, greaterThan(0.02));
      expect(max - min, lessThan(0.12));
    });
  });

  group('blossom modulation', () {
    for (final avatar in <VoiceAvatarId>[
      VoiceAvatarId.lavenderLotus,
      VoiceAvatarId.coralBlossom,
    ]) {
      test('${avatar.name} bloom, pollen and color pop respond to voice', () {
        final quiet = _model(avatar);
        final voiced = _model(avatar);
        quiet.applySignal(active: true, activity: 0.1);
        voiced.applySignal(
          active: true,
          activity: 0.1,
          dynamics: const VoiceAvatarDynamics(
            voiceLevel: 1.0,
            thinkingLevel: VoiceAvatarThinkingLevel.extreme,
          ),
        );
        final q = quiet.modulation;
        final v = voiced.modulation;
        expect(q.bloom, greaterThanOrEqualTo(0.3));
        expect(v.bloom, greaterThan(q.bloom));
        expect(v.bloom, lessThanOrEqualTo(1.0));
        expect(q.pollenCount, greaterThanOrEqualTo(5));
        expect(v.pollenCount, greaterThan(q.pollenCount));
        expect(v.pollenCount, lessThanOrEqualTo(10));
        expect(q.colorPop, greaterThan(0.0));
        expect(v.colorPop, greaterThan(q.colorPop));
        expect(v.colorPop, lessThanOrEqualTo(1.0));
        expect(v.glow, greaterThan(q.glow));
      });
    }

    test('other avatars do not produce blossom fields', () {
      final earth = _model(VoiceAvatarId.earth);
      earth.applySignal(active: true, activity: 1.0);
      expect(earth.modulation.bloom, 0.0);
      expect(earth.modulation.pollenCount, 0);
    });
  });

  group('other avatars', () {
    test('galaxy shooting-star count grows with activity', () {
      final calm = _model(VoiceAvatarId.galaxy);
      final busy = _model(VoiceAvatarId.galaxy);
      calm.applySignal(active: true, activity: 0.0);
      busy.applySignal(active: true, activity: 1.0);
      expect(calm.modulation.starCount, greaterThanOrEqualTo(1));
      expect(busy.modulation.starCount, greaterThan(calm.modulation.starCount));
      expect(busy.modulation.starCount, lessThanOrEqualTo(8));
    });

    test('plasma filaments, lava heat and Kelivo orbit respond', () {
      final plasma = _model(VoiceAvatarId.plasmaGlobe);
      plasma.applySignal(active: true, activity: 0.9);
      expect(plasma.modulation.filamentBoost, greaterThan(0.5));

      final lava = _model(VoiceAvatarId.lavaLamp);
      lava.applySignal(active: true, activity: 0.9);
      expect(lava.modulation.lavaHeat, closeTo(0.9, 1e-9));

      final kelivo = _model(VoiceAvatarId.kelivo);
      kelivo.applySignal(active: true, activity: 0.25);
      expect(kelivo.modulation.orbitBoost, closeTo(0.25, 1e-9));
      expect(kelivo.modulation.effectiveActivity, 0.25);
    });

    test('default dynamics keep effective activity exactly at baseline', () {
      for (final avatar in VoiceAvatarId.values) {
        final model = _model(avatar);
        model.applySignal(active: true, activity: 0.4);
        expect(
          model.modulation.effectiveActivity,
          closeTo(0.4, 1e-12),
          reason: avatar.name,
        );
      }
    });
  });

  group('idle freeze and resume', () {
    test('inactive freezes every field and resumes the same clock', () {
      final model = _model(VoiceAvatarId.sun);
      const dynamics = VoiceAvatarDynamics(
        voiceLevel: 0.6,
        thinkingLevel: VoiceAvatarThinkingLevel.deep,
      );
      model.applySignal(active: true, activity: 0.5, dynamics: dynamics);
      _advance(model, const Duration(milliseconds: 320));
      final frozen = model.modulation;
      expect(model.isHolding, isFalse);
      expect(frozen.elapsedSeconds, greaterThan(0));
      expect(frozen.active, isTrue);

      // Going inactive freezes without mutating anything.
      expect(
        model.applySignal(active: false, activity: 0.5, dynamics: dynamics),
        isFalse,
      );
      expect(model.isHolding, isTrue);
      expect(model.advance(const Duration(seconds: 5)), isFalse);
      _expectModulationEqual(model.modulation, frozen, reason: 'inactive');
      expect(frozen.active, isTrue);
      expect(model.modulation.active, isFalse);
      expect(model.modulation.pulseScale, frozen.pulseScale);
      expect(model.modulation.pulsePhase, frozen.pulsePhase);

      // Resuming continues from the exact frozen position.
      expect(
        model.applySignal(active: true, activity: 0.5, dynamics: dynamics),
        isFalse,
      );
      expect(model.isHolding, isFalse);
      expect(model.advance(const Duration(milliseconds: 16)), isTrue);
      expect(
        model.modulation.elapsedSeconds,
        closeTo(frozen.elapsedSeconds + 0.016, 1e-9),
      );
      expect(model.modulation.pulseScale, isNot(frozen.pulseScale));
      expect(
        model.modulation.elapsedSeconds,
        greaterThan(frozen.elapsedSeconds),
      );
    });

    test('uncertain activity or dynamics hold the exact current state', () {
      final model = _model(VoiceAvatarId.lavenderLotus);
      model.applySignal(active: true, activity: 0.5);
      _advance(model, const Duration(milliseconds: 200));
      final before = model.modulation;

      for (final bad in <VoiceAvatarDynamics>[
        const VoiceAvatarDynamics(voiceLevel: double.nan),
        const VoiceAvatarDynamics(voiceLevel: -1),
        const VoiceAvatarDynamics(interruptPulse: double.infinity),
      ]) {
        expect(
          model.applySignal(active: true, activity: 0.5, dynamics: bad),
          isFalse,
          reason: bad.toString(),
        );
        expect(model.isHolding, isTrue, reason: bad.toString());
        expect(model.advance(const Duration(seconds: 2)), isFalse);
        expect(
          model.modulation.elapsedSeconds,
          before.elapsedSeconds,
          reason: bad.toString(),
        );
        expect(model.modulation.bloom, before.bloom, reason: bad.toString());
      }

      expect(model.applySignal(active: true, activity: double.nan), isFalse);
      expect(model.isHolding, isTrue);
      expect(model.modulation.elapsedSeconds, before.elapsedSeconds);

      model.applySignal(active: true, activity: 0.5);
      expect(model.isHolding, isFalse);
    });

    test('a never-active avatar stays on the exact idle snapshot', () {
      final model = _model(VoiceAvatarId.kelivo);
      expect(model.modulation.engaged, isFalse);
      expect(model.modulation.pulseScale, 1.0);
      expect(model.modulation.pulsePhase, 0.0);
      expect(model.modulation.colorPop, 0.0);
      expect(model.advance(const Duration(seconds: 1)), isFalse);
      expect(model.modulation.engaged, isFalse);
      expect(model.modulation.elapsedSeconds, 0.0);
    });
  });

  group('interruption acknowledgment', () {
    test('rising edge triggers one decaying, non-repeating pulse', () {
      final model = _model(VoiceAvatarId.coralBlossom);
      const pulse = VoiceAvatarDynamics(interruptPulse: 1.0);
      model.applySignal(active: true, activity: 0.4, dynamics: pulse);
      expect(model.isInterruptAcknowledging, isTrue);
      expect(model.modulation.interruptEnergy, closeTo(1.0, 1e-9));
      expect(model.modulation.interruptProgress, 0.0);
      final basePulseScale = model.modulation.pulseScale;

      model.advance(const Duration(milliseconds: 350));
      final mid = model.modulation;
      expect(mid.interruptEnergy, greaterThan(0.0));
      expect(mid.interruptEnergy, lessThan(1.0));
      expect(mid.interruptProgress, closeTo(350 / 700, 1e-9));
      expect(mid.pulseScale, greaterThan(1.0));
      // The interrupt acknowledgment adds a small immediate pulse boost.
      expect(basePulseScale, closeTo(1.028, 1e-9));

      // A sustained input does not retrigger after the ack completes.
      model.advance(const Duration(milliseconds: 350));
      expect(model.isInterruptAcknowledging, isFalse);
      expect(model.modulation.interruptEnergy, 0.0);
      model.advance(const Duration(milliseconds: 500));
      expect(model.modulation.interruptEnergy, 0.0);

      // A fresh real edge triggers again.
      model.applySignal(
        active: true,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 0.0),
      );
      model.applySignal(
        active: true,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 0.7),
      );
      expect(model.isInterruptAcknowledging, isTrue);
      expect(model.modulation.interruptEnergy, closeTo(0.7, 1e-9));
    });

    test('decaying resolver input does not restart the acknowledgment', () {
      final model = _model(VoiceAvatarId.kelivo);
      model.applySignal(
        active: true,
        activity: 0.5,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 0.8),
      );
      model.advance(const Duration(milliseconds: 100));
      final expected = 0.8 * math.pow(1 - 100 / 700, 1.4).toDouble();
      model.applySignal(
        active: true,
        activity: 0.5,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 0.5),
      );
      expect(model.modulation.interruptEnergy, closeTo(expected, 1e-9));
    });

    test('no interruption means no acknowledgment energy or pulse boost', () {
      final model = _model(VoiceAvatarId.earth);
      model.applySignal(active: true, activity: 0.5);
      expect(model.isInterruptAcknowledging, isFalse);
      expect(model.modulation.interruptEnergy, 0.0);
      _advance(model, const Duration(milliseconds: 500));
      expect(model.modulation.interruptEnergy, 0.0);
      expect(model.modulation.pulsePhase, inInclusiveRange(0.0, 1.0));
    });

    test('an interrupt during idle waits for the next active signal', () {
      final model = _model(VoiceAvatarId.sun);
      model.applySignal(
        active: false,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 1.0),
      );
      expect(model.isHolding, isTrue);
      expect(model.modulation.interruptEnergy, 0.0);
      model.applySignal(
        active: true,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 1.0),
      );
      expect(model.modulation.interruptEnergy, closeTo(1.0, 1e-9));
    });
  });

  group('determinism and robot', () {
    test('same verified inputs and clock produce identical snapshots', () {
      final a = _model(VoiceAvatarId.sun);
      final b = _model(VoiceAvatarId.sun);
      const dynamics = VoiceAvatarDynamics(
        voiceLevel: 0.25,
        thinkingLevel: VoiceAvatarThinkingLevel.quick,
      );
      a.applySignal(active: true, activity: 0.7, dynamics: dynamics);
      b.applySignal(active: true, activity: 0.7, dynamics: dynamics);
      _advance(a, const Duration(milliseconds: 1232));
      _advance(b, const Duration(milliseconds: 1232));
      _expectModulationEqual(a.modulation, b.modulation);

      // A different clock point yields different visible modulation (no
      // constant/random overlay): the clock matters.
      final c = _model(VoiceAvatarId.sun);
      c.applySignal(active: true, activity: 0.7, dynamics: dynamics);
      _advance(c, const Duration(milliseconds: 432));
      expect(c.modulation.pulsePhase, isNot(a.modulation.pulsePhase));
    });

    test('robot pulse scale stays 1.0 while its modulation engages', () {
      final model = _model(VoiceAvatarId.robot);
      model.applySignal(
        active: true,
        activity: 0.8,
        dynamics: const VoiceAvatarDynamics(
          voiceLevel: 0.9,
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
        ),
      );
      expect(model.modulation.engaged, isTrue);
      expect(model.modulation.active, isTrue);
      expect(model.modulation.pulseAmplitude, 0.0);
      _advance(model, const Duration(milliseconds: 500));
      expect(model.modulation.pulseScale, 1.0);
      expect(model.modulation.elapsedSeconds, greaterThan(0));
      expect(model.modulation.sunFlareCount, 0);
      expect(model.modulation.bloom, 0.0);
    });
  });
}
