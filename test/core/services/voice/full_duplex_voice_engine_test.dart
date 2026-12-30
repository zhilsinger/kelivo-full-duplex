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
          endpointSilence: Duration(milliseconds: 40),
          bargeInFrames: 2,
          bargeInThreshold: 0.5,
          replyStartTimeout: Duration(milliseconds: 50),
        ),
      );

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      // Reply is streaming and the first sentence is being spoken.
      await speechStarted.future.timeout(const Duration(seconds: 2));
      expect(engine.state, FullDuplexVoiceState.speaking);

      // User talks over the assistant: two sustained loud frames trigger barge-in.
      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      expect(cancelReplyCalls, 1);
      expect(spoken, <String>['A long assistant answer.']);

      // The interrupting utterance is recognised and sent as the next turn.
      await Future<void>.delayed(const Duration(milliseconds: 90));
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
}

class _FakeVoiceForegroundServiceHost implements VoiceForegroundServiceHost {
  int startCalls = 0;
  int stopCalls = 0;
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
}
