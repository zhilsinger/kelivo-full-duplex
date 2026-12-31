import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<VoiceAvatarAnimator> _loadedAnimator(
  WidgetTester tester,
  VoiceAvatarId id,
) async {
  final animator = await tester.runAsync(() async {
    final value = VoiceAvatarAnimator(
      avatar: id,
      frameSource: GifVoiceAvatarFrameSource(avatar: id),
      positionStore: VoiceAvatarPositionStore(),
    );
    await value.start();
    return value;
  });
  return animator!;
}

Future<int> _nonTransparentPixels(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 1));
  final data = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  image!.dispose();
  final bytes = data!;
  var opaque = 0;
  for (var i = 0; i < bytes.lengthInBytes; i += 4) {
    if (bytes.getUint8(i + 3) > 0) opaque++;
  }
  return opaque;
}

void main() {
  testWidgets('real approved Kelivo GIF paints through VoiceAvatarView', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    final animator = await _loadedAnimator(tester, VoiceAvatarId.kelivo);
    addTearDown(animator.dispose);
    expect(animator.isReady, isTrue);
    expect(animator.image!.width, 320);

    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: key,
              child: VoiceAvatarView(
                avatar: VoiceAvatarId.kelivo,
                active: false,
                size: 96,
                debugAnimator: animator,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(await _nonTransparentPixels(tester, key), 96 * 96);
  });

  testWidgets('real approved lava lamp paints its slim frame in the slot', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    final animator = await _loadedAnimator(tester, VoiceAvatarId.lavaLamp);
    addTearDown(animator.dispose);

    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: key,
              child: VoiceAvatarView(
                avatar: VoiceAvatarId.lavaLamp,
                active: false,
                size: 120,
                debugAnimator: animator,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Stable square slot; lava artwork paints its narrow 2/3-width frame
    // (80x120) centered inside the 120x120 footprint.
    expect(tester.getSize(find.byType(VoiceAvatarView)), const Size(120, 120));
    expect(await _nonTransparentPixels(tester, key), closeTo(80 * 120, 40));
  });

  testWidgets('real GIF decoder advances, freezes, and resumes via animator', (
    tester,
  ) async {
    final animator = await _loadedAnimator(tester, VoiceAvatarId.kelivo);
    addTearDown(animator.dispose);
    expect(animator.presentedFrameIndex, 0);

    animator.applySignal(active: true, activity: 0.0);
    await tester.runAsync(() async {
      animator.advance(const Duration(milliseconds: 150)); // frame 3 at 1x
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(animator.presentedFrameIndex, 3);

    animator.applySignal(active: false, activity: 0.0);
    await tester.runAsync(() async {
      animator.advance(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(animator.presentedFrameIndex, 3);
    expect(animator.isHolding, isTrue);

    animator.applySignal(active: true, activity: 0.0);
    await tester.runAsync(() async {
      animator.advance(const Duration(milliseconds: 50)); // frame 4
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(animator.presentedFrameIndex, 4);
  });
}
