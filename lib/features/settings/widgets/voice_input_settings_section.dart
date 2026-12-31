import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/ios_settings_rows.dart';
import '../../../shared/widgets/section_card.dart';

/// Voice input settings: keeps the user's transcribed voice input as a local
/// WAV attached to the sent message so it can be replayed from the thread
/// without another model request. Persisted through [SettingsProvider].
class VoiceInputSettingsSection extends StatelessWidget {
  const VoiceInputSettingsSection({super.key, this.desktop = false});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = context.watch<SettingsProvider>();
    final card = SectionCard(
      children: [
        IosSwitchRow(
          key: const ValueKey('voiceInputSaveRecordingsSwitch'),
          label: l10n.voiceRecordingSettingTitle,
          subtitle: l10n.voiceRecordingSettingDescription,
          value: settings.saveVoiceRecordings,
          onChanged: (value) => settings.setSaveVoiceRecordings(value),
        ),
      ],
    );

    if (desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 28),
          IosSectionHeader(
            text: l10n.voiceInputSettingsSectionTitle,
            first: true,
          ),
          const SizedBox(height: 16),
          card,
        ],
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: IosSectionHeader(text: l10n.voiceInputSettingsSectionTitle),
        ),
        SliverSectionCard(sliver: SliverToBoxAdapter(child: card)),
      ],
    );
  }
}
