import 'response_language.dart';

/// Rules for text that may be stored or shown as a conversation title, a
/// generated conversation summary or a chat suggestion.
///
/// Relays sometimes answer utility requests (title/summary/suggestions) with
/// an ordinary HTTP 200 quota/account notice in Chinese or English. Such text
/// is service messaging, never model output, so it must never become a
/// conversation title, drawer/history label or fallback title.
abstract final class ConversationTitlePolicy {
  /// Longest fallback title derived from a user's message text.
  static const int derivedTitleMaxChars = 40;

  static final RegExp _whitespace = RegExp(r'\s+');

  // Truncated or single-line copies of the Chinese quota notice may drop the
  // purchase links, but they still address the account about an exhausted
  // free trial/quota. Keep these specific to trial/quota phrasing so ordinary
  // titles about quotas are not misclassified.
  static final RegExp _noticeHeader = RegExp(
    r'(?:你的|您的|账号|账户)[\s\S]{0,24}'
    r'(?:免费体验次数|体验次数|免费次数|免费额度|今日额度|使用次数|试用次数)'
    r'[\s\S]{0,12}(?:用完|耗尽|不足|结束|到期|失效)',
  );
  static final RegExp _terseHanQuota = RegExp(
    r'(?:免费体验次数|体验次数|免费次数|试用次数)'
    r'[\s\S]{0,8}(?:用完|耗尽|不足|结束|到期|失效)',
  );

  static String _normalize(String? text) =>
      (text ?? '').replaceAll(_whitespace, ' ').trim();

  /// True when [text] is provider/relay service notice text.
  static bool isProviderNotice(String? text) {
    final normalized = _normalize(text);
    if (normalized.isEmpty) return false;
    if (ResponseLanguagePolicy.providerNoticeKind(normalized) != null) {
      return true;
    }
    return _noticeHeader.hasMatch(normalized) ||
        _terseHanQuota.hasMatch(normalized);
  }

  /// Trimmed [title] when it is safe to store/display, otherwise null.
  ///
  /// Empty titles return null so callers can substitute their localized
  /// default title.
  static String? sanitize(String? title) {
    final trimmed = (title ?? '').trim();
    if (trimmed.isEmpty || isProviderNotice(trimmed)) return null;
    return trimmed;
  }

  /// Safe display label for a conversation title with a localized [fallback].
  static String displayTitle(String? title, String fallback) =>
      sanitize(title) ?? fallback;

  /// Derives a safe fallback title from a user's message text.
  ///
  /// Returns null when the message is empty or itself notice text. Whitespace
  /// (including newlines) is collapsed and long messages are truncated to
  /// [derivedTitleMaxChars] code points.
  static String? deriveFromMessage(String? message) {
    final normalized = _normalize(message);
    if (normalized.isEmpty || isProviderNotice(normalized)) return null;
    final runes = normalized.runes;
    if (runes.length <= derivedTitleMaxChars) return normalized;
    return String.fromCharCodes(runes.take(derivedTitleMaxChars)).trimRight();
  }
}
