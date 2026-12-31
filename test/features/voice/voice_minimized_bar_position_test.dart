import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_minimized_bar_position.dart';
import 'package:Kelivo/features/voice/widgets/voice_minimized_call_bar.dart';
import 'package:Kelivo/shared/widgets/tts_floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

const ValueKey<String> _barKey = ValueKey('voiceMinimizedBar');

VoiceCallViewState _barState() => voiceUiState(
  state: VoiceCallState.thinking,
  elapsed: const Duration(minutes: 3, seconds: 5),
  timing: voiceUiMockupTiming(),
  completedTurns: 3,
);

void _configureView(
  WidgetTester tester, {
  required Size size,
  EdgeInsets padding = const EdgeInsets.only(top: 24, bottom: 16),
  double bottomInset = 0,
}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  _setPadding(tester, padding);
  tester.view.viewInsets = FakeViewPadding(bottom: bottomInset);
  addTearDown(tester.view.reset);
}

void _setPadding(WidgetTester tester, EdgeInsets padding) {
  final viewPadding = FakeViewPadding(
    left: padding.left,
    top: padding.top,
    right: padding.right,
    bottom: padding.bottom,
  );
  tester.view.padding = viewPadding;
  tester.view.viewPadding = viewPadding;
}

Future<void> _pumpBar(
  WidgetTester tester, {
  required VoiceMinimizedBarPositionController controller,
  required VoiceUiFakeTtsProvider tts,
  required VoiceUiActionLog actions,
}) async {
  await tester.pumpWidget(
    voiceUiHarness(
      tts: tts,
      home: Material(
        color: Colors.white,
        child: Stack(
          children: [
            const Positioned.fill(
              child: ColoredBox(
                key: ValueKey('fakeChatBackdrop'),
                color: Color(0xFFFFFFFF),
              ),
            ),
            VoiceMinimizedBarPositioner(
              controller: controller,
              child: VoiceMinimizedCallBar(
                key: const ValueKey('movableCallBar'),
                state: _barState(),
                actions: actions.barActions(),
                avatar: VoiceAvatarId.kelivo,
                progressMode: VoiceProgressDisplayMode.always,
                progressDelaySeconds: 5,
                onResetPosition: controller.reset,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

Rect _barRect(WidgetTester tester) => tester.getRect(find.byKey(_barKey));

Future<void> _dragBarFromHeader(WidgetTester tester, Offset delta) async {
  final bar = _barRect(tester);
  // The avatar / header info sits in the non-control drag region. Use an
  // explicit gesture so the slop-consuming move is separate from `delta` and
  // the bar moves by exactly `delta`; flush the header double-tap tracker's
  // short countdown timer afterwards.
  final gesture = await tester.startGesture(
    Offset(bar.left + 30, bar.top + 30),
  );
  await gesture.moveBy(const Offset(0, kDragSlopDefault));
  await tester.pump();
  await gesture.moveBy(delta);
  await tester.pump();
  await gesture.up();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);
  tearDown(() => TtsFloatingPlayer.suppressed.value = false);

  for (final width in const [411.0, 360.0, 320.0]) {
    testWidgets(
      'movable bar defaults to the standard position at ${width.toInt()} dp',
      (tester) async {
        _configureView(tester, size: Size(width, 822));
        final controller = VoiceMinimizedBarPositionController();
        final tts = VoiceUiFakeTtsProvider();
        final actions = VoiceUiActionLog();
        addTearDown(controller.dispose);
        await _pumpBar(
          tester,
          controller: controller,
          tts: tts,
          actions: actions,
        );

        expect(tester.takeException(), isNull);
        final rect = _barRect(tester);
        // Standard placement: 6 dp side margins below the app bar, with the
        // simulated 24 dp status-bar safe inset (24 + 56 + 8 = 88).
        expect(rect.left, closeTo(6, 0.01));
        expect(rect.top, closeTo(88, 0.01));
        expect(rect.width, closeTo(width - 12, 0.01));
        expect(
          rect.height,
          closeTo(VoiceMinimizedCallBar.heightForWidth(width - 12), 0.05),
        );
        expect(controller.dragOffset, Offset.zero);
        // The bar is inside the safe area, clear of the bottom inset/margin.
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(rect.bottom, lessThanOrEqualTo(822 - 16 - 8));

        // Playback pill stays inside the bar at every phone width.
        final pill = tester.getRect(
          find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        );
        expect(pill.left, greaterThanOrEqualTo(rect.left));
        expect(pill.right, lessThanOrEqualTo(rect.right));
      },
    );
  }

  testWidgets('drag moves the bar and controls still tap after the drag', (
    tester,
  ) async {
    _configureView(tester, size: const Size(411, 822));
    final controller = VoiceMinimizedBarPositionController();
    final tts = VoiceUiFakeTtsProvider();
    final actions = VoiceUiActionLog();
    addTearDown(controller.dispose);
    await _pumpBar(tester, controller: controller, tts: tts, actions: actions);

    final initial = _barRect(tester);
    await _dragBarFromHeader(tester, const Offset(0, 120));
    final moved = _barRect(tester);
    expect(moved.left, closeTo(initial.left, 0.01));
    expect(moved.top, closeTo(initial.top + 120, 1));
    expect(controller.dragOffset.dy, closeTo(120, 1));
    // Dragging never fires a control callback.
    expect(actions.mute, 0);
    expect(actions.speaker, 0);
    expect(actions.expand, 0);
    expect(actions.end, 0);
    expect(tts.stopCount, 0);

    // Every bar control still responds immediately to a tap after a drag.
    await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
    await tester.tap(find.byKey(const ValueKey('voiceBarSpeaker')));
    await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
    await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
    await tester.pump();
    expect(actions.mute, 1);
    expect(actions.speaker, 1);
    expect(actions.expand, 1);
    expect(actions.end, 1);

    await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
    await tester.pump();
    expect(tts.stopCount, 1);
    expect(actions.stopSpeaking, 1);

    await tester.tap(find.byKey(const ValueKey('ttsControlPlayPause')));
    await tester.pump();
    expect(tts.playPauseCount, 1);

    // A drag that starts on a control moves the bar instead of tapping it.
    final muteCenter = tester.getCenter(
      find.byKey(const ValueKey('voiceBarMute')),
    );
    final gesture = await tester.startGesture(muteCenter);
    await gesture.moveBy(const Offset(0, kDragSlopDefault));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.mute, 1, reason: 'drag must not trigger the mute tap');
    final movedAgain = _barRect(tester);
    expect(movedAgain.top, greaterThan(moved.top));

    // A normal tap immediately afterward still works.
    await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
    await tester.pump();
    expect(actions.mute, 2);
  });

  for (final width in const [411.0, 360.0, 320.0]) {
    testWidgets('movable bar clamps to safe bounds at ${width.toInt()} dp', (
      tester,
    ) async {
      const padding = EdgeInsets.only(top: 24, bottom: 16);
      _configureView(tester, size: Size(width, 822), padding: padding);
      final controller = VoiceMinimizedBarPositionController();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      addTearDown(controller.dispose);
      await _pumpBar(
        tester,
        controller: controller,
        tts: tts,
        actions: actions,
      );

      // Drag far past the top-left: clamps to the safe-area boundary.
      await _dragBarFromHeader(tester, const Offset(-900, -900));
      var rect = _barRect(tester);
      expect(rect.left, closeTo(padding.left, 0.01));
      expect(rect.top, closeTo(padding.top, 0.01));
      expect(rect.right, lessThanOrEqualTo(width));
      expect(rect.bottom, lessThanOrEqualTo(822));

      // Drag far past the bottom-right: clamps to screen bounds + bottom
      // inset/margin.
      await _dragBarFromHeader(tester, const Offset(900, 900));
      rect = _barRect(tester);
      final barHeight = VoiceMinimizedCallBar.heightForWidth(width - 12);
      expect(rect.right, closeTo(width - padding.right, 0.01));
      expect(
        rect.bottom,
        closeTo(822 - padding.bottom - 8, 0.01),
        reason: 'bottom inset + 8 dp margin kept',
      );
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(padding.top));
      expect(rect.height, closeTo(barHeight, 0.05));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'rotation clamps into new safe bounds, shrinks for side insets, and restores portrait placement',
    (tester) async {
      const portraitPadding = EdgeInsets.only(top: 24, bottom: 16);
      _configureView(
        tester,
        size: const Size(411, 822),
        padding: portraitPadding,
      );
      final controller = VoiceMinimizedBarPositionController();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      addTearDown(controller.dispose);
      await _pumpBar(
        tester,
        controller: controller,
        tts: tts,
        actions: actions,
      );

      final initial = _barRect(tester);
      await _dragBarFromHeader(tester, const Offset(0, 300));
      final moved = _barRect(tester);
      expect(moved.top, closeTo(initial.top + 300, 1));
      final savedOffset = controller.dragOffset;

      // Rotate to landscape with a side notch safe area (44 dp each side).
      const landscapePadding = EdgeInsets.only(left: 44, right: 44, bottom: 16);
      tester.view.physicalSize = const Size(822, 411);
      _setPadding(tester, landscapePadding);
      await tester.pump();

      var rotated = _barRect(tester);
      expect(tester.takeException(), isNull);
      expect(rotated.width, closeTo(822 - 12 - 88, 0.01));
      expect(rotated.left, greaterThanOrEqualTo(landscapePadding.left));
      expect(rotated.right, lessThanOrEqualTo(822 - landscapePadding.right));
      expect(rotated.top, greaterThanOrEqualTo(0));
      expect(
        rotated.bottom,
        lessThanOrEqualTo(411 - landscapePadding.bottom - 8),
      );
      // Clamping on rotation does not discard the stored placement.
      expect(controller.dragOffset, savedOffset);

      // Rotate back to portrait: the original placement is restored.
      tester.view.physicalSize = const Size(411, 822);
      _setPadding(tester, portraitPadding);
      await tester.pump();
      final restored = _barRect(tester);
      expect(restored.left, closeTo(moved.left, 0.01));
      expect(restored.top, closeTo(moved.top, 0.01));
      expect(restored.width, closeTo(moved.width, 0.01));
    },
  );

  testWidgets('keyboard bottom inset clamps the bar above the keyboard', (
    tester,
  ) async {
    _configureView(tester, size: const Size(411, 822));
    final controller = VoiceMinimizedBarPositionController();
    final tts = VoiceUiFakeTtsProvider();
    final actions = VoiceUiActionLog();
    addTearDown(controller.dispose);
    await _pumpBar(tester, controller: controller, tts: tts, actions: actions);

    // Keyboard opens: bottom safe padding is consumed and viewInsets rises.
    tester.view.padding = const FakeViewPadding(top: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    await _dragBarFromHeader(tester, const Offset(0, 700));
    final rect = _barRect(tester);
    expect(rect.bottom, closeTo(822 - 300 - 8, 0.01));
    expect(rect.top, greaterThanOrEqualTo(24));
    expect(rect.right, lessThanOrEqualTo(411));
  });

  testWidgets(
    'double-tap on the non-control header resets to standard; control taps do not reset',
    (tester) async {
      _configureView(tester, size: const Size(411, 822));
      final controller = VoiceMinimizedBarPositionController();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      addTearDown(controller.dispose);
      await _pumpBar(
        tester,
        controller: controller,
        tts: tts,
        actions: actions,
      );

      final initial = _barRect(tester);
      await _dragBarFromHeader(tester, const Offset(0, 150));
      expect(_barRect(tester).top, greaterThan(initial.top + 100));

      // Double-tapping the mute button taps it twice and does not reset.
      final mute = find.byKey(const ValueKey('voiceBarMute'));
      await tester.tap(mute);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(mute);
      await tester.pump();
      expect(actions.mute, 2);
      expect(_barRect(tester).top, greaterThan(initial.top + 100));

      // Double-tapping the header info resets the bar to standard position.
      final avatar = find.byKey(const ValueKey('voiceBarAvatar'));
      await tester.tap(avatar);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(avatar);
      await tester.pump();
      final reset = _barRect(tester);
      expect(reset.left, closeTo(initial.left, 0.01));
      expect(reset.top, closeTo(initial.top, 0.01));
      expect(controller.dragOffset, Offset.zero);

      // Controls still work right after the reset.
      await tester.tap(mute);
      await tester.pump(const Duration(milliseconds: 400));
      expect(actions.mute, 3);
    },
  );
}
