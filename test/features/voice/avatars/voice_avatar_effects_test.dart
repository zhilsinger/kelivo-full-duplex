import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

VoiceAvatarModulation _activeMod(
  VoiceAvatarId avatar, {
  required double activity,
  VoiceAvatarDynamics dynamics = VoiceAvatarDynamics.idle,
  Duration advance = const Duration(milliseconds: 320),
}) {
  final model = VoiceAvatarModulationModel(avatar: avatar);
  model.applySignal(active: true, activity: activity, dynamics: dynamics);
  const step = Duration(milliseconds: 16);
  var elapsed = Duration.zero;
  while (elapsed < advance) {
    model.advance(step);
    elapsed += step;
  }
  return model.modulation;
}

Future<Uint8List> _renderEffects(
  VoiceAvatarId avatar,
  VoiceAvatarModulation mod, {
  int size = 96,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  final rect = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
  paintVoiceAvatarEffects(canvas, rect.size, rect, avatar, mod);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<Uint8List> _renderInterruptAck(
  VoiceAvatarModulation mod, {
  int size = 96,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(
    recorder,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
  );
  paintVoiceAvatarInterruptAck(
    canvas,
    Size(size.toDouble(), size.toDouble()),
    mod,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(size, size);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

double _alphaSum(Uint8List rgba) {
  var sum = 0.0;
  for (var i = 3; i < rgba.length; i += 4) {
    sum += rgba[i];
  }
  return sum;
}

int _nonTransparent(Uint8List rgba) {
  var count = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] > 0) count++;
  }
  return count;
}

double _meanAbsDiff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('color pop filter is null at zero/uncertain and active above zero', () {
    expect(voiceAvatarColorPopFilter(0), isNull);
    expect(voiceAvatarColorPopFilter(0.0001), isNull);
    expect(voiceAvatarColorPopFilter(double.nan), isNull);
    expect(voiceAvatarColorPopFilter(-1), isNull);
    expect(voiceAvatarColorPopFilter(0.5), isNotNull);
    expect(voiceAvatarColorPopFilter(2.0), isNotNull);
  });

  testWidgets('idle modulation draws no effects for any avatar', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final avatar in VoiceAvatarId.values) {
        final rgba = await _renderEffects(avatar, VoiceAvatarModulation.idle);
        expect(_nonTransparent(rgba), 0, reason: avatar.name);
      }
    });
  });

  testWidgets('sun flares and halo grow with workload and move over time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final calm = _activeMod(VoiceAvatarId.sun, activity: 0.0);
      final busy = _activeMod(VoiceAvatarId.sun, activity: 1.0);
      final busyLater = _activeMod(
        VoiceAvatarId.sun,
        activity: 1.0,
        advance: const Duration(milliseconds: 640),
      );
      final calmRgba = await _renderEffects(VoiceAvatarId.sun, calm);
      final busyRgba = await _renderEffects(VoiceAvatarId.sun, busy);
      final laterRgba = await _renderEffects(VoiceAvatarId.sun, busyLater);

      expect(busy.sunFlareCount, greaterThan(calm.sunFlareCount));
      expect(_nonTransparent(calmRgba), greaterThan(0));
      expect(_alphaSum(busyRgba), greaterThan(_alphaSum(calmRgba) * 1.15));
      expect(
        _meanAbsDiff(busyRgba, laterRgba),
        greaterThan(0.2),
        reason: 'sun flares must animate with the active clock',
      );
    });
  });

  testWidgets(
    'lotus and coral pollen/bloom render and are timed to the clock',
    (tester) async {
      await tester.runAsync(() async {
        for (final avatar in <VoiceAvatarId>[
          VoiceAvatarId.lavenderLotus,
          VoiceAvatarId.coralBlossom,
        ]) {
          final quiet = _activeMod(
            avatar,
            activity: 0.1,
            advance: const Duration(milliseconds: 160),
          );
          final voiced = _activeMod(
            avatar,
            activity: 0.1,
            dynamics: const VoiceAvatarDynamics(
              voiceLevel: 1.0,
              thinkingLevel: VoiceAvatarThinkingLevel.extreme,
            ),
            advance: const Duration(milliseconds: 160),
          );
          final later = _activeMod(
            avatar,
            activity: 0.1,
            dynamics: const VoiceAvatarDynamics(
              voiceLevel: 1.0,
              thinkingLevel: VoiceAvatarThinkingLevel.extreme,
            ),
            advance: const Duration(milliseconds: 640),
          );
          final quietRgba = await _renderEffects(avatar, quiet);
          final voicedRgba = await _renderEffects(avatar, voiced);
          final laterRgba = await _renderEffects(avatar, later);

          expect(quiet.pollenCount, lessThan(voiced.pollenCount));
          expect(
            _nonTransparent(quietRgba),
            greaterThan(0),
            reason: avatar.name,
          );
          expect(
            _alphaSum(voicedRgba),
            greaterThan(_alphaSum(quietRgba)),
            reason: avatar.name,
          );
          expect(
            _meanAbsDiff(voicedRgba, laterRgba),
            greaterThan(0.1),
            reason: '${avatar.name} pollen should drift over active time',
          );
        }
      });
    },
  );

  testWidgets('every GIF avatar effects layer renders while active', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final avatar in allGifVoiceAvatarSpecs) {
        final mod = _activeMod(
          avatar.id,
          activity: 0.8,
          dynamics: const VoiceAvatarDynamics(
            voiceLevel: 0.7,
            thinkingLevel: VoiceAvatarThinkingLevel.deep,
          ),
        );
        final rgba = await _renderEffects(avatar.id, mod);
        expect(_nonTransparent(rgba), greaterThan(0), reason: avatar.id.name);
      }
    });
  });

  testWidgets('interrupt acknowledgment is a cool, non-angry ripple', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final model = VoiceAvatarModulationModel(avatar: VoiceAvatarId.kelivo);
      model.applySignal(
        active: true,
        activity: 0.5,
        dynamics: const VoiceAvatarDynamics(interruptPulse: 1.0),
      );
      model.advance(const Duration(milliseconds: 120));
      final mod = model.modulation;
      expect(mod.interruptEnergy, greaterThan(0.0));
      final rgba = await _renderInterruptAck(mod);
      expect(_nonTransparent(rgba), greaterThan(0));
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      for (var i = 0; i + 3 < rgba.length; i += 4) {
        final a = rgba[i + 3] / 255.0;
        r += rgba[i] * a;
        g += rgba[i + 1] * a;
        b += rgba[i + 2] * a;
      }
      expect(b, greaterThan(r));
      expect(b, greaterThanOrEqualTo(g));

      // No interruption energy -> nothing drawn.
      final none = await _renderInterruptAck(VoiceAvatarModulation.idle);
      expect(_nonTransparent(none), 0);
    });
  });
}
