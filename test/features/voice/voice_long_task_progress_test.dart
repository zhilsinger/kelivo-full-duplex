import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/theme/voice_call_colors.dart';
import 'package:Kelivo/features/voice/widgets/voice_long_task_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  group('VoiceLongTaskProgress', () {
    VoiceTimingSnapshot timing({
      Duration elapsed = const Duration(seconds: 25),
      Duration stateElapsed = const Duration(seconds: 25),
      DurationRange? remainingRange = const DurationRange(
        min: Duration(seconds: 10),
        max: Duration(seconds: 14),
      ),
    }) => voiceUiMockupTiming(
      elapsed: elapsed,
      stateElapsed: stateElapsed,
      remainingRange: remainingRange,
    );

    VoiceLongTaskProgress resolve({
      required VoiceCallState state,
      VoiceTimingSnapshot? snapshot,
      VoiceProgressDisplayMode mode = VoiceProgressDisplayMode.always,
      int delaySeconds = 5,
    }) => VoiceLongTaskProgress.resolve(
      state: state,
      timing: snapshot,
      mode: mode,
      delaySeconds: delaySeconds,
    );

    test('shows only while the assistant is working (thinking)', () {
      final snapshot = timing();
      for (final state in VoiceCallState.values) {
        final progress = resolve(state: state, snapshot: snapshot);
        expect(
          progress.visible,
          state == VoiceCallState.thinking,
          reason: state.name,
        );
      }
      // Hidden with no timing snapshot even while thinking.
      expect(
        resolve(state: VoiceCallState.thinking, snapshot: null).visible,
        isFalse,
      );
    });

    test('off mode never shows the indicator', () {
      final progress = resolve(
        state: VoiceCallState.thinking,
        snapshot: timing(),
        mode: VoiceProgressDisplayMode.off,
      );
      expect(progress, same(VoiceLongTaskProgress.hidden));
    });

    test('after-delay waits for the continuous work delay (adjustable)', () {
      // 4 s of work with a 5 s delay: hidden.
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(stateElapsed: const Duration(seconds: 4)),
          mode: VoiceProgressDisplayMode.afterDelay,
          delaySeconds: 5,
        ).visible,
        isFalse,
      );
      // 5 s of work reaches the default delay.
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(stateElapsed: const Duration(seconds: 5)),
          mode: VoiceProgressDisplayMode.afterDelay,
          delaySeconds: 5,
        ).visible,
        isTrue,
      );
      // The delay is adjustable: 12 s delay stays hidden at 11 s.
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(stateElapsed: const Duration(seconds: 11)),
          mode: VoiceProgressDisplayMode.afterDelay,
          delaySeconds: 12,
        ).visible,
        isFalse,
      );
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(stateElapsed: const Duration(seconds: 12)),
          mode: VoiceProgressDisplayMode.afterDelay,
          delaySeconds: 12,
        ).visible,
        isTrue,
      );
      // Delay is clamped to 1..30 s.
      expect(VoiceProgressSettings.clampDelay(0), 1);
      expect(VoiceProgressSettings.clampDelay(99), 30);
      // Total session elapsed does not satisfy the work delay by itself.
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(
            elapsed: const Duration(seconds: 40),
            stateElapsed: const Duration(seconds: 2),
          ),
          mode: VoiceProgressDisplayMode.afterDelay,
          delaySeconds: 5,
        ).visible,
        isFalse,
      );
    });

    test('always mode shows immediately, even with no measured estimate', () {
      final progress = resolve(
        state: VoiceCallState.thinking,
        snapshot: timing(
          elapsed: Duration.zero,
          stateElapsed: Duration.zero,
          remainingRange: null,
        ),
      );
      expect(progress.visible, isTrue);
      expect(progress.hasEstimate, isFalse);
      expect(progress.filledCells, 0);
    });

    test('fills cells from elapsed / (elapsed + measured estimate)', () {
      // Mockup: 25 s elapsed, 12 s estimate => 25/37 * 6 = 4.05 => 4 cells.
      final mockup = resolve(
        state: VoiceCallState.thinking,
        snapshot: timing(),
      );
      expect(mockup.visible, isTrue);
      expect(mockup.estimate, const Duration(seconds: 12));
      expect(mockup.filledCells, 4);
      expect(VoiceLongTaskProgress.cellCount, 6);

      // 10 s elapsed, 10 s estimate => exactly half => 3 cells.
      expect(
        resolve(
          state: VoiceCallState.thinking,
          snapshot: timing(
            elapsed: const Duration(seconds: 10),
            remainingRange: const DurationRange(
              min: Duration(seconds: 8),
              max: Duration(seconds: 12),
            ),
          ),
        ).filledCells,
        3,
      );

      // No measured range: no estimate is invented and no cell is filled.
      final unmeasured = resolve(
        state: VoiceCallState.thinking,
        snapshot: timing(remainingRange: null),
      );
      expect(unmeasured.visible, isTrue);
      expect(unmeasured.hasEstimate, isFalse);
      expect(unmeasured.filledCells, 0);
    });

    test('estimateFrom uses the midpoint of the measured range only', () {
      expect(
        VoiceLongTaskProgress.estimateFrom(
          const DurationRange(
            min: Duration(seconds: 10),
            max: Duration(seconds: 14),
          ),
        ),
        const Duration(seconds: 12),
      );
      expect(VoiceLongTaskProgress.estimateFrom(null), isNull);
      expect(
        VoiceLongTaskProgress.estimateFrom(
          const DurationRange(
            min: Duration(seconds: -1),
            max: Duration(seconds: 5),
          ),
        ),
        isNull,
      );
    });
  });

  group('VoiceLongTaskIndicator widget', () {
    testWidgets('renders six cells, 4 filled for the mockup numbers, EST 12s', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          home: Scaffold(
            body: Center(
              child: VoiceLongTaskIndicator(
                progress: VoiceLongTaskProgress.resolve(
                  state: VoiceCallState.thinking,
                  timing: voiceUiMockupTiming(),
                  mode: VoiceProgressDisplayMode.always,
                  delaySeconds: 5,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final cellsRow = find.byKey(const ValueKey('voiceLongTaskCells'));
      expect(cellsRow, findsOneWidget);
      final cells = tester
          .widgetList<Container>(
            find.descendant(of: cellsRow, matching: find.byType(Container)),
          )
          .toList();
      expect(cells, hasLength(6));
      for (var i = 0; i < cells.length; i++) {
        final decoration = cells[i].decoration! as BoxDecoration;
        expect(
          decoration.color,
          i < 4
              ? VoiceCallColors.progressCellOn
              : VoiceCallColors.progressCellOff,
          reason: 'cell $i',
        );
      }
      expect(find.text('EST 12s'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('never renders an estimate or percentage without one', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
          home: Scaffold(
            body: Center(
              child: VoiceLongTaskIndicator(
                progress: VoiceLongTaskProgress.resolve(
                  state: VoiceCallState.thinking,
                  timing: voiceUiMockupTiming(remainingRange: null),
                  mode: VoiceProgressDisplayMode.always,
                  delaySeconds: 5,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceLongTaskEstimate')), findsNothing);
      expect(find.textContaining('EST'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('hidden progress renders nothing', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: VoiceLongTaskIndicator(
                progress: VoiceLongTaskProgress.hidden,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsNothing);
      expect(find.byKey(const ValueKey('voiceLongTaskEstimate')), findsNothing);
    });
  });

  group('VoiceCallBody header progress', () {
    Future<void> pumpBody(
      WidgetTester tester, {
      required VoiceCallState state,
      required VoiceProgressDisplayMode mode,
      VoiceTimingSnapshot? timing,
      int delaySeconds = 5,
      GlobalKey? evidenceKey,
    }) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 822));
      await tester.pumpWidget(
        voiceUiCallBodyHarness(
          state: voiceUiState(
            state: state,
            timing: timing ?? voiceUiMockupTiming(),
          ),
          actions: VoiceUiActionLog().callActions(),
          tts: VoiceUiFakeTtsProvider(),
          progressMode: mode,
          progressDelaySeconds: delaySeconds,
          evidenceKey: evidenceKey ?? GlobalKey(),
        ),
      );
      await tester.pump();
    }

    void expectNoPercentageText(WidgetTester tester) {
      final texts = tester.widgetList<Text>(find.byType(Text));
      for (final text in texts) {
        final rendered = text.data ?? text.textSpan?.toPlainText() ?? '';
        expect(rendered.contains('%'), isFalse, reason: rendered);
      }
    }

    testWidgets('shows six-cell progress only while working', (tester) async {
      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.always,
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsOneWidget);
      expect(find.text('EST 12s'), findsOneWidget);
      expectNoPercentageText(tester);

      for (final state in const [
        VoiceCallState.listening,
        VoiceCallState.speaking,
        VoiceCallState.paused,
        VoiceCallState.transcribing,
      ]) {
        await pumpBody(
          tester,
          state: state,
          mode: VoiceProgressDisplayMode.always,
        );
        expect(
          find.byKey(const ValueKey('voiceLongTaskCells')),
          findsNothing,
          reason: state.name,
        );
      }
    });

    testWidgets('off hides and after-delay waits before showing', (
      tester,
    ) async {
      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.off,
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsNothing);

      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.afterDelay,
        timing: voiceUiMockupTiming(stateElapsed: const Duration(seconds: 4)),
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsNothing);

      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.afterDelay,
        timing: voiceUiMockupTiming(stateElapsed: const Duration(seconds: 5)),
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsOneWidget);

      // Adjustable delay: 10 s delay hides the 5 s state.
      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.afterDelay,
        timing: voiceUiMockupTiming(stateElapsed: const Duration(seconds: 5)),
        delaySeconds: 10,
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsNothing);

      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.afterDelay,
        timing: voiceUiMockupTiming(stateElapsed: const Duration(seconds: 10)),
        delaySeconds: 10,
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsOneWidget);
    });

    testWidgets('shows cells without EST when the controller has no estimate', (
      tester,
    ) async {
      await pumpBody(
        tester,
        state: VoiceCallState.thinking,
        mode: VoiceProgressDisplayMode.always,
        timing: voiceUiMockupTiming(remainingRange: null, completedTurns: 1),
      );
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceLongTaskEstimate')), findsNothing);
      expect(find.textContaining('EST'), findsNothing);
      expectNoPercentageText(tester);
    });
  });
}
