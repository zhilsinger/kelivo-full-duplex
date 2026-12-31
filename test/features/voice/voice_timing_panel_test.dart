import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_format.dart';
import 'package:Kelivo/features/voice/widgets/voice_timing_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

Widget _timingHost(VoiceCallViewState state) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
    home: Scaffold(
      backgroundColor: const Color(0xFFFCFCFE),
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: 411, child: VoiceTimingCard(state: state)),
      ),
    ),
  );
}

List<Expanded> _barSegments(WidgetTester tester) {
  return tester
      .widgetList<Expanded>(
        find.descendant(
          of: find.byKey(const ValueKey('voiceTimingBar')),
          matching: find.byType(Expanded),
        ),
      )
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  test('formatting helpers match the panel copy', () {
    expect(formatClock(const Duration(seconds: 25)), '00:25');
    expect(formatClock(const Duration(seconds: 65)), '01:05');
    expect(formatEstimateSeconds(const Duration(seconds: 12)), '12s');
    expect(formatSeconds(const Duration(milliseconds: 5600)), '5.6s');
    expect(formatSeconds(const Duration(milliseconds: 2000)), '2.0s');
    expect(formatSeconds(Duration.zero), '0s');
  });

  testWidgets(
    'timing panel shows elapsed, measured estimate, chips and a proportional bar',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
      await tester.pumpWidget(
        _timingHost(
          voiceUiState(
            state: VoiceCallState.thinking,
            timing: voiceUiMockupTiming(),
            completedTurns: 3,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Timing'), findsOneWidget);
      expect(find.text('Elapsed 00:25'), findsOneWidget);
      expect(find.text('Estimated remaining: 12s'), findsOneWidget);
      expect(find.text('Listening 5.6s'), findsOneWidget);
      expect(find.text('Thinking 2.0s'), findsOneWidget);
      expect(find.text('Speaking 7.4s'), findsOneWidget);

      // The proportional bar is visible (10 dp tall) and its segments use the
      // measured durations as flex.
      final barFinder = find.byKey(const ValueKey('voiceTimingBar'));
      expect(barFinder, findsOneWidget);
      final barRect = tester.getRect(barFinder);
      expect(barRect.height, closeTo(10, 0.01));
      expect(barRect.width, greaterThan(300));
      final segments = _barSegments(tester);
      expect(segments.map((segment) => segment.flex).toList(), [
        5600,
        2000,
        7400,
      ]);

      // Rendered segment widths are proportional to measured durations only.
      final segmentWidths = <double>[];
      for (final segment in segments) {
        final box = find.descendant(
          of: find.byWidget(segment),
          matching: find.byType(ColoredBox),
        );
        final rect = tester.getRect(box);
        expect(rect.height, closeTo(10, 0.01));
        segmentWidths.add(rect.width);
      }
      final total = segmentWidths.reduce((a, b) => a + b);
      expect(total, closeTo(barRect.width, 0.5));
      expect(segmentWidths[0] / total, closeTo(5600 / 15000, 0.005));
      expect(segmentWidths[1] / total, closeTo(2000 / 15000, 0.005));
      expect(segmentWidths[2] / total, closeTo(7400 / 15000, 0.005));
    },
  );

  testWidgets(
    'timing panel is preserved while working, speaking and listening',
    (tester) async {
      for (final state in const [
        VoiceCallState.thinking,
        VoiceCallState.speaking,
        VoiceCallState.listening,
      ]) {
        useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
        await tester.pumpWidget(
          _timingHost(
            voiceUiState(
              state: state,
              elapsed: const Duration(seconds: 25),
              timing: voiceUiMockupTiming(currentState: state.name),
              completedTurns: 3,
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Timing'), findsOneWidget, reason: state.name);
        expect(find.text('Elapsed 00:25'), findsOneWidget, reason: state.name);
        expect(
          find.text('Estimated remaining: 12s'),
          findsOneWidget,
          reason: state.name,
        );
        expect(
          find.byKey(const ValueKey('voiceTimingBar')),
          findsOneWidget,
          reason: state.name,
        );
      }
    },
  );

  testWidgets(
    'timing panel estimates honestly before 3 measured turns and invents no segments',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
      await tester.pumpWidget(
        _timingHost(
          voiceUiState(
            state: VoiceCallState.listening,
            timing: voiceUiMockupTiming(
              remainingRange: null,
              measured: const <String, Duration>{},
              completedTurns: 0,
            ),
            completedTurns: 0,
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text('Estimated remaining: Estimating (needs 3 measured turns)'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('voiceTimingBar')), findsNothing);
      expect(find.textContaining('Listening '), findsNothing);
      expect(find.textContaining('Thinking '), findsNothing);
      expect(find.textContaining('Speaking '), findsNothing);
    },
  );

  testWidgets('bar segments come from measured durations only', (tester) async {
    useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
    await tester.pumpWidget(
      _timingHost(
        voiceUiState(
          state: VoiceCallState.speaking,
          timing: voiceUiMockupTiming(
            measured: const <String, Duration>{
              'listening': Duration(seconds: 3),
              'speaking': Duration(seconds: 1),
            },
            remainingRange: const DurationRange(
              min: Duration(seconds: 10),
              max: Duration(seconds: 14),
            ),
            completedTurns: 4,
          ),
          completedTurns: 4,
        ),
      ),
    );
    await tester.pump();

    // The measured estimate still renders.
    expect(find.text('Estimated remaining: 12s'), findsOneWidget);
    // No Thinking measurement exists, so no Thinking segment is invented.
    expect(find.textContaining('Thinking '), findsNothing);
    expect(find.text('Listening 3.0s'), findsOneWidget);
    expect(find.text('Speaking 1.0s'), findsOneWidget);
    expect(_barSegments(tester).map((segment) => segment.flex).toList(), [
      3000,
      1000,
    ]);
  });
}
