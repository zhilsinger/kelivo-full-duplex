import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter_test/flutter_test.dart';

VoiceAvatarPlaybackModel _model(VoiceAvatarId id) =>
    VoiceAvatarPlaybackModel(avatar: id);

void main() {
  group('loop playback', () {
    test('default Kelivo plays the approved 4.8s iris loop at light work', () {
      final model = _model(VoiceAvatarId.kelivo);
      expect(model.isHolding, isTrue);
      expect(model.rate, 0.0);

      model.applySignal(active: true, activity: 0.0);
      expect(model.isHolding, isFalse);
      expect(model.rate, 1.0);
      expect(model.frameIndex, 0);

      model.advance(const Duration(milliseconds: 50));
      expect(model.frameIndex, 1);
      model.advance(const Duration(milliseconds: 950));
      expect(model.frameIndex, 20);
      model.advance(const Duration(milliseconds: 3800));
      expect(model.frameIndex, 0, reason: '4.8s wraps the 96-frame loop');
    });

    test('Kelivo orbital speed matches the approved three-speed reference', () {
      const spec = VoiceAvatarId.kelivo;
      final loopMs = voiceAvatarSpec(spec).loopDuration.inMilliseconds;
      expect(loopMs, 4800);

      final light = _model(spec)..applySignal(active: true, activity: 0.0);
      final active = _model(spec)..applySignal(active: true, activity: 1 / 3);
      final intense = _model(spec)..applySignal(active: true, activity: 1.0);

      // Reference: Light 4.8s orbit, Active 2.4s orbit, Intense 1.2s orbit.
      expect(loopMs / light.rate, closeTo(4800, 1e-6));
      expect(active.rate, closeTo(2.0, 1e-9));
      expect(loopMs / active.rate, closeTo(2400, 1e-6));
      expect(intense.rate, 4.0);
      expect(loopMs / intense.rate, closeTo(1200, 1e-6));

      // Full-cycle advance at 4x covers four loops of artwork in 1.2s.
      intense.advance(const Duration(milliseconds: 1200));
      expect(intense.frameIndex, 0);
    });

    test('inactive freezes the exact frame and resumes the same position', () {
      final model = _model(VoiceAvatarId.kelivo)
        ..applySignal(active: true, activity: 0.0);
      model.advance(const Duration(milliseconds: 1025));
      expect(model.frameIndex, 20);
      expect(model.loopPositionUs, 1025000);

      model.applySignal(active: false, activity: 0.0);
      expect(model.isHolding, isTrue);
      expect(model.rate, 0.0);
      for (var i = 0; i < 100; i++) {
        model.advance(const Duration(milliseconds: 1000));
      }
      expect(model.frameIndex, 20);
      expect(model.loopPositionUs, 1025000);

      model.applySignal(active: true, activity: 0.0);
      expect(model.isHolding, isFalse);
      expect(model.frameIndex, 20);
      model.advance(const Duration(milliseconds: 50));
      expect(model.frameIndex, 21, reason: 'resumes mid-frame from 1025ms');
      expect(model.loopPositionUs, 1075000);
    });

    test('uncertain activity holds the current frame and resumes after', () {
      final model = _model(VoiceAvatarId.kelivo)
        ..applySignal(active: true, activity: 0.0);
      model.advance(const Duration(milliseconds: 1025));

      for (final uncertain in <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
        -0.001,
      ]) {
        model.applySignal(active: true, activity: uncertain);
        expect(model.isHolding, isTrue, reason: '$uncertain');
        expect(model.rate, 0.0, reason: '$uncertain');
        model.advance(const Duration(seconds: 5));
        expect(model.frameIndex, 20, reason: '$uncertain');
        expect(model.loopPositionUs, 1025000, reason: '$uncertain');
        // A valid signal resumes from the held position.
        model.applySignal(active: true, activity: 0.0);
        expect(model.isHolding, isFalse, reason: '$uncertain');
      }
      model.advance(const Duration(milliseconds: 50));
      expect(model.frameIndex, 21);
    });

    test('activity above 1 clamps to peak workload instead of holding', () {
      final model = _model(VoiceAvatarId.kelivo)
        ..applySignal(active: true, activity: 12.0);
      expect(model.isHolding, isFalse);
      expect(model.intensity, 1.0);
      expect(model.rate, 4.0);
      model.advance(const Duration(milliseconds: 50));
      expect(model.frameIndex, 4);
    });

    test('rate is monotonic and bounded for every loop avatar', () {
      for (final id in VoiceAvatarId.values) {
        final profile = voiceAvatarPlaybackProfile(id);
        if (!profile.isLoop) continue;
        final model = _model(id);
        double? previous;
        for (final intensity in <double>[0.0, 0.25, 0.5, 0.75, 1.0]) {
          model.applySignal(active: true, activity: intensity);
          expect(model.isHolding, isFalse, reason: id.name);
          final rate = model.rate;
          expect(rate, greaterThanOrEqualTo(1.0), reason: id.name);
          expect(rate, lessThanOrEqualTo(profile.maxRate), reason: id.name);
          if (previous != null) {
            expect(rate, greaterThanOrEqualTo(previous), reason: id.name);
          }
          previous = rate;
        }
      }
    });

    test('Earth keeps the approved 128s one-way rotation at light work', () {
      final model = _model(VoiceAvatarId.earth)
        ..applySignal(active: true, activity: 0.0);
      final loopMs = voiceAvatarSpec(
        VoiceAvatarId.earth,
      ).loopDuration.inMilliseconds;
      expect(loopMs, 128000);
      expect(model.rate, 1.0);

      for (var step = 1; step <= 640; step++) {
        model.advance(const Duration(milliseconds: 200));
        expect(model.frameIndex, step % 640, reason: 'step $step');
      }

      // At peak workload Earth accelerates modestly but never reverses.
      model.applySignal(active: true, activity: 1.0);
      expect(model.rate, 1.4);
      var previous = model.frameIndex;
      for (var i = 0; i < 80; i++) {
        model.advance(const Duration(seconds: 1));
        final current = model.frameIndex;
        if (current < previous) {
          expect(previous, greaterThan(600), reason: 'only wraps forward');
          expect(current, lessThan(10));
        }
        previous = current;
      }
    });

    test('Galaxy shooting-star temporal density scales with workload', () {
      final loopMs = voiceAvatarSpec(
        VoiceAvatarId.galaxy,
      ).loopDuration.inMilliseconds;
      expect(loopMs, 23040);
      final calm = _model(VoiceAvatarId.galaxy)
        ..applySignal(active: true, activity: 0.0);
      final busy = _model(VoiceAvatarId.galaxy)
        ..applySignal(active: true, activity: 1.0);
      expect(calm.rate, 1.0);
      expect(busy.rate, 2.0);
      // One 23.04s authored loop passes in half the time at peak workload,
      // doubling the shooting-star density per second.
      expect(loopMs / busy.rate, closeTo(loopMs / calm.rate / 2, 1e-9));
    });

    test('snapshot restores exact position for cross-layout resume', () {
      final first = _model(VoiceAvatarId.kelivo)
        ..applySignal(active: true, activity: 0.0);
      first.advance(const Duration(milliseconds: 1025));
      final snapshot = first.snapshot();

      final resumed = _model(VoiceAvatarId.kelivo)..restore(snapshot);
      expect(resumed.isHolding, isTrue);
      expect(resumed.frameIndex, 20);
      expect(resumed.loopPositionUs, closeTo(1025000, 1e-6));

      resumed.applySignal(active: true, activity: 0.0);
      resumed.advance(const Duration(milliseconds: 50));
      expect(resumed.frameIndex, 21);
      expect(resumed.loopPositionUs, closeTo(1075000, 1e-6));
    });

    test('invalid snapshot values are ignored', () {
      final model = _model(VoiceAvatarId.kelivo)
        ..applySignal(active: true, activity: 0.0)
        ..advance(const Duration(milliseconds: 500));
      expect(model.frameIndex, 10);
      model.restore(
        const VoiceAvatarPlaybackSnapshot(
          loopPositionUs: double.nan,
          bandIndex: 0,
          bandPhaseFrames: 0,
        ),
      );
      expect(model.frameIndex, 10);
      expect(model.loopPositionUs, 500000);
    });
  });

  group('lava lamp activity bands', () {
    VoiceAvatarPlaybackModel lava() => _model(VoiceAvatarId.lavaLamp);

    test('activity selects blue, green, yellow, red in order', () {
      final expected = <double, String>{
        0.05: 'blue',
        0.40: 'green',
        0.60: 'yellow',
        0.80: 'red',
      };
      for (final entry in expected.entries) {
        final model = lava()..applySignal(active: true, activity: entry.key);
        expect(model.currentBand!.label, entry.value, reason: '${entry.key}');
      }
      final profile = voiceAvatarPlaybackProfile(VoiceAvatarId.lavaLamp);
      expect(profile.bands[0].frameCount, 19);
      expect(profile.bands[3].startFrame, 70);
      expect(profile.bands[3].endFrame, 112);
    });

    test('blue window ping-pongs slowly within frames 0..18', () {
      final model = lava()..applySignal(active: true, activity: 0.1);
      expect(model.frameIndex, 0);
      expect(model.rate, 1.0);
      model.advance(const Duration(milliseconds: 1800));
      expect(model.frameIndex, 9);
      model.advance(const Duration(milliseconds: 1800));
      expect(model.frameIndex, 18);
      model.advance(const Duration(milliseconds: 200));
      expect(model.frameIndex, 17, reason: 'ping-pong turns back down');
      for (var i = 0; i < 200; i++) {
        model.advance(const Duration(milliseconds: 200));
        expect(model.frameIndex, inInclusiveRange(0, 18));
      }
    });

    test('hysteresis holds color during sustained fluctuating work', () {
      final model = lava()..applySignal(active: true, activity: 0.85);
      expect(model.currentBand!.label, 'red');
      // Red holds until workload drops below 0.66.
      for (final value in <double>[0.70, 0.66, 0.95, 0.68]) {
        model.applySignal(active: true, activity: value);
        expect(model.currentBand!.label, 'red', reason: '$value');
      }
      model.applySignal(active: true, activity: 0.659);
      expect(model.currentBand!.label, 'yellow');
      // Yellow holds between 0.46 and 0.74.
      for (final value in <double>[0.50, 0.70, 0.73]) {
        model.applySignal(active: true, activity: value);
        expect(model.currentBand!.label, 'yellow', reason: '$value');
      }
      model.applySignal(active: true, activity: 0.74);
      expect(model.currentBand!.label, 'red');
    });

    test('band thresholds use dead bands when moving up and down', () {
      final model = lava();
      model.applySignal(active: true, activity: 0.31);
      expect(model.currentBand!.label, 'blue');
      model.applySignal(active: true, activity: 0.32);
      expect(model.currentBand!.label, 'green');

      model.applySignal(active: true, activity: 0.25);
      expect(model.currentBand!.label, 'green');
      model.applySignal(active: true, activity: 0.239);
      expect(model.currentBand!.label, 'blue');

      model.applySignal(active: true, activity: 0.539);
      expect(model.currentBand!.label, 'green');
      model.applySignal(active: true, activity: 0.54);
      expect(model.currentBand!.label, 'yellow');

      model.applySignal(active: true, activity: 0.47);
      expect(model.currentBand!.label, 'yellow');
      model.applySignal(active: true, activity: 0.459);
      expect(model.currentBand!.label, 'green');

      model.applySignal(active: true, activity: 0.739);
      expect(model.currentBand!.label, 'yellow');
      model.applySignal(active: true, activity: 0.74);
      expect(model.currentBand!.label, 'red');
      model.applySignal(active: true, activity: 0.66);
      expect(model.currentBand!.label, 'red');
      model.applySignal(active: true, activity: 0.659);
      expect(model.currentBand!.label, 'yellow');
    });

    test('moving up enters at the low edge, moving down at the high edge', () {
      final model = lava()..applySignal(active: true, activity: 0.1);
      model.applySignal(active: true, activity: 0.4);
      expect(model.currentBand!.label, 'green');
      expect(model.frameIndex, 28, reason: 'green entered at its start frame');
      model.applySignal(active: true, activity: 0.9);
      expect(model.frameIndex, 70, reason: 'red entered at its start frame');
      model.applySignal(active: true, activity: 0.5);
      expect(model.currentBand!.label, 'yellow');
      expect(model.frameIndex, 59, reason: 'yellow entered at its end frame');
      model.applySignal(active: true, activity: 0.28);
      expect(model.currentBand!.label, 'green');
      expect(model.frameIndex, 46, reason: 'green entered at its end frame');
      model.applySignal(active: true, activity: 0.1);
      expect(model.currentBand!.label, 'blue');
      expect(model.frameIndex, 18, reason: 'blue entered at its end frame');
    });

    test('jumping several bands resolves to the highest matching band', () {
      final model = lava()..applySignal(active: true, activity: 0.05);
      model.applySignal(active: true, activity: 0.95);
      expect(model.currentBand!.label, 'red');
      expect(model.frameIndex, 70);
      model.applySignal(active: true, activity: 0.0);
      expect(model.currentBand!.label, 'blue');
      expect(model.frameIndex, 18);
    });

    test('red heavy work is modestly faster and shows larger blobs', () {
      final profile = voiceAvatarPlaybackProfile(VoiceAvatarId.lavaLamp);
      final blue = profile.bands[0];
      final red = profile.bands[3];
      expect(red.rate, greaterThan(blue.rate));
      expect(red.rate, lessThanOrEqualTo(1.3));
      expect(red.frameCount, greaterThanOrEqualTo(40));
    });

    test('advancing stays inside the active band window', () {
      final model = lava();
      for (final entry in <double, List<int>>{
        0.1: <int>[0, 18],
        0.4: <int>[28, 46],
        0.6: <int>[48, 59],
        0.9: <int>[70, 112],
      }.entries) {
        model.applySignal(active: true, activity: entry.key);
        for (var i = 0; i < 400; i++) {
          model.advance(const Duration(milliseconds: 200));
          expect(
            model.frameIndex,
            inInclusiveRange(entry.value[0], entry.value[1]),
            reason: '${entry.key}',
          );
        }
      }
    });

    test('freeze holds the lava frame and resumes same band position', () {
      final model = lava()..applySignal(active: true, activity: 0.9);
      model.advance(const Duration(milliseconds: 500));
      final frozenFrame = model.frameIndex;
      final frozenPhase = model.bandPhaseFrames;
      model.applySignal(active: false, activity: 0.9);
      model.advance(const Duration(seconds: 30));
      expect(model.frameIndex, frozenFrame);
      expect(model.bandPhaseFrames, frozenPhase);
      model.applySignal(active: true, activity: 0.9);
      expect(model.frameIndex, frozenFrame);
      model.advance(const Duration(milliseconds: 200));
      expect(model.bandPhaseFrames, greaterThan(frozenPhase));
    });

    test('lava snapshot restores band and phase', () {
      final first = lava()..applySignal(active: true, activity: 0.9);
      first.advance(const Duration(milliseconds: 200));
      final snapshot = first.snapshot();
      final frame = first.frameIndex;
      expect(frame, 71);

      final resumed = lava()..restore(snapshot);
      expect(resumed.currentBand!.label, 'red');
      expect(resumed.frameIndex, frame);
      resumed.applySignal(active: true, activity: 0.9);
      resumed.advance(const Duration(milliseconds: 200));
      expect(resumed.frameIndex, 72);
    });
  });

  group('plasma globe filament bands', () {
    VoiceAvatarPlaybackModel plasma() => _model(VoiceAvatarId.plasmaGlobe);

    test('activity selects sparse, medium, dense windows', () {
      for (final entry in <double, String>{
        0.10: 'sparse',
        0.50: 'medium',
        0.90: 'dense',
      }.entries) {
        final model = plasma()..applySignal(active: true, activity: entry.key);
        expect(model.currentBand!.label, entry.value, reason: '${entry.key}');
      }
      expect(plasma().currentBand!.label, 'sparse');
    });

    test('thresholds use hysteresis', () {
      final model = plasma()..applySignal(active: true, activity: 0.1);
      expect(model.currentBand!.label, 'sparse');
      model.applySignal(active: true, activity: 0.29);
      expect(model.currentBand!.label, 'sparse');
      model.applySignal(active: true, activity: 0.30);
      expect(model.currentBand!.label, 'medium');
      model.applySignal(active: true, activity: 0.24);
      expect(model.currentBand!.label, 'medium');
      model.applySignal(active: true, activity: 0.239);
      expect(model.currentBand!.label, 'sparse');
      model.applySignal(active: true, activity: 0.66);
      expect(model.currentBand!.label, 'medium');
      model.applySignal(active: true, activity: 0.67);
      expect(model.currentBand!.label, 'dense');
      model.applySignal(active: true, activity: 0.60);
      expect(model.currentBand!.label, 'dense');
      model.applySignal(active: true, activity: 0.59);
      expect(model.currentBand!.label, 'medium');
    });

    test('dense window shows more filaments and boils faster', () {
      final profile = voiceAvatarPlaybackProfile(VoiceAvatarId.plasmaGlobe);
      expect(profile.bands[0].rate, 1.0);
      expect(profile.bands[2].rate, greaterThan(profile.bands[0].rate));
      // Filament pixel density measured on the approved GIF (see asset test).
      expect(
        profile.bands[2].frameCount,
        greaterThan(profile.bands[0].frameCount),
      );
    });

    test('windows loop forward and stay inside their bounds', () {
      final model = plasma()..applySignal(active: true, activity: 0.9);
      expect(model.currentBand!.label, 'dense');
      expect(model.frameIndex, 8);
      // Dense rate 1.25 at 80ms/frame -> 64ms per source frame.
      model.advance(const Duration(milliseconds: 64));
      expect(model.frameIndex, 9);
      model.advance(const Duration(milliseconds: 64 * 39));
      expect(model.frameIndex, 8, reason: 'dense window wraps forward at 47');
      for (var i = 0; i < 400; i++) {
        model.advance(const Duration(milliseconds: 64));
        expect(model.frameIndex, inInclusiveRange(8, 47));
      }

      model.applySignal(active: true, activity: 0.1);
      expect(model.currentBand!.label, 'sparse');
      expect(model.frameIndex, 56);
      for (var i = 0; i < 100; i++) {
        model.advance(const Duration(milliseconds: 80));
        expect(model.frameIndex, inInclusiveRange(56, 79));
      }
    });

    test('freeze holds plasma frame and resumes', () {
      final model = plasma()..applySignal(active: true, activity: 0.9);
      model.advance(const Duration(milliseconds: 320));
      final frame = model.frameIndex;
      model.applySignal(active: false, activity: 0.9);
      model.advance(const Duration(seconds: 10));
      expect(model.frameIndex, frame);
      model.applySignal(active: true, activity: 0.9);
      model.advance(const Duration(milliseconds: 64));
      expect(model.frameIndex, frame + 1);
    });
  });

  test('sanitize helper matches model uncertainty rules', () {
    expect(sanitizeVoiceAvatarActivity(0.5), 0.5);
    expect(sanitizeVoiceAvatarActivity(2.0), 1.0);
    expect(sanitizeVoiceAvatarActivity(-0.1).isNaN, isTrue);
    expect(sanitizeVoiceAvatarActivity(double.nan).isNaN, isTrue);
    expect(sanitizeVoiceAvatarActivity(double.infinity).isNaN, isTrue);
  });
}
