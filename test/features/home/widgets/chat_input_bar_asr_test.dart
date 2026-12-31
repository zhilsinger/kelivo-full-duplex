import '../../../support/business_test_harness.dart';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:Kelivo/core/models/chat_input_data.dart';
import 'package:Kelivo/core/models/conversation.dart';
import 'package:Kelivo/features/subagent/subagent_detail.dart';
import 'package:Kelivo/desktop/desktop_settings_navigation_bus.dart';
import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/providers/assistant_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/asr/asr_audio_capture.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/asr/system_asr_service.dart';
import 'package:Kelivo/core/services/voice/full_duplex_call_state.dart';
import 'package:Kelivo/features/home/widgets/chat_input_bar.dart';
import 'package:Kelivo/l10n/app_localizations.dart';

void main() {
  Widget harness({
    required SettingsProvider settings,
    required AsrProvider asr,
    required TextEditingController controller,
    ChatInputBarController? mediaController,
    String? modelId,
    Future<ChatInputSubmissionResult> Function(ChatInputData)? onSend,
    String? conversationId,
    bool subtask = false,
  }) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: asr),
        ChangeNotifierProvider.value(
          value: AssistantProvider(
            preferences: createBusinessTestPreferences(),
          ),
        ),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: subtask
              ? SubagentReplyComposer(
                  child: Conversation(
                    id: 'child',
                    title: 'Task',
                    chatModelProvider: modelId == null ? null : 'Gemini',
                    chatModelId: modelId,
                  ),
                  controller: controller,
                  hint: 'Follow up',
                  onSend:
                      onSend ?? (_) async => ChatInputSubmissionResult.rejected,
                )
              : ChatInputBar(
                  conversationId: conversationId,
                  controller: controller,
                  mediaController: mediaController,
                  asrProvider: asr,
                  chatModelProviderKey: modelId == null ? null : 'Gemini',
                  chatModelId: modelId,
                  onSend:
                      onSend ?? (_) async => ChatInputSubmissionResult.rejected,
                ),
        ),
      ),
    );
  }

  testWidgets('microphone is hidden until the user adds an ASR service', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final asr = AsrProvider();
    final controller = TextEditingController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.pump();

    expect(find.byTooltip('Voice input'), findsNothing);
  });

  testWidgets('voice input does not start while a full-duplex call is live', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setAsrServices([SystemAsrOptions(id: 'call-system')]);
    final backend = _FakeSystemBackend();
    final asr = AsrProvider(systemService: SystemAsrService(backend: backend));
    final controller = TextEditingController(text: 'draft');
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);
    addTearDown(() => fullDuplexCallActive.value = false);
    fullDuplexCallActive.value = true;

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();

    expect(asr.isActive, isFalse);
    expect(find.byTooltip('Stop and transcribe to input'), findsNothing);
    expect(controller.text, 'draft');
  });

  testWidgets(
    'the subtask microphone opens existing voice settings when a text-only model has no recognizer',
    (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      final asr = AsrProvider();
      final draft = TextEditingController(text: 'Keep this draft');
      addTearDown(asr.dispose);
      addTearDown(draft.dispose);
      final destinations = <DesktopSettingsPane>[];
      final sub = DesktopSettingsNavigationBus.instance.listenForPane(
        (target) => destinations.add(target.pane),
      );
      addTearDown(sub.cancel);
      await tester.pumpWidget(
        harness(settings: settings, asr: asr, controller: draft, subtask: true),
      );
      final l = AppLocalizations.of(
        tester.element(find.byType(SubagentReplyComposer)),
      )!;
      await tester.tap(find.byTooltip(l.asrServicesSectionTitle));
      await tester.pump();
      expect(destinations, [DesktopSettingsPane.voice]);
      expect(asr.isActive, isFalse);
      expect(draft.text, 'Keep this draft');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('system ASR replaces partials from a stable draft base', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final option = SystemAsrOptions(id: 'system-test');
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final backend = _FakeSystemBackend();
    final asr = AsrProvider(systemService: SystemAsrService(backend: backend));
    final controller = TextEditingController(text: 'draft');
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();

    backend.emitTranscript('hello', false);
    await tester.pump();
    expect(controller.text, 'draft hello');
    backend.emitTranscript('hello world', false);
    await tester.pump();
    expect(controller.text, 'draft hello world');

    await tester.tap(find.byTooltip('Stop and transcribe to input'));
    await tester.pumpAndSettle();
    expect(controller.text, 'draft hello world');
    expect(find.byTooltip('Voice input'), findsOneWidget);
  });

  testWidgets(
    'subtask microphone sends only the final transcript to its own editor',
    (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      await settings.setAsrServices([SystemAsrOptions(id: 'subtask-system')]);
      final backend = _FakeSystemBackend();
      final asr = AsrProvider(
        systemService: SystemAsrService(backend: backend),
      );
      final draft = TextEditingController(text: 'Please');
      final sent = <ChatInputData>[];
      addTearDown(asr.dispose);
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        harness(
          settings: settings,
          asr: asr,
          controller: draft,
          subtask: true,
          onSend: (input) async {
            sent.add(input);
            return ChatInputSubmissionResult.sent;
          },
        ),
      );
      final shared = tester.widget<ChatInputBar>(find.byType(ChatInputBar));
      expect(shared.conversationId, 'child');
      final l = AppLocalizations.of(tester.element(find.byType(ChatInputBar)))!;
      expect(find.byTooltip(l.chatInputBarMoreTooltip), findsNothing);
      await tester.tap(find.byTooltip(l.chatInputBarVoiceInputTooltip));
      await tester.pump();
      backend.emitTranscript('look', false);
      await tester.pump();
      backend.emitTranscript('hello world', false);
      await tester.pump();
      await tester.tap(find.byTooltip(l.chatInputBarVoiceSendTooltip));
      await tester.pumpAndSettle();
      expect(sent.single.text, 'Please hello world');
      expect(draft.text, isEmpty);
    },
  );

  testWidgets('cancelling ASR restores the exact original editing value', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final option = SystemAsrOptions(id: 'system-test');
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final backend = _FakeSystemBackend();
    final asr = AsrProvider(systemService: SystemAsrService(backend: backend));
    final controller = TextEditingController(text: '保留内容')
      ..selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    final original = controller.value;
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    backend.emitTranscript('临时识别', false);
    await tester.pump();

    await tester.tap(find.byTooltip('Discard recording'));
    await tester.pumpAndSettle();
    expect(controller.value, original);
  });

  testWidgets('voice waveform advances on a steady 60 ms sampling clock', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final option = SystemAsrOptions(id: 'system-test');
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final backend = _FakeSystemBackend();
    final asr = AsrProvider(systemService: SystemAsrService(backend: backend));
    final controller = TextEditingController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    backend.emitSoundLevel(-12);
    await tester.pump();

    dynamic waveform = tester.widget(
      find.byKey(const ValueKey('voice-waveform')),
    );
    expect(waveform.levels, isEmpty);
    await tester.pump(const Duration(milliseconds: 65));
    waveform = tester.widget(find.byKey(const ValueKey('voice-waveform')));
    final firstCount = (waveform.levels as List<double>).length;
    expect(firstCount, greaterThan(0));
    final waveformPaint = find.descendant(
      of: find.byKey(const ValueKey('voice-waveform')),
      matching: find.byType(CustomPaint),
    );
    expect(waveformPaint, findsOneWidget);
    expect(tester.getSize(waveformPaint).width, greaterThan(0));
    expect(tester.getSize(waveformPaint).height, 32);

    await tester.pump(const Duration(milliseconds: 180));
    waveform = tester.widget(find.byKey(const ValueKey('voice-waveform')));
    expect((waveform.levels as List<double>).length, greaterThan(firstCount));

    await tester.tap(find.byTooltip('Discard recording'));
    await tester.pumpAndSettle();
  });

  testWidgets('local transcription shows a custom recognizing indicator', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    final transcription = Completer<String>();
    var transcriptionCalls = 0;
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) {
        transcriptionCalls++;
        return transcription.future;
      },
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(settings: settings, asr: asr, controller: controller),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(_pcm16(6000));
    await tester.pump(const Duration(milliseconds: 65));

    expect(asr.soundLevel, greaterThan(0));
    final dynamic localWaveform = tester.widget(
      find.byKey(const ValueKey('voice-waveform')),
    );
    expect((localWaveform.levels as List<double>).last, greaterThan(0));
    final localWaveformPaint = find.descendant(
      of: find.byKey(const ValueKey('voice-waveform')),
      matching: find.byType(CustomPaint),
    );
    expect(tester.getSize(localWaveformPaint).width, greaterThan(0));
    expect(tester.getSize(localWaveformPaint).height, 32);

    await tester.tap(find.byTooltip('Stop and transcribe to input'));
    await tester.pump();

    expect(
      find.byKey(const ValueKey('voice-transcribing-indicator')),
      findsOneWidget,
    );
    expect(find.text('Recognizing…'), findsOneWidget);
    expect(transcriptionCalls, 1);

    await tester.tap(find.byTooltip('Stop and transcribe to input'));
    await tester.pump();
    expect(transcriptionCalls, 1);

    transcription.complete('local result');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    for (var attempt = 0; attempt < 10 && controller.text.isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 200));

    expect(controller.text, 'local result');
    expect(
      find.byKey(const ValueKey('voice-transcribing-indicator')),
      findsNothing,
    );
  });

  _audioRecordingTests(harness);
}

void _audioRecordingTests(
  Widget Function({
    required SettingsProvider settings,
    required AsrProvider asr,
    required TextEditingController controller,
    ChatInputBarController? mediaController,
    String? modelId,
    Future<ChatInputSubmissionResult> Function(ChatInputData)? onSend,
    String? conversationId,
    bool subtask,
  })
  harness,
) {
  late Directory tempDir;
  late PathProviderPlatform previousPathProvider;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('kelivo_voice_audio_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<DocumentAttachment>> waitForDocuments(
    WidgetTester tester,
    ChatInputBarController media,
  ) async {
    // File writes need real async time; allow for a loaded test machine.
    for (var attempt = 0; attempt < 100; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      final docs = media.snapshotInput('').documents;
      if (docs.isNotEmpty) return docs;
    }
    return const [];
  }

  testWidgets('audio models get a recording microphone without ASR', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final capture = _FakeAudioCapture();
    final asr = AsrProvider(audioCaptureFactory: () => capture);
    final controller = TextEditingController(text: 'draft');
    final media = ChatInputBarController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
      ),
    );
    expect(find.byTooltip('Voice input'), findsNothing);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        modelId: 'gemini-2.5-flash',
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump();

    expect(find.byTooltip('Send recording'), findsOneWidget);
    await tester.tap(find.byTooltip('Stop and attach as audio'));
    final docs = await waitForDocuments(tester, media);

    expect(docs, hasLength(1));
    expect(docs.single.mime, 'audio/wav');
    expect(docs.single.fileName, startsWith('voice_'));
    expect(File(docs.single.path).lengthSync(), 44 + 16000);
    expect(controller.text, 'draft');
  });

  testWidgets(
    'subtask sends a native audio attachment when its assigned model accepts audio',
    (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      final capture = _FakeAudioCapture();
      final asr = AsrProvider(audioCaptureFactory: () => capture);
      final draft = TextEditingController();
      final sent = <ChatInputData>[];
      addTearDown(asr.dispose);
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        harness(
          settings: settings,
          asr: asr,
          controller: draft,
          subtask: true,
          modelId: 'gemini-2.5-flash',
          onSend: (input) async {
            sent.add(input);
            return ChatInputSubmissionResult.sent;
          },
        ),
      );
      await tester.tap(find.byTooltip('Voice input'));
      await tester.pump();
      capture.add(Uint8List(16000));
      await tester.pump();
      await tester.tap(find.byTooltip('Send recording'));
      for (var i = 0; sent.isEmpty && i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      final audio = sent.single.documents.single;
      expect(audio.mime, 'audio/wav');
      expect(File(audio.path).lengthSync(), 16044);
      expect(sent.single.text, isEmpty);
    },
  );

  testWidgets('ASR recordings can end as audio and keep the draft text', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    var transcriptionCalls = 0;
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) async {
        transcriptionCalls++;
        return 'unused';
      },
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController(text: 'draft');
    final media = ChatInputBarController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        modelId: 'gemini-2.5-flash',
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump();

    expect(find.byTooltip('Stop and transcribe to input'), findsOneWidget);
    await tester.tap(find.byTooltip('Stop and attach as audio'));
    final docs = await waitForDocuments(tester, media);

    expect(docs.single.mime, 'audio/wav');
    expect(transcriptionCalls, 0);
    expect(controller.text, 'draft');
  });

  testWidgets('a recording cancelled while finishing is never sent', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final capture = _FakeAudioCapture();
    final asr = AsrProvider(audioCaptureFactory: () => capture);
    final controller = TextEditingController(text: 'draft');
    final media = ChatInputBarController();
    var sends = 0;
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        modelId: 'gemini-2.5-flash',
        onSend: (_) async {
          sends++;
          return ChatInputSubmissionResult.sent;
        },
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump();

    capture.stopGate = Completer<void>();
    await tester.tap(find.byTooltip('Send recording'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    controller.text = 'typed after cancel';
    capture.stopGate!.complete();
    await waitForDocuments(tester, media);

    expect(sends, 0);
    expect(media.snapshotInput('').documents, isEmpty);
    expect(controller.text, 'typed after cancel');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // Let the resume re-enable and tooltip timers run out.
    await tester.pump(const Duration(seconds: 2));
  });

  for (final asAudio in [false, true]) {
    testWidgets('switching conversation while finishing keeps the new draft '
        '(${asAudio ? 'audio' : 'text'})', (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      final option = SherpaOnnxAsrOptions(
        id: 'local-test',
        modelId: 'local-model',
      );
      await settings.setAsrServices(<AsrServiceOptions>[option]);
      final capture = _FakeAudioCapture();
      final transcription = Completer<String>();
      final asr = AsrProvider(
        audioCaptureFactory: () => capture,
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) => transcription.future,
      );
      await asr.refreshAvailability(option);
      final controller = TextEditingController(text: 'draft A');
      final media = ChatInputBarController();
      var sends = 0;
      addTearDown(asr.dispose);
      addTearDown(controller.dispose);
      Widget build(String conversationId) => harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        modelId: 'gemini-2.5-flash',
        conversationId: conversationId,
        onSend: (_) async {
          sends++;
          return ChatInputSubmissionResult.sent;
        },
      );

      await tester.pumpWidget(build('A'));
      await tester.tap(find.byTooltip('Voice input'));
      await tester.pump();
      capture.add(Uint8List(16000));
      await tester.pump();

      if (asAudio) capture.stopGate = Completer<void>();
      await tester.tap(
        find.byTooltip(
          asAudio ? 'Stop and attach as audio' : 'Transcribe and send',
        ),
      );
      await tester.pump();
      await tester.pumpWidget(build('B'));
      controller.text = 'draft B';
      if (asAudio) {
        capture.stopGate!.complete();
      } else {
        transcription.complete('words from A');
      }
      await waitForDocuments(tester, media);

      expect(sends, 0);
      expect(controller.text, 'draft B');
      expect(media.snapshotInput('').documents, isEmpty);
      expect(find.byTooltip('Voice input'), findsOneWidget);
      // The abandoned finish still runs out its 2 s capture-done timeout.
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a failed start throwing late keeps the retried recording', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    final denied = _FakeAudioCapture(permission: false)
      ..disposeGate = Completer<void>();
    final granted = _FakeAudioCapture();
    final captures = [denied, granted];
    final asr = AsrProvider(audioCaptureFactory: () => captures.removeAt(0));
    final controller = TextEditingController(text: 'draft');
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        modelId: 'gemini-2.5-flash',
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    // The failure is published (and cleared) at once; its cleanup and the
    // start's throw are still pending.
    expect(asr.isActive, isFalse);
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    expect(asr.isListening, isTrue);

    denied.disposeGate!.complete();
    await tester.pump();
    await tester.pump();

    expect(asr.isListening, isTrue);
    expect(find.byTooltip('Send recording'), findsOneWidget);
    expect(controller.text, 'draft');
    await tester.tap(find.byTooltip('Discard recording'));
    // Let the failure notice run out.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('system ASR offers no audio option', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setAsrServices(<AsrServiceOptions>[
      SystemAsrOptions(id: 'system-test'),
    ]);
    final asr = AsrProvider(
      systemService: SystemAsrService(backend: _FakeSystemBackend()),
    );
    final controller = TextEditingController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        modelId: 'gemini-2.5-flash',
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();

    expect(find.byTooltip('Stop and transcribe to input'), findsOneWidget);
    expect(find.byTooltip('Stop and attach as audio'), findsNothing);
    await tester.tap(find.byTooltip('Discard recording'));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'save voice recordings attaches the captured WAV to a transcribed send',
    (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      await settings.setSaveVoiceRecordings(true);
      final option = SherpaOnnxAsrOptions(
        id: 'local-test',
        modelId: 'local-model',
      );
      await settings.setAsrServices(<AsrServiceOptions>[option]);
      final capture = _FakeAudioCapture();
      final asr = AsrProvider(
        audioCaptureFactory: () => capture,
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, pcm) async {
          expect(pcm.length, 16000);
          return 'hello voice';
        },
      );
      await asr.refreshAvailability(option);
      final controller = TextEditingController();
      final media = ChatInputBarController();
      final sent = <ChatInputData>[];
      addTearDown(asr.dispose);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        harness(
          settings: settings,
          asr: asr,
          controller: controller,
          mediaController: media,
          onSend: (input) async {
            sent.add(input);
            return ChatInputSubmissionResult.sent;
          },
        ),
      );
      await tester.tap(find.byTooltip('Voice input'));
      await tester.pump();
      capture.add(Uint8List(16000));
      await tester.pump(const Duration(milliseconds: 65));
      await tester.tap(find.byTooltip('Transcribe and send'));
      for (var i = 0; sent.isEmpty && i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }

      expect(sent, hasLength(1));
      expect(sent.single.text, 'hello voice');
      expect(sent.single.voiceRecordings, hasLength(1));
      final recording = sent.single.voiceRecordings.single;
      expect(recording.wav.length, 44 + 16000);
      expect(recording.durationMs, greaterThan(0));
      expect(recording.hasUsableAudio, isTrue);
      // Pending clips stay in memory until the message is persisted.
      expect(
        Directory('${tempDir.path}/upload/voice_recordings').existsSync(),
        isFalse,
      );
      expect(controller.text, isEmpty);
      expect(media.snapshotInput('').voiceRecordings, isEmpty);
    },
  );

  testWidgets('save voice recordings off passes no recording', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    expect(settings.saveVoiceRecordings, isFalse);
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) async => 'no clip',
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController();
    final sent = <ChatInputData>[];
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        onSend: (input) async {
          sent.add(input);
          return ChatInputSubmissionResult.sent;
        },
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump(const Duration(milliseconds: 65));
    await tester.tap(find.byTooltip('Transcribe and send'));
    for (var i = 0; sent.isEmpty && i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(sent, hasLength(1));
    expect(sent.single.text, 'no clip');
    expect(sent.single.voiceRecordings, isEmpty);
  });

  testWidgets(
    'stopped transcript keeps a pending recording for the manual send',
    (tester) async {
      final settings = SettingsProvider(createBusinessTestPreferences());
      await settings.loaded;
      await settings.setSaveVoiceRecordings(true);
      final option = SherpaOnnxAsrOptions(
        id: 'local-test',
        modelId: 'local-model',
      );
      await settings.setAsrServices(<AsrServiceOptions>[option]);
      final capture = _FakeAudioCapture();
      final asr = AsrProvider(
        audioCaptureFactory: () => capture,
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => 'draft transcript',
      );
      await asr.refreshAvailability(option);
      final controller = TextEditingController();
      final media = ChatInputBarController();
      final sent = <ChatInputData>[];
      addTearDown(asr.dispose);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        harness(
          settings: settings,
          asr: asr,
          controller: controller,
          mediaController: media,
          onSend: (input) async {
            sent.add(input);
            return ChatInputSubmissionResult.sent;
          },
        ),
      );
      await tester.tap(find.byTooltip('Voice input'));
      await tester.pump();
      capture.add(Uint8List(16000));
      await tester.pump(const Duration(milliseconds: 65));
      await tester.tap(find.byTooltip('Stop and transcribe to input'));
      for (var i = 0; i < 100 && controller.text.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(controller.text, 'draft transcript');
      expect(media.snapshotInput('').voiceRecordings, hasLength(1));
      // Flush the composer AnimatedSwitcher so only the live send button
      // remains in the tree before tapping it.
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('send')));
      for (var i = 0; sent.isEmpty && i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }

      expect(sent, hasLength(1));
      expect(sent.single.text, 'draft transcript');
      expect(sent.single.voiceRecordings, hasLength(1));
      expect(sent.single.voiceRecordings.single.wav.length, 44 + 16000);
      expect(media.snapshotInput('').voiceRecordings, isEmpty);
    },
  );

  testWidgets('a rejected send restores the pending recording', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setSaveVoiceRecordings(true);
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) async => 'retry me',
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController();
    final media = ChatInputBarController();
    final sent = <ChatInputData>[];
    var accept = false;
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        onSend: (input) async {
          sent.add(input);
          return accept
              ? ChatInputSubmissionResult.sent
              : ChatInputSubmissionResult.rejected;
        },
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump(const Duration(milliseconds: 65));
    await tester.tap(find.byTooltip('Stop and transcribe to input'));
    for (var i = 0; i < 100 && controller.text.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final pending = media.snapshotInput('').voiceRecordings;
    expect(pending, hasLength(1));
    // Flush the composer AnimatedSwitcher so only the live send button
    // remains in the tree before tapping it.
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(media.snapshotInput('').voiceRecordings, hasLength(1));
    expect(controller.text, 'retry me');

    accept = true;
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pumpAndSettle();
    expect(sent, hasLength(2));
    expect(sent.last.voiceRecordings.single.wav.length, 44 + 16000);
    expect(media.snapshotInput('').voiceRecordings, isEmpty);
    expect(controller.text, isEmpty);
  });

  testWidgets('clearing the draft drops a pending recording', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setSaveVoiceRecordings(true);
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) async => 'discard me',
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController();
    final media = ChatInputBarController();
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump(const Duration(milliseconds: 65));
    await tester.tap(find.byTooltip('Stop and transcribe to input'));
    for (var i = 0; i < 100 && controller.text.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(media.snapshotInput('').voiceRecordings, hasLength(1));

    media.clearDraft();
    await tester.pumpAndSettle();
    expect(media.snapshotInput('').voiceRecordings, isEmpty);
    expect(controller.text, isEmpty);
  });

  testWidgets('a finish abandoned mid-transcription drops its recording', (
    tester,
  ) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setSaveVoiceRecordings(true);
    final option = SherpaOnnxAsrOptions(
      id: 'local-test',
      modelId: 'local-model',
    );
    await settings.setAsrServices(<AsrServiceOptions>[option]);
    final capture = _FakeAudioCapture();
    final transcription = Completer<String>();
    final asr = AsrProvider(
      audioCaptureFactory: () => capture,
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) => transcription.future,
    );
    await asr.refreshAvailability(option);
    final controller = TextEditingController();
    final media = ChatInputBarController();
    var sends = 0;
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        mediaController: media,
        onSend: (_) async {
          sends++;
          return ChatInputSubmissionResult.sent;
        },
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    capture.add(Uint8List(16000));
    await tester.pump(const Duration(milliseconds: 65));
    await tester.tap(find.byTooltip('Transcribe and send'));
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    transcription.complete('late words');
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    expect(sends, 0);
    expect(controller.text, isEmpty);
    expect(media.snapshotInput('').voiceRecordings, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('system recognition never keeps a recording', (tester) async {
    final settings = SettingsProvider(createBusinessTestPreferences());
    await settings.loaded;
    await settings.setSaveVoiceRecordings(true);
    await settings.setAsrServices(<AsrServiceOptions>[
      SystemAsrOptions(id: 'system-test'),
    ]);
    final backend = _FakeSystemBackend();
    final asr = AsrProvider(systemService: SystemAsrService(backend: backend));
    final controller = TextEditingController();
    final sent = <ChatInputData>[];
    addTearDown(asr.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      harness(
        settings: settings,
        asr: asr,
        controller: controller,
        onSend: (input) async {
          sent.add(input);
          return ChatInputSubmissionResult.sent;
        },
      ),
    );
    await tester.tap(find.byTooltip('Voice input'));
    await tester.pump();
    backend.emitTranscript('system only', false);
    await tester.pump();
    await tester.tap(find.byTooltip('Transcribe and send'));
    await tester.pumpAndSettle();

    expect(sent, hasLength(1));
    // The fake system backend emits its final transcript from stop().
    expect(sent.single.text, 'hello world');
    expect(sent.single.voiceRecordings, isEmpty);
  });
}

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.path);

  final String path;

  @override
  Future<String?> getApplicationDocumentsPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

final class _FakeSystemBackend implements SystemAsrBackend {
  void Function(String status)? _onStatus;
  SystemAsrTranscriptCallback? _onTranscript;
  SystemAsrSoundLevelCallback? _onSoundLevel;

  void emitTranscript(String text, bool isFinal) {
    _onTranscript?.call(text, isFinal);
  }

  void emitSoundLevel(double level) {
    _onSoundLevel?.call(level);
  }

  @override
  Future<bool> initialize({
    required SystemAsrErrorCallback onError,
    required void Function(String status) onStatus,
  }) async {
    _onStatus = onStatus;
    return true;
  }

  @override
  Future<List<SystemAsrLocale>> locales() async => const <SystemAsrLocale>[];

  @override
  Future<SystemAsrLocale?> systemLocale() async => null;

  @override
  Future<void> listen({
    required String? localeId,
    required Duration listenFor,
    required Duration pauseFor,
    required SystemAsrTranscriptCallback onTranscript,
    required SystemAsrSoundLevelCallback onSoundLevel,
  }) async {
    _onTranscript = onTranscript;
    _onSoundLevel = onSoundLevel;
    _onStatus?.call('listening');
  }

  @override
  Future<void> stop() async {
    _onTranscript?.call('hello world', true);
    _onStatus?.call('done');
  }

  @override
  Future<void> cancel() async {
    _onStatus?.call('done');
  }
}

final class _FakeAudioCapture implements AsrAudioCapture {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();
  _FakeAudioCapture({this.permission = true});

  final bool permission;
  Completer<void>? stopGate;
  Completer<void>? disposeGate;

  void add(Uint8List chunk) => _controller.add(chunk);

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<Stream<Uint8List>> start({required int sampleRate}) async =>
      _controller.stream;

  @override
  Future<void> stop() async {
    await stopGate?.future;
    if (!_controller.isClosed) await _controller.close();
  }

  @override
  Future<void> cancel() async {
    if (!_controller.isClosed) await _controller.close();
  }

  @override
  Future<void> dispose() async {
    await disposeGate?.future;
    if (!_controller.isClosed) await _controller.close();
  }
}

Uint8List _pcm16(int value) {
  final result = Uint8List(64);
  final data = ByteData.sublistView(result);
  for (var offset = 0; offset < result.length; offset += 2) {
    data.setInt16(offset, value, Endian.little);
  }
  return result;
}
