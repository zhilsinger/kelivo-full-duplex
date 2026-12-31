import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_progress_settings.dart';
import '../../../icons/lucide_adapter.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_call_card.dart';
import 'voice_format.dart';

/// Timing panel preserved from the previous call UI: elapsed, measured
/// estimate, and the measured time spent listening / thinking / speaking.
/// The bar segments are proportional to measured durations only.
class VoiceTimingCard extends StatelessWidget {
  const VoiceTimingCard({super.key, required this.state});

  final VoiceCallViewState state;

  @override
  Widget build(BuildContext context) {
    final timing = state.timing;
    final range = timing?.remainingRange;
    final estimate = VoiceLongTaskProgress.estimateFrom(range);
    final remainingText = estimate == null
        ? 'Estimating (needs ${state.minTurnSamplesForEstimate} measured turns)'
        : formatEstimateSeconds(estimate);
    final measured = timing?.measured ?? const <String, Duration>{};

    Duration? measuredFor(List<String> keys) {
      var total = Duration.zero;
      for (final key in keys) {
        total += measured[key] ?? Duration.zero;
      }
      return total > Duration.zero ? total : null;
    }

    final listening = measuredFor(const ['listening']);
    final thinking = measuredFor(const ['thinking']);
    final speaking = measuredFor(const ['speaking']);
    final segments = <_TimingSegment>[
      if (listening != null)
        _TimingSegment(
          label: 'Listening',
          duration: listening,
          color: VoiceCallColors.timelineListening,
        ),
      if (thinking != null)
        _TimingSegment(
          label: 'Thinking',
          duration: thinking,
          color: VoiceCallColors.timelineThinking,
        ),
      if (speaking != null)
        _TimingSegment(
          label: 'Speaking',
          duration: speaking,
          color: VoiceCallColors.timelineSpeaking,
        ),
    ];

    return VoiceCallCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Lucide.Activity,
                size: 20,
                color: VoiceCallColors.primary,
              ),
              const SizedBox(width: 8),
              const Text(
                'Timing',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: VoiceCallColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                'Elapsed ${formatClock(state.elapsed)}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: VoiceCallColors.inkSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Estimated remaining: $remainingText',
            key: const ValueKey('voiceTimingEstimate'),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: VoiceCallColors.ink,
            ),
          ),
          if (segments.isNotEmpty) ...[
            const SizedBox(height: 8),
            _TimingBar(segments: segments),
            const SizedBox(height: 8),
            // Wrap keeps the three measured legend items on one evenly
            // spread row at 411/360 dp and lets them flow instead of
            // overflowing at 320 dp.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final segment in segments)
                  _TimingLegendItem(segment: segment),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TimingSegment {
  const _TimingSegment({
    required this.label,
    required this.duration,
    required this.color,
  });

  final String label;
  final Duration duration;
  final Color color;
}

class _TimingBar extends StatelessWidget {
  const _TimingBar({required this.segments});

  final List<_TimingSegment> segments;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      key: const ValueKey('voiceTimingBar'),
      borderRadius: BorderRadius.circular(5),
      child: SizedBox(
        height: 10,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final segment in segments)
              Expanded(
                flex: segment.duration.inMilliseconds < 1
                    ? 1
                    : segment.duration.inMilliseconds,
                child: ColoredBox(color: segment.color),
              ),
          ],
        ),
      ),
    );
  }
}

class _TimingLegendItem extends StatelessWidget {
  const _TimingLegendItem({required this.segment});

  final _TimingSegment segment;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: segment.color,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          '${segment.label} ${formatSeconds(segment.duration)}',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: VoiceCallColors.ink,
          ),
        ),
      ],
    );
  }
}
