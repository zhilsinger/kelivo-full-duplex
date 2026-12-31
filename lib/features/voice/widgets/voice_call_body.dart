import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../core/services/voice/voice_session_controller.dart';
import '../../../core/services/voice/voice_visual_signal.dart';
import '../../../icons/lucide_adapter.dart';
import '../avatars/voice_avatar_ref.dart';
import '../avatars/voice_avatar_visual_scope.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_activity_card.dart';
import 'voice_call_avatar_button.dart';
import 'voice_call_controls_card.dart';
import 'voice_format.dart';
import 'voice_long_task_indicator.dart';
import 'voice_timing_card.dart';
import 'voice_transcript_card.dart';
import 'voice_wave_line.dart';

/// Approved white full-screen call layout.
///
/// Pure presentation over [VoiceCallViewState] + [VoiceCallActions]:
/// - normal layout: header with inward diagonal arrows (minimize, keeps the
///   session) upper-left, title + long-task six-cell indicator, and the
///   selected tappable avatar as an upper-right hero (~88 dp); status block;
///   controls card (playback strip first, then equal Pause / Mute / Speaker);
///   Transcript, Timing, Activity cards; centered End pinned at the bottom;
/// - expanded avatar layout (toggled by tapping the avatar): the avatar fills
///   the main available space, with only the header (minimize/title/progress),
///   the reused call controls and End around it.
///
/// Both layouts are pure presentation: toggling never touches the call,
/// audio or avatar selection/activity state.
class VoiceCallBody extends StatefulWidget {
  const VoiceCallBody({
    super.key,
    required this.state,
    required this.actions,
    required this.avatar,
    required this.progressMode,
    required this.progressDelaySeconds,
    this.visualSignal,
  });

  final VoiceCallViewState state;
  final VoiceCallActions actions;
  final VoiceAvatarId avatar;
  final VoiceProgressDisplayMode progressMode;
  final int progressDelaySeconds;

  /// Verified voice-visual signal (mic/assistant levels, phase, interruption
  /// pulse, thinking depth). When null the wave line stays calm and avatars
  /// receive no scope (baseline behaviour unchanged).
  final ValueListenable<VoiceVisualSignal>? visualSignal;

  @override
  State<VoiceCallBody> createState() => _VoiceCallBodyState();
}

class _VoiceCallBodyState extends State<VoiceCallBody> {
  bool _avatarExpanded = false;

  void _toggleAvatar() {
    setState(() {
      _avatarExpanded = !_avatarExpanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final actions = widget.actions;
    final progress = state.longTaskProgress(
      mode: widget.progressMode,
      delaySeconds: widget.progressDelaySeconds,
    );
    final body = Material(
      color: VoiceCallColors.background,
      child: SafeArea(
        child: _avatarExpanded
            ? _buildExpandedLayout(state, actions, progress)
            : _buildFullLayout(state, actions, progress),
      ),
    );
    final signal = widget.visualSignal;
    if (signal == null) return body;
    // Expose the verified signal to avatar widgets (voice-reactive avatar /
    // robot work) without changing VoiceAvatarView's existing constructor.
    return VoiceAvatarVisualScope(signal: signal, child: body);
  }

  Widget _buildFullLayout(
    VoiceCallViewState state,
    VoiceCallActions actions,
    VoiceLongTaskProgress progress,
  ) {
    return Column(
      key: const ValueKey('voiceCallFullLayout'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 14, 0),
          child: _Header(
            state: state,
            actions: actions,
            avatar: widget.avatar,
            progress: progress,
            showAvatar: true,
            avatarExpanded: false,
            onToggleAvatar: _toggleAvatar,
            signal: widget.visualSignal,
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('voiceCallScroll'),
            padding: const EdgeInsets.fromLTRB(15, 4, 15, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _StatusBlock(state: state),
                const SizedBox(height: 8),
                VoiceCallControlsCard(state: state, actions: actions),
                const SizedBox(height: 12),
                VoiceTranscriptCard(state: state),
                const SizedBox(height: 10),
                VoiceTimingCard(state: state),
                const SizedBox(height: 8),
                VoiceActivityCard(state: state),
                if (state.error != null &&
                    state.state == VoiceCallState.error) ...[
                  const SizedBox(height: 12),
                  _ErrorBlock(message: state.error!, onRetry: actions.onRetry),
                ],
              ],
            ),
          ),
        ),
        _EndBar(onEnd: actions.onEnd),
      ],
    );
  }

  Widget _buildExpandedLayout(
    VoiceCallViewState state,
    VoiceCallActions actions,
    VoiceLongTaskProgress progress,
  ) {
    return Column(
      key: const ValueKey('voiceCallExpandedLayout'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 14, 0),
          child: _Header(
            state: state,
            actions: actions,
            avatar: widget.avatar,
            progress: progress,
            showAvatar: false,
            avatarExpanded: true,
            onToggleAvatar: _toggleAvatar,
            signal: widget.visualSignal,
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 8, 15, 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final side = math.min(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                if (!side.isFinite || side <= 0) {
                  return const SizedBox.shrink();
                }
                return Center(
                  child: VoiceCallAvatarButton(
                    avatar: widget.avatar,
                    active: state.avatarActive,
                    activity: state.avatarActivity,
                    expanded: true,
                    onToggle: _toggleAvatar,
                    size: side,
                    hero: true,
                  ),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(15, 0, 15, 4),
          child: VoiceCallControlsCard(state: state, actions: actions),
        ),
        _EndBar(onEnd: actions.onEnd),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.state,
    required this.actions,
    required this.avatar,
    required this.progress,
    required this.showAvatar,
    required this.avatarExpanded,
    required this.onToggleAvatar,
    required this.signal,
  });

  final VoiceCallViewState state;
  final VoiceCallActions actions;
  final VoiceAvatarId avatar;
  final VoiceLongTaskProgress progress;
  final bool showAvatar;
  final bool avatarExpanded;
  final VoidCallback onToggleAvatar;
  final ValueListenable<VoiceVisualSignal>? signal;

  Widget _minimizeButton() {
    return Tooltip(
      message: 'Minimize to call bar',
      child: InkWell(
        key: const ValueKey('voiceCallMinimize'),
        borderRadius: BorderRadius.circular(22),
        onTap: actions.onMinimize,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            // The approved glyph is the inward diagonal arrow pair
            // converging from the top-left and bottom-right corners;
            // Minimize2 converges from the opposite diagonal.
            child: Transform.flip(
              flipX: true,
              child: const Icon(
                Lucide.Minimize2,
                size: 22,
                color: VoiceCallColors.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title() {
    return const Text(
      'Full-duplex voice',
      key: ValueKey('voiceCallTitle'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        color: VoiceCallColors.ink,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!showAvatar) {
      // Expanded avatar view keeps the same verified blue/cyan voice line:
      // directly under the title in the header's left column, above the hero
      // avatar, without stealing height from the avatar-fill footprint.
      return SizedBox(
        height: 46,
        child: Row(
          children: [
            _minimizeButton(),
            const SizedBox(width: 4),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 24,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _title(),
                    ),
                  ),
                  VoiceWaveLine(
                    key: const ValueKey('voiceCallExpandedWaveLine'),
                    signal: signal,
                    variant: VoiceWaveLineVariant.avatarExpanded,
                  ),
                ],
              ),
            ),
            if (progress.visible) ...[
              VoiceLongTaskIndicator(progress: progress),
              const SizedBox(width: 10),
            ],
          ],
        ),
      );
    }
    // Upper-right hero avatar: the title and six-cell progress stay readable in
    // the left column at 320/360/411 dp widths, and the avatar is large and
    // prominent in the corner without overlapping the status block below.
    return SizedBox(
      height: VoiceCallAvatarButton.headerSize,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _minimizeButton(),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: 40,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _title(),
                  ),
                ),
                if (progress.visible)
                  VoiceLongTaskIndicator(progress: progress),
                const Spacer(),
                // Responsive blue/cyan electric line: left of the upper-right
                // avatar, under the title, directly above the status block
                // (matches reference 1000050997.jpg).
                VoiceWaveLine(
                  key: const ValueKey('voiceCallWaveLine'),
                  signal: signal,
                  variant: VoiceWaveLineVariant.fullScreen,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          VoiceCallAvatarButton(
            avatar: avatar,
            active: state.avatarActive,
            activity: state.avatarActivity,
            expanded: avatarExpanded,
            onToggle: onToggleAvatar,
            size: VoiceCallAvatarButton.headerSize,
          ),
        ],
      ),
    );
  }
}

class _StatusBlock extends StatelessWidget {
  const _StatusBlock({required this.state});

  final VoiceCallViewState state;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(state.stateIcon, size: 26, color: VoiceCallColors.primary),
            const SizedBox(width: 8),
            Text(
              state.stateLabel,
              key: const ValueKey('voiceCallStatusLabel'),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                height: 1.1,
                color: VoiceCallColors.ink,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Elapsed ${formatClock(state.elapsed)}',
          key: const ValueKey('voiceCallElapsed'),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            height: 1.15,
            color: VoiceCallColors.inkSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            _StatusChip(
              icon: state.isMuted ? Lucide.MicOff : Lucide.Mic,
              label: state.isMuted ? 'Mic muted' : 'Mic on',
            ),
            _StatusChip(
              icon: state.isSpeakerMuted ? Lucide.VolumeX : Lucide.Volume2,
              label: state.isSpeakerMuted ? 'Speaker off' : 'Speaker on',
            ),
            if (state.isPaused)
              const _StatusChip(icon: Lucide.Pause, label: 'Paused'),
          ],
        ),
        if (state.adaptiveTurnStatusLabel != 'off') ...[
          const SizedBox(height: 6),
          _StatusChip(
            icon: Lucide.Sparkles,
            label: 'Turn model: ${state.adaptiveTurnStatusLabel}',
          ),
        ],
        const SizedBox(height: 8),
        Text(
          state.echoStatusText,
          key: const ValueKey('voiceCallEchoStatus'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            height: 1.15,
            color: VoiceCallColors.inkSecondary,
          ),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: VoiceCallColors.chipBackground,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: VoiceCallColors.primary),
          const SizedBox(width: 6),
          // Chip rows receive loose max-width from the Wrap; let long copy
          // (e.g. the adaptive turn-model id) ellipsize instead of overflow.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.1,
                color: VoiceCallColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EndBar extends StatelessWidget {
  const _EndBar({required this.onEnd});

  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      color: VoiceCallColors.onEnd,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(15, 8, 15, 4),
      child: SizedBox(
        width: double.infinity,
        height: 40,
        child: FilledButton(
          key: const ValueKey('voiceCallEnd'),
          onPressed: onEnd,
          style: FilledButton.styleFrom(
            backgroundColor: VoiceCallColors.end,
            foregroundColor: VoiceCallColors.onEnd,
            shape: const StadiumBorder(),
            padding: EdgeInsets.zero,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Lucide.CircleStop, size: 20),
              const SizedBox(width: 8),
              Text('End', style: labelStyle),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorBlock extends StatelessWidget {
  const _ErrorBlock({required this.message, required this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          message,
          key: const ValueKey('voiceCallError'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: VoiceCallColors.error,
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('voiceCallRetry'),
            onPressed: onRetry,
            icon: const Icon(Lucide.RotateCcw, size: 17),
            label: const Text('Try again'),
            style: OutlinedButton.styleFrom(
              foregroundColor: VoiceCallColors.controlOutline,
              side: const BorderSide(
                color: VoiceCallColors.controlOutline,
                width: 1.2,
              ),
              shape: const StadiumBorder(),
            ),
          ),
        ],
      ],
    );
  }
}
