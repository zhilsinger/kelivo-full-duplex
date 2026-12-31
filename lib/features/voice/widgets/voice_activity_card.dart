import 'package:flutter/material.dart';

import '../../../core/services/voice/voice_session_controller.dart';
import '../../../icons/lucide_adapter.dart';
import '../models/voice_call_view_state.dart';
import '../theme/voice_call_colors.dart';
import 'voice_call_card.dart';
import 'voice_format.dart';

/// Human-readable explanation for each allowlisted observable activity key.
/// Static copy only — no prompts, tool arguments or hidden reasoning exist in
/// [VoiceActivityEvent], so the popup can never reveal them.
String voiceActivityDescription(String key) {
  return switch (key) {
    'starting' =>
      'The call started and is preparing the microphone and echo-cancelled audio session.',
    'listening' => 'The microphone is listening for your speech.',
    'transcribing' =>
      'Your speech ended and is being transcribed into the next message.',
    'thinking' =>
      'Your request was sent; the assistant is working on the reply.',
    'speaking' => 'The assistant is speaking its reply.',
    'paused' => 'The call was paused; microphone and reply audio are held.',
    'interrupted' => 'Your voice interrupted the assistant so you can speak.',
    'muted' => 'The microphone was muted.',
    'unmuted' => 'The microphone was unmuted.',
    'speaker_on' => 'Reply audio is playing through the speaker.',
    'speaker_off' => 'Reply audio is muted.',
    'calling_tool' => 'The assistant started a tool call.',
    'waiting_for_tool' => 'The assistant is waiting for a tool result.',
    'reading' => 'The assistant is reading content.',
    'correcting' => 'The assistant is correcting a response.',
    'searching' => 'The assistant is searching.',
    'acting' => 'The assistant is acting on the device.',
    'error' => 'The call needs attention.',
    'ended' => 'The call ended.',
    _ => 'An observable call event.',
  };
}

/// Activity card: newest first; three rows collapsed, up to six expanded with
/// internal scrolling; tapping a row opens the compact centered event detail.
class VoiceActivityCard extends StatefulWidget {
  const VoiceActivityCard({super.key, required this.state});

  final VoiceCallViewState state;

  static const int collapsedRows = 3;
  static const int expandedRows = 6;
  static const double expandedMaxHeight = 216;

  @override
  State<VoiceActivityCard> createState() => _VoiceActivityCardState();
}

class _VoiceActivityCardState extends State<VoiceActivityCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final events = widget.state.activitiesNewestFirst;
    final limit = _expanded
        ? VoiceActivityCard.expandedRows
        : VoiceActivityCard.collapsedRows;
    final visible = events.take(limit).toList(growable: false);
    return VoiceCallCard(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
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
                'Activity',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: VoiceCallColors.ink,
                ),
              ),
              const Spacer(),
              Tooltip(
                message: _expanded
                    ? 'Collapse activity list'
                    : 'Expand activity list',
                child: InkWell(
                  key: const ValueKey('voiceCallActivityToggle'),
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
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 2, bottom: 4, right: 8),
              child: Text(
                'No activity yet.',
                key: ValueKey('voiceActivityEmpty'),
                style: TextStyle(
                  fontSize: 14,
                  color: VoiceCallColors.inkSecondary,
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 4, top: 2),
              child: _expanded
                  ? ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxHeight: VoiceActivityCard.expandedMaxHeight,
                      ),
                      child: SingleChildScrollView(
                        key: const ValueKey('voiceActivityScroll'),
                        child: _rows(visible),
                      ),
                    )
                  : _rows(visible),
            ),
        ],
      ),
    );
  }

  Widget _rows(List<VoiceActivityEvent> visible) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < visible.length; i++) ...[
          if (i > 0)
            const Divider(
              height: 1,
              thickness: 1,
              color: VoiceCallColors.divider,
            ),
          _ActivityRow(
            key: ValueKey('voiceActivityRow-$i'),
            event: visible[i],
            onTap: () => _openDetail(visible[i]),
          ),
        ],
      ],
    );
  }

  Future<void> _openDetail(VoiceActivityEvent event) {
    return showDialog<void>(
      context: context,
      builder: (_) => VoiceActivityDetailDialog(event: event),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({super.key, required this.event, required this.onTap});

  final VoiceActivityEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: VoiceCallColors.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                event.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                  color: VoiceCallColors.ink,
                ),
              ),
            ),
            Text(
              formatWallClock(event.at),
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: VoiceCallColors.inkSecondary,
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Lucide.ChevronRight,
              size: 18,
              color: VoiceCallColors.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact centered, internally scrollable event-detail popup.
class VoiceActivityDetailDialog extends StatelessWidget {
  const VoiceActivityDetailDialog({super.key, required this.event});

  final VoiceActivityEvent event;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: VoiceCallColors.card,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 36, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        key: const ValueKey('voiceActivityDetailDialog'),
        constraints: const BoxConstraints(maxWidth: 320, maxHeight: 300),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 6, 4),
              child: Row(
                children: [
                  const Text(
                    'Activity detail',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: VoiceCallColors.ink,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    key: const ValueKey('voiceActivityDetailClose'),
                    tooltip: 'Close activity detail',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Lucide.X,
                      size: 20,
                      color: VoiceCallColors.ink,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(
              height: 1,
              thickness: 1,
              color: VoiceCallColors.divider,
            ),
            Flexible(
              child: SingleChildScrollView(
                key: const ValueKey('voiceActivityDetailScroll'),
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: VoiceCallColors.primary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            event.label,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: VoiceCallColors.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      formatDateAndTime(event.at),
                      key: const ValueKey('voiceActivityDetailTime'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: VoiceCallColors.muted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      voiceActivityDescription(event.key),
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: VoiceCallColors.ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: VoiceCallColors.chipBackground,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'event: ${event.key}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: VoiceCallColors.inkSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Observable events only. Prompts, tool arguments and '
                      'hidden reasoning are never recorded.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: VoiceCallColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
