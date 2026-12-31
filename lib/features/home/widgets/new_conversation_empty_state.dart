import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/assistant.dart';
import '../../../core/models/quick_phrase.dart';
import '../../../l10n/app_localizations.dart';
import '../../../theme/app_font_weights.dart';
import '../../chat/widgets/chat_suggestion_bubbles.dart';
import 'assistant_avatar.dart';

/// Helpful, on-brand placeholder shown on an empty New Chat before the first
/// message is sent. Mirrors the temporary-chat empty state spacing and reuses
/// the existing chat suggestion bubbles for quick phrases.
class NewConversationEmptyState extends StatelessWidget {
  const NewConversationEmptyState({
    super.key,
    required this.topContentPadding,
    required this.bottomContentPadding,
    required this.onQuickPhraseSelected,
    this.assistant,
    this.assistantName,
    this.quickPhrases = const <QuickPhrase>[],
    this.footer,
  });

  final double topContentPadding;
  final double bottomContentPadding;
  final ValueChanged<QuickPhrase> onQuickPhraseSelected;
  final Assistant? assistant;
  final String? assistantName;
  final List<QuickPhrase> quickPhrases;
  final Widget? footer;

  static String _greeting(AppLocalizations l10n) {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour < 12) return l10n.sideDrawerGreetingMorning;
    if (hour >= 12 && hour < 14) return l10n.sideDrawerGreetingNoon;
    if (hour >= 14 && hour < 18) return l10n.sideDrawerGreetingAfternoon;
    return l10n.sideDrawerGreetingEvening;
  }

  List<({String label, QuickPhrase phrase})> _visiblePhrases() {
    final result = <({String label, QuickPhrase phrase})>[];
    for (final phrase in quickPhrases) {
      final title = phrase.title.trim();
      final content = phrase.content.trim();
      final label = title.isNotEmpty ? title : content;
      if (label.isEmpty) continue;
      result.add((label: label, phrase: phrase));
      if (result.length == 4) break;
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final phrases = _visiblePhrases();
    final padding = EdgeInsets.fromLTRB(
      24,
      topContentPadding + 12,
      24,
      bottomContentPadding + 16,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableHeight = math.max(
          0.0,
          constraints.maxHeight - padding.vertical,
        );
        return SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: availableHeight),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AssistantAvatar(
                      assistant: assistant,
                      fallbackName: assistantName,
                      size: 64,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _greeting(l10n),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.2,
                        fontWeight: AppFontWeights.semibold,
                        color: cs.onSurface.withValues(alpha: 0.92),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.newChatEmptyStateHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: cs.onSurface.withValues(alpha: 0.68),
                        fontWeight: AppFontWeights.regular,
                      ),
                    ),
                    if (phrases.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Text(
                        l10n.quickPhraseMenuTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: AppFontWeights.semibold,
                          color: cs.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ChatSuggestionBubbles(
                        suggestions: [for (final entry in phrases) entry.label],
                        onTap: (label) {
                          for (final entry in phrases) {
                            if (entry.label == label) {
                              onQuickPhraseSelected(entry.phrase);
                              return;
                            }
                          }
                        },
                        maxSuggestions: phrases.length,
                        alignment: WrapAlignment.center,
                      ),
                    ],
                    if (footer != null) ...[
                      const SizedBox(height: 16),
                      SizedBox(height: 48, child: footer),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
