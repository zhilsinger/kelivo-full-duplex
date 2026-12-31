import 'package:flutter_test/flutter_test.dart';

import 'package:Kelivo/core/services/chat/conversation_title_policy.dart';

import '../../../support/provider_notice_fixtures.dart';

void main() {
  group('ConversationTitlePolicy.isProviderNotice', () {
    test('recognizes the full Chinese Sean AI quota notice', () {
      expect(
        ConversationTitlePolicy.isProviderNotice(seanAiQuotaNotice),
        isTrue,
      );
      expect(
        ConversationTitlePolicy.isProviderNotice(seanAiQuotaNoticeMarkdown),
        isTrue,
      );
    });

    test('recognizes the truncated notice header without links', () {
      expect(
        ConversationTitlePolicy.isProviderNotice(seanAiQuotaNoticeHeader),
        isTrue,
      );
      // Even after the markdown is stripped or truncated mid-sentence.
      expect(
        ConversationTitlePolicy.isProviderNotice(
          '你的 Sean AI 免费体验次数用完啦～刚才的对话已保留',
        ),
        isTrue,
      );
    });

    test('recognizes English quota notices', () {
      expect(
        ConversationTitlePolicy.isProviderNotice(englishQuotaNotice),
        isTrue,
      );
    });

    test('accepts ordinary valid titles, including quota topics', () {
      for (final title in [
        'Dark mode chat',
        'New Chat',
        '新对话',
        validQuotaTopicTitle,
        'Quota usage per account',
        'Balance sheet review',
        'Trial version comparison',
        'Weekly report script',
      ]) {
        expect(
          ConversationTitlePolicy.isProviderNotice(title),
          isFalse,
          reason: title,
        );
      }
    });

    test('empty and whitespace text is not a notice', () {
      expect(ConversationTitlePolicy.isProviderNotice(null), isFalse);
      expect(ConversationTitlePolicy.isProviderNotice(''), isFalse);
      expect(ConversationTitlePolicy.isProviderNotice('  \n\t '), isFalse);
    });
  });

  group('ConversationTitlePolicy.sanitize', () {
    test('trims valid titles and rejects notices and empties', () {
      expect(
        ConversationTitlePolicy.sanitize('  Dark mode chat  '),
        'Dark mode chat',
      );
      expect(ConversationTitlePolicy.sanitize(seanAiQuotaNotice), isNull);
      expect(ConversationTitlePolicy.sanitize(seanAiQuotaNoticeHeader), isNull);
      expect(ConversationTitlePolicy.sanitize('   '), isNull);
      expect(ConversationTitlePolicy.sanitize(null), isNull);
    });
  });

  group('ConversationTitlePolicy.displayTitle', () {
    test('falls back only for empty or notice titles', () {
      expect(
        ConversationTitlePolicy.displayTitle('Open chat', 'New Chat'),
        'Open chat',
      );
      expect(
        ConversationTitlePolicy.displayTitle(seanAiQuotaNotice, 'New Chat'),
        'New Chat',
      );
      expect(
        ConversationTitlePolicy.displayTitle(seanAiQuotaNoticeHeader, '新对话'),
        '新对话',
      );
      expect(ConversationTitlePolicy.displayTitle('', 'New Chat'), 'New Chat');
      expect(
        ConversationTitlePolicy.displayTitle(null, 'New Chat'),
        'New Chat',
      );
    });
  });

  group('ConversationTitlePolicy.deriveFromMessage', () {
    test('collapses whitespace and keeps short messages', () {
      expect(
        ConversationTitlePolicy.deriveFromMessage('  Hello\n\n  world  '),
        'Hello world',
      );
    });

    test('skips empty and notice messages', () {
      expect(ConversationTitlePolicy.deriveFromMessage('   '), isNull);
      expect(ConversationTitlePolicy.deriveFromMessage(null), isNull);
      expect(
        ConversationTitlePolicy.deriveFromMessage(seanAiQuotaNoticeMarkdown),
        isNull,
      );
    });

    test('caps long messages at 40 code points without splitting runes', () {
      final derived = ConversationTitlePolicy.deriveFromMessage(
        '${'😀' * 30}${'a' * 30}',
      );
      expect(derived, isNotNull);
      expect(derived!.runes.length, 40);
      expect(derived, '${'😀' * 30}${'a' * 10}');
    });
  });
}
