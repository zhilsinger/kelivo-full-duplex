import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_session_controller.dart';
import '../../../icons/lucide_adapter.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_call_card.dart';
import 'voice_format.dart';

/// Transcript card: shows the newest message by default; expanding reveals a
/// height-capped, internally scrollable history (newest first).
class VoiceTranscriptCard extends StatefulWidget {
  const VoiceTranscriptCard({super.key, required this.state});

  final VoiceCallViewState state;

  static const double historyMaxHeight = 220;

  static const String placeholder =
      'Speak naturally. Pause to send; talk over the reply to interrupt.';

  @override
  State<VoiceTranscriptCard> createState() => _VoiceTranscriptCardState();
}

class _VoiceTranscriptCardState extends State<VoiceTranscriptCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final history = state.transcriptHistory;
    return VoiceCallCard(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Lucide.MessageCircle,
                size: 20,
                color: VoiceCallColors.primary,
              ),
              const SizedBox(width: 8),
              const Text(
                'Transcript',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: VoiceCallColors.ink,
                ),
              ),
              const Spacer(),
              Tooltip(
                message: _expanded
                    ? 'Collapse transcript history'
                    : 'Expand transcript history',
                child: InkWell(
                  key: const ValueKey('voiceCallTranscriptToggle'),
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: Icon(
                      _expanded ? Lucide.ChevronUp : Lucide.ChevronDown,
                      size: 20,
                      color: VoiceCallColors.ink,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!_expanded)
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 0),
              child: _newestLine(state),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 0),
              child: _history(state, history),
            ),
        ],
      ),
    );
  }

  Widget _newestLine(VoiceCallViewState state) {
    final newest = state.newestTranscript;
    if (newest == null || newest.isEmpty) {
      return const Text(
        VoiceTranscriptCard.placeholder,
        key: ValueKey('voiceTranscriptPlaceholder'),
        style: TextStyle(
          fontSize: 14.5,
          height: 1.35,
          color: VoiceCallColors.inkSecondary,
        ),
      );
    }
    return Text.rich(
      TextSpan(
        style: const TextStyle(
          fontSize: 15,
          height: 1.35,
          color: VoiceCallColors.ink,
        ),
        children: [
          const TextSpan(
            text: 'You: ',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: newest,
            style: TextStyle(
              fontWeight: state.isPartialTranscript
                  ? FontWeight.w400
                  : FontWeight.w500,
              color: state.isPartialTranscript
                  ? VoiceCallColors.inkSecondary
                  : VoiceCallColors.ink,
            ),
          ),
        ],
      ),
      key: const ValueKey('voiceTranscriptNewest'),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  Widget _history(
    VoiceCallViewState state,
    List<VoiceTranscriptEvent> history,
  ) {
    if (history.isEmpty) {
      final newest = state.newestTranscript;
      return Text(
        (newest == null || newest.isEmpty)
            ? VoiceTranscriptCard.placeholder
            : 'You: $newest',
        key: const ValueKey('voiceTranscriptHistoryEmpty'),
        style: const TextStyle(
          fontSize: 14.5,
          height: 1.35,
          color: VoiceCallColors.inkSecondary,
        ),
      );
    }
    final newestFirst = history.reversed.toList(growable: false);
    return ConstrainedBox(
      constraints: const BoxConstraints(
        maxHeight: VoiceTranscriptCard.historyMaxHeight,
      ),
      child: SingleChildScrollView(
        key: const ValueKey('voiceTranscriptHistoryScroll'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < newestFirst.length; i++)
              Padding(
                key: ValueKey('voiceTranscriptHistoryItem-$i'),
                padding: EdgeInsets.only(top: i == 0 ? 4 : 10, bottom: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.35,
                            color: VoiceCallColors.ink,
                          ),
                          children: [
                            const TextSpan(
                              text: 'You: ',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            TextSpan(
                              text: newestFirst[i].text,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        formatWallClock(newestFirst[i].at),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: VoiceCallColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
