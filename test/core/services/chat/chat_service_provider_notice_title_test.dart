import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/database/chat_database_repository.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';

import '../../../support/provider_notice_fixtures.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;

  @override
  Future<String?> getApplicationCachePath() async => '$path/cache';

  @override
  Future<String?> getTemporaryPath() async => '$path/tmp';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late PathProviderPlatform previousPathProvider;
  late ChatDatabaseRepository repository;
  final services = <ChatService>[];

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'kelivo_notice_title_service_',
    );
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(directory.path);
    repository = ChatDatabaseRepository.open(
      file: File('${directory.path}/kelivo.db'),
    );
    await repository.ensureReady();
  });

  tearDown(() async {
    for (final service in services) {
      await service.close().timeout(const Duration(seconds: 10));
    }
    services.clear();
    PathProviderPlatform.instance = previousPathProvider;
    await repository.close().timeout(const Duration(seconds: 10));
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<ChatService> startService() async {
    final service = ChatService(existingRepository: repository);
    services.add(service);
    await service.init();
    return service;
  }

  Future<void> writeRawLabels(
    String conversationId, {
    String? title,
    String? summary,
    List<String>? suggestions,
  }) async {
    final conversation = (await repository.getConversation(conversationId))!;
    await repository.putConversation(
      conversation.copyWith(
        title: title,
        summary: summary,
        chatSuggestions: suggestions,
      ),
    );
  }

  group('write guards', () {
    test('renameConversation rejects provider notice titles', () async {
      final service = await startService();
      final convo = await service.createConversation(title: 'New Chat');
      final revision = service.conversationListRevision;

      await service.renameConversation(convo.id, seanAiQuotaNoticeMarkdown);
      await service.renameConversation(convo.id, seanAiQuotaNoticeHeader);
      await service.renameConversation(convo.id, englishQuotaNotice);

      expect(service.getConversation(convo.id)!.title, 'New Chat');
      expect((await repository.getConversation(convo.id))!.title, 'New Chat');
      expect(service.conversationListRevision, revision);

      await service.renameConversation(convo.id, 'Dark mode chat');
      expect(service.getConversation(convo.id)!.title, 'Dark mode chat');
      expect(
        (await repository.getConversation(convo.id))!.title,
        'Dark mode chat',
      );
      expect(service.conversationListRevision, greaterThan(revision));
    });

    test('updateConversationSummary ignores provider notices', () async {
      final service = await startService();
      final convo = await service.createConversation(title: 'Chat');

      await service.updateConversationSummary(convo.id, 'Valid summary', 2);
      await service.updateConversationSummary(
        convo.id,
        seanAiQuotaNoticeMarkdown,
        3,
      );
      await service.updateConversationSummary(
        convo.id,
        seanAiQuotaNoticeHeader,
        4,
      );

      final after = service.getConversation(convo.id)!;
      expect(after.summary, 'Valid summary');
      expect(after.lastSummarizedMessageCount, 2);
      expect(
        (await repository.getConversation(convo.id))!.summary,
        'Valid summary',
      );
    });

    test('assistant summary recall excludes notice summaries', () async {
      final service = await startService();
      final convo = await service.createConversation(
        title: 'Chat',
        assistantId: 'assistant-1',
      );
      service.getConversation(convo.id)!.summary = seanAiQuotaNoticeMarkdown;
      expect(
        service.getConversationsWithSummaryForAssistant('assistant-1'),
        isEmpty,
      );

      service.getConversation(convo.id)!.summary = 'Valid summary';
      expect(
        service.getConversationsWithSummaryForAssistant('assistant-1'),
        hasLength(1),
      );
    });

    test('updateConversationSuggestions drops provider notices', () async {
      final service = await startService();
      final convo = await service.createConversation(title: 'Chat');

      await service.updateConversationSuggestions(convo.id, [
        seanAiQuotaNoticeHeader,
        'Normal follow-up',
        seanAiQuotaNoticeMarkdown,
        '  Another valid question  ',
      ]);

      final after = service.getConversation(convo.id)!;
      expect(after.chatSuggestions, [
        'Normal follow-up',
        'Another valid question',
      ]);
      expect((await repository.getConversation(convo.id))!.chatSuggestions, [
        'Normal follow-up',
        'Another valid question',
      ]);
    });
  });

  group('load-time repair', () {
    test('repairs dirty title from the first valid user message', () async {
      final first = await startService();
      final convo = await first.createConversation(title: 'New Chat');
      await first.addMessage(
        conversationId: convo.id,
        role: 'user',
        content: seanAiQuotaNoticeMarkdown,
      );
      await first.addMessage(
        conversationId: convo.id,
        role: 'user',
        content: '  Explain\n  liquid   glass  ',
      );
      await first.addMessage(
        conversationId: convo.id,
        role: 'assistant',
        content: 'It is an amorphous solid.',
      );
      await writeRawLabels(
        convo.id,
        title: seanAiQuotaNoticeMarkdown,
        summary: seanAiQuotaNoticeMarkdown,
        suggestions: [seanAiQuotaNoticeHeader, 'What is the melting point?'],
      );
      await first.close();
      services.remove(first);

      final restarted = await startService();
      final repaired = restarted.getConversation(convo.id)!;
      expect(repaired.title, 'Explain liquid glass');
      expect(repaired.summary, isNull);
      expect(repaired.chatSuggestions, ['What is the melting point?']);

      final persisted = (await repository.getConversation(convo.id))!;
      expect(persisted.title, 'Explain liquid glass');
      expect(persisted.summary, isNull);
      expect(persisted.chatSuggestions, ['What is the melting point?']);
    });

    test('clears a dirty title when no valid user message exists', () async {
      final first = await startService();
      final convo = await first.createConversation(title: 'New Chat');
      await first.addMessage(
        conversationId: convo.id,
        role: 'assistant',
        content: 'Welcome!',
      );
      await writeRawLabels(convo.id, title: seanAiQuotaNoticeHeader);
      await first.close();
      services.remove(first);

      final restarted = await startService();
      expect(restarted.getConversation(convo.id)!.title, '');
      expect((await repository.getConversation(convo.id))!.title, '');
    });

    test('valid titles, summaries and suggestions are untouched', () async {
      final first = await startService();
      final convo = await first.createConversation(title: 'Keep this title');
      await first.addMessage(
        conversationId: convo.id,
        role: 'user',
        content: 'Hello',
      );
      await writeRawLabels(
        convo.id,
        title: 'Keep this title',
        summary: 'A valid summary',
        suggestions: ['Valid suggestion'],
      );
      await first.close();
      services.remove(first);

      final restarted = await startService();
      final after = restarted.getConversation(convo.id)!;
      expect(after.title, 'Keep this title');
      expect(after.summary, 'A valid summary');
      expect(after.chatSuggestions, ['Valid suggestion']);
    });

    test('repair preserves a tool-call turn and its messages', () async {
      final first = await startService();
      final convo = await first.createConversation(title: 'New Chat');
      await first.addMessage(
        conversationId: convo.id,
        role: 'user',
        content: 'Search for today\'s weather',
      );
      await first.addMessage(
        conversationId: convo.id,
        role: 'assistant',
        content: 'It is sunny.',
        parts: const [
          ToolCallPart('{"id":"call_1","name":"search_web"}'),
          TextPart('It is sunny.'),
        ],
      );
      await writeRawLabels(convo.id, title: seanAiQuotaNoticeMarkdown);
      await first.close();
      services.remove(first);

      final restarted = await startService();
      expect(
        restarted.getConversation(convo.id)!.title,
        'Search for today\'s weather',
      );
      await restarted.loadMessages(convo.id);
      final messages = restarted.getMessages(convo.id);
      expect(messages, hasLength(2));
      expect(messages.last.parts.whereType<ToolCallPart>(), hasLength(1));
      expect(
        messages.last.parts.whereType<TextPart>().last.text,
        'It is sunny.',
      );
    });
  });
}
