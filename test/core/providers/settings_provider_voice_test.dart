import 'package:Kelivo/core/database/business_settings_router.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_recording_settings.dart';
import 'package:Kelivo/features/settings/widgets/voice_input_settings_section.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/features/settings/widgets/voice_call_settings_section.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../support/business_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'voice progress preferences default to after-delay 5 s and Kelivo',
    () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      expect(settings.voiceProgressMode, VoiceProgressDisplayMode.afterDelay);
      expect(settings.voiceProgressDelaySeconds, 5);
      expect(settings.voiceAvatarId, 'kelivo');
      expect(
        VoiceAvatarId.fromStorage(settings.voiceAvatarId),
        VoiceAvatarId.kelivo,
      );

      // Keys live in the existing business preference registry.
      expect(
        BusinessKeyRegistry.preferenceKeys,
        containsAll(<String>[
          VoiceProgressSettings.modeKey,
          VoiceProgressSettings.delayKey,
          VoiceProgressSettings.avatarKey,
        ]),
      );
    },
  );

  test('off / always / after-delay and delay persist across reloads', () async {
    final harness = await createBusinessTestHarness();
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    addTearDown(settings.dispose);

    await settings.setVoiceProgressMode(VoiceProgressDisplayMode.off);
    expect(settings.voiceProgressMode, VoiceProgressDisplayMode.off);
    expect(harness.preferences.getString(VoiceProgressSettings.modeKey), 'off');

    await settings.setVoiceProgressMode(VoiceProgressDisplayMode.always);
    expect(
      harness.preferences.getString(VoiceProgressSettings.modeKey),
      'always',
    );

    await settings.setVoiceProgressMode(VoiceProgressDisplayMode.afterDelay);
    expect(
      harness.preferences.getString(VoiceProgressSettings.modeKey),
      'after_delay',
    );

    await settings.setVoiceProgressDelaySeconds(12);
    expect(settings.voiceProgressDelaySeconds, 12);
    expect(harness.preferences.getInt(VoiceProgressSettings.delayKey), 12);

    await settings.setVoiceAvatarId('galaxy');
    expect(settings.voiceAvatarId, 'galaxy');
    expect(settings.voiceAvatarStore.selected, VoiceAvatarId.galaxy);
    expect(
      harness.preferences.getString(VoiceProgressSettings.avatarKey),
      'galaxy',
    );

    // The shared VoiceAvatarStore is the single source of truth: selecting
    // through the picker's store updates the provider and business prefs.
    await settings.voiceAvatarStore.select(VoiceAvatarId.deepseek);
    expect(settings.voiceAvatarId, 'deepseek');
    expect(
      harness.preferences.getString(VoiceProgressSettings.avatarKey),
      'deepseek',
    );
    await settings.setVoiceAvatarId('galaxy');
    expect(
      harness.preferences.getString(VoiceProgressSettings.avatarKey),
      'galaxy',
    );

    // Fresh provider reloads the persisted values.
    final reloaded = SettingsProvider(harness.preferences);
    await reloaded.loaded;
    addTearDown(reloaded.dispose);
    expect(reloaded.voiceProgressMode, VoiceProgressDisplayMode.afterDelay);
    expect(reloaded.voiceProgressDelaySeconds, 12);
    expect(reloaded.voiceAvatarId, 'galaxy');
    expect(
      VoiceAvatarId.fromStorage(reloaded.voiceAvatarId),
      VoiceAvatarId.galaxy,
    );
  });

  test('delay is clamped to 1..30 s and invalid storage falls back', () async {
    final harness = await createBusinessTestHarness(
      initial: const <String, Object?>{
        'voice_progress_mode_v1': 'not-a-mode',
        'voice_progress_delay_v1': 999,
        'voice_avatar_v1': '',
      },
    );
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    addTearDown(settings.dispose);

    expect(settings.voiceProgressMode, VoiceProgressDisplayMode.afterDelay);
    expect(settings.voiceProgressDelaySeconds, 30);
    expect(settings.voiceAvatarId, 'kelivo');

    await settings.setVoiceProgressDelaySeconds(0);
    expect(settings.voiceProgressDelaySeconds, 1);
    await settings.setVoiceProgressDelaySeconds(-5);
    expect(settings.voiceProgressDelaySeconds, 1);
    await settings.setVoiceProgressDelaySeconds(31);
    expect(settings.voiceProgressDelaySeconds, 30);

    await settings.setVoiceAvatarId('   ');
    expect(settings.voiceAvatarId, 'kelivo');
    await settings.setVoiceAvatarId('unknown-avatar');
    expect(
      VoiceAvatarId.fromStorage(settings.voiceAvatarId),
      VoiceAvatarId.kelivo,
    );
  });

  test('every approved avatar id round-trips through storage', () {
    for (final avatar in VoiceAvatarId.values) {
      expect(VoiceAvatarId.fromStorage(avatar.storageName), avatar);
      expect(VoiceAvatarId.fromStorage(avatar.name), avatar);
    }
    expect(VoiceAvatarId.values, hasLength(10));
    expect(VoiceAvatarId.fromStorage(null), VoiceAvatarId.kelivo);
    expect(VoiceAvatarId.fromStorage(''), VoiceAvatarId.kelivo);
    expect(VoiceAvatarId.fromStorage('nope'), VoiceAvatarId.kelivo);
  });

  testWidgets(
    'settings section edits progress mode, adjustable delay and avatar in real preferences',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(411, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
            home: const Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.all(16),
                    sliver: VoiceCallSettingsSection(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Default: After a delay with the 5 s slider visible.
      expect(find.text('Long-task progress'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('voiceProgressDelaySlider')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('voiceProgressDelayValue')))
            .data,
        '5s',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('voiceAvatarSettingValue')))
            .data,
        'Kelivo',
      );

      // Off hides the delay slider and persists.
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(settings.voiceProgressMode, VoiceProgressDisplayMode.off);
      expect(
        harness.preferences.getString(VoiceProgressSettings.modeKey),
        'off',
      );
      expect(
        find.byKey(const ValueKey('voiceProgressDelaySlider')),
        findsNothing,
      );

      // Always shows no delay slider either, and persists.
      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();
      expect(settings.voiceProgressMode, VoiceProgressDisplayMode.always);
      expect(
        harness.preferences.getString(VoiceProgressSettings.modeKey),
        'always',
      );
      expect(
        find.byKey(const ValueKey('voiceProgressDelaySlider')),
        findsNothing,
      );

      // Back to After a delay: slider returns; dragging adjusts and persists.
      await tester.tap(find.text('After a delay'));
      await tester.pumpAndSettle();
      expect(settings.voiceProgressMode, VoiceProgressDisplayMode.afterDelay);
      expect(
        harness.preferences.getString(VoiceProgressSettings.modeKey),
        'after_delay',
      );

      final sliderFinder = find.byKey(
        const ValueKey('voiceProgressDelaySlider'),
      );
      await tester.drag(sliderFinder, const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(settings.voiceProgressDelaySeconds, 30);
      expect(harness.preferences.getInt(VoiceProgressSettings.delayKey), 30);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('voiceProgressDelayValue')))
            .data,
        '30s',
      );

      await tester.drag(sliderFinder, const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(settings.voiceProgressDelaySeconds, 1);
      expect(harness.preferences.getInt(VoiceProgressSettings.delayKey), 1);

      // Programmatic 12 s delay reflects in the UI.
      await settings.setVoiceProgressDelaySeconds(12);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('voiceProgressDelayValue')))
            .data,
        '12s',
      );

      // Avatar picker lists all ten avatars (nine approved + robot) and persists
      // the pick.
      await tester.tap(find.byKey(const ValueKey('voiceAvatarSettingRow')));
      // Live picker previews animate visible tiles, so pumpAndSettle would
      // never settle once visibility callbacks start the avatar tickers.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Full-duplex avatar'), findsOneWidget);
      final dialogScrollable = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Scrollable),
      );
      for (final avatar in VoiceAvatarId.values) {
        final option = find.byKey(ValueKey('voiceAvatarOption-${avatar.name}'));
        await tester.scrollUntilVisible(
          option,
          70,
          scrollable: dialogScrollable,
        );
        expect(option, findsOneWidget, reason: avatar.displayName);
      }
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('voiceAvatarOption-galaxy')),
        -70,
        scrollable: dialogScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('voiceAvatarOption-galaxy')));
      await tester.pumpAndSettle();
      expect(settings.voiceAvatarId, 'galaxy');
      expect(
        harness.preferences.getString(VoiceProgressSettings.avatarKey),
        'galaxy',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('voiceAvatarSettingValue')))
            .data,
        'Galaxy',
      );

      // Reloaded provider observes the same persisted state.
      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      addTearDown(reloaded.dispose);
      expect(reloaded.voiceProgressMode, VoiceProgressDisplayMode.afterDelay);
      expect(reloaded.voiceProgressDelaySeconds, 12);
      expect(reloaded.voiceAvatarId, 'galaxy');
    },
  );

  test(
    'save voice recordings defaults off and persists in business preferences',
    () async {
      final harness = await createBusinessTestHarness();
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      expect(settings.saveVoiceRecordings, isFalse);
      expect(
        harness.preferences.getBool(
          VoiceRecordingSettings.saveVoiceRecordingsKey,
        ),
        isNull,
      );
      expect(
        BusinessKeyRegistry.preferenceKeys,
        contains(VoiceRecordingSettings.saveVoiceRecordingsKey),
      );
      expect(
        BusinessKeyRegistry.localOnlyKeys,
        isNot(contains(VoiceRecordingSettings.saveVoiceRecordingsKey)),
      );

      await settings.setSaveVoiceRecordings(true);
      expect(settings.saveVoiceRecordings, isTrue);
      expect(
        harness.preferences.getBool(
          VoiceRecordingSettings.saveVoiceRecordingsKey,
        ),
        isTrue,
      );

      final reloaded = SettingsProvider(harness.preferences);
      await reloaded.loaded;
      addTearDown(reloaded.dispose);
      expect(reloaded.saveVoiceRecordings, isTrue);

      await reloaded.setSaveVoiceRecordings(false);
      expect(reloaded.saveVoiceRecordings, isFalse);
      expect(
        harness.preferences.getBool(
          VoiceRecordingSettings.saveVoiceRecordingsKey,
        ),
        isFalse,
      );
      final copy = reloaded.copyWith();
      expect(copy.saveVoiceRecordings, reloaded.saveVoiceRecordings);
    },
  );

  testWidgets(
    'voice input settings section shows and toggles the recording switch',
    (tester) async {
      final harness = await createBusinessTestHarness(
        initial: const {VoiceRecordingSettings.saveVoiceRecordingsKey: true},
      );
      final settings = SettingsProvider(harness.preferences);
      await settings.loaded;
      addTearDown(settings.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.all(16),
                    sliver: VoiceInputSettingsSection(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Voice input'), findsOneWidget);
      expect(find.text('Save voice recordings'), findsOneWidget);
      expect(
        find.textContaining('without asking the model again'),
        findsOneWidget,
      );
      final toggle = find.byKey(
        const ValueKey('voiceInputSaveRecordingsSwitch'),
      );
      expect(toggle, findsOneWidget);
      expect(settings.saveVoiceRecordings, isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.saveVoiceRecordings, isFalse);
      expect(
        harness.preferences.getBool(
          VoiceRecordingSettings.saveVoiceRecordingsKey,
        ),
        isFalse,
      );

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.saveVoiceRecordings, isTrue);
      expect(
        harness.preferences.getBool(
          VoiceRecordingSettings.saveVoiceRecordingsKey,
        ),
        isTrue,
      );
    },
  );
}
