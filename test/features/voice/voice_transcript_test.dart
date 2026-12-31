import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_transcript_card.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

Widget _transcriptHost(VoiceCallViewState state) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
    home: Scaffold(
      backgroundColor: const Color(0xFFFCFCFE),
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: 411, child: VoiceTranscriptCard(state: state)),
      ),
    ),
  );
}

String _plainText(WidgetTester tester, Key key) {
  final text = tester.widget<Text>(find.byKey(key));
  return text.textSpan?.toPlainText() ?? text.data ?? '';
}

String _historyText(WidgetTester tester, Key itemKey) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byKey(itemKey), matching: find.byType(Text)).first,
  );
  return text.textSpan?.toPlainText() ?? text.data ?? '';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  testWidgets('collapsed transcript shows the newest message by default', (
    tester,
  ) async {
    useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
    final history = voiceUiTranscriptHistory(6);
    await tester.pumpWidget(
      _transcriptHost(
        voiceUiState(
          state: VoiceCallState.listening,
          transcriptHistory: history,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('voiceTranscriptNewest')), findsOneWidget);
    expect(
      _plainText(tester, const ValueKey('voiceTranscriptNewest')),
      contains(history.last.text),
    );
    // Collapsed: no history list and none of the older utterances are shown.
    expect(
      find.byKey(const ValueKey('voiceTranscriptHistoryScroll')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('voiceTranscriptHistoryItem-0')),
      findsNothing,
    );
    expect(find.textContaining('Spoken utterance 1:'), findsNothing);
    expect(find.byIcon(Lucide.ChevronDown), findsOneWidget);
    expect(find.byIcon(Lucide.ChevronUp), findsNothing);
  });

  testWidgets('live partial transcript takes priority over finalized history', (
    tester,
  ) async {
    useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
    final history = voiceUiTranscriptHistory(3);
    await tester.pumpWidget(
      _transcriptHost(
        voiceUiState(
          state: VoiceCallState.listening,
          partialTranscript: 'live partial words',
          transcriptHistory: history,
        ),
      ),
    );
    await tester.pump();
    final text = _plainText(tester, const ValueKey('voiceTranscriptNewest'));
    expect(text, contains('You: live partial words'));
    expect(text, isNot(contains(history.last.text)));
  });

  testWidgets('empty transcript shows the guidance placeholder', (
    tester,
  ) async {
    useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
    await tester.pumpWidget(
      _transcriptHost(voiceUiState(state: VoiceCallState.listening)),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey('voiceTranscriptPlaceholder')),
      findsOneWidget,
    );
    expect(find.text(VoiceTranscriptCard.placeholder), findsOneWidget);
  });

  testWidgets(
    'expanded transcript lists newest first, is capped at 220 dp and scrolls to older messages',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 800));
      final history = voiceUiTranscriptHistory(10);
      await tester.pumpWidget(
        _transcriptHost(
          voiceUiState(
            state: VoiceCallState.listening,
            transcriptHistory: history,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('voiceCallTranscriptToggle')));
      await tester.pump();

      expect(find.byIcon(Lucide.ChevronUp), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceTranscriptNewest')), findsNothing);
      final scrollFinder = find.byKey(
        const ValueKey('voiceTranscriptHistoryScroll'),
      );
      expect(scrollFinder, findsOneWidget);

      // Height-capped history viewport (<= 220 dp).
      final scrollRect = tester.getRect(scrollFinder);
      expect(scrollRect.height, lessThanOrEqualTo(220 + 0.01));
      expect(scrollRect.height, closeTo(220, 0.01));

      // Newest first.
      final firstItem = _historyText(
        tester,
        const ValueKey('voiceTranscriptHistoryItem-0'),
      );
      final secondItem = _historyText(
        tester,
        const ValueKey('voiceTranscriptHistoryItem-1'),
      );
      expect(firstItem, contains(history.last.text));
      expect(secondItem, contains(history[history.length - 2].text));

      // Internally scrollable to older messages.
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(position.pixels, 0);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(position.pixels, greaterThan(0));

      final oldestItem = find.byKey(
        ValueKey('voiceTranscriptHistoryItem-${history.length - 1}'),
      );
      expect(oldestItem, findsOneWidget);
      expect(
        tester.getRect(oldestItem).bottom,
        lessThanOrEqualTo(scrollRect.bottom + 0.5),
      );
      final oldest = _historyText(
        tester,
        ValueKey('voiceTranscriptHistoryItem-${history.length - 1}'),
      );
      expect(oldest, contains(history.first.text));

      // Collapsing hides the history again and restores the newest line.
      await tester.tap(find.byKey(const ValueKey('voiceCallTranscriptToggle')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('voiceTranscriptHistoryScroll')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('voiceTranscriptNewest')),
        findsOneWidget,
      );
    },
  );
}
