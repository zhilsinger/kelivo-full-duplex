import 'dart:async';
import 'dart:typed_data';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_audio_capture.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/phrase_chunker.dart';
import 'package:Kelivo/core/services/voice/plugin_asr_audio_capture.dart';
import 'package:Kelivo/core/services/voice/streaming_tts_adapter.dart';
import 'package:Kelivo/core/services/voice/turn_taking_policy.dart';
import 'package:Kelivo/core/services/voice/voice_foreground_service.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeFullDuplexAudioBridge implements FullDuplexAudioBridge {
  final captureController = StreamController<Uint8List>.broadcast();
  final levelController = StreamController<double>.broadcast();
  final statusController = StreamController<FullDuplexAecStatus>.broadcast();

  int startCalls = 0;
  int clearPlaybackCalls = 0;
  final List<String> events = <String>[];
  bool startResult = true;
  bool running = false;
  int? startedSampleRate;

  @override
  Stream<Uint8List> get captureStream => captureController.stream;

  @override
  Stream<double> get inputLevels => levelController.stream;

  @override
  Stream<FullDuplexAecStatus> get aecStatus => statusController.stream;

  @override
  bool get isRunning => running;

  @override
  FullDuplexAecStatus? get currentStatus => const FullDuplexAecStatus(
    enabled: true,
    supported: true,
    type: 'AcousticEchoCanceler',
  );

  @override
  Future<bool> checkAecAvailability() async => true;

  @override
  Future<bool> start({
    int sampleRate = 16000,
    bool enableNoiseSuppression = true,
    bool enableAutoGainControl = true,
  }) async {
    startCalls++;
    events.add('bridge.start:$sampleRate');
    startedSampleRate = sampleRate;
    running = startResult;
    return startResult;
  }

  @override
  Future<void> stop() async {
    running = false;
    events.add('bridge.stop');
  }

  @override
  Future<void> enqueuePlayback(Uint8List pcm16) async {
    events.add('bridge.playback:${pcm16.length}');
  }

  @override
  Future<void> clearPlayback() async {
    clearPlaybackCalls++;
    events.add('bridge.clearPlayback');
  }

  @override
  Future<void> setMicrophoneMuted(bool muted) async {}

  @override
  Future<void> setSpeakerMuted(bool muted) async {}

  @override
  Future<void> dispose() async {
    await captureController.close();
    await levelController.close();
    await statusController.close();
  }
}

Uint8List _pcmFrame({int amplitude = 0}) {
  final bytes = Uint8List(320);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < 160; i++) {
    data.setInt16(i * 2, amplitude, Endian.little);
  }
  return bytes;
}

void main() {
  test(
    'plugin capture reuses the running bridge stream and keeps it alive',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      await bridge.start(sampleRate: 16000);
      final capture = PluginAsrAudioCapture(bridge: bridge);

      expect(await capture.hasPermission(), isTrue);
      final stream = await capture.start(sampleRate: 16000);
      final received = <Uint8List>[];
      final done = Completer<void>();
      final sub = stream.listen(received.add, onDone: done.complete);
      bridge.captureController.add(_pcmFrame(amplitude: 1000));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await capture.stop(); // Closes this session's view only.
      expect(bridge.isRunning, isTrue);
      await done.future.timeout(const Duration(seconds: 1));
      await sub.cancel();
      expect(received, hasLength(1));
      expect(received.single.length, 320);
      await capture.dispose();
      await bridge.dispose();
    },
  );

  test(
    'engine hears, transcribes, sends, speaks streamed sentences, returns to listening',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      int? transcribedBytes;
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async {
          transcribedBytes = pcm16.length;
          return 'hello there';
        },
      );
      final spoken = <String>[];
      final sent = <String>[];
      var replyText = '';
      var replyActive = false;

      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (text) async {
          spoken.add(text);
        },
        stopSpeech: () async {},
        sendUtterance: (text) async {
          sent.add(text);
          replyActive = true;
          return true;
        },
        cancelReply: () async {},
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 50),
          bargeInFrames: 2,
        ),
      );

      await engine.start();
      expect(engine.state, FullDuplexVoiceState.listening);
      expect(bridge.startedSampleRate, 16000);
      expect(asr.audioCaptureOverride, isNotNull);

      // User speech with real PCM frames flowing through the bridge.
      bridge.captureController.add(_pcmFrame(amplitude: 4000));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(engine.state, FullDuplexVoiceState.listening);

      // Silence endpoints the turn.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(sent, <String>['hello there']);
      expect(transcribedBytes, 320);
      expect(engine.state, FullDuplexVoiceState.thinking);

      // Streaming reply: first sentence is spoken as soon as it is complete.
      replyText = 'First sentence. Second';
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(spoken, <String>['First sentence.']);
      // Audio finished while the reply is still streaming.
      expect(engine.state, FullDuplexVoiceState.thinking);

      replyText = 'First sentence. Second sentence.';
      replyActive = false;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(spoken, <String>['First sentence.', 'Second sentence.']);
      expect(engine.state, FullDuplexVoiceState.listening);

      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'sustained AEC-level speech interrupts speech and cancels the reply',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async => 'interrupt me',
      );
      final speechStarted = Completer<void>();
      final speechGate = Completer<void>();
      final spoken = <String>[];
      final sent = <String>[];
      var replyText = '';
      var replyActive = false;
      var stopSpeechCalls = 0;
      var cancelReplyCalls = 0;

      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (text) async {
          spoken.add(text);
          if (!speechStarted.isCompleted) speechStarted.complete();
          await speechGate.future;
        },
        stopSpeech: () async {
          stopSpeechCalls++;
        },
        sendUtterance: (text) async {
          sent.add(text);
          if (sent.length == 1) {
            replyActive = true;
            replyText = 'A long assistant answer.';
          } else {
            replyActive = false;
          }
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
          replyActive = false;
          replyText = '';
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 120),
          bargeInFrames: 2,
          bargeInThreshold: 0.5,
          replyStartTimeout: Duration(milliseconds: 50),
        ),
      );

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 220));
      // Reply is streaming and the first sentence is being spoken.
      await speechStarted.future.timeout(const Duration(seconds: 2));
      expect(engine.state, FullDuplexVoiceState.speaking);

      // User talks over the assistant: two sustained loud frames trigger barge-in.
      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      // Barge-in stops TTS immediately but defers cancelling the reply until
      // the interrupting utterance is accepted as a real user turn.
      expect(cancelReplyCalls, 0);
      expect(spoken, <String>['A long assistant answer.']);

      // The interrupting utterance is recognised and sent as the next turn,
      // and only then is the interrupted reply cancelled.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(cancelReplyCalls, 1);
      expect(sent, <String>['interrupt me', 'interrupt me']);
      expect(engine.state, FullDuplexVoiceState.listening);

      // Let the interrupted speak call unwind; it must not re-enter speaking.
      speechGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.state, FullDuplexVoiceState.listening);
      expect(spoken, hasLength(1));

      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'system ASR selection is rejected without touching the bridge',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final asr = AsrProvider(localModelInstalledChecker: (_) async => true);
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => SystemAsrOptions(),
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async => true,
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
      );

      await engine.start();
      expect(engine.state, FullDuplexVoiceState.error);
      expect(engine.error, contains('system speech recognition'));
      expect(bridge.startCalls, 0);
      expect(asr.audioCaptureOverride, isNull);
      await engine.stop();
      await bridge.dispose();
    },
  );

  test('missing ASR configuration reports an error', () async {
    final bridge = FakeFullDuplexAudioBridge();
    final asr = AsrProvider(localModelInstalledChecker: (_) async => true);
    final engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: asr,
      selectedAsr: () => null,
      ttsAvailable: () => true,
      speak: (_) async {},
      stopSpeech: () async {},
      sendUtterance: (_) async => true,
      cancelReply: () async {},
      readReplyText: () => '',
      isReplyActive: () => false,
    );
    await engine.start();
    expect(engine.state, FullDuplexVoiceState.error);
    expect(engine.error, contains('configured ASR'));
    expect(bridge.startCalls, 0);
    await engine.stop();
    await bridge.dispose();
  });

  test('normalizedPcm16Level stays compatible with the shared ASR helper', () {
    expect(normalizedPcm16Level(_pcmFrame(amplitude: 0)), 0);
    expect(normalizedPcm16Level(_pcmFrame(amplitude: 16384)), greaterThan(0.5));
  });

  test('phrase chunker splits sentences and preserves decimals', () {
    const chunker = SpeechPhraseChunker();
    expect(chunker.nextBoundary('First sentence. Second', force: false), 16);
    expect(chunker.nextBoundary('Pi is 3.14 today.', force: false), 17);
    expect(chunker.nextBoundary('Hello', force: false), -1);
    expect(chunker.nextBoundary('Hello', force: true), 5);
    final drained = chunker.drain('One. Two. Three', force: false);
    expect(drained.phrases, <String>['One.', 'Two.']);
    expect(drained.remainder, 'Three');
  });

  test('turn-taking policy extends silence only for thinking phrases', () {
    const policy = TurnTakingPolicy(
      normalSilence: Duration(milliseconds: 900),
      extendedSilence: Duration(milliseconds: 2200),
    );
    expect(policy.silenceFor('hello there'), const Duration(milliseconds: 900));
    expect(policy.silenceFor('Hold on'), const Duration(milliseconds: 2200));
    expect(
      policy.silenceFor('give me a second please'),
      const Duration(milliseconds: 2200),
    );
    expect(
      policy.silenceFor("I'm not finished"),
      const Duration(milliseconds: 2200),
    );
    expect(
      policy.silenceFor('let me think about it'),
      const Duration(milliseconds: 2200),
    );
    // "waiting" is not the phrase "wait".
    expect(
      policy.silenceFor('waiting for the bus'),
      const Duration(milliseconds: 900),
    );
    expect(policy.adaptiveEnabled, isFalse);

    final adaptive = TurnTakingPolicy(
      adaptiveHook: (text) =>
          text.contains('hmm') ? const Duration(milliseconds: 1500) : null,
    );
    expect(adaptive.adaptiveEnabled, isTrue);
    expect(adaptive.silenceFor('hmm'), const Duration(milliseconds: 1500));
    expect(adaptive.silenceFor('hello'), const Duration(milliseconds: 900));
  });

  test(
    'streaming PCM adapter enqueues playback through the AEC bridge',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async => 'hello there',
      );
      final spoken = <String>[];
      var replyText = '';
      var replyActive = false;
      var adapterStopCalls = 0;
      final adapter = PcmStreamingTtsAdapter(
        pcmSource: (text) async* {
          yield Uint8List(320);
        },
        stop: () async {
          adapterStopCalls++;
        },
      );

      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (text) async => spoken.add(text),
        stopSpeech: () async {},
        sendUtterance: (text) async {
          replyActive = true;
          replyText = 'A streamed sentence.';
          return true;
        },
        cancelReply: () async {
          replyActive = false;
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        ttsAdapter: adapter,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          bargeInFrames: 2,
        ),
      );

      expect(engine.ttsAdapterIsStreaming, isTrue);
      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(
        bridge.events.where((e) => e.startsWith('bridge.playback:')),
        isNotEmpty,
      );
      expect(spoken, isEmpty);
      // Barge-in cancellation still stops the streaming adapter.
      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(adapterStopCalls, greaterThanOrEqualTo(1));
      expect(bridge.clearPlaybackCalls, greaterThanOrEqualTo(1));
      await engine.stop();
      await bridge.dispose();
    },
  );

  test('provider fallback adapter is explicitly non-streaming', () async {
    final spoken = <String>[];
    var stopCalls = 0;
    final adapter = resolveStreamingTtsAdapter(
      speak: (text) async => spoken.add(text),
      stop: () async => stopCalls++,
    );
    expect(adapter.isStreaming, isFalse);
    expect(adapter.name, contains('non-streaming'));
    await adapter.synthesize('hello').drain<void>();
    expect(spoken, <String>['hello']);
    await adapter.cancel();
    expect(stopCalls, 1);
  });

  test(
    'session controller exposes sanitized streams and routes native actions',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async => 'hello there',
      );
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async => true,
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
        ),
      );
      final service = _FakeVoiceForegroundServiceHost();
      final controller = VoiceSessionController(
        engine: engine,
        bridge: bridge,
        foregroundService: service,
        timingInterval: const Duration(milliseconds: 10),
      );
      final states = <VoiceCallState>[];
      final activities = <String>[];
      final timings = <VoiceTimingSnapshot>[];
      final stateSub = controller.stateStream.listen(states.add);
      final activitySub = controller.activityStream.listen(
        (event) => activities.add(event.key),
      );
      final timingSub = controller.timingStream.listen(timings.add);

      await controller.start();
      expect(service.startCalls, 1);
      expect(service.permissionRequestCalls, 1);
      expect(controller.state, VoiceCallState.listening);
      expect(states, contains(VoiceCallState.listening));
      expect(activities, containsAll(<String>['starting', 'listening']));

      controller.reportToolActivity('calling_tool');
      controller.reportToolActivity('secret_raw_tool_argument');
      await Future<void>.delayed(Duration.zero);
      expect(activities, contains('calling_tool'));
      expect(activities, isNot(contains('secret_raw_tool_argument')));
      expect(
        VoiceActivityEvent.labels.containsKey('secret_raw_tool_argument'),
        isFalse,
      );

      await controller.toggleMute();
      expect(controller.isMuted, isTrue);
      // Native notification action routes back into the controller.
      await service.emitAction('mute');
      expect(controller.isMuted, isFalse);
      await service.emitAction('speaker');
      expect(controller.isSpeakerMuted, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(timings, isNotEmpty);
      expect(timings.last.remainingRange, isNull);
      expect(timings.last.completedTurns, 0);

      await service.emitAction('hangup');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.stopCalls, greaterThanOrEqualTo(1));
      expect(controller.state, VoiceCallState.idle);

      await stateSub.cancel();
      await activitySub.cancel();
      await timingSub.cancel();
      controller.dispose();
      engine.dispose();
      await bridge.dispose();
    },
  );
  test(
    'a failing notification permission request never blocks call start',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async => 'hello there',
      );
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async => true,
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
        ),
      );
      final service = _FakeVoiceForegroundServiceHost()
        ..throwOnPermissionRequest = true;
      final controller = VoiceSessionController(
        engine: engine,
        bridge: bridge,
        foregroundService: service,
        timingInterval: const Duration(milliseconds: 10),
      );

      await controller.start();
      expect(service.permissionRequestCalls, 1);
      expect(service.startCalls, 1);
      expect(controller.state, VoiceCallState.listening);

      await controller.stop();
      controller.dispose();
      engine.dispose();
      await bridge.dispose();
    },
  );

  const seanAiNotice =
      '你的 Sean AI 免费体验次数用完啦～刚才的对话已保留\n\n'
      '• 立刻续聊（每天仅 ¥2.27 起 · 月卡立减 ¥30）：\n'
      'Kelivo 接着聊: https://go.toter.me/buy?from=kelivo';

  test('Chinese provider notice on an English turn is never spoken', () async {
    final h = _VoiceTurnHarness(
      utterance: 'hello there',
      defaultLanguage: 'en',
    );
    await h.startAndSpeakUtterance();
    expect(h.sent, ['hello there']);
    await h.finish(seanAiNotice);
    await _waitForVoice(() => h.engine.state == FullDuplexVoiceState.listening);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.spoken, isEmpty);
    expect(h.stopSpeechCalls, greaterThanOrEqualTo(1));
    await h.dispose();
  });

  test('Chinese reply on an English turn is not spoken', () async {
    final h = _VoiceTurnHarness(
      utterance: 'hello there',
      defaultLanguage: 'en',
    );
    await h.startAndSpeakUtterance();
    expect(h.sent, ['hello there']);
    await h.finish('这是一个中文回答。');
    await _waitForVoice(() => h.engine.state == FullDuplexVoiceState.listening);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.spoken, isEmpty);
    await h.dispose();
  });

  test('Chinese reply to a Chinese utterance is spoken', () async {
    final h = _VoiceTurnHarness(
      utterance: '你好，今天过得怎么样？',
      defaultLanguage: 'en',
    );
    await h.startAndSpeakUtterance();
    expect(h.sent, ['你好，今天过得怎么样？']);
    await h.finish('这是一个中文回答。');
    await _waitForVoice(() => h.spoken.isNotEmpty);
    expect(h.spoken, ['这是一个中文回答。']);
    await _waitForVoice(() => h.engine.state == FullDuplexVoiceState.listening);
    await h.dispose();
  });

  test(
    'explicit Chinese request in an English turn is spoken in Chinese',
    () async {
      final h = _VoiceTurnHarness(
        utterance: 'Please reply in Chinese.',
        defaultLanguage: 'en',
      );
      await h.startAndSpeakUtterance();
      await h.finish('这是中文回答。');
      await _waitForVoice(() => h.spoken.isNotEmpty);
      expect(h.spoken, ['这是中文回答。']);
      await h.dispose();
    },
  );

  test(
    'provider fallback playback echo needs near-field speech to barge in',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => 'hello there',
      );
      final speakStarted = Completer<void>();
      final speakGate = Completer<void>();
      var stopSpeechCalls = 0;
      var replyActive = false;
      var replyText = '';
      final adapter = ProviderTtsAdapter(
        speak: (text) async {
          if (!speakStarted.isCompleted) speakStarted.complete();
          await speakGate.future;
        },
        stop: () async {},
      );
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {
          stopSpeechCalls++;
        },
        sendUtterance: (text) async {
          replyActive = true;
          replyText = 'A long assistant answer.';
          return true;
        },
        cancelReply: () async {},
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        ttsAdapter: adapter,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          bargeInFrames: 2,
          bargeInThreshold: 0.3,
          echoBargeInThreshold: 0.7,
          echoBargeInFrames: 3,
          externalPlaybackGuard: Duration(milliseconds: 80),
          replyStartTimeout: Duration(milliseconds: 250),
        ),
      );

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await speakStarted.future.timeout(const Duration(seconds: 2));
      expect(engine.state, FullDuplexVoiceState.speaking);
      expect(adapter.isExternalPlaybackActive, isTrue);

      // Speaker echo above the normal barge-in threshold but below the
      // non-AEC echo threshold must not interrupt the assistant.
      for (var i = 0; i < 8; i++) {
        bridge.levelController.add(0.5);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(stopSpeechCalls, 0);
      expect(engine.state, FullDuplexVoiceState.speaking);

      // Real loud near-field speech sustained for the echo frame count does.
      for (var i = 0; i < 3; i++) {
        bridge.levelController.add(0.8);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      speakGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'external clip playback during listening is not transcribed as a turn',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      var transcriptions = 0;
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async {
          transcriptions++;
          return 'real words';
        },
      );
      var clipPlaying = false;
      final sent = <String>[];
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (text) async {
          sent.add(text);
          return true;
        },
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
        externalPlaybackActive: () => clipPlaying,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          externalPlaybackGuard: Duration(milliseconds: 60),
          replyStartTimeout: Duration(milliseconds: 250),
        ),
      );

      await engine.start();
      clipPlaying = true;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      // The clip's speaker audio reaches the microphone and capture stream;
      // the engine must suspend listening instead of sending a fake turn.
      bridge.levelController.add(0.5);
      bridge.captureController.add(_pcmFrame(amplitude: 8000));
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(sent, isEmpty);
      expect(transcriptions, 0);

      clipPlaying = false;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      bridge.captureController.add(_pcmFrame(amplitude: 4000));
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(sent, ['real words']);
      expect(transcriptions, 1);
      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'external clip echo cannot barge in; loud speech stops the clip and replies',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => 'interrupt me',
      );
      final streamGate = Completer<void>();
      var stopExternalCalls = 0;
      var stopSpeechCalls = 0;
      var replyActive = false;
      var replyText = '';
      final adapter = PcmStreamingTtsAdapter(
        pcmSource: (text) async* {
          yield Uint8List(320);
          await streamGate.future;
        },
        stop: () async {},
      );
      var clipPlaying = false;
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {
          stopSpeechCalls++;
          clipPlaying = false;
        },
        sendUtterance: (text) async {
          replyActive = true;
          replyText = 'A long assistant answer.';
          return true;
        },
        cancelReply: () async {},
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        externalPlaybackActive: () => clipPlaying,
        stopExternalPlayback: () async {
          stopExternalCalls++;
          clipPlaying = false;
        },
        ttsAdapter: adapter,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          bargeInFrames: 2,
          bargeInThreshold: 0.3,
          echoBargeInThreshold: 0.7,
          echoBargeInFrames: 3,
          externalPlaybackGuard: Duration(milliseconds: 80),
          replyStartTimeout: Duration(milliseconds: 250),
        ),
      );

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await _waitForVoice(() => engine.state == FullDuplexVoiceState.speaking);
      clipPlaying = true;
      await Future<void>.delayed(const Duration(milliseconds: 30));

      for (var i = 0; i < 8; i++) {
        bridge.levelController.add(0.5);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(stopSpeechCalls, 0);
      expect(engine.state, FullDuplexVoiceState.speaking);

      for (var i = 0; i < 3; i++) {
        bridge.levelController.add(0.8);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(stopSpeechCalls, 1);
      expect(stopExternalCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      streamGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'rejected barge-in resumes the interrupted reply instead of cutting it off',
    () async {
      final bridge = FakeFullDuplexAudioBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      var transcript = 'start call';
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => transcript,
      );
      final speakStarted = Completer<void>();
      final firstSpeakGate = Completer<void>();
      final spoken = <String>[];
      final sent = <String>[];
      var stopSpeechCalls = 0;
      var cancelReplyCalls = 0;
      var replyActive = false;
      var replyText = '';
      final adapter = ProviderTtsAdapter(
        speak: (text) async {
          spoken.add(text);
          if (spoken.length == 1) {
            if (!speakStarted.isCompleted) speakStarted.complete();
            await firstSpeakGate.future;
          }
        },
        stop: () async {},
      );
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {
          stopSpeechCalls++;
        },
        sendUtterance: (text) async {
          sent.add(text);
          replyActive = true;
          replyText = 'First sentence. Second sentence.';
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
          replyActive = false;
          replyText = '';
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        ttsAdapter: adapter,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 120),
          bargeInFrames: 2,
          bargeInThreshold: 0.5,
          echoBargeInThreshold: 0.5,
          echoBargeInFrames: 2,
          externalPlaybackGuard: Duration(milliseconds: 80),
          replyStartTimeout: Duration(milliseconds: 250),
        ),
      );

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 220));
      await speakStarted.future.timeout(const Duration(seconds: 2));
      expect(engine.state, FullDuplexVoiceState.speaking);
      expect(spoken, ['First sentence.']);

      // A loud noise triggers barge-in, but the recognizer hears nothing that
      // passes the speech gate (echo/noise rather than a real user turn).
      transcript = '';
      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(stopSpeechCalls, 1);
      expect(cancelReplyCalls, 0);
      firstSpeakGate.complete();

      await _waitForVoice(() => spoken.length >= 2);
      expect(spoken, ['First sentence.', 'Second sentence.']);
      expect(cancelReplyCalls, 0);
      expect(sent, ['start call']);

      replyActive = false;
      await _waitForVoice(() => engine.state == FullDuplexVoiceState.listening);
      await engine.stop();
      await bridge.dispose();
    },
  );
}

Future<void> _waitForVoice(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class _VoiceTurnHarness {
  _VoiceTurnHarness({required this.utterance, this.defaultLanguage}) {
    asr = AsrProvider(
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (opts, pcm16) async => utterance,
    );
    engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: asr,
      selectedAsr: () =>
          SherpaOnnxAsrOptions(modelId: 'test-model', sampleRate: 16000),
      ttsAvailable: () => true,
      speak: (text) async {
        spoken.add(text);
      },
      stopSpeech: () async {
        stopSpeechCalls++;
      },
      sendUtterance: (text) async {
        sent.add(text);
        replyActive = true;
        return true;
      },
      cancelReply: () async {
        replyActive = false;
      },
      readReplyText: () => reply,
      isReplyActive: () => replyActive,
      defaultLanguage: defaultLanguage == null ? null : () => defaultLanguage!,
      config: const FullDuplexVoiceConfig(
        tickInterval: Duration(milliseconds: 10),
        endpointSilence: Duration(milliseconds: 40),
        bargeInFrames: 2,
        replyStartTimeout: Duration(milliseconds: 250),
      ),
    );
  }

  final String utterance;
  final String? defaultLanguage;
  final bridge = FakeFullDuplexAudioBridge();
  final spoken = <String>[];
  final sent = <String>[];
  int stopSpeechCalls = 0;
  late final AsrProvider asr;
  late final FullDuplexVoiceEngine engine;
  String reply = '';
  bool replyActive = false;

  Future<void> startAndSpeakUtterance() async {
    await engine.start();
    bridge.captureController.add(_pcmFrame(amplitude: 4000));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    bridge.levelController.add(0.4);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }

  Future<void> finish(String replyText) async {
    reply = replyText;
    replyActive = false;
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }

  Future<void> dispose() async {
    await engine.stop();
    engine.dispose();
    await bridge.dispose();
  }
}

class _FakeVoiceForegroundServiceHost implements VoiceForegroundServiceHost {
  int startCalls = 0;
  int stopCalls = 0;
  int permissionRequestCalls = 0;
  bool throwOnPermissionRequest = false;
  Future<void> Function(String action)? _handler;

  @override
  bool get isSupported => true;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {
    _handler = handler;
  }

  Future<void> emitAction(String action) async {
    await _handler?.call(action);
  }

  @override
  Future<bool> start(VoiceCallNotificationState state) async {
    startCalls++;
    return true;
  }

  @override
  Future<void> update(VoiceCallNotificationState state) async {}

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> requestNotificationPermission() async {
    permissionRequestCalls++;
    if (throwOnPermissionRequest) {
      throw StateError('permission prompt unavailable');
    }
  }
}
