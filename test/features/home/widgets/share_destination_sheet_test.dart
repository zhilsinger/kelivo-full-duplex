import '../../../support/business_test_harness.dart';
import '../../../support/provider_notice_fixtures.dart';
import 'package:provider/provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/features/home/widgets/share_destination_sheet.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('search targets an existing conversation and returns its id', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => SettingsProvider(createBusinessTestPreferences()),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await showShareDestinationSheet(
                    context,
                    conversations: [
                      Conversation(id: 'research', title: 'Research'),
                      Conversation(id: 'code', title: 'Code review'),
                    ],
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'code');
    await tester.pump();
    expect(find.text('Research'), findsNothing);
    await tester.tap(find.text('Code review'));
    await tester.pumpAndSettle();
    expect(selected, 'code');
    expect(tester.takeException(), isNull);
  });

  testWidgets('dirty notice titles display the localized fallback', (
    tester,
  ) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => SettingsProvider(createBusinessTestPreferences()),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showShareDestinationSheet(
                  context,
                  conversations: [
                    Conversation(id: 'dirty', title: seanAiQuotaNoticeMarkdown),
                    Conversation(id: 'valid', title: 'Research'),
                  ],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('免费体验次数'), findsNothing);
    expect(find.text(l10n.titleForLocale), findsOneWidget);
    expect(find.text('Research'), findsOneWidget);

    // Searching the notice text must not surface the dirty conversation.
    await tester.enterText(find.byType(TextField), '免费体验');
    await tester.pump();
    expect(find.text(l10n.titleForLocale), findsNothing);
    expect(find.text('Research'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
