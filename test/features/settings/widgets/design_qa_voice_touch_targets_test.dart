import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/features/settings/pages/tts_services_page.dart';
import 'package:Kelivo/features/settings/widgets/voice_call_settings_section.dart';
import 'package:Kelivo/features/settings/widgets/voice_service_widgets.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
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

  Widget app(Widget home) => MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: home,
  );

  testWidgets('voice service buttons and desktop section header are 48dp', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VoiceServiceSectionHeader(
                title: 'Text-to-Speech',
                addTooltip: 'Desktop add',
                onAdd: () {},
                desktop: true,
              ),
              VoiceServiceHeaderIconButton(
                icon: Lucide.Settings2,
                tooltip: 'Header settings',
                onTap: () {},
              ),
              VoiceServiceSmallIconButton(
                icon: Lucide.Trash2,
                tooltip: 'Small delete',
                onTap: () {},
              ),
              VoiceServicePageIconButton(
                icon: Lucide.ArrowLeft,
                tooltip: 'Page back',
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(VoiceServiceSectionHeader)).height, 48);
    for (final tooltip in ['Header settings', 'Small delete', 'Page back']) {
      final size = tester.getSize(find.byTooltip(tooltip));
      expect(size.width, greaterThanOrEqualTo(48), reason: tooltip);
      expect(size.height, greaterThanOrEqualTo(48), reason: tooltip);
    }
  });

  testWidgets(
    'Voice Services page and call progress control meet 48dp targets',
    (tester) async {
      tester.view.physicalSize = const Size(390, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = SettingsProvider(createBusinessTestPreferences());
      final tts = TtsProvider(preferences: createBusinessTestPreferences());
      addTearDown(settings.dispose);
      addTearDown(tts.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsProvider>.value(value: settings),
            ChangeNotifierProvider<TtsProvider>.value(value: tts),
          ],
          child: app(const TtsServicesPage()),
        ),
      );
      await tester.pumpAndSettle();

      for (final tooltip in [
        'Back',
        'TTS settings',
        'Add',
        'Test voice',
        'Configure',
      ]) {
        expect(find.byTooltip(tooltip), findsWidgets, reason: tooltip);
        final size = tester.getSize(find.byTooltip(tooltip).first);
        expect(size.width, greaterThanOrEqualTo(48), reason: tooltip);
        expect(size.height, greaterThanOrEqualTo(48), reason: tooltip);
      }

      final progress = find.byKey(const ValueKey('voiceProgressModeControl'));
      expect(progress, findsOneWidget);
      expect(tester.getSize(progress).height, 48);
      expect(find.byType(VoiceCallSettingsSection), findsOneWidget);
    },
  );
}
