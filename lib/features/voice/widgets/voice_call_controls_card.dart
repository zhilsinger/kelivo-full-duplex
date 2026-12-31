import 'package:flutter/material.dart';

import '../../../icons/lucide_adapter.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_call_card.dart';
import 'voice_call_playback_strip.dart';

/// Controls card: playback strip first, then equal-sized evenly spaced
/// Pause / Mute / Speaker controls wired to the existing engine functions
/// (pause, microphone mute, speaker mute).
class VoiceCallControlsCard extends StatelessWidget {
  const VoiceCallControlsCard({
    super.key,
    required this.state,
    required this.actions,
  });

  final VoiceCallViewState state;
  final VoiceCallActions actions;

  static const double controlHeight = 38;
  static const double controlGap = 10;

  @override
  Widget build(BuildContext context) {
    return VoiceCallCard(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 54,
            child: Center(
              // Scale down only when the card is narrower than the approved
              // pill footprint (small phones); never forks the reused player.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: VoiceCallPlaybackStrip(
                  onStopSpeaking: actions.onStopSpeaking,
                  scale: 1.2,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _CallControlButton(
                  key: const ValueKey('voiceCallPause'),
                  icon: state.isPaused ? Lucide.Play : Lucide.Pause,
                  label: state.isPaused ? 'Resume' : 'Pause',
                  selected: state.isPaused,
                  tooltip: state.isPaused ? 'Resume call' : 'Pause call',
                  onPressed: actions.onPause,
                ),
              ),
              const SizedBox(width: controlGap),
              Expanded(
                child: _CallControlButton(
                  key: const ValueKey('voiceCallMute'),
                  icon: state.isMuted ? Lucide.MicOff : Lucide.Mic,
                  label: state.isMuted ? 'Unmute' : 'Mute',
                  selected: state.isMuted,
                  tooltip: state.isMuted
                      ? 'Unmute microphone'
                      : 'Mute microphone',
                  onPressed: actions.onMute,
                ),
              ),
              const SizedBox(width: controlGap),
              Expanded(
                child: _CallControlButton(
                  key: const ValueKey('voiceCallSpeaker'),
                  icon: state.isSpeakerMuted ? Lucide.VolumeX : Lucide.Volume2,
                  label: 'Speaker',
                  selected: state.isSpeakerMuted,
                  tooltip: state.isSpeakerMuted ? 'Speaker on' : 'Speaker off',
                  onPressed: actions.onSpeaker,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CallControlButton extends StatelessWidget {
  const _CallControlButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: VoiceCallColors.controlOutline,
          backgroundColor: selected
              ? VoiceCallColors.controlSelectedBackground
              : VoiceCallColors.card,
          side: const BorderSide(
            color: VoiceCallColors.controlOutline,
            width: 1.2,
          ),
          shape: const StadiumBorder(),
          minimumSize: const Size.fromHeight(
            VoiceCallControlsCard.controlHeight,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: VoiceCallColors.controlOutline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
