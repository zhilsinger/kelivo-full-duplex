import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:Kelivo/core/models/chat_input_data.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/voice/voice_recording_store.dart';
import 'package:Kelivo/features/home/controllers/chat_controller.dart';
import 'package:Kelivo/features/home/controllers/generation_controller.dart';
import 'package:Kelivo/features/home/controllers/stream_controller.dart';
import 'package:Kelivo/features/home/services/message_builder_service.dart';
import 'package:Kelivo/features/home/services/message_generation_service.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';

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

class _NoopBuildContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Uint8List _wav({int bytes = 16000}) => Uint8List(44 + bytes);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;
  final services = <ChatService>[];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kelivo_voice_recordings_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
    SandboxPathResolver.debugSetDirs(
      docsDir: tempDir.path,
      supportDir: tempDir.path,
    );
  });

  tearDown(() async {
    for (final service in services) {
      await service.close();
    }
    services.clear();
    await Hive.close();
    PathProviderPlatform.instance = previousPathProvider;
    SandboxPathResolver.debugSetDirs(docsDir: null, supportDir: null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  ChatService createService() {
    final service = ChatService();
    services.add(service);
    return service;
  }

  String recordingPath(String uri) => SandboxPathResolver.fix(uri);

  Future<({String uri, String messageId})> addVoiceMessage(
    ChatService chat,
    String conversationId,
  ) async {
    final uri = await const VoiceRecordingStore().saveWav(_wav());
    final message = await chat.addMessage(
      conversationId: conversationId,
      role: 'user',
      parts: [
        const TextPart('voice note'),
        VoiceRecordingPart(uri: uri, durationMs: 2400),
      ],
    );
    return (uri: uri, messageId: message.id);
  }

  test('persists only usable pending clips as voice recording parts', () async {
    final parts = await MessageGenerationService.buildPersistedUserMessageParts(
      ChatInputData(
        text: 'hello voice',
        voiceRecordings: [
          PendingVoiceRecording(wav: _wav(), durationMs: 2500),
          PendingVoiceRecording(wav: _wav(bytes: 8000), durationMs: 500),
        ],
      ),
      assistant: null,
    );

    expect(parts, hasLength(2));
    expect((parts[0] as TextPart).text, 'hello voice');
    final recording = parts[1] as VoiceRecordingPart;
    expect(recording.durationMs, 2500);
    expect(
      recording.uri,
      startsWith('kelivo-file:///upload/voice_recordings/voice_'),
    );
    final file = File(recordingPath(recording.uri));
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), _wav().length);
    final saved = Directory(
      '${tempDir.path}/upload/voice_recordings',
    ).listSync().whereType<File>();
    expect(saved, hasLength(1));
  });

  test(
    'user message preview never saves or duplicates pending clips',
    () async {
      final chat = createService();
      await chat.init();
      final context = _NoopBuildContext();
      final builder = MessageBuilderService(
        chatService: chat,
        contextProvider: context,
      );
      final streamController = StreamController(
        onStateChanged: () {},
        getSettingsProvider: () => throw StateError('unused'),
        getCurrentConversationId: () => null,
      );
      final generation = GenerationController(
        chatService: chat,
        chatController: ChatController(chatService: chat),
        streamController: streamController,
        messageBuilderService: builder,
        contextProvider: context,
        onStateChanged: () {},
        getTitleForLocale: (_) => '',
      );
      final generationService = MessageGenerationService(
        chatService: chat,
        messageBuilderService: builder,
        generationController: generation,
        streamController: streamController,
        contextProvider: context,
      );
      final input = ChatInputData(
        text: 'preview only',
        voiceRecordings: [PendingVoiceRecording(wav: _wav(), durationMs: 1500)],
      );

      final preview = await generationService.buildUserMessagePreviewParts(
        input,
        assistant: null,
      );
      expect(preview.whereType<VoiceRecordingPart>(), isEmpty);
      final recordingsDir = Directory(
        '${tempDir.path}/upload/voice_recordings',
      );
      expect(recordingsDir.existsSync(), isFalse);

      final persisted =
          await MessageGenerationService.buildPersistedUserMessageParts(
            input,
            assistant: null,
          );
      expect(persisted.whereType<VoiceRecordingPart>(), hasLength(1));
      expect(recordingsDir.listSync().whereType<File>(), hasLength(1));

      final previewAgain = await generationService.buildUserMessagePreviewParts(
        input,
        assistant: null,
      );
      expect(previewAgain.whereType<VoiceRecordingPart>(), isEmpty);
      expect(recordingsDir.listSync().whereType<File>(), hasLength(1));
    },
  );

  test('deleting a persisted message removes its saved recording', () async {
    final chat = createService();
    await chat.init();
    final conversation = await chat.createConversation(title: 'Voice');
    final seeded = await addVoiceMessage(chat, conversation.id);
    expect(File(recordingPath(seeded.uri)).existsSync(), isTrue);

    await chat.deleteMessage(seeded.messageId);

    expect(File(recordingPath(seeded.uri)).existsSync(), isFalse);
  });

  test('deleting a temporary message removes its saved recording', () async {
    final chat = createService();
    await chat.init();
    final conversation = await chat.createDraftConversation(
      title: 'Temporary voice',
      temporary: true,
    );
    final seeded = await addVoiceMessage(chat, conversation.id);
    expect(File(recordingPath(seeded.uri)).existsSync(), isTrue);

    await chat.deleteMessage(seeded.messageId);

    expect(File(recordingPath(seeded.uri)).existsSync(), isFalse);
  });

  test('deleting a persisted conversation removes its recordings', () async {
    final chat = createService();
    await chat.init();
    final conversation = await chat.createConversation(title: 'Voice');
    final seeded = await addVoiceMessage(chat, conversation.id);
    expect(File(recordingPath(seeded.uri)).existsSync(), isTrue);

    await chat.deleteConversation(conversation.id);

    expect(File(recordingPath(seeded.uri)).existsSync(), isFalse);
  });

  test('deleting a temporary conversation removes its recordings', () async {
    final chat = createService();
    await chat.init();
    final conversation = await chat.createDraftConversation(
      title: 'Temporary voice',
      temporary: true,
    );
    final seeded = await addVoiceMessage(chat, conversation.id);
    expect(File(recordingPath(seeded.uri)).existsSync(), isTrue);

    await chat.deleteConversation(conversation.id);

    expect(File(recordingPath(seeded.uri)).existsSync(), isFalse);
  });

  test('clear all data removes all saved recordings', () async {
    final chat = createService();
    await chat.init();
    final first = await chat.createConversation(title: 'First');
    final second = await chat.createConversation(title: 'Second');
    final firstClip = await addVoiceMessage(chat, first.id);
    final secondClip = await addVoiceMessage(chat, second.id);
    expect(File(recordingPath(firstClip.uri)).existsSync(), isTrue);
    expect(File(recordingPath(secondClip.uri)).existsSync(), isTrue);

    await chat.clearAllData(deleteUploads: false);

    expect(File(recordingPath(firstClip.uri)).existsSync(), isFalse);
    expect(File(recordingPath(secondClip.uri)).existsSync(), isFalse);
    expect(
      Directory('${tempDir.path}/upload/voice_recordings').existsSync(),
      isFalse,
    );
  });

  test(
    'duplicated conversations keep a shared clip until the last is deleted',
    () async {
      final chat = createService();
      await chat.init();
      final source = await chat.createConversation(title: 'Source');
      final seeded = await addVoiceMessage(chat, source.id);

      final duplicate = (await chat.duplicateConversation(source.id))!;
      expect(
        (await chat.loadMessages(
          duplicate.id,
        )).single.parts.whereType<VoiceRecordingPart>().single.uri,
        seeded.uri,
      );

      await chat.deleteConversation(source.id);
      expect(File(recordingPath(seeded.uri)).existsSync(), isTrue);

      await chat.deleteConversation(duplicate.id);
      expect(File(recordingPath(seeded.uri)).existsSync(), isFalse);
    },
  );
}
