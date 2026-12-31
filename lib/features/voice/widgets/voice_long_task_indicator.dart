import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_progress_settings.dart';
import '../theme/voice_call_colors.dart';

/// Long-task six-cell progress indicator with an estimate when available.
///
/// Shows six fixed cells (no percentage text anywhere). [VoiceLongTaskProgress]
/// decides visibility (mode + delay) and the honest fill: cells fill from
/// `elapsed / (elapsed + estimate)`; `EST Ns` is rendered only when the
/// controller measured a remaining range. When unavailable the cells render
/// unfilled and no estimate text appears.
class VoiceLongTaskIndicator extends StatelessWidget {
  const VoiceLongTaskIndicator({
    super.key,
    required this.progress,
    this.onDark = false,
    this.cellWidth = 9.3,
    this.cellHeight = 8,
    this.cellGap = 1.4,
    this.cellRadius = 2.5,
    this.textSize = 10,
  });

  final VoiceLongTaskProgress progress;
  final bool onDark;
  final double cellWidth;
  final double cellHeight;
  final double cellGap;
  final double cellRadius;
  final double textSize;

  static String formatEstimate(Duration estimate) {
    final seconds = (estimate.inMilliseconds / 1000).round();
    return 'EST ${seconds < 0 ? 0 : seconds}s';
  }

  @override
  Widget build(BuildContext context) {
    if (!progress.visible) return const SizedBox.shrink();
    final on = onDark
        ? VoiceCallColors.barCellOn
        : VoiceCallColors.progressCellOn;
    final off = onDark
        ? VoiceCallColors.barCellOff
        : VoiceCallColors.progressCellOff;
    final textColor = onDark
        ? VoiceCallColors.barSecondaryText
        : VoiceCallColors.ink;
    final estimate = progress.estimate;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          key: const ValueKey('voiceLongTaskCells'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < VoiceLongTaskProgress.cellCount; i++)
              Container(
                margin: EdgeInsets.only(left: i == 0 ? 0 : cellGap),
                width: cellWidth,
                height: cellHeight,
                decoration: BoxDecoration(
                  color: i < progress.filledCells ? on : off,
                  borderRadius: BorderRadius.circular(cellRadius),
                ),
              ),
          ],
        ),
        if (estimate != null) ...[
          const SizedBox(height: 4),
          Text(
            formatEstimate(estimate),
            key: const ValueKey('voiceLongTaskEstimate'),
            maxLines: 1,
            style: TextStyle(
              fontSize: textSize,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              height: 1,
              color: textColor,
            ),
          ),
        ],
      ],
    );
  }
}
