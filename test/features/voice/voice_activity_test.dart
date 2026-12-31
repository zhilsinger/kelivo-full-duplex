import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_activity_card.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

Widget _activityHost(VoiceCallViewState state, {double textScale = 1.0}) {
  // MediaQuery wraps the MaterialApp so dialogs pushed on the Navigator
  // overlay inherit the same text scaling as the card.
  return MediaQuery(
    data: MediaQueryData(
      size: const Size(411, 800),
      textScaler: TextScaler.linear(textScale),
    ),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
      home: Scaffold(
        backgroundColor: const Color(0xFFFCFCFE),
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: 411, child: VoiceActivityCard(state: state)),
        ),
      ),
    ),
  );
}

String _activityRowText(WidgetTester tester, int index) {
  final row = find.byKey(ValueKey('voiceActivityRow-$index'));
  final texts = find.descendant(of: row, matching: find.byType(Text));
  return tester.widgetList<Text>(texts).map((t) => t.data ?? '').join('|');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  testWidgets('collapsed activity shows 3 rows newest first', (tester) async {
    useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
    final events = voiceUiActivityEvents(10); // oldest first
    await tester.pumpWidget(
      _activityHost(
        voiceUiState(state: VoiceCallState.speaking, activities: events),
      ),
    );
    await tester.pump();

    for (var i = 0; i < 3; i++) {
      expect(find.byKey(ValueKey('voiceActivityRow-$i')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('voiceActivityRow-3')), findsNothing);
    expect(find.byKey(const ValueKey('voiceActivityScroll')), findsNothing);

    // Newest event is first, then older ones.
    expect(_activityRowText(tester, 0), contains(events.last.label));
    expect(
      _activityRowText(tester, 1),
      contains(events[events.length - 2].label),
    );
    expect(
      _activityRowText(tester, 2),
      contains(events[events.length - 3].label),
    );
    expect(find.byIcon(Lucide.ChevronDown), findsOneWidget);
  });

  testWidgets(
    'expanded activity shows up to 6 rows, never more, and scrolls internally',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
      final events = voiceUiActivityEvents(10);
      // Larger text makes the 6 rows exceed the 216 dp cap so the internal
      // scroll viewport is proven to scroll.
      await tester.pumpWidget(
        _activityHost(
          voiceUiState(state: VoiceCallState.speaking, activities: events),
          textScale: 1.8,
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voiceCallActivityToggle')));
      await tester.pump();

      expect(find.byIcon(Lucide.ChevronUp), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        expect(find.byKey(ValueKey('voiceActivityRow-$i')), findsOneWidget);
      }
      // Only six rows ever render, even with ten events available.
      expect(find.byKey(const ValueKey('voiceActivityRow-6')), findsNothing);

      final scrollFinder = find.byKey(const ValueKey('voiceActivityScroll'));
      expect(scrollFinder, findsOneWidget);
      final scrollRect = tester.getRect(scrollFinder);
      expect(scrollRect.height, lessThanOrEqualTo(216 + 0.01));
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(position.pixels, greaterThan(0));
      expect(
        tester.getRect(find.byKey(const ValueKey('voiceActivityRow-5'))).bottom,
        lessThanOrEqualTo(scrollRect.bottom + 0.5),
      );

      // Collapsing returns to three rows and hides the scroll area.
      await tester.tap(find.byKey(const ValueKey('voiceCallActivityToggle')));
      await tester.pump();
      expect(find.byKey(const ValueKey('voiceActivityRow-3')), findsNothing);
      expect(find.byKey(const ValueKey('voiceActivityScroll')), findsNothing);
    },
  );

  testWidgets(
    'tapping an activity row opens a compact centered scrollable detail popup',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
      final events = voiceUiActivityEvents(10);
      await tester.pumpWidget(
        _activityHost(
          voiceUiState(state: VoiceCallState.speaking, activities: events),
          textScale: 2.0,
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('voiceActivityRow-0')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('voiceActivityDetailDialog')),
        findsOneWidget,
      );
      final dialogRect = tester.getRect(
        find.byKey(const ValueKey('voiceActivityDetailDialog')),
      );
      expect(dialogRect.width, lessThanOrEqualTo(320 + 0.5));
      expect(dialogRect.height, lessThanOrEqualTo(300 + 0.5));
      expect(dialogRect.center.dx, closeTo(411 / 2, 1));
      expect(dialogRect.center.dy, closeTo(800 / 2, 1));

      // Shows the newest event's label, human description and allowlisted key.
      final newest = events.last;
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('voiceActivityDetailDialog')),
          matching: find.text(newest.label),
        ),
        findsOneWidget,
      );
      expect(find.text(voiceActivityDescription(newest.key)), findsOneWidget);
      expect(find.text('event: ${newest.key}'), findsOneWidget);
      expect(find.textContaining('Observable events only'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('voiceActivityDetailTime')),
        findsOneWidget,
      );

      // The detail body is internally scrollable inside its compact cap.
      final detailScroll = find.byKey(
        const ValueKey('voiceActivityDetailScroll'),
      );
      expect(detailScroll, findsOneWidget);
      final scrollable = find.descendant(
        of: detailScroll,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(position.pixels, greaterThan(0));

      // Close returns to the activity list.
      await tester.tap(find.byKey(const ValueKey('voiceActivityDetailClose')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('voiceActivityDetailDialog')),
        findsNothing,
      );
    },
  );
}
