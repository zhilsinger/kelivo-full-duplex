import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/desktop/desktop_settings_page.dart';
import 'package:Kelivo/features/settings/pages/settings_page.dart';
import 'package:Kelivo/features/settings/pages/tts_services_page.dart';
import 'package:Kelivo/features/settings/search/settings_search_index.dart';
import 'package:Kelivo/features/settings/widgets/settings_search_entry.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/l10n/app_localizations_en.dart';
import 'package:Kelivo/l10n/app_localizations_zh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ttsChannel = MethodChannel('flutter_tts');
  const audioGlobalChannel = MethodChannel('xyz.luan/audioplayers.global');
  const audioChannel = MethodChannel('xyz.luan/audioplayers');

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ttsChannel, (call) async {
      switch (call.method) {
        case 'getLanguages':
          return const <String>['en-US'];
        case 'getEngines':
          return const <String>['test-tts'];
        case 'isLanguageAvailable':
          return true;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(audioGlobalChannel, (_) async => null);
    messenger.setMockMethodCallHandler(audioChannel, (_) async => null);
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ttsChannel, null);
    messenger.setMockMethodCallHandler(audioGlobalChannel, null);
    messenger.setMockMethodCallHandler(audioChannel, null);
  });

  Widget localizedApp(Widget home) => MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: home,
  );

  testWidgets(
    'mobile settings labels TTS row as Voice Services with subtitle and opens it',
    (tester) async {
      tester.view.physicalSize = const Size(400, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = SettingsProvider(createBusinessTestPreferences());
      final tts = TtsProvider(preferences: createBusinessTestPreferences());
      addTearDown(settings.dispose);
      addTearDown(tts.dispose);
      await settings.loaded;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
            ChangeNotifierProvider<TtsProvider>.value(value: tts),
          ],
          child: localizedApp(const SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Voice Services'), findsOneWidget);
      expect(
        find.text('TTS, speech recognition, full-duplex call'),
        findsOneWidget,
      );
      expect(find.text('TTS'), findsNothing);

      await tester.tap(find.text('Voice Services'));
      await tester.pumpAndSettle();

      expect(find.byType(TtsServicesPage), findsOneWidget);
    },
  );

  testWidgets('desktop settings menu labels TTS entry as Voice Services', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = SettingsProvider(createBusinessTestPreferences());
    addTearDown(settings.dispose);
    await settings.loaded;

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: localizedApp(const Scaffold(body: DesktopSettingsPage())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Voice Services'), findsOneWidget);
    expect(find.text('TTS'), findsNothing);
  });

  test(
    'settings search indexes voice call, avatar, and progress under TTS',
    () {
      for (final candidate in [
        SettingsSearchIndex(AppLocalizationsEn(), platform: TargetPlatform.iOS),
        SettingsSearchIndex(AppLocalizationsZh(), platform: TargetPlatform.iOS),
      ]) {
        for (final query in [
          'avatar',
          'full-duplex',
          'voice call',
          'progress',
          '头像',
          '全双工',
          '语音通话',
        ]) {
          expect(
            candidate
                .search(query)
                .map((entry) => entry.destination)
                .contains(SettingsSearchDestination.tts),
            isTrue,
            reason: query,
          );
        }
        expect(
          candidate.search('voice services').first.destination,
          SettingsSearchDestination.tts,
        );
      }
    },
  );

  testWidgets('settings search list respects the bottom safe area inset', (
    tester,
  ) async {
    const bottomInset = 34.0;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: bottomInset);
    tester.view.viewPadding = const FakeViewPadding(bottom: bottomInset);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      localizedApp(
        Scaffold(
          body: SettingsSearchList(
            onSearch: (_) async {},
            children: [
              for (var i = 0; i < 30; i++)
                SizedBox(height: 56, child: Text('Setting $i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate((widget) => widget is SafeArea && widget.bottom),
      findsOneWidget,
    );
    final listBottom = tester.getBottomRight(find.byType(CustomScrollView)).dy;
    expect(listBottom, lessThanOrEqualTo(844 - bottomInset));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -5000));
    await tester.pumpAndSettle();

    final lastItem = find.text('Setting 29');
    expect(lastItem, findsOneWidget);
    expect(
      tester.getBottomRight(lastItem).dy,
      lessThanOrEqualTo(844 - bottomInset),
    );
    expect(tester.takeException(), isNull);
  });
}
