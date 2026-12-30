import 'adaptive_turn_taking.dart';

/// Decides whether the user's pause is a thinking pause or a finished turn.
///
/// Barge-in is deliberately NOT handled here: the engine keeps its independent
/// level-threshold barge-in path untouched so speaking over the assistant still
/// interrupts immediately. This policy only chooses the endpoint silence
/// window, either from the optional adaptive DuplexTurn-Nano model or from the
/// deterministic partial-transcript thinking-phrase fallback.
class TurnTakingPolicy {
  const TurnTakingPolicy({
    this.normalSilence = const Duration(milliseconds: 900),
    this.extendedSilence = const Duration(milliseconds: 2200),
    this.enablePhraseDetection = true,
    this.adaptiveHook,
    this.adaptiveModel,
  });

  /// Silence window for an ordinary finished utterance.
  final Duration normalSilence;

  /// Silence window applied while the user is holding the turn (thinking-aloud
  /// phrase or adaptive WAIT/CANCEL_PREFILL).
  final Duration extendedSilence;

  /// Whether partial-transcript phrase detection is enabled.
  final bool enablePhraseDetection;

  /// Optional lightweight adaptive hook (legacy/test hook). Receives the
  /// partial transcript and returns an override silence window, or null to
  /// keep the deterministic result.
  final Duration? Function(String partialTranscript)? adaptiveHook;

  /// Optional model-backed adaptive turn-taking model (DuplexTurn-Nano).
  /// When null, not ready, or failing, the deterministic path is used.
  final AdaptiveTurnTakingModel? adaptiveModel;

  /// Whether an adaptive model or hook is currently active. Never true for an
  /// uninitialized/fallback model.
  bool get adaptiveEnabled =>
      adaptiveHook != null || (adaptiveModel?.isReady ?? false);

  /// Normalized thinking-aloud phrases (lowercase, punctuation stripped).
  static const List<String> thinkingPhrases = <String>[
    'hold on',
    'hold on a second',
    'give me a second',
    'give me a sec',
    'give me a moment',
    'wait',
    'wait a sec',
    'wait a second',
    'wait a minute',
    "i'm not finished",
    'im not finished',
    "i'm not done",
    'im not done',
    "i'm still talking",
    'let me think',
    'let me think about it',
    'one moment',
    'just a second',
    'just a moment',
  ];

  /// Returns true when [partialTranscript] ends with (or contains, near the end)
  /// a thinking-aloud phrase that should extend the listening window.
  bool detectsThinkingPhrase(String partialTranscript) {
    if (!enablePhraseDetection) return false;
    final normalized = _normalize(partialTranscript);
    if (normalized.isEmpty) return false;
    // Multi-word thinking phrases count anywhere in the partial transcript so
    // continuations such as "give me a second please" still hold the turn.
    final padded = ' $normalized ';
    for (final phrase in thinkingPhrases) {
      if (!phrase.contains(' ')) continue;
      if (padded.contains(' $phrase ')) return true;
    }
    // "wait" is a short common word: only extend when it is a trailing token,
    // not a prefix of another word such as "waiting".
    final tokens = normalized.split(' ');
    final last = tokens.isEmpty ? '' : tokens.last;
    if (last == 'wait') return true;
    return false;
  }

  /// Effective endpoint silence for the current partial transcript.
  ///
  /// Order of precedence:
  /// 1. Deterministic thinking phrase -> extended silence (safety guard).
  /// 2. Adaptive model decision (turn-taking actions only; BARGE_IN and
  ///    BACKCHANNEL are ignored here so barge-in stays independent).
  /// 3. Legacy adaptiveHook.
  /// 4. Normal silence.
  Duration silenceFor(
    String partialTranscript, {
    AdaptiveTurnDecision? adaptiveDecision,
  }) {
    if (detectsThinkingPhrase(partialTranscript)) {
      return _extendedOrNormal();
    }
    if (adaptiveDecision != null) {
      switch (adaptiveDecision.action) {
        case AdaptiveTurnAction.commit:
          return Duration.zero;
        case AdaptiveTurnAction.prefill:
          return normalSilence;
        case AdaptiveTurnAction.wait:
        case AdaptiveTurnAction.cancelPrefill:
          return _extendedOrNormal();
        case AdaptiveTurnAction.bargeIn:
        case AdaptiveTurnAction.backchannel:
          // Never alter endpointing or barge-in from these actions.
          break;
      }
    }
    final adaptive = adaptiveHook?.call(partialTranscript);
    if (adaptive != null && !adaptive.isNegative) return adaptive;
    return normalSilence;
  }

  Duration _extendedOrNormal() =>
      extendedSilence >= normalSilence ? extendedSilence : normalSilence;

  static String _normalize(String input) {
    // Lowercase, strip punctuation except apostrophes, collapse whitespace.
    final lower = input.toLowerCase();
    final buffer = StringBuffer();
    var lastSpace = true;
    for (final rune in lower.runes) {
      final char = String.fromCharCode(rune);
      final isApostrophe = char == "'" || char == '\u2019';
      final isAlnum =
          (rune >= 0x61 && rune <= 0x7a) ||
          (rune >= 0x30 && rune <= 0x39) ||
          isApostrophe;
      if (isAlnum) {
        buffer.write(isApostrophe ? "'" : char);
        lastSpace = false;
      } else if (!lastSpace) {
        buffer.write(' ');
        lastSpace = true;
      }
    }
    return buffer.toString().trim();
  }
}
