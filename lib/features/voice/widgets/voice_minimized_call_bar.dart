import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../core/services/voice/voice_visual_signal.dart';
import '../../../icons/lucide_adapter.dart';
import '../avatars/voice_avatar_ref.dart';
import '../avatars/voice_avatar_visual_scope.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_call_playback_strip.dart';
import 'voice_format.dart';
import 'voice_long_task_indicator.dart';
import 'voice_wave_line.dart';

/// Approved compact black call bar that floats above the live chat while a
/// full-duplex call is minimized.
///
/// Replaces the old robot glyph with the selected [VoiceAvatarId] and keeps:
/// avatar name, `mm:ss • State`, the long-task six-cell indicator + estimate,
/// mute / speaker / expand / end circles, and the reused
/// [TtsFloatingPlayer.embedded] playback strip (no forked player).
class VoiceMinimizedCallBar extends StatelessWidget {
  const VoiceMinimizedCallBar({
    super.key,
    required this.state,
    required this.actions,
    required this.avatar,
    required this.progressMode,
    required this.progressDelaySeconds,
    this.visualSignal,
    this.onResetPosition,
  });

  final VoiceCallViewState state;
  final VoiceCallBarActions actions;
  final VoiceAvatarId avatar;
  final VoiceProgressDisplayMode progressMode;
  final int progressDelaySeconds;

  /// Verified voice-visual signal. Drives the blue/cyan background line
  /// painted behind the bar header content/controls; when null the line stays
  /// calm (baseline behaviour unchanged).
  final ValueListenable<VoiceVisualSignal>? visualSignal;

  /// Invoked when the user double-taps the non-control header area (avatar,
  /// name/state, progress block), moving the movable bar back to its standard
  /// top position. Control buttons and the playback strip stay outside this
  /// recognizer so their taps are never delayed by a double-tap wait.
  final VoidCallback? onResetPosition;

  static const double circleButtonSize = 35;

  /// Bar progress cells tuned toward the approved full-screen spec and the
  /// mockup bar cell footprint (6.8 x 8 dp, 1.8 gap; 50 dp total vs ~51 dp
  /// measured in the mockup).
  static const double progressCellWidth = 6.8;
  static const double progressCellHeight = 8;
  static const double progressCellGap = 1.8;

  /// Compact pill footprint requested from the reused embedded player so the
  /// minimized bar approaches the approved 362 x 35 dp playback pill.
  static const double playbackPillWidth = 362;
  static const double playbackPillHeight = 35;

  /// Layout metrics mirrored by [heightForWidth] so the movable overlay can
  /// clamp the bar inside the screen before the first layout pass.
  static const double outerHorizontalPadding = 12;
  static const double outerTopPadding = 10;
  static const double outerBottomPadding = 14;
  static const double headerHeight = 40;
  static const double headerPlaybackGap = 16;
  static const double playbackHorizontalInset = 6;

  /// Exact rendered height of the bar at [barWidth].
  ///
  /// The header keeps a fixed height; the reused playback pill is scaled down
  /// by `FittedBox(scaleDown)` only while the available pill width is below
  /// [playbackPillWidth]. Keeping this calculation in sync with [build] lets
  /// the overlay clamp the bar's top/left synchronously for every viewport
  /// (including rotation). The widget tests assert this matches the measured
  /// bar height at 411, 360 and 320 dp phone widths.
  static double heightForWidth(double barWidth) {
    final availablePlaybackWidth = math.max(
      0.0,
      barWidth - outerHorizontalPadding * 2 - playbackHorizontalInset * 2,
    );
    final scale = availablePlaybackWidth >= playbackPillWidth
        ? 1.0
        : availablePlaybackWidth / playbackPillWidth;
    return outerTopPadding +
        headerHeight +
        headerPlaybackGap +
        playbackPillHeight * scale +
        outerBottomPadding;
  }

  @override
  Widget build(BuildContext context) {
    final progress = state.longTaskProgress(
      mode: progressMode,
      delaySeconds: progressDelaySeconds,
    );
    final headerInfo = Row(
      children: [
        VoiceAvatarView(
          key: const ValueKey('voiceBarAvatar'),
          avatar: avatar,
          active: state.avatarActive,
          activity: state.avatarActivity,
          size: 40,
          // Approved GIFs carry an opaque white background; clip
          // into a rounded tile on the black bar.
          borderRadius: BorderRadius.circular(12),
        ),
        const SizedBox(width: 6),
        Container(width: 1, height: 26, color: VoiceCallColors.barDivider),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                avatar.displayName,
                key: const ValueKey('voiceBarName'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                  color: VoiceCallColors.barText,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${formatClock(state.elapsed)} • ${state.stateLabel}',
                key: const ValueKey('voiceBarState'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  height: 1.15,
                  color: VoiceCallColors.barSecondaryText,
                ),
              ),
            ],
          ),
        ),
        if (progress.visible) ...[
          VoiceLongTaskIndicator(
            progress: progress,
            onDark: true,
            cellWidth: progressCellWidth,
            cellHeight: progressCellHeight,
            cellGap: progressCellGap,
            cellRadius: 2.2,
            textSize: 11,
          ),
          const SizedBox(width: 6),
          Container(width: 1, height: 26, color: VoiceCallColors.barDivider),
          const SizedBox(width: 6),
        ],
      ],
    );
    final header = onResetPosition == null
        ? headerInfo
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: onResetPosition,
            child: headerInfo,
          );
    final panel = Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('voiceMinimizedBar'),
        decoration: BoxDecoration(
          color: VoiceCallColors.barBackground,
          borderRadius: BorderRadius.circular(30),
          boxShadow: const [
            BoxShadow(
              color: VoiceCallColors.barShadow,
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(
          outerHorizontalPadding,
          outerTopPadding,
          outerHorizontalPadding,
          outerBottomPadding,
        ),
        child: Stack(
          key: const ValueKey('voiceMinimizedBarStack'),
          children: [
            // Background voice line: painted first (behind the header text
            // and controls, matching reference 1000050999.jpg) and wrapped in
            // IgnorePointer by VoiceWaveLine so it never blocks a tap.
            Positioned(
              left: 40 + 6 + 1 + 8,
              right: 4 * circleButtonSize + 3 * 7 + 2,
              top: (headerHeight - _backgroundLineHeight) / 2,
              height: _backgroundLineHeight,
              child: VoiceWaveLine(
                key: const ValueKey('voiceMinimizedBarWaveLine'),
                signal: visualSignal,
                variant: VoiceWaveLineVariant.minimizedBar,
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: headerHeight,
                  child: Row(
                    children: [
                      Expanded(child: header),
                      Tooltip(
                        message: state.isMuted ? 'Unmute' : 'Mute',
                        child: _BarCircleButton(
                          key: const ValueKey('voiceBarMute'),
                          icon: state.isMuted ? Lucide.Mic : Lucide.MicOff,
                          selected: state.isMuted,
                          onTap: actions.onMute,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Tooltip(
                        message: state.isSpeakerMuted
                            ? 'Speaker on'
                            : 'Speaker off',
                        child: _BarCircleButton(
                          key: const ValueKey('voiceBarSpeaker'),
                          icon: state.isSpeakerMuted
                              ? Lucide.VolumeX
                              : Lucide.Volume2,
                          selected: state.isSpeakerMuted,
                          onTap: actions.onSpeaker,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Tooltip(
                        message: 'Return to call',
                        child: _BarCircleButton(
                          key: const ValueKey('voiceBarExpand'),
                          icon: Lucide.Maximize2,
                          onTap: actions.onExpand,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Tooltip(
                        message: 'End call',
                        child: _BarCircleButton(
                          key: const ValueKey('voiceBarEnd'),
                          icon: Lucide.Phone,
                          flipVertical: true,
                          background: VoiceCallColors.barEnd,
                          onTap: actions.onEnd,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: headerPlaybackGap),
                Padding(
                  // 12 dp bar padding + 6 dp = ~18 dp side inset, matching the
                  // mockup pill inset inside the bar at 411 dp.
                  padding: const EdgeInsets.symmetric(
                    horizontal: playbackHorizontalInset,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: VoiceCallPlaybackStrip(
                      onDark: true,
                      pillWidth: playbackPillWidth,
                      pillHeight: playbackPillHeight,
                      onStopSpeaking: actions.onStopSpeaking,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    final signal = visualSignal;
    if (signal == null) return panel;
    return VoiceAvatarVisualScope(signal: signal, child: panel);
  }

  /// Height of the minimized-bar background voice line (dp).
  static const double _backgroundLineHeight = 32;
}

class _BarCircleButton extends StatelessWidget {
  const _BarCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.background = VoiceCallColors.barButton,
    this.selected = false,
    this.flipVertical = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color background;
  final bool selected;
  final bool flipVertical;

  @override
  Widget build(BuildContext context) {
    final color = selected ? VoiceCallColors.barPillControl : background;
    final glyph = Icon(icon, size: 18, color: VoiceCallColors.barText);
    return Material(
      color: color,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: VoiceMinimizedCallBar.circleButtonSize,
          height: VoiceMinimizedCallBar.circleButtonSize,
          child: Center(
            child: flipVertical
                ? Transform.flip(flipY: true, child: glyph)
                : glyph,
          ),
        ),
      ),
    );
  }
}
