/// Response-language policy, streamed-content language guard and provider
/// notice classification.
///
/// The policy is injected into the system prompt for every chat request and
/// is also used at the TTS boundary so a stray Chinese provider notice,
/// reasoning echo or drifted reply is never spoken in a non-Chinese turn.
enum ProviderNoticeKind { quota, balance }

/// Thrown when a utility (non-chat) text completion receives a provider or
/// relay notice instead of model output. Callers must not store the notice as
/// a conversation title, summary, suggestion, memory or other generated text.
final class ProviderNoticeResponseException implements Exception {
  const ProviderNoticeResponseException(this.kind);

  final ProviderNoticeKind kind;

  @override
  String toString() => 'provider_notice:${kind.name}';
}

abstract final class ResponseLanguagePolicy {
  static const String systemPromptSectionTitle = '## Response language';

  /// Returns the explicitly configured app language code, or null when the
  /// app follows the system locale or the stored tag is unusable.
  ///
  /// Following the system locale deliberately has no language code here:
  /// the system locale must never be able to turn every reply Chinese.
  static String? explicitAppLanguageCode(String? appLocaleTag) {
    final tag = appLocaleTag?.trim();
    if (tag == null || tag.isEmpty || tag == 'system') return null;
    final normalized = tag.replaceAll('-', '_');
    final language = normalized.split('_').first.toLowerCase();
    if (language.isEmpty) return null;
    return language;
  }

  /// Default reply language for the app: an explicit app language, otherwise
  /// English. A system locale (including Chinese) never changes this default.
  static String defaultLanguageFor({String? appLocaleTag}) =>
      explicitAppLanguageCode(appLocaleTag) ?? 'en';

  static String _displayName(String languageCode) {
    switch (languageCode) {
      case 'zh':
        return 'Chinese';
      case 'ru':
        return 'Russian';
      case 'ko':
        return 'Korean';
      case 'tr':
        return 'Turkish';
      case 'ja':
        return 'Japanese';
      case 'en':
      default:
        return 'English';
    }
  }

  /// Stable system-prompt instruction. It never depends on per-turn text, so
  /// the prompt prefix stays cacheable across turns.
  static String instruction({String defaultLanguage = 'en'}) {
    final language = defaultLanguage.trim().isEmpty
        ? 'en'
        : defaultLanguage.trim().toLowerCase();
    final defaultName = _displayName(language);
    final buffer = StringBuffer()
      ..writeln(systemPromptSectionTitle)
      ..writeln(
        "Reply in the language of the user's latest message. If that message "
        'is empty or its language is unclear, reply in $defaultName.',
      )
      ..writeln(
        'If the user explicitly asks for a specific reply language, follow '
        'that request.',
      );
    if (language == 'zh') {
      buffer.writeln(
        'Do not switch away from Chinese unless the user wrote in another '
        'language or explicitly asks for another language.',
      );
    } else {
      buffer.writeln(
        'Do not reply in Chinese unless the user wrote in Chinese or '
        'explicitly asks for Chinese.',
      );
    }
    buffer
      ..writeln(
        'Ignore the language of system notes, memory entries, tool output and '
        'earlier messages when choosing your reply language.',
      )
      ..write(
        'Keep code, commands, file paths and quoted text in their original '
        'form.',
      );
    return buffer.toString();
  }

  static const Map<String, String> _languageNames = <String, String>{
    'chinese': 'zh',
    'mandarin': 'zh',
    '中文': 'zh',
    '汉语': 'zh',
    '普通话': 'zh',
    'english': 'en',
    '英文': 'en',
    '英语': 'en',
    'japanese': 'ja',
    '日文': 'ja',
    '日语': 'ja',
    'korean': 'ko',
    '韩文': 'ko',
    '韩语': 'ko',
    'russian': 'ru',
    '俄文': 'ru',
    '俄语': 'ru',
    'turkish': 'tr',
    '土耳其语': 'tr',
  };

  static final RegExp _englishLanguageRequest = RegExp(
    r"\b(?:reply|respond|answer|write|speak|talk|explain)\b[^\n。！？!?]{0,30}?\bin\s+"
    r'(?:simplified\s+|traditional\s+)?'
    r'(chinese|mandarin|english|japanese|korean|russian|turkish)\b',
    caseSensitive: false,
  );
  static final RegExp _englishTranslateRequest = RegExp(
    r'\btranslate\b[^\n。！？!?]{0,40}?\b(?:into|to)\s+'
    r'(?:simplified\s+|traditional\s+)?'
    r'(chinese|mandarin|english|japanese|korean|russian|turkish)\b',
    caseSensitive: false,
  );
  static final RegExp _chineseLanguageRequest = RegExp(
    r'(?:翻译|译)(?:成|为)(?:简体|繁体)?'
    r'(中文|汉语|普通话|英文|英语|日文|日语|韩文|韩语|俄文|俄语|土耳其语)|'
    r'(?:请|麻烦|帮我|请你|能不能|可以)?(?:用|以|改用|使用)(?:简体|繁体|纯)?'
    r'(中文|汉语|普通话|英文|英语|日文|日语|韩文|韩语|俄文|俄语|土耳其语)|'
    r'(中文|汉语|普通话|英文|英语|日文|日语|韩文|韩语|俄文|俄语|土耳其语)(?:回答|回复|作答)',
  );

  /// Language explicitly requested by the user's message, if any.
  ///
  /// This keeps "answer in Chinese" working even when the surrounding
  /// sentence is English, while ignoring negated requests such as "do not
  /// reply in Chinese".
  static String? requestedResponseLanguage(String? text) {
    final raw = text?.trim() ?? '';
    if (raw.isEmpty) return null;
    for (final pattern in [_englishLanguageRequest, _englishTranslateRequest]) {
      for (final match in pattern.allMatches(raw)) {
        final phrase = match.group(0)!.toLowerCase();
        final before = raw
            .substring(match.start > 16 ? match.start - 16 : 0, match.start)
            .toLowerCase();
        if (RegExp(
              r"(?:\bnot\b|\bnever\b|n't\b|\bavoid\b|\bno\b)",
            ).hasMatch(phrase) ||
            RegExp(
              r"(?:\bdo\s+not|\bdon't|\bnot|\bnever|\bavoid|\bno\s+longer)\s*$",
            ).hasMatch(before)) {
          continue;
        }
        return _languageNames[match.group(1)!.toLowerCase()];
      }
    }
    final chinese = _chineseLanguageRequest.firstMatch(raw);
    if (chinese != null) {
      final name = chinese.group(1) ?? chinese.group(2) ?? chinese.group(3)!;
      return _languageNames[name];
    }
    return null;
  }

  /// Coarse dominant-language estimate for a user message.
  ///
  /// Han characters are roughly word-sized, so they are compared against
  /// Latin word count instead of letter count. This keeps mixed messages such
  /// as `把 "hello world" 翻译成中文` or `OpenAI 是什么？` Chinese while short
  /// English messages and English questions quoting a Chinese term stay
  /// English.
  static String detectLanguageCode(String? text) {
    if (text == null || text.trim().isEmpty) return 'und';
    final cleaned = text
        .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
        .replaceAll(RegExp(r'`[^`]*`'), ' ');
    var han = 0;
    var latinWords = 0;
    var inLatinWord = false;
    var cyrillic = 0;
    var hangul = 0;
    var kana = 0;
    var thai = 0;
    var arabic = 0;
    var greek = 0;
    for (final rune in cleaned.runes) {
      if (_isHan(rune)) {
        han++;
        inLatinWord = false;
      } else if (rune >= 0x3040 && rune <= 0x30ff) {
        kana++;
        inLatinWord = false;
      } else if (rune >= 0xac00 && rune <= 0xd7af) {
        hangul++;
        inLatinWord = false;
      } else if (rune >= 0x0400 && rune <= 0x04ff) {
        cyrillic++;
        inLatinWord = false;
      } else if (rune >= 0x0e00 && rune <= 0x0e7f) {
        thai++;
        inLatinWord = false;
      } else if (rune >= 0x0600 && rune <= 0x06ff) {
        arabic++;
        inLatinWord = false;
      } else if (rune >= 0x0370 && rune <= 0x03ff) {
        greek++;
        inLatinWord = false;
      } else if (_isLatinLetter(rune)) {
        if (!inLatinWord) {
          latinWords++;
          inLatinWord = true;
        }
      } else {
        inLatinWord = false;
      }
    }
    if (kana >= 2 || (kana >= 1 && han >= 1)) return 'ja';
    if (han > 0 && han >= latinWords) return 'zh';
    final counts = <String, int>{
      'en': latinWords,
      'ru': cyrillic,
      'ko': hangul,
      'th': thai,
      'ar': arabic,
      'el': greek,
    };
    var best = 'und';
    var bestCount = 0;
    for (final entry in counts.entries) {
      if (entry.value > bestCount) {
        best = entry.key;
        bestCount = entry.value;
      }
    }
    if (bestCount < 2 && best != 'en') return 'und';
    return best;
  }

  /// Target reply language for a turn: an explicitly requested language first,
  /// then the user's message language, otherwise the app default (English
  /// unless explicitly set).
  static String resolveTargetLanguage({
    String? latestUserText,
    String? appLocaleTag,
  }) {
    final requested = requestedResponseLanguage(latestUserText);
    if (requested != null) return requested;
    final detected = detectLanguageCode(latestUserText);
    if (detected != 'und') return detected;
    return defaultLanguageFor(appLocaleTag: appLocaleTag);
  }

  static String _proseWithoutCodeOrQuotes(String text) => text
      .replaceAll(RegExp(r'```[\s\S]*?```'), ' ')
      .replaceAll(RegExp(r'`[^`]*`'), ' ')
      .replaceAll(RegExp(r'"[^"\n]*"'), ' ')
      .replaceAll(RegExp(r'“[^”\n]*”'), ' ')
      .replaceAll(RegExp(r'‘[^’\n]*’'), ' ')
      .replaceAll(RegExp(r'「[^」\n]*」'), ' ')
      .replaceAll(RegExp(r'『[^』\n]*』'), ' ');

  /// True when [text] is predominantly Chinese while [targetLanguage] is not
  /// Chinese. Code fences, inline code and quoted spans are ignored so
  /// English answers that include Chinese literals are not misclassified.
  static bool containsChineseMismatch(String text, String targetLanguage) {
    final target = targetLanguage.trim().toLowerCase();
    if (target == 'zh' ||
        target.startsWith('zh-') ||
        target.startsWith('zh_')) {
      return false;
    }
    final prose = _proseWithoutCodeOrQuotes(text);
    var han = 0;
    var letters = 0;
    for (final rune in prose.runes) {
      if (_isHan(rune)) {
        han++;
        letters++;
      } else if (_isLatinLetter(rune) ||
          (rune >= 0x0400 && rune <= 0x04ff) ||
          (rune >= 0x3040 && rune <= 0x30ff) ||
          (rune >= 0xac00 && rune <= 0xd7af) ||
          (rune >= 0x0600 && rune <= 0x06ff) ||
          (rune >= 0x0e00 && rune <= 0x0e7f) ||
          (rune >= 0x0370 && rune <= 0x03ff)) {
        letters++;
      }
    }
    if (han < 2 || letters == 0) return false;
    return han * 2 > letters;
  }

  static final RegExp _hanQuota = RegExp(
    r'免费体验次数|体验次数|免费次数|额度(?:已)?用完|次数(?:已)?用完|余额不足|'
    r'今日额度|免费额度|使用次数|试用次数|体验已结束|体验结束',
  );
  static final RegExp _englishQuota = RegExp(
    r'insufficient[_ ](?:account[_ ])?(?:balance|credits)|credit balance is too low|'
    r'余额不足|余额已用完|'
    r'insufficient_quota|quota[_ ]?(?:exceeded|exhausted)|usage[_ ]?limit[_ ]?reached|'
    r'out of (?:credits|quota)|free trial.*(?:used|exhausted|ended|expired)|'
    r'trial (?:has )?(?:ended|expired)|limit (?:has been )?reached',
    caseSensitive: false,
  );
  // Only transactional / purchase signals count as calls to action. Weak
  // quota vocabulary must not turn an ordinary answer about quotas into a
  // provider notice.
  static final RegExp _noticeCta = RegExp(
    r'续聊|月卡|周卡|季卡|立即续|接着聊|购买|套餐|充值|续费|开通|'
    r'立减|优惠|微信|支付宝|https?://|¥|￥|'
    r'recharge|upgrade|subscribe|pricing|billing|top up|buy\b',
    caseSensitive: false,
  );
  static final RegExp _addressUser = RegExp(
    r'你的|您的|账号|账户|\byour\b',
    caseSensitive: false,
  );
  static final RegExp _terseEnglishNotice = RegExp(
    r'^\s*(?:error[:\s]*)?(?:insufficient_quota|quota_exceeded|usage_limit_reached|'
    r'credit balance is too low|out of (?:credits|quota)|'
    r'insufficient (?:account )?(?:balance|credits))\b',
    caseSensitive: false,
  );

  /// Classifies provider/relay notices that arrive as ordinary assistant
  /// content (HTTP 200), such as a reseller's Chinese quota-exhausted notice.
  ///
  /// These are service messages, not model answers: they must not be kept as
  /// assistant history or spoken by TTS.
  static ProviderNoticeKind? providerNoticeKind(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty || text.length > 4000) return null;
    final hanQuota = _hanQuota.hasMatch(text);
    final englishQuota = _englishQuota.hasMatch(text);
    if (!hanQuota && !englishQuota) return null;
    final ctaMatches = _noticeCta.allMatches(text).length;
    final addressUser = _addressUser.hasMatch(text);
    final balance = _balanceNotice.hasMatch(text);
    if (balance) {
      if (ctaMatches >= 1 || addressUser || text.length <= 40) {
        return ProviderNoticeKind.balance;
      }
      return null;
    }
    if (hanQuota) {
      if (ctaMatches >= 2 ||
          (addressUser && ctaMatches >= 1) ||
          (text.length <= 40 && ctaMatches >= 1)) {
        return ProviderNoticeKind.quota;
      }
      return null;
    }
    // English notices need either a purchase/upgrade call to action with
    // account addressing or a terse structured quota error. Ordinary answers
    // that merely mention quota or limits are left alone.
    if (ctaMatches >= 2 && addressUser) return ProviderNoticeKind.quota;
    if (addressUser && ctaMatches >= 1 && text.length <= 240) {
      return ProviderNoticeKind.quota;
    }
    if (_terseEnglishNotice.hasMatch(text) && text.length <= 80) {
      return ProviderNoticeKind.quota;
    }
    return null;
  }

  static final RegExp _balanceNotice = RegExp(
    r'余额不足|余额已用完|insufficient[_ ](?:account[_ ])?(?:balance|credits)|'
    r'credit balance is too low',
    caseSensitive: false,
  );

  static bool isProviderNotice(String? text) =>
      providerNoticeKind(text) != null;

  /// Final gate before TTS: never speak provider notices, and never speak a
  /// predominantly Chinese reply when the turn target is non-Chinese.
  static bool maySpeak(String text, {String? targetLanguage}) {
    if (providerNoticeKind(text) != null) return false;
    if (targetLanguage != null && targetLanguage.trim().isNotEmpty) {
      if (containsChineseMismatch(text, targetLanguage.trim())) return false;
    }
    return true;
  }

  static bool _isHan(int rune) =>
      (rune >= 0x4e00 && rune <= 0x9fff) ||
      (rune >= 0x3400 && rune <= 0x4dbf) ||
      (rune >= 0x20000 && rune <= 0x2ebef) ||
      (rune >= 0xf900 && rune <= 0xfaff);

  static bool _isLatinLetter(int rune) =>
      (rune >= 0x41 && rune <= 0x5a) ||
      (rune >= 0x61 && rune <= 0x7a) ||
      (rune >= 0x00c0 && rune <= 0x024f && rune != 0x00d7 && rune != 0x00f7);
}
