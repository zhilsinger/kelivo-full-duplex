import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('GIF source presents, seeks, wraps, and cancels exactly', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final source = GifVoiceAvatarFrameSource(avatar: VoiceAvatarId.kelivo);
      addTearDown(source.dispose);
      expect(source.isReady, isFalse);
      expect(source.currentFrameIndex, -1);

      await source.load();
      expect(source.isReady, isTrue);
      expect(source.currentFrameIndex, 0);
      expect(source.frameCount, 96);
      expect(source.currentImage!.width, 320);
      expect(source.currentImage!.height, 320);

      expect(await source.moveToFrame(5), isTrue);
      expect(source.currentFrameIndex, 5);
      expect(source.currentImage!.width, 320);

      expect(await source.moveToFrame(5), isTrue);
      expect(source.currentFrameIndex, 5);

      expect(await source.moveToFrame(10), isTrue);
      expect(source.currentFrameIndex, 10);

      // Backwards seek restarts the GIF codec and presents the exact frame.
      expect(await source.moveToFrame(2), isTrue);
      expect(source.currentFrameIndex, 2);

      // Forward to the last frame, then wrap to frame 0.
      expect(await source.moveToFrame(95), isTrue);
      expect(source.currentFrameIndex, 95);
      expect(await source.moveToFrame(0), isTrue);
      expect(source.currentFrameIndex, 0);

      // Out-of-range requests are rejected without changing the frame.
      expect(await source.moveToFrame(-1), isFalse);
      expect(await source.moveToFrame(96), isFalse);
      expect(source.currentFrameIndex, 0);

      // A cancelled seek never replaces the presented frame.
      expect(
        await source.moveToFrame(20, shouldContinue: () => false),
        isFalse,
      );
      expect(source.currentFrameIndex, 0);

      var checks = 0;
      expect(
        await source.moveToFrame(20, shouldContinue: () => ++checks <= 3),
        isFalse,
      );
      expect(source.currentFrameIndex, 0);
      // Decoding can resume forward from a partially completed seek.
      expect(await source.moveToFrame(5), isTrue);
      expect(source.currentFrameIndex, 5);
    });
  });

  testWidgets('Earth source handles the 640-frame approved loop', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final source = GifVoiceAvatarFrameSource(avatar: VoiceAvatarId.earth);
      addTearDown(source.dispose);
      await source.load();
      expect(source.currentFrameIndex, 0);
      expect(source.currentImage!.width, 256);
      expect(source.currentImage!.height, 256);
      expect(await source.moveToFrame(639), isTrue);
      expect(source.currentFrameIndex, 639);
      expect(await source.moveToFrame(0), isTrue);
      expect(source.currentFrameIndex, 0);
    });
  });

  testWidgets('load failure is captured instead of thrown', (tester) async {
    await tester.runAsync(() async {
      final source = GifVoiceAvatarFrameSource(
        avatar: VoiceAvatarId.sun,
        assetLoader: (key) async => throw StateError('missing $key'),
      );
      addTearDown(source.dispose);
      await source.load();
      expect(source.isReady, isFalse);
      expect(source.currentFrameIndex, -1);
      expect(source.lastError, isA<StateError>());
      expect(await source.moveToFrame(0), isFalse);
    });
  });

  testWidgets('dispose releases frames and ignores later requests', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final source = GifVoiceAvatarFrameSource(avatar: VoiceAvatarId.sun);
      await source.load();
      expect(source.isReady, isTrue);
      source.dispose();
      expect(source.isReady, isFalse);
      expect(source.currentImage, isNull);
      expect(source.currentFrameIndex, -1);
      expect(await source.moveToFrame(1), isFalse);
    });
  });

  testWidgets('loader receives the registered asset path', (tester) async {
    await tester.runAsync(() async {
      final loadedKeys = <String>[];
      final bytes = await rootBundle.load('assets/avatars/sun.gif');
      final source = GifVoiceAvatarFrameSource(
        avatar: VoiceAvatarId.sun,
        assetLoader: (key) async {
          loadedKeys.add(key);
          return bytes;
        },
      );
      addTearDown(source.dispose);
      await source.load();
      expect(loadedKeys, <String>['assets/avatars/sun.gif']);
      expect(source.isReady, isTrue);
      expect(source.currentImage!.width, 360);
    });
  });

  test('frame source type exposes frames through the abstract interface', () {
    final source = GifVoiceAvatarFrameSource(avatar: VoiceAvatarId.galaxy);
    expect(source, isA<VoiceAvatarFrameSource>());
    expect(source.frameCount, 128);
    source.dispose();
  });
}
