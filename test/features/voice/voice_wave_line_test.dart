import 'dart:ui' as ui;

import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/core/services/voice/voice_visual_signal.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_visual_scope.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_minimized_call_bar.dart';
import 'package:Kelivo/features/voice/widgets/voice_wave_line.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

class _CountingNotifier extends ValueNotifier<VoiceVisualSignal> {
  _CountingNotifier(super.value);

  int adds = 0;
  int removes = 0;

  @override
  void addListener(VoidCallback listener) {
    adds++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    removes++;
    super.removeListener(listener);
  }
}

VoiceVisualSignal _listening({double mic = 0, double assistant = 0}) {
  return VoiceVisualSignal(
    phase: VoiceVisualPhase.listening,
    micLevel: mic,
    assistantLevel: assistant,
    micLevelCertain: mic > 0,
    assistantLevelCertain: assistant > 0,
    thinkingLevel: VoiceThinkingLevel.none,
    interruptPulse: 0,
  );
}

VoiceVisualSignal _speaking({double assistant = 0}) {
  return VoiceVisualSignal(
    phase: VoiceVisualPhase.speaking,
    micLevel: 0,
    assistantLevel: assistant,
    micLevelCertain: false,
    assistantLevelCertain: assistant > 0,
    thinkingLevel: VoiceThinkingLevel.none,
    interruptPulse: 0,
  );
}

VoiceWavePainter _painter(WidgetTester tester, String variant) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(ValueKey<String>('voiceWaveLinePaint-$variant')),
  );
  return paint.painter! as VoiceWavePainter;
}

Widget _standaloneLine({
  required ValueListenable<VoiceVisualSignal> signal,
  bool disableAnimations = false,
  bool animate = true,
}) {
  final line = SizedBox(
    width: 240,
    child: VoiceWaveLine(
      key: const ValueKey('standaloneWaveLine'),
      signal: signal,
      animate: animate,
    ),
  );
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: line),
      ),
    ),
  );
}

Future<int> _paintedColumnSpan(
  WidgetTester tester, {
  required double amplitude,
  required double progress,
}) async {
  final state = VoiceWaveRenderState()
    ..amplitude = amplitude
    ..phase = 1.3
    ..interruptProgress = progress
    ..variant = VoiceWaveLineVariant.fullScreen;
  final repaint = ChangeNotifier();
  final painter = VoiceWavePainter(
    renderState: state,
    style: VoiceWaveLineStyle.fullScreen,
    repaint: repaint,
  );
  final rows = await tester.runAsync(() async {
    const width = 240;
    const height = 22;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = Colors.white,
    );
    painter.paint(canvas, Size(width.toDouble(), height.toDouble()));
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    final pixels = data!.buffer.asUint8List();
    var minX = width;
    var maxX = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 4;
        final r = pixels[i];
        final g = pixels[i + 1];
        final b = pixels[i + 2];
        if (r < 248 || g < 248 || b < 248) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
        }
      }
    }
    return maxX < 0 ? 0 : maxX - minX + 1;
  });
  repaint.dispose();
  return rows!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  group('full-screen voice line placement', () {
    for (final viewport in const <Size>[
      Size(411, 822),
      Size(360, 640),
      Size(320, 568),
    ]) {
      final label = '${viewport.width.toInt()}x${viewport.height.toInt()}';
      testWidgets(
        'sits under the title, left of the avatar, above status at $label',
        (tester) async {
          useVoiceUiViewport(tester, logicalSize: viewport);
          final tts = VoiceUiFakeTtsProvider();
          final actions = VoiceUiActionLog();
          final signal = ValueNotifier<VoiceVisualSignal>(_listening());
          addTearDown(signal.dispose);
          final state = voiceUiState(
            state: VoiceCallState.listening,
            elapsed: const Duration(seconds: 7),
            timing: voiceUiMockupTiming(
              elapsed: const Duration(seconds: 7),
              currentState: 'listening',
            ),
          );

          await tester.pumpWidget(
            voiceUiCallBodyHarness(
              state: state,
              actions: actions.callActions(),
              tts: tts,
              progressMode: VoiceProgressDisplayMode.always,
              evidenceKey: GlobalKey(),
              logicalSize: viewport,
              mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
              visualSignal: signal,
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          Rect rect(String key) =>
              tester.getRect(find.byKey(ValueKey<String>(key)));

          final minimize = rect('voiceCallMinimize');
          final title = rect('voiceCallTitle');
          final avatar = rect('voiceCallAvatar');
          final status = rect('voiceCallStatusLabel');
          final lineFinder = find.byKey(const ValueKey('voiceCallWaveLine'));
          expect(lineFinder, findsOneWidget);
          final line = tester.getRect(lineFinder);

          final wave = tester.widget<VoiceWaveLine>(lineFinder);
          expect(wave.variant, VoiceWaveLineVariant.fullScreen);
          expect(identical(wave.signal, signal), isTrue);

          // Reference 1000050997.jpg: the line lives in the header left column,
          // below the title, strictly left of the upper-right avatar and above
          // the Listening status block.
          expect(line.left, greaterThanOrEqualTo(minimize.left));
          expect(line.right, lessThanOrEqualTo(avatar.left - 1));
          expect(line.top, greaterThanOrEqualTo(title.bottom));
          expect(line.bottom, lessThanOrEqualTo(avatar.bottom + 0.01));
          expect(line.bottom, lessThanOrEqualTo(status.top));
          expect(line.left, greaterThanOrEqualTo(0));
          expect(line.right, lessThanOrEqualTo(viewport.width));
          expect(line.height, VoiceWaveLineStyle.fullScreen.height);
          expect(line.width, greaterThan(60));

          // Decorative only: never blocks taps.
          expect(
            find.descendant(
              of: lineFinder,
              matching: find.byType(IgnorePointer),
            ),
            findsOneWidget,
          );

          // Avatar scope exposes the live verified signal to avatar widgets.
          final scope = tester
              .element(lineFinder)
              .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
          expect(scope, isNotNull);
          expect(identical(scope!.notifier, signal), isTrue);

          // Calm idle signal keeps the line flat with no energy.
          final painter = _painter(tester, 'fullScreen');
          expect(painter.renderState.amplitude, 0);
          expect(painter.renderState.hasEnergy, isFalse);

          // Existing controls remain tappable with the line mounted.
          await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
          await tester.pump();
          expect(actions.pause, 1);
        },
      );
    }
  });

  group('expanded avatar view voice line', () {
    for (final viewport in const <Size>[
      Size(411, 822),
      Size(360, 640),
      Size(320, 568),
    ]) {
      final label = '${viewport.width.toInt()}x${viewport.height.toInt()}';
      testWidgets('keeps the responsive line above the hero avatar at $label', (
        tester,
      ) async {
        useVoiceUiViewport(tester, logicalSize: viewport);
        final tts = VoiceUiFakeTtsProvider();
        final actions = VoiceUiActionLog();
        final signal = ValueNotifier<VoiceVisualSignal>(_listening());
        addTearDown(signal.dispose);
        final state = voiceUiState(
          state: VoiceCallState.listening,
          elapsed: const Duration(seconds: 7),
        );

        await tester.pumpWidget(
          voiceUiCallBodyHarness(
            state: state,
            actions: actions.callActions(),
            tts: tts,
            progressMode: VoiceProgressDisplayMode.afterDelay,
            progressDelaySeconds: 5,
            evidenceKey: GlobalKey(),
            logicalSize: viewport,
            mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
            visualSignal: signal,
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('voiceCallWaveLine')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('voiceCallWaveLine')), findsNothing);

        final lineFinder = find.byKey(
          const ValueKey('voiceCallExpandedWaveLine'),
        );
        expect(lineFinder, findsOneWidget);
        final wave = tester.widget<VoiceWaveLine>(lineFinder);
        expect(wave.variant, VoiceWaveLineVariant.avatarExpanded);
        expect(identical(wave.signal, signal), isTrue);

        Rect rect(String key) =>
            tester.getRect(find.byKey(ValueKey<String>(key)));
        final line = tester.getRect(lineFinder);
        final hero = rect('voiceCallAvatar');
        final minimize = rect('voiceCallMinimize');
        final title = rect('voiceCallTitle');
        final pause = rect('voiceCallPause');
        final end = rect('voiceCallEnd');

        expect(line.left, greaterThanOrEqualTo(minimize.right));
        expect(line.top, greaterThanOrEqualTo(title.bottom));
        expect(line.bottom, lessThanOrEqualTo(hero.top));
        expect(hero.bottom, lessThanOrEqualTo(pause.top));
        expect(pause.bottom, lessThanOrEqualTo(end.top));
        expect(line.left, greaterThanOrEqualTo(0));
        expect(line.right, lessThanOrEqualTo(viewport.width));
        expect(line.height, VoiceWaveLineStyle.avatarExpanded.height);
        expect(line.width, greaterThan(60));

        // The scope still reaches the expanded hero avatar.
        final scope = tester
            .element(find.byKey(const ValueKey('voiceCallAvatar')))
            .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
        expect(scope, isNotNull);
        expect(identical(scope!.notifier, signal), isTrue);

        // Collapsing restores the full-screen header line.
        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('voiceCallExpandedWaveLine')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('voiceCallWaveLine')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
        await tester.pump();
        expect(actions.pause, 1);
      });
    }
  });

  group('minimized bar background line', () {
    Widget barSurface({
      required VoiceCallViewState state,
      required VoiceCallBarActions actions,
      required VoiceUiFakeTtsProvider tts,
      required ValueListenable<VoiceVisualSignal> signal,
      required Size viewport,
      required VoidCallback onReset,
    }) {
      return voiceUiHarness(
        tts: tts,
        home: MediaQuery(
          data: MediaQueryData(
            size: viewport,
            padding: const EdgeInsets.only(top: 49),
            viewPadding: const EdgeInsets.only(top: 49),
          ),
          child: Scaffold(
            backgroundColor: Colors.white,
            body: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 57, left: 6, right: 6),
                child: VoiceMinimizedCallBar(
                  state: state,
                  actions: actions,
                  avatar: VoiceAvatarId.kelivo,
                  progressMode: VoiceProgressDisplayMode.afterDelay,
                  progressDelaySeconds: 5,
                  visualSignal: signal,
                  onResetPosition: onReset,
                  // ignore: avoid_unnecessary_containers
                  key: const ValueKey('minBarForTest'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('paints behind content/controls and never blocks any tap', (
      tester,
    ) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 914));
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final signal = _CountingNotifier(_listening(mic: 0.7));
      addTearDown(signal.dispose);
      var resets = 0;
      final state = voiceUiState(
        state: VoiceCallState.listening,
        elapsed: const Duration(seconds: 58),
      );

      await tester.pumpWidget(
        barSurface(
          state: state,
          actions: actions.barActions(),
          tts: tts,
          signal: signal,
          viewport: const Size(411, 914),
          onReset: () => resets++,
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.takeException(), isNull);

      Rect rect(String key) =>
          tester.getRect(find.byKey(ValueKey<String>(key)));
      final bar = rect('voiceMinimizedBar');
      final lineFinder = find.byKey(
        const ValueKey('voiceMinimizedBarWaveLine'),
      );
      expect(lineFinder, findsOneWidget);
      final line = tester.getRect(lineFinder);
      final wave = tester.widget<VoiceWaveLine>(lineFinder);
      expect(wave.variant, VoiceWaveLineVariant.minimizedBar);
      expect(identical(wave.signal, signal), isTrue);

      final avatar = rect('voiceBarAvatar');
      final name = rect('voiceBarName');
      final stateRect = rect('voiceBarState');
      final mute = rect('voiceBarMute');
      final speaker = rect('voiceBarSpeaker');
      final expand = rect('voiceBarExpand');
      final end = rect('voiceBarEnd');

      // Line sits inside the black bar over the name/state block, ending
      // before the control circles (reference 1000050999.jpg).
      expect(line.left, greaterThanOrEqualTo(bar.left));
      expect(line.right, lessThanOrEqualTo(bar.right));
      expect(line.top, greaterThanOrEqualTo(bar.top));
      expect(line.bottom, lessThanOrEqualTo(bar.bottom));
      expect(line.left, greaterThanOrEqualTo(avatar.right));
      expect(line.right, lessThanOrEqualTo(mute.left));
      expect(speaker.left, greaterThan(mute.left));
      expect(expand.left, greaterThan(speaker.left));
      expect(end.left, greaterThan(expand.left));
      for (final control in [mute, speaker, expand, end]) {
        expect(control.left, greaterThanOrEqualTo(line.right));
        expect(control.right, lessThanOrEqualTo(bar.right));
      }
      expect(line.height, VoiceWaveLineStyle.minimizedBar.height);
      expect(line.width, greaterThan(60));
      expect(name.left, greaterThanOrEqualTo(line.left - 1));
      expect(name.left, lessThanOrEqualTo(line.right));
      expect(stateRect.left, greaterThanOrEqualTo(line.left - 1));
      expect(stateRect.left, lessThanOrEqualTo(line.right));

      // Z-order: the wave line is the first Stack child (behind the content
      // Column that holds the texts and controls).
      final stack = tester.widget<Stack>(
        find.byKey(const ValueKey('voiceMinimizedBarStack')),
      );
      expect(stack.children, hasLength(2));
      expect(stack.children.first, isA<Positioned>());
      final positioned = stack.children.first as Positioned;
      expect(positioned.child, isA<VoiceWaveLine>());
      expect(stack.children.last, isA<Column>());

      // Hit-test pass-through: the decorative line is inside IgnorePointer.
      expect(
        find.descendant(of: lineFinder, matching: find.byType(IgnorePointer)),
        findsOneWidget,
      );

      // While the line animates, every control's first tap is delivered.
      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.byKey(const ValueKey('voiceBarSpeaker')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
      await tester.pump(const Duration(milliseconds: 20));
      expect(actions.mute, 1);
      expect(actions.speaker, 1);
      expect(actions.expand, 1);
      expect(actions.end, 1);

      // Taps on the line region pass through to the header's reset gesture.
      final lineCenter = tester.getCenter(lineFinder);
      await tester.tapAt(lineCenter);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(lineCenter);
      await tester.pump(const Duration(milliseconds: 400));
      expect(resets, 1);

      // Painter advanced while verified mic energy is present.
      final painter = _painter(tester, 'minimizedBar');
      expect(painter.style.opacity, VoiceWaveLineStyle.minimizedBar.opacity);
      expect(painter.renderState.amplitude, greaterThan(0));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Unmounting while active stops the ticker and releases listeners.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(signal.adds, signal.removes);
    });

    for (final viewport in const <Size>[
      Size(411, 914),
      Size(360, 640),
      Size(320, 568),
    ]) {
      final label = '${viewport.width.toInt()}x${viewport.height.toInt()}';
      testWidgets('line stays inside the bar and controls work at $label', (
        tester,
      ) async {
        useVoiceUiViewport(tester, logicalSize: viewport);
        final tts = VoiceUiFakeTtsProvider();
        final actions = VoiceUiActionLog();
        final signal = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.5));
        addTearDown(signal.dispose);
        final state = voiceUiState(
          state: VoiceCallState.listening,
          elapsed: const Duration(seconds: 3),
        );
        await tester.pumpWidget(
          barSurface(
            state: state,
            actions: actions.barActions(),
            tts: tts,
            signal: signal,
            viewport: viewport,
            onReset: () {},
          ),
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(tester.takeException(), isNull);

        final bar = tester.getRect(
          find.byKey(const ValueKey('voiceMinimizedBar')),
        );
        final line = tester.getRect(
          find.byKey(const ValueKey('voiceMinimizedBarWaveLine')),
        );
        expect(line.left, greaterThanOrEqualTo(bar.left));
        expect(line.right, lessThanOrEqualTo(bar.right));
        expect(line.top, greaterThanOrEqualTo(bar.top));
        expect(line.bottom, lessThanOrEqualTo(bar.bottom));
        expect(line.width, greaterThan(30));

        await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
        await tester.pump(const Duration(milliseconds: 20));
        expect(actions.mute, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
      });
    }
  });

  group('voice line motion contract', () {
    testWidgets('idle is calm, static and ticker-free', (tester) async {
      final signal = ValueNotifier<VoiceVisualSignal>(_listening());
      addTearDown(signal.dispose);
      await tester.pumpWidget(_standaloneLine(signal: signal));
      await tester.pump();

      final painter = _painter(tester, 'fullScreen');
      expect(painter.renderState.amplitude, 0);
      expect(painter.renderState.phase, 0);
      expect(painter.renderState.hasEnergy, isFalse);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pump(const Duration(milliseconds: 500));
      expect(painter.renderState.phase, 0);
      expect(painter.renderState.amplitude, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('user voice drives larger, faster waves than assistant voice', (
      tester,
    ) async {
      final signal = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.8));
      addTearDown(signal.dispose);
      await tester.pumpWidget(_standaloneLine(signal: signal));
      await tester.pump();

      final painter = _painter(tester, 'fullScreen');
      final userAmplitude = painter.renderState.amplitude;
      expect(
        userAmplitude,
        closeTo(0.8 * VoiceWaveLineStyle.fullScreen.maxAmplitude, 1e-9),
      );
      final phaseBefore = painter.renderState.phase;
      await tester.pump(const Duration(milliseconds: 100));
      final userDelta = painter.renderState.phase - phaseBefore;
      expect(userDelta, greaterThan(0.3));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      final assistantSignal = ValueNotifier<VoiceVisualSignal>(
        _speaking(assistant: 0.8),
      );
      addTearDown(assistantSignal.dispose);
      await tester.pumpWidget(_standaloneLine(signal: assistantSignal));
      await tester.pump();
      final assistantPainter = _painter(tester, 'fullScreen');
      final assistantAmplitude = assistantPainter.renderState.amplitude;
      expect(
        assistantAmplitude,
        closeTo(
          0.8 *
              VoiceWaveLineStyle.fullScreen.maxAmplitude *
              VoiceWaveLineStyle.fullScreen.assistantGain,
          1e-9,
        ),
      );
      // Still animated, but visibly gentler than full-scale user speech.
      expect(assistantAmplitude, greaterThan(0));
      expect(assistantAmplitude, lessThan(userAmplitude * 0.65));
      final assistantBefore = assistantPainter.renderState.phase;
      await tester.pump(const Duration(milliseconds: 100));
      final assistantDelta =
          assistantPainter.renderState.phase - assistantBefore;
      expect(assistantDelta, greaterThan(0));
      expect(assistantDelta, lessThan(userDelta));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('interruption is a brief non-angry contraction then settles', (
      tester,
    ) async {
      final signal = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.7));
      addTearDown(signal.dispose);
      await tester.pumpWidget(_standaloneLine(signal: signal));
      await tester.pump();
      final painter = _painter(tester, 'fullScreen');
      final baseAmplitude = painter.renderState.amplitude;
      expect(baseAmplitude, greaterThan(0));
      expect(painter.renderState.interruptProgress, 0);

      signal.value = signal.value.copyWith(interruptPulse: 1);
      await tester.pump();
      expect(painter.renderState.interruptProgress, 0);

      await tester.pump(const Duration(milliseconds: 150));
      final progress = painter.renderState.interruptProgress;
      expect(progress, greaterThan(0.15));
      expect(progress, lessThan(0.45));
      // During the reaction the painted wave contracts inward: its horizontal
      // pixel span shrinks versus the same amplitude with no interruption.
      final calmSpan = await _paintedColumnSpan(
        tester,
        amplitude: baseAmplitude,
        progress: 0,
      );
      final reactionSpan = await _paintedColumnSpan(
        tester,
        amplitude: baseAmplitude,
        progress: progress,
      );
      expect(reactionSpan, greaterThan(120));
      expect(reactionSpan, lessThan(calmSpan));

      // After the reaction window the pulse is done; no re-trigger.
      await tester.pump(const Duration(milliseconds: 700));
      expect(painter.renderState.interruptProgress, 0);
      expect(painter.renderState.amplitude, closeTo(baseAmplitude, 0.01));
      await tester.pump(const Duration(milliseconds: 200));
      expect(painter.renderState.interruptProgress, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('painter palette stays blue/cyan/white, never angry red', (
      tester,
    ) async {
      final state = VoiceWaveRenderState()
        ..amplitude = VoiceWaveLineStyle.fullScreen.maxAmplitude
        ..phase = 1.3
        ..interruptProgress = 0.4
        ..variant = VoiceWaveLineVariant.fullScreen;
      final repaint = ChangeNotifier();
      addTearDown(repaint.dispose);
      final painter = VoiceWavePainter(
        renderState: state,
        style: VoiceWaveLineStyle.fullScreen,
        repaint: repaint,
      );

      final pixels = await tester.runAsync(() async {
        const width = 240;
        const height = 22;
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        // White background so anti-aliased edge pixels are judged correctly.
        canvas.drawRect(
          Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
          Paint()..color = Colors.white,
        );
        painter.paint(canvas, Size(width.toDouble(), height.toDouble()));
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, height);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      });
      expect(pixels, isNotNull);

      var blueCyanPixels = 0;
      var angryRedPixels = 0;
      for (var i = 0; i < pixels!.length; i += 4) {
        final r = pixels[i];
        final g = pixels[i + 1];
        final b = pixels[i + 2];
        final a = pixels[i + 3];
        if (a == 0) continue;
        // Cool blue/cyan/white family: blue channel dominates red.
        if (b > r + 30 && b >= g - 10) blueCyanPixels++;
        // Angry red alarm: red clearly dominates both green and blue.
        if (r > g + 40 && r > b + 40) angryRedPixels++;
      }
      expect(blueCyanPixels, greaterThan(30));
      expect(angryRedPixels, 0);
    });

    testWidgets(
      'thinking alone holds calm; verified voice then drives the line',
      (tester) async {
        final signal = ValueNotifier<VoiceVisualSignal>(
          const VoiceVisualSignal(
            phase: VoiceVisualPhase.thinking,
            micLevel: 0,
            assistantLevel: 0,
            micLevelCertain: false,
            assistantLevelCertain: false,
            thinkingLevel: VoiceThinkingLevel.extreme,
            interruptPulse: 0,
          ),
        );
        addTearDown(signal.dispose);
        await tester.pumpWidget(_standaloneLine(signal: signal));
        await tester.pump();
        final painter = _painter(tester, 'fullScreen');
        expect(painter.renderState.amplitude, 0);
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pump(const Duration(milliseconds: 400));
        expect(painter.renderState.phase, 0);

        signal.value = signal.value.copyWith(
          micLevel: 0.6,
          micLevelCertain: true,
        );
        await tester.pump();
        expect(painter.renderState.amplitude, greaterThan(0));
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 80));
        expect(painter.renderState.phase, greaterThan(0));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets('paused/uncertain signal holds calm without fake motion', (
      tester,
    ) async {
      final signal = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.7));
      addTearDown(signal.dispose);
      await tester.pumpWidget(_standaloneLine(signal: signal));
      await tester.pump();
      final painter = _painter(tester, 'fullScreen');
      expect(painter.renderState.amplitude, greaterThan(0));

      // Pause hides stale levels (inactive phase): line returns to calm.
      signal.value = const VoiceVisualSignal(
        phase: VoiceVisualPhase.paused,
        micLevel: 0.7,
        assistantLevel: 0.2,
        micLevelCertain: true,
        assistantLevelCertain: true,
        thinkingLevel: VoiceThinkingLevel.none,
        interruptPulse: 0,
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(painter.renderState.amplitude, 0);
      expect(tester.binding.transientCallbackCount, 0);
      final heldPhase = painter.renderState.phase;
      await tester.pump(const Duration(milliseconds: 400));
      expect(painter.renderState.phase, heldPhase);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('reduced motion and animate:false freeze the calm line', (
      tester,
    ) async {
      final signal = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.8));
      addTearDown(signal.dispose);
      await tester.pumpWidget(
        _standaloneLine(signal: signal, disableAnimations: true),
      );
      await tester.pump();
      final painter = _painter(tester, 'fullScreen');
      expect(painter.renderState.amplitude, 0);
      expect(painter.renderState.reduceMotion, isTrue);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(painter.renderState.phase, 0);

      signal.value = signal.value.copyWith(interruptPulse: 1);
      await tester.pump(const Duration(milliseconds: 120));
      expect(painter.renderState.interruptProgress, 0);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final signal2 = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.8));
      addTearDown(signal2.dispose);
      await tester.pumpWidget(_standaloneLine(signal: signal2, animate: false));
      await tester.pump();
      expect(_painter(tester, 'fullScreen').renderState.amplitude, 0);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });

  group('voice line lifecycle and scope', () {
    testWidgets('call body lines start/stop tickers and release listeners', (
      tester,
    ) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 822));
      final tts = VoiceUiFakeTtsProvider();
      final signal = _CountingNotifier(_listening(mic: 0.6));
      addTearDown(signal.dispose);
      final state = voiceUiState(
        state: VoiceCallState.listening,
        elapsed: const Duration(seconds: 5),
      );

      await tester.pumpWidget(
        voiceUiCallBodyHarness(
          state: state,
          actions: VoiceUiActionLog().callActions(),
          tts: tts,
          progressMode: VoiceProgressDisplayMode.always,
          evidenceKey: GlobalKey(),
          visualSignal: signal,
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Toggling to expanded replaces the full line and keeps animating.
      await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('voiceCallExpandedWaveLine')),
        findsOneWidget,
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.takeException(), isNull);

      // Unmounting while active cancels the ticker and removes listeners.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(signal.adds, greaterThan(0));
      expect(signal.adds, signal.removes);

      // Signal arrives after unmount: nothing listens or crashes.
      signal.value = _listening(mic: 0.9);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('scope lookup is null outside and live inside', (tester) async {
      final notifier = ValueNotifier<VoiceVisualSignal>(_listening(mic: 0.4));
      addTearDown(notifier.dispose);

      VoiceAvatarVisualFrame? outsideFrame;
      VoiceVisualSignal? scopeSignal;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              outsideFrame = VoiceAvatarVisualScope.maybeFrameOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(outsideFrame, isNull);

      VoiceAvatarVisualFrame? insideFrame;
      await tester.pumpWidget(
        MaterialApp(
          home: VoiceAvatarVisualScope(
            signal: notifier,
            child: Builder(
              builder: (context) {
                insideFrame = VoiceAvatarVisualScope.maybeFrameOf(context);
                scopeSignal = VoiceAvatarVisualScope.maybeSignalOf(
                  context,
                )?.value;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      expect(scopeSignal, notifier.value);
      expect(insideFrame, isNotNull);
      expect(insideFrame!.active, isTrue);
      expect(insideFrame!.listening, isTrue);
      expect(insideFrame!.speaking, isFalse);
      expect(insideFrame!.micLevel, closeTo(0.4, 1e-9));
      expect(insideFrame!.energy, closeTo(0.4, 1e-9));

      // Notifies dependents on verified signal change.
      notifier.value = VoiceVisualSignal(
        phase: VoiceVisualPhase.speaking,
        micLevel: 0,
        assistantLevel: 0.5,
        micLevelCertain: false,
        assistantLevelCertain: true,
        thinkingLevel: VoiceThinkingLevel.none,
        interruptPulse: 2,
      );
      await tester.pump();
      expect(insideFrame, isNotNull);
      expect(insideFrame!.speaking, isTrue);
      expect(insideFrame!.listening, isFalse);
      expect(
        insideFrame!.energy,
        closeTo(0.5 * VoiceAvatarVisualFrame.assistantGain, 1e-9),
      );
      expect(insideFrame!.interruptPulse, 2);
    });

    testWidgets('silent/uncertain signal maps to the calm silent frame', (
      tester,
    ) async {
      VoiceAvatarVisualFrame? frame;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              frame = VoiceAvatarVisualScope.frameOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(frame, const VoiceAvatarVisualFrame.silent());
      expect(frame!.active, isFalse);
      expect(frame!.energy, 0);
      expect(frame!.thinkingLevel, VoiceThinkingLevel.none);

      final inactive = VoiceAvatarVisualFrame.fromSignal(
        const VoiceVisualSignal(
          phase: VoiceVisualPhase.paused,
          micLevel: 0.9,
          assistantLevel: 0.9,
          micLevelCertain: true,
          assistantLevelCertain: true,
          thinkingLevel: VoiceThinkingLevel.extreme,
          interruptPulse: 3,
        ),
      );
      expect(inactive.active, isFalse);
      expect(inactive.micLevel, 0);
      expect(inactive.assistantLevel, 0);
      expect(inactive.thinkingLevel, VoiceThinkingLevel.none);
      expect(inactive.energy, 0);
      // Interrupt pulse count is preserved for rising-edge detection.
      expect(inactive.interruptPulse, 3);
    });
  });
}
