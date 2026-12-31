/// Detects explicit voice commands that end a full-duplex voice call.
///
/// The matcher is a pure, deterministic, full-consume grammar over normalized
/// ASR tokens. A transcript only matches when the whole utterance is an
/// explicit call-directed command (optionally with a "continue your work"
/// suffix), so conversation *about* ending or hanging up a call is never
/// mistaken for a command.
library;

enum VoiceCallCommand { endCall }

class VoiceCallCommandMatch {
  const VoiceCallCommandMatch({
    required this.command,
    required this.continueWork,
    required this.text,
  });

  final VoiceCallCommand command;

  /// True when the phrase also asked the assistant to continue working, e.g.
  /// "end the call and continue your work".
  final bool continueWork;

  /// Original transcript text that matched (trimmed).
  final String text;
}

/// Lowercases and splits [text] into ASCII alphanumeric tokens.
///
/// Apostrophes and punctuation act as separators, so contractions such as
/// "don't" become `["don", "t"]` and cannot accidentally match command words.
List<String> voiceTranscriptTokens(String text) {
  return text
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
}

class VoiceCallCommandMatcher {
  const VoiceCallCommandMatcher._();

  static const Set<String> _leadingFillers = <String>{
    'please',
    'ok',
    'okay',
    'hey',
    'kelivo',
    'just',
    'now',
    'alright',
    'right',
    'uh',
    'um',
    'hmm',
  };

  static const List<List<String>> _leadingPhrases = <List<String>>[
    <String>['can', 'you'],
    <String>['could', 'you'],
    <String>['would', 'you'],
    <String>['will', 'you'],
    <String>['go', 'ahead', 'and'],
  ];

  static const Set<String> _determiners = <String>{'the', 'this', 'my', 'our'};
  static const Set<String> _politeWords = <String>{
    'please',
    'now',
    'thanks',
    'ok',
    'okay',
  };

  static const List<List<String>> _politePhrases = <List<String>>[
    <String>['thank', 'you'],
    <String>['for', 'me'],
    <String>['right', 'now'],
    <String>['right', 'away'],
  ];

  static const List<List<String>> _continuationOnPhrases = <List<String>>[
    <String>['on', 'it'],
    <String>['on', 'that'],
    <String>['on', 'this'],
  ];

  static const Set<String> _disfluencies = <String>{
    'uh',
    'um',
    'hmm',
    'mm',
    'ah',
    'eh',
  };

  static const Set<String> _continuationTargets = <String>{
    'work',
    'working',
    'task',
    'tasks',
    'job',
    'research',
    'goal',
    'goals',
  };

  static const Set<String> _continuationModifiers = <String>{
    'with',
    'the',
    'your',
    'my',
    'our',
  };

  static const int _incompletePrefix = -1;

  /// Returns the end-call command carried by [transcript], or `null` when the
  /// utterance is not a complete explicit end-call command.
  ///
  /// With [allowPartial] set, an ASR partial whose tail is still being spoken
  /// (e.g. "end the call and", "end the call and continue your") also
  /// matches, as long as the full command core ("end the call" / "hang up" /
  /// "disconnect the call") is already present.
  static VoiceCallCommandMatch? match(
    String transcript, {
    bool allowPartial = false,
  }) {
    final tokens = voiceTranscriptTokens(transcript);
    if (tokens.isEmpty) return null;
    final coreStart = _skipLeading(tokens, 0);
    final coreEnd = _parseCore(tokens, coreStart);
    if (coreEnd == null) return null;
    final tail = _parseTail(tokens, coreEnd, allowPartial: allowPartial);
    if (tail == null) return null;
    return VoiceCallCommandMatch(
      command: VoiceCallCommand.endCall,
      continueWork: tail.continueWork,
      text: transcript.trim(),
    );
  }

  static int _skipLeading(List<String> tokens, int start) {
    var i = start;
    while (i < tokens.length) {
      if (_leadingFillers.contains(tokens[i])) {
        i++;
        continue;
      }
      var advanced = false;
      for (final phrase in _leadingPhrases) {
        if (_startsWithAt(tokens, i, phrase)) {
          i += phrase.length;
          advanced = true;
          break;
        }
      }
      if (!advanced) break;
    }
    return i;
  }

  static int? _parseCore(List<String> tokens, int i) {
    if (i >= tokens.length) return null;
    switch (tokens[i]) {
      case 'end':
        return _parseEndCall(tokens, i + 1);
      case 'hangup':
        return _parseHangUp(tokens, i + 1);
      case 'hang':
        if (i + 1 < tokens.length && tokens[i + 1] == 'up') {
          return _parseHangUp(tokens, i + 2);
        }
        return null;
      case 'disconnect':
        return _parseDisconnect(tokens, i + 1);
      default:
        return null;
    }
  }

  static int? _parseEndCall(List<String> tokens, int i) {
    var j = i;
    if (j < tokens.length && _determiners.contains(tokens[j])) j++;
    if (j >= tokens.length) return null;
    final word = tokens[j];
    if (word == 'voice') {
      j++;
      if (j < tokens.length && tokens[j] == 'call') return j + 1;
      return null;
    }
    if (word == 'phone') {
      j++;
      if (j < tokens.length && tokens[j] == 'call') return j + 1;
      return j;
    }
    if (word == 'call') return j + 1;
    return null;
  }

  static int? _parseHangUp(List<String> tokens, int i) {
    // Bare "hang up" / "hangup" is already an explicit call-directed command.
    if (i >= tokens.length) return i;
    var k = i;
    if (_determiners.contains(tokens[k])) k++;
    if (k < tokens.length) {
      final word = tokens[k];
      if (word == 'voice') {
        if (k + 1 < tokens.length && tokens[k + 1] == 'call') return k + 2;
        return null;
      }
      if (word == 'phone') {
        if (k + 1 < tokens.length && tokens[k + 1] == 'call') return k + 2;
        return k + 1;
      }
      if (word == 'call') return k + 1;
    }
    // Consumed a determiner without a call noun ("hang up the") is not valid.
    return k == i ? i : null;
  }

  static int? _parseDisconnect(List<String> tokens, int i) {
    var j = i;
    if (j < tokens.length && _determiners.contains(tokens[j])) j++;
    if (j >= tokens.length) return null;
    final word = tokens[j];
    if (word == 'voice' || word == 'phone') {
      j++;
      if (j < tokens.length && tokens[j] == 'call') return j + 1;
      return null;
    }
    if (word == 'call') return j + 1;
    return null;
  }

  static _TailResult? _parseTail(
    List<String> tokens,
    int start, {
    required bool allowPartial,
  }) {
    var i = start;
    var continueWork = false;
    while (true) {
      while (i < tokens.length && _disfluencies.contains(tokens[i])) {
        i++;
      }
      if (i >= tokens.length) return _TailResult(continueWork);

      if (_politeWords.contains(tokens[i])) {
        i++;
        continue;
      }
      final polite = _matchPhrase(
        tokens,
        i,
        _politePhrases,
        allowPartial: allowPartial,
      );
      if (polite == _incompletePrefix) return _TailResult(continueWork);
      if (polite != null) {
        i = polite;
        continue;
      }

      if (tokens[i] == 'and' || tokens[i] == 'then') {
        var j = i + 1;
        if (j < tokens.length && (tokens[j] == 'and' || tokens[j] == 'then')) {
          j++;
        }
        if (j >= tokens.length) {
          return allowPartial ? _TailResult(continueWork) : null;
        }
        final continuation = _parseContinuation(tokens, j);
        if (continuation == null) return null;
        continueWork = true;
        i = _consumeContinuationOnPhrase(tokens, continuation);
        continue;
      }

      final continuation = _parseContinuation(tokens, i);
      if (continuation != null) {
        continueWork = true;
        i = _consumeContinuationOnPhrase(tokens, continuation);
        continue;
      }

      // Dangling polite phrase prefixes in ASR partials ("end the call right",
      // "end the call thank").
      if (allowPartial &&
          (tokens[i] == 'right' ||
              tokens[i] == 'thank' ||
              tokens[i] == 'for')) {
        return _TailResult(continueWork);
      }
      return null;
    }
  }

  static int _consumeContinuationOnPhrase(List<String> tokens, int i) {
    final next = _matchPhrase(
      tokens,
      i,
      _continuationOnPhrases,
      allowPartial: false,
    );
    return next ?? i;
  }

  static int? _parseContinuation(List<String> tokens, int i) {
    if (i >= tokens.length) return null;
    switch (tokens[i]) {
      case 'continue':
        var j = i + 1;
        if (j >= tokens.length) return j;
        while (j < tokens.length &&
            _continuationModifiers.contains(tokens[j])) {
          j++;
        }
        if (j >= tokens.length) return j;
        if (_continuationTargets.contains(tokens[j])) return j + 1;
        return null;
      case 'keep':
        var j = i + 1;
        if (j >= tokens.length) return j;
        final word = tokens[j];
        if (word == 'working' || word == 'going') return j + 1;
        if (word == 'at') {
          if (j + 1 >= tokens.length) return tokens.length;
          if (tokens[j + 1] == 'it') return j + 2;
          return null;
        }
        if (word == 'doing') {
          j++;
          if (j >= tokens.length) return j;
          while (j < tokens.length &&
              _continuationModifiers.contains(tokens[j])) {
            j++;
          }
          if (j >= tokens.length) return j;
          if (_continuationTargets.contains(tokens[j]) || tokens[j] == 'it') {
            return j + 1;
          }
          return null;
        }
        return null;
      case 'carry':
        var j = i + 1;
        if (j >= tokens.length) return j;
        if (tokens[j] == 'on') return j + 1;
        return null;
      case 'go':
        var j = i + 1;
        if (j >= tokens.length) return j;
        if (tokens[j] == 'on') return j + 1;
        return null;
      case 'finish':
      case 'resume':
        var j = i + 1;
        if (j >= tokens.length) return j;
        while (j < tokens.length &&
            _continuationModifiers.contains(tokens[j])) {
          j++;
        }
        if (j >= tokens.length) return j;
        if (_continuationTargets.contains(tokens[j])) return j + 1;
        return null;
      default:
        return null;
    }
  }

  static int? _matchPhrase(
    List<String> tokens,
    int index,
    List<List<String>> phrases, {
    required bool allowPartial,
  }) {
    var sawPrefix = false;
    for (final phrase in phrases) {
      if (_startsWithAt(tokens, index, phrase)) return index + phrase.length;
      if (allowPartial && _isProperPrefixAt(tokens, index, phrase)) {
        sawPrefix = true;
      }
    }
    return sawPrefix ? _incompletePrefix : null;
  }

  static bool _startsWithAt(
    List<String> tokens,
    int index,
    List<String> phrase,
  ) {
    if (index + phrase.length > tokens.length) return false;
    for (var offset = 0; offset < phrase.length; offset++) {
      if (tokens[index + offset] != phrase[offset]) return false;
    }
    return true;
  }

  static bool _isProperPrefixAt(
    List<String> tokens,
    int index,
    List<String> phrase,
  ) {
    final remaining = tokens.length - index;
    if (remaining <= 0 || remaining >= phrase.length) return false;
    for (var offset = 0; offset < remaining; offset++) {
      if (tokens[index + offset] != phrase[offset]) return false;
    }
    return true;
  }
}

class _TailResult {
  const _TailResult(this.continueWork);

  final bool continueWork;
}
