/// Splits a streaming assistant reply into speakable phrase chunks.
///
/// The chunker is intentionally allocation-light and deterministic: it runs on
/// every LLM delta and must never hold back the first speakable sentence. Soft
/// stops only end a sentence when followed by whitespace (or at the end of a
/// forced reply), so decimals such as `3.14` stay intact.
class SpeechPhraseChunker {
  const SpeechPhraseChunker({this.maxChunkLength = 180});

  /// Upper bound for a single chunk when no sentence boundary appears.
  final int maxChunkLength;

  /// Returns the exclusive end offset of the next speakable phrase in [text],
  /// or `-1` when more text is needed. When [force] is true the remainder of
  /// the reply is always speakable.
  int nextBoundary(String text, {required bool force}) {
    if (text.isEmpty) return -1;
    const hardStop = '。！？';
    const softStop = '.!?';
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      final isHard = hardStop.contains(char);
      final isSoft = softStop.contains(char);
      if (!isHard && !isSoft) {
        if (char == '\n' && i + 1 >= 8) return i + 1;
        continue;
      }
      final next = i + 1 < text.length ? text[i + 1] : null;
      // A soft stop only ends a sentence when followed by whitespace or the
      // end of the currently received text; this avoids splitting decimals.
      final endsHere = isHard || next == null || _isSpace(next);
      if (!endsHere) continue;
      var end = i + 1;
      while (end < text.length && _isSpace(text[end])) {
        end++;
      }
      if (isHard || next != null || force) return end;
      // Soft stop at the current end of stream: wait for more text unless
      // forced at reply end.
      if (i + 1 >= 8) return end;
    }
    if (text.length >= maxChunkLength) {
      final whitespace = text.lastIndexOf(RegExp(r'\s'), maxChunkLength);
      return whitespace > 0 ? whitespace + 1 : maxChunkLength;
    }
    return force ? text.length : -1;
  }

  /// Drains all currently speakable phrases from [pending], returning the
  /// extracted phrases and the unspeakable remainder.
  ({List<String> phrases, String remainder}) drain(
    String pending, {
    required bool force,
  }) {
    final phrases = <String>[];
    var remainder = pending;
    while (true) {
      final boundary = nextBoundary(remainder, force: force);
      if (boundary <= 0) break;
      final chunk = remainder.substring(0, boundary).trim();
      remainder = remainder.substring(boundary);
      if (chunk.isNotEmpty) phrases.add(chunk);
    }
    if (force && remainder.trim().isNotEmpty) {
      phrases.add(remainder.trim());
      remainder = '';
    }
    return (phrases: phrases, remainder: remainder);
  }

  static bool _isSpace(String char) =>
      char == ' ' || char == '\n' || char == '\t' || char == '\r';
}
