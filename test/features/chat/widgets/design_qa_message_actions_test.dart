import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/providers/user_provider.dart';
import 'package:Kelivo/features/chat/widgets/chat_message_widget.dart';
import 'package:Kelivo/features/home/services/ask_user_interaction_service.dart';
import 'package:Kelivo/features/home/services/tool_approval_service.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_tactile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/business_test_harness.dart';

Widget _harness(Widget child) {
  final preferences = createBusinessTestPreferences();
  final settings = SettingsProvider(preferences);
  final tts = TtsProvider(preferences: preferences);
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: tts),
      ChangeNotifierProvider(create: (_) => ToolApprovalService()),
      ChangeNotifierProvider(create: (_) => AskUserInteractionService()),
      ChangeNotifierProvider(
        create: (_) => UserProvider(preferences: preferences),
      ),
      ChangeNotifierProvider(
        create: (_) => AssistantProvider(preferences: preferences),
      ),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 390,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('assistant message actions have labels and 40dp targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    var copies = 0;
    var regenerates = 0;
    var translates = 0;
    var mores = 0;

    await tester.pumpWidget(
      _harness(
        ChatMessageWidget(
          message: ChatMessage(
            id: 'assistant-1',
            role: 'assistant',
            conversationId: 'chat',
            content: 'A short reply.',
          ),
          showTokenStats: false,
          onCopy: () => copies++,
          onRegenerate: () => regenerates++,
          onTranslate: () => translates++,
          onSpeak: () {},
          onMore: () => mores++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final entry in const <String>[
      'Copy',
      'Regenerate',
      'Speak',
      'Translate',
      'More',
    ].map((label) => MapEntry(label, label))) {
      final button = find.byWidgetPredicate(
        (widget) =>
            widget is IosIconButton && widget.semanticLabel == entry.key,
      );
      expect(button, findsOneWidget, reason: entry.key);
      final iosButton = tester.widget<IosIconButton>(button);
      expect(iosButton.minSize, 40);
      final size = tester.getSize(button);
      expect(size.width, greaterThanOrEqualTo(40), reason: entry.key);
      expect(size.height, greaterThanOrEqualTo(40), reason: entry.key);
      expect(tester.getSemantics(button).label, contains(entry.key));
    }

    Future<void> tapAction(String label) async {
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is IosIconButton && widget.semanticLabel == label,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> confirmRegenerate() async {
      expect(find.text('Confirm Regenerate'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Regenerate'));
      await tester.pumpAndSettle();
    }

    await tapAction('Copy');
    await tapAction('Regenerate');
    await confirmRegenerate();
    await tapAction('Translate');
    await tapAction('More');
    expect(copies, 1);
    expect(regenerates, 1);
    expect(translates, 1);
    expect(mores, 1);
    semantics.dispose();
  });

  testWidgets('user message actions have labels and 40dp targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    var copies = 0;
    var resends = 0;
    var edits = 0;
    var mores = 0;

    await tester.pumpWidget(
      _harness(
        ChatMessageWidget(
          message: ChatMessage(
            id: 'user-1',
            role: 'user',
            conversationId: 'chat',
            content: 'A short user message.',
          ),
          showTokenStats: false,
          onCopy: () => copies++,
          onResend: () => resends++,
          onEdit: () => edits++,
          onMore: () => mores++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ['Copy', 'Resend', 'Edit', 'More']) {
      final button = find.byWidgetPredicate(
        (widget) => widget is IosIconButton && widget.semanticLabel == label,
      );
      expect(button, findsOneWidget, reason: label);
      final iosButton = tester.widget<IosIconButton>(button);
      expect(iosButton.minSize, 40);
      final size = tester.getSize(button);
      expect(size.width, greaterThanOrEqualTo(40), reason: label);
      expect(size.height, greaterThanOrEqualTo(40), reason: label);
      expect(tester.getSemantics(button).label, contains(label));
    }

    Future<void> tapAction(String label) async {
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is IosIconButton && widget.semanticLabel == label,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> confirmRegenerate() async {
      expect(find.text('Confirm Regenerate'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Regenerate'));
      await tester.pumpAndSettle();
    }

    await tapAction('Copy');
    await tapAction('Resend');
    await confirmRegenerate();
    await tapAction('Edit');
    await tapAction('More');
    expect(copies, 1);
    expect(resends, 1);
    expect(edits, 1);
    expect(mores, 1);
    semantics.dispose();
  });
}
