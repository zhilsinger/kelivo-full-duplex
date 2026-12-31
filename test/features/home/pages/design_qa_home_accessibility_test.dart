import 'package:Kelivo/core/models/quick_phrase.dart';
import 'package:Kelivo/core/providers/quick_phrase_provider.dart';
import 'package:Kelivo/features/home/pages/home_mobile_layout.dart';
import 'package:Kelivo/features/home/pages/home_page.dart';
import 'package:Kelivo/features/home/widgets/new_conversation_empty_state.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/ios_tactile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../support/home_page_test_app.dart';

void main() {
  testWidgets(
    'empty new chat shows greeting, hint and quick phrase that fills the composer',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpHomePage(
        tester,
        home: const HomePage(),
        waitForMessages: false,
        seed: (chat, assistantId) async {},
      );

      expect(find.byType(NewConversationEmptyState), findsOneWidget);
      final emptyElement = tester.element(
        find.byType(NewConversationEmptyState),
      );
      final l10n = AppLocalizations.of(emptyElement)!;
      final hour = DateTime.now().hour;
      final greeting = hour >= 5 && hour < 12
          ? l10n.sideDrawerGreetingMorning
          : hour >= 12 && hour < 14
          ? l10n.sideDrawerGreetingNoon
          : hour >= 14 && hour < 18
          ? l10n.sideDrawerGreetingAfternoon
          : l10n.sideDrawerGreetingEvening;
      expect(find.text(greeting), findsOneWidget);
      expect(find.text(l10n.newChatEmptyStateHint), findsOneWidget);

      final phrases = emptyElement.read<QuickPhraseProvider>();
      await finishHomeIo(
        tester,
        phrases.add(
          const QuickPhrase(
            id: 'qa-chip',
            title: 'QA greeting chip',
            content: 'Hello from the quick phrase chip',
            isGlobal: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('QA greeting chip'), findsOneWidget);
      await tester.tap(find.text('QA greeting chip'));
      await tester.pumpAndSettle();

      final composer = tester.widget<TextField>(find.byType(TextField).first);
      expect(composer.controller?.text, 'Hello from the quick phrase chip');
    },
  );

  testWidgets('temporary chats keep their dedicated empty state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await pumpHomePage(
      tester,
      home: const HomePage(),
      waitForMessages: false,
      seed: (chat, assistantId) async {},
    );

    final l10n = AppLocalizations.of(
      tester.element(find.byType(NewConversationEmptyState)),
    )!;
    final home = tester.widget<HomeMobileScaffold>(
      find.byType(HomeMobileScaffold),
    );
    expect(home.canToggleTemporaryConversation, isTrue);
    await finishHomeIo(tester, home.onToggleTemporaryConversation());
    await tester.pumpAndSettle();

    expect(find.text(l10n.temporaryChatEmptyMessage), findsOneWidget);
    expect(find.byType(NewConversationEmptyState), findsNothing);
    expect(find.text(l10n.newChatEmptyStateHint), findsNothing);
  });

  testWidgets('drawer opener and app bar controls are labeled 48dp targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();

    await pumpHomePage(
      tester,
      home: const HomePage(),
      waitForMessages: false,
      seed: (chat, assistantId) async {},
    );

    final drawerLabel = MaterialLocalizations.of(
      tester.element(find.byType(HomePage)),
    ).openAppDrawerTooltip;
    final drawer = find.byWidgetPredicate(
      (widget) =>
          widget is IosIconButton && widget.semanticLabel == drawerLabel,
    );
    expect(drawer, findsOneWidget);
    final drawerSize = tester.getSize(drawer);
    expect(drawerSize.width, greaterThanOrEqualTo(48));
    expect(drawerSize.height, greaterThanOrEqualTo(48));
    expect(tester.getSemantics(drawer).label, contains(drawerLabel));
    expect(find.bySemanticsLabel(drawerLabel), findsOneWidget);

    final appBarButtons = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(IosIconButton),
    );
    expect(appBarButtons, findsNWidgets(3));
    for (final element in appBarButtons.evaluate()) {
      final size = tester.getSize(find.byWidget(element.widget));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    semantics.dispose();
  });
}
