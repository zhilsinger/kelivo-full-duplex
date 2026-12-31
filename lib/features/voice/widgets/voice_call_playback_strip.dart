import 'package:flutter/material.dart';

import '../../../shared/widgets/tts_floating_player.dart';
import '../theme/voice_call_colors.dart';

/// The call playback strip.
///
/// Reuses [TtsFloatingPlayer.embedded] — the same widget, controls and
/// [TtsProvider] handlers as the global floating player — instead of forking a
/// second player. [onStop] additionally clears Phonon PCM queued in the native
/// AEC bridge (`VoiceSessionController.stopSpeaking`); the provider stop runs
/// first inside the reused player.
///
/// Two layout tunings are available without forking the player:
/// - [pillWidth]/[pillHeight] request the shared player's compact mockup pill
///   footprint (same controls spread evenly across the pill, used by the
///   minimized bar to approach the approved 362 x 35 dp pill);
/// - [scale] uniformly scales the rendered surface (Transform.scale around a
///   fixed footprint) when a proportional enlargement is wanted (full-screen
///   strip). [onDark] re-themes the reused surface for the black minimized bar
///   without changing any control.
class VoiceCallPlaybackStrip extends StatelessWidget {
  const VoiceCallPlaybackStrip({
    super.key,
    required this.onStopSpeaking,
    this.onDark = false,
    this.scale = 1.0,
    this.pillWidth,
    this.pillHeight,
  });

  final Future<void> Function() onStopSpeaking;
  final bool onDark;
  final double scale;

  /// Fixed pill footprint for the compact mockup layout (both must be set).
  final double? pillWidth;
  final double? pillHeight;

  /// Intrinsic footprint of the embedded player surface (6 controls + pill
  /// padding) used to reserve the scaled box.
  static const double baseWidth = 236;
  static const double baseHeight = 40;

  @override
  Widget build(BuildContext context) {
    final fixedPill = pillWidth != null && pillHeight != null;
    Widget player = TtsFloatingPlayer.embedded(
      autoHide: false,
      collapsible: false,
      showReplay: true,
      onStop: onStopSpeaking,
      embeddedPillWidth: pillWidth,
      embeddedPillHeight: pillHeight,
    );
    if (onDark) {
      final base = Theme.of(context);
      player = Theme(
        data: ThemeData(
          brightness: Brightness.dark,
          fontFamily: base.textTheme.bodyMedium?.fontFamily,
          colorScheme: const ColorScheme.dark(
            primary: VoiceCallColors.barCellOn,
            onPrimary: Colors.white,
            primaryContainer: Color(0xFF35507A),
            onPrimaryContainer: Colors.white,
            surface: VoiceCallColors.barPill,
            onSurface: VoiceCallColors.barText,
            surfaceContainerHighest: VoiceCallColors.barPillControl,
            outlineVariant: Color(0xFF3A3B3C),
            shadow: Colors.black,
          ),
        ),
        child: player,
      );
    }
    if (fixedPill || scale == 1.0) return player;
    return SizedBox(
      width: baseWidth * scale,
      height: baseHeight * scale,
      child: Center(
        child: Transform.scale(
          scale: scale,
          child: SizedBox(width: baseWidth, height: baseHeight, child: player),
        ),
      ),
    );
  }
}
