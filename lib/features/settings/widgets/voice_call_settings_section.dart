import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/providers/settings_provider.dart';
import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../icons/lucide_adapter.dart';
import '../../../theme/app_font_weights.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../shared/widgets/sliding_segmented_tabs.dart';
import '../../voice/avatars/voice_avatar_ref.dart';

/// Voice Services section for the full-duplex call UI preferences:
/// long-task progress display (Off / Always / After a delay with an adjustable
/// delay) and the selected avatar. Persisted through [SettingsProvider] in the
/// existing business-preferences store.
class VoiceCallSettingsSection extends StatefulWidget {
  const VoiceCallSettingsSection({super.key, this.desktop = false});

  final bool desktop;

  @override
  State<VoiceCallSettingsSection> createState() =>
      _VoiceCallSettingsSectionState();
}

class _VoiceCallSettingsSectionState extends State<VoiceCallSettingsSection> {
  int? _delayDraft;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final settings = context.watch<SettingsProvider>();
    final mode = settings.voiceProgressMode;
    final delay = _delayDraft ?? settings.voiceProgressDelaySeconds;
    final selectedAvatar = VoiceAvatarId.fromStorage(settings.voiceAvatarId);

    final body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Long-task progress',
            style: TextStyle(
              fontSize: 14,
              fontWeight: AppFontWeights.semibold,
              color: cs.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Six-cell progress and an estimate while the assistant works on a '
            'long reply. The estimate only appears after the call has measured '
            'enough turns.',
            style: TextStyle(
              fontSize: 12,
              height: 1.3,
              color: cs.onSurface.withValues(alpha: 0.62),
            ),
          ),
          const SizedBox(height: 10),
          SlidingSegmentedTabs(
            key: const ValueKey('voiceProgressModeControl'),
            compact: true,
            height: 48,
            trackPadding: 4,
            borderRadius: 24,
            fitLabels: true,
            backgroundColor: cs.outlineVariant.withValues(
              alpha: cs.brightness == Brightness.dark ? .08 : .05,
            ),
            tabs: const [
              SegmentedTab(label: 'Off'),
              SegmentedTab(label: 'Always'),
              SegmentedTab(label: 'After a delay'),
            ],
            index: mode.index,
            onChanged: (index) => settings.setVoiceProgressMode(
              VoiceProgressDisplayMode.values[index],
            ),
          ),
          if (mode == VoiceProgressDisplayMode.afterDelay) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  'Delay',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: AppFontWeights.medium,
                    color: cs.onSurface.withValues(alpha: 0.8),
                  ),
                ),
                Expanded(
                  child: Slider(
                    key: const ValueKey('voiceProgressDelaySlider'),
                    value: delay.toDouble(),
                    min: VoiceProgressSettings.minDelaySeconds.toDouble(),
                    max: VoiceProgressSettings.maxDelaySeconds.toDouble(),
                    divisions:
                        VoiceProgressSettings.maxDelaySeconds -
                        VoiceProgressSettings.minDelaySeconds,
                    label: '${delay}s',
                    onChanged: (value) =>
                        setState(() => _delayDraft = value.round()),
                    onChangeEnd: (value) async {
                      setState(() => _delayDraft = null);
                      await settings.setVoiceProgressDelaySeconds(
                        value.round(),
                      );
                    },
                  ),
                ),
                SizedBox(
                  width: 34,
                  child: Text(
                    '${delay}s',
                    key: const ValueKey('voiceProgressDelayValue'),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: AppFontWeights.semibold,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Divider(
            height: 1,
            thickness: 0.6,
            color: cs.outlineVariant.withValues(alpha: 0.24),
          ),
          const SizedBox(height: 6),
          InkWell(
            key: const ValueKey('voiceAvatarSettingRow'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _showAvatarPicker(context, settings, selectedAvatar),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  VoiceAvatarView(
                    avatar: selectedAvatar,
                    // Static preview: never animates in settings.
                    active: false,
                    activity: VoiceAvatarActivity.idle,
                    size: 34,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Selected avatar',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: AppFontWeights.medium,
                            color: cs.onSurface,
                          ),
                        ),
                        Text(
                          'Shown upper-right in the call and in the minimized '
                          'call bar.',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    selectedAvatar.displayName,
                    key: const ValueKey('voiceAvatarSettingValue'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: AppFontWeights.medium,
                      color: cs.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Lucide.ChevronRight,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.5),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (widget.desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 28),
          _header(context, 'Full-duplex voice', first: true),
          const SizedBox(height: 16),
          SectionCard(child: body),
        ],
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _header(context, 'Full-duplex voice', first: false),
        ),
        SliverSectionCard(sliver: SliverToBoxAdapter(child: body)),
      ],
    );
  }

  Widget _header(BuildContext context, String text, {required bool first}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(12, first ? 6 : 18, 12, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: AppFontWeights.semibold,
          color: cs.onSurface.withValues(alpha: 0.8),
        ),
      ),
    );
  }

  Future<void> _showAvatarPicker(
    BuildContext context,
    SettingsProvider settings,
    VoiceAvatarId selected,
  ) async {
    final cs = Theme.of(context).colorScheme;
    final picked = await showDialog<VoiceAvatarId>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: cs.surface,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 32,
            vertical: 32,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340, maxHeight: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Full-duplex avatar',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: AppFontWeights.semibold,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: Icon(Lucide.X, size: 20, color: cs.onSurface),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: VoiceAvatarPicker(
                      selected: selected,
                      onSelected: (avatar) =>
                          Navigator.of(dialogContext).pop(avatar),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && picked != selected) {
      await settings.setVoiceAvatarId(picked.storageName);
    }
  }
}
