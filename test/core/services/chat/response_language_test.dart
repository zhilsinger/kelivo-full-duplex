import 'dart:convert';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/services/api/providers/openai/chat_completions_decoder.dart';
import 'package:Kelivo/core/services/api/stream/sse_decode_loop.dart';
import 'package:Kelivo/core/services/api/stream/sse_event.dart';
import 'package:Kelivo/core/services/api/stream/sse_framing.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk_handler.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/chat/response_language.dart';
import 'package:Kelivo/features/home/services/message_builder_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBuildContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _seanAiNotice =
    '你的 Sean AI 免费体验次数用完啦～刚才的对话已保留\n\n'
    '• 立刻续聊（每天仅 ¥2.27 起 · 月卡立减 ¥30）：\n'
    'DeepSeek / Gemini 无限月卡 ¥68、全模型无限月卡 ¥108、全模型周卡 ¥34.9（立减 ¥15），'
    '有效期内不限次数 · 不限额度 · 不限 Token，微信/支付宝 30 秒回\n'
    'Kelivo 接着聊: https://go.toter.me/buy?from=kelivo\n'
    '• 先看续聊方案 / 领每日免费额度: https://go.toter.me/kelivo?from=kelivo';

void main() {
  group('ResponseLanguagePolicy', () {
    test('defaults to English unless the app language is explicit', () {
      expect(ResponseLanguagePolicy.defaultLanguageFor(), 'en');
      expect(
        ResponseLanguagePolicy.defaultLanguageFor(appLocaleTag: 'system'),
        'en',
      );
      expect(
        ResponseLanguagePolicy.defaultLanguageFor(appLocaleTag: 'en_US'),
        'en',
      );
      expect(
        ResponseLanguagePolicy.defaultLanguageFor(appLocaleTag: 'zh_CN'),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.defaultLanguageFor(appLocaleTag: 'tr_TR'),
        'tr',
      );
    });

    test('instruction explicitly prevents accidental Chinese drift', () {
      final english = ResponseLanguagePolicy.instruction();
      expect(english, contains('## Response language'));
      expect(english, contains('reply in English'));
      expect(english, contains('Do not reply in Chinese unless'));
      expect(english, contains('Ignore the language of system notes'));

      final chinese = ResponseLanguagePolicy.instruction(defaultLanguage: 'zh');
      expect(chinese, contains('reply in Chinese'));
      expect(chinese, contains('Do not switch away from Chinese'));
    });

    test('resolves the user message language ahead of the app default', () {
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: '反正我还会帮你。',
          appLocaleTag: 'en_US',
        ),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: 'English',
          appLocaleTag: 'zh_CN',
        ),
        'en',
      );
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: '...',
          appLocaleTag: null,
        ),
        'en',
      );
    });

    test('honors explicit language requests in English and Chinese', () {
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: 'Please reply in Chinese.',
          appLocaleTag: 'en_US',
        ),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.requestedResponseLanguage(
          'Do not reply in Chinese, answer in English.',
        ),
        'en',
      );
      expect(
        ResponseLanguagePolicy.requestedResponseLanguage(
          'Do not reply in Chinese; explain in English.',
        ),
        'en',
      );
      expect(
        ResponseLanguagePolicy.requestedResponseLanguage(
          '把 "hello world" 翻译成英文',
        ),
        'en',
      );
      expect(ResponseLanguagePolicy.requestedResponseLanguage('请用英文回答'), 'en');
      expect(ResponseLanguagePolicy.requestedResponseLanguage('请用中文回答'), 'zh');
      expect(
        ResponseLanguagePolicy.requestedResponseLanguage(
          'Translate it to English',
        ),
        'en',
      );
    });

    test('handles mixed quoted and short messages', () {
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: '把 "hello world" 翻译成中文',
          appLocaleTag: 'en_US',
        ),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.detectLanguageCode('What does "你好" mean?'),
        'en',
      );
      expect(ResponseLanguagePolicy.detectLanguageCode('好的。'), 'zh');
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: '...',
          appLocaleTag: 'zh_CN',
        ),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: 'OpenAI 是什么？',
          appLocaleTag: 'en_US',
        ),
        'zh',
      );
      expect(
        ResponseLanguagePolicy.resolveTargetLanguage(
          latestUserText: 'English',
          appLocaleTag: 'zh_CN',
        ),
        'en',
      );
    });

    test('keeps user-requested Chinese while gating mismatched Chinese', () {
      expect(
        ResponseLanguagePolicy.containsChineseMismatch('这是一个中文回答。', 'en'),
        isTrue,
      );
      expect(
        ResponseLanguagePolicy.containsChineseMismatch('好的。', 'en'),
        isTrue,
      );
      expect(
        ResponseLanguagePolicy.containsChineseMismatch(
          'The phrase “这是一个中文句子” is quoted.',
          'en',
        ),
        isFalse,
      );
      expect(
        ResponseLanguagePolicy.containsChineseMismatch('这是一个中文回答。', 'zh'),
        isFalse,
      );
      expect(
        ResponseLanguagePolicy.containsChineseMismatch(
          'The Chinese phrase "你好" means hello.',
          'en',
        ),
        isFalse,
      );
      expect(
        ResponseLanguagePolicy.containsChineseMismatch(
          'Use `中文` in the label.',
          'en',
        ),
        isFalse,
      );
    });

    test('classifies provider quota notices returned as assistant content', () {
      expect(
        ResponseLanguagePolicy.providerNoticeKind(_seanAiNotice),
        ProviderNoticeKind.quota,
      );
      expect(
        ResponseLanguagePolicy.providerNoticeKind(
          'Sorry, your free trial has been used. Upgrade your plan at '
          'https://example.com/billing to continue.',
        ),
        ProviderNoticeKind.quota,
      );
      expect(
        ResponseLanguagePolicy.providerNoticeKind('余额不足，请充值后继续使用。'),
        ProviderNoticeKind.balance,
      );
      // Ordinary answers are not notices.
      expect(
        ResponseLanguagePolicy.providerNoticeKind(
          'The storage quota is 10 GB per account.',
        ),
        isNull,
      );
      expect(
        ResponseLanguagePolicy.providerNoticeKind(
          'Per your request, here is an English summary of the document.',
        ),
        isNull,
      );
      expect(
        ResponseLanguagePolicy.providerNoticeKind(
          'Quota exceeded: the API returns HTTP 429 when the per-minute token '
          'limit is reached.',
        ),
        isNull,
      );
      expect(
        ResponseLanguagePolicy.providerNoticeKind('这个接口的免费额度是每天 1000 次。'),
        isNull,
      );
    });

    test('speech gate blocks notices and mismatched Chinese only', () {
      expect(
        ResponseLanguagePolicy.maySpeak(_seanAiNotice, targetLanguage: 'en'),
        isFalse,
      );
      expect(
        ResponseLanguagePolicy.maySpeak('这是一个中文回答。', targetLanguage: 'en'),
        isFalse,
      );
      expect(
        ResponseLanguagePolicy.maySpeak('这是一个中文回答。', targetLanguage: 'zh'),
        isTrue,
      );
      expect(
        ResponseLanguagePolicy.maySpeak(
          'A normal English answer.',
          targetLanguage: 'en',
        ),
        isTrue,
      );
    });
  });

  group('system prompt injection', () {
    test('default assistant with no prompt still gets a language policy', () {
      final builder = MessageBuilderService(
        chatService: ChatService(),
        contextProvider: _FakeBuildContext(),
      );
      final messages = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'Hello'},
      ];
      builder.injectSystemPrompt(
        messages,
        const Assistant(id: 'default', name: 'Default Assistant'),
        'model',
      );
      expect(messages.first['role'], 'system');
      final system = messages.first['content'] as String;
      expect(system, contains('## Response language'));
      expect(system, contains('reply in English'));
      expect(system, contains('Do not reply in Chinese unless'));
    });

    testWidgets('persona prompt keeps the language policy after it', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox();
            },
          ),
        ),
      );
      final builder = MessageBuilderService(
        chatService: ChatService(),
        contextProvider: context,
      );
      final messages = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'Hello'},
      ];
      builder.injectSystemPrompt(
        messages,
        const Assistant(
          id: 'custom',
          name: 'Custom',
          systemPrompt: 'You are a careful editor.',
        ),
        'model',
      );
      final system = messages.first['content'] as String;
      expect(system, startsWith('You are a careful editor.'));
      expect(system, endsWith('form.'));
      expect(system, contains('## Response language'));
    });

    test('explicit Chinese app language changes only the fallback', () {
      final builder = MessageBuilderService(
        chatService: ChatService(),
        contextProvider: _FakeBuildContext(),
      );
      final messages = <Map<String, dynamic>>[
        {'role': 'user', 'content': 'Hello'},
      ];
      builder.injectSystemPrompt(
        messages,
        const Assistant(id: 'default', name: 'Default'),
        'model',
        defaultResponseLanguage: 'zh',
      );
      final system = messages.first['content'] as String;
      expect(system, contains('reply in Chinese'));
      expect(system, contains("language of the user's latest message"));
    });
  });

  group('DeepSeek stream decoding', () {
    test('Chinese reasoning_content never enters visible content', () {
      final decoder = ChatCompletionsStreamDecoder(needsReasoningEcho: true);
      final handler = StreamChunkHandler()..arrivalText = '';
      for (final data in [
        {
          'choices': [
            {
              'delta': {'reasoning_content': '我需要用中文思考。'},
              'finish_reason': null,
            },
          ],
        },
        {
          'choices': [
            {
              'delta': {'content': 'Hello there.'},
              'finish_reason': 'stop',
            },
          ],
        },
      ]) {
        for (final chunk
            in decoder.accept(SseEvent(data: jsonEncode(data))).chunks) {
          handler.handle(chunk);
        }
      }
      expect(handler.arrivalText, 'Hello there.');
      expect(handler.arrivalText, isNot(contains('中文')));
      expect(
        handler.parts.whereType<ReasoningPart>().single.text,
        contains('中文'),
      );
      expect(handler.parts.whereType<TextPart>().single.text, 'Hello there.');
    });

    test(
      'UTF-8 split across SSE byte chunks decodes without corruption',
      () async {
        final payload =
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'reasoning_content': '用中文思考', 'content': 'Hello'},
                },
              ],
            })}\n\n'
            'data: [DONE]\n\n';
        final bytes = utf8.encode(payload);
        final decoder = ChatCompletionsStreamDecoder();
        final chunks = await decodeSseEvents(
          parseSseEvents(
            Stream.fromIterable([
              for (final byte in bytes) [byte],
            ]),
          ),
          decoder,
        ).toList();
        final content = chunks
            .whereType<TextDelta>()
            .map((chunk) => chunk.text)
            .join();
        final reasoning = chunks
            .whereType<ReasoningDelta>()
            .map((chunk) => chunk.text)
            .join();
        expect(content, 'Hello');
        expect(reasoning, '用中文思考');
      },
    );
  });
}
