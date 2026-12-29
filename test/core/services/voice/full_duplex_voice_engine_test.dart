import 'dart:async';
import 'dart:typed_data';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_audio_capture.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/plugin_asr_audio_capture.dart';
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
}
