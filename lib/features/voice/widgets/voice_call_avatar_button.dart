import 'package:flutter/material.dart';

import '../avatars/voice_avatar_ref.dart';

/// Tappable selected avatar for the full-screen full-duplex call page.
///
/// Two footprints share this one control:
/// - normal layout: an upper-right hero slot ([headerSize] dp square) beside
///   the title and long-task progress;
/// - expanded layout: the avatar fills the main available space (`hero: true`)
///   and the transcript / timing / activity cards are hidden.
///
/// Tapping toggles between the two layouts without touching call, audio or
/// avatar state: the verified `active`/`activity` signal is passed straight
/// through to [VoiceAvatarView], so freeze/resume and activity semantics are
/// unchanged and the shared position store keeps the animation continuous
/// across the layout switch. Tooltip + button/toggled semantics expose the
/// action to accessibility services.
class VoiceCallAvatarButton extends StatelessWidget {
  const VoiceCallAvatarButton({
    super.key,
    required this.avatar,
    required this.active,
    required this.activity,
    required this.expanded,
    required this.onToggle,
    required this.size,
    this.hero = false,
  });

  /// Normal-layout upper-right hero slot (dp). Substantially larger than the
  /// previous 36 dp slot while leaving minimize, progress/EST, echo status
  /// and the playback controls usable at 320/360/411 dp widths.
  static const double headerSize = 88;

  final VoiceAvatarId avatar;
  final bool active;
  final double activity;
  final bool expanded;
  final VoidCallback onToggle;
  final double size;
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final name = voiceAvatarSpec(avatar).displayName;
    return Tooltip(
      message: expanded ? 'Collapse avatar view' : 'Expand avatar view',
      child: Semantics(
        key: const ValueKey('voiceCallAvatarSemantics'),
        container: true,
        button: true,
        image: true,
        toggled: expanded,
        label: '$name voice avatar',
        hint: expanded
            ? 'Tap to collapse the avatar view'
            : 'Tap to expand the avatar view',
        child: InkWell(
          key: const ValueKey('voiceCallAvatarTap'),
          onTap: onToggle,
          borderRadius: BorderRadius.circular(hero ? 28 : 20),
          child: ExcludeSemantics(
            child: VoiceAvatarView(
              key: const ValueKey('voiceCallAvatar'),
              avatar: avatar,
              active: active,
              activity: activity,
              size: size,
            ),
          ),
        ),
      ),
    );
  }
}
