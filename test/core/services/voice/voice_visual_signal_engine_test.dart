import 'dart:async';
import 'dart:typed_data';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/voice_foreground_service.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/core/services/voice/voice_visual_signal.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge
    implements FullDuplexAudioBridge, FullDuplexPlaybackLevelSource {
  final StreamController<Uint8List> captureController =
      StreamController<Uint8List>.broadcast();
  final StreamController<double> levelController =
      StreamController<double>.broadcast();
  final StreamController<double> playbackController =
      StreamController<double>.broadcast();
  final StreamController<FullDuplexAecStatus> statusController =
      StreamController<FullDuplexAecStatus>.broadcast();
  int clearPlaybackCalls = 0;
  bool running = false;

  @override
  Stream<Uint8List> get captureStream => captureController.stream;

  @override
  Stream<double> get inputLevels => levelController.stream;

  @override
  Stream<double> get playbackLevels => playbackController.stream;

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
    running = true;
    return true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  @override
  Future<void> enqueuePlayback(Uint8List pcm16) async {}

  @override
  Future<void> clearPlayback() async {
    clearPlaybackCalls++;
  }

  @override
  Future<void> setMicrophoneMuted(bool muted) async {}

  @override
  Future<void> setSpeakerMuted(bool muted) async {}

  @override
  Future<void> dispose() async {
    await captureController.close();
    await levelController.close();
    await playbackController.close();
    await statusController.close();
  }
}

class _FakeForegroundService implements VoiceForegroundServiceHost {
  @override
  bool get isSupported => true;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {}

  @override
  Future<bool> start(VoiceCallNotificationState state) async => true;

  @override
  Future<void> update(VoiceCallNotificationState state) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestNotificationPermission() async {}
}

AsrProvider _fakeAsr(String transcription) {
  return AsrProvider(
    localModelInstalledChecker: (_) async => true,
    localTranscriber: (opts, pcm16) async => transcription,
  );
}

SherpaOnnxAsrOptions _options() =>
    SherpaOnnxAsrOptions(modelId: 'test-model', sampleRate: 16000);

void main() {
  test(
    'engine feeds verified mic/playback levels and phase into visualSignal',
    () async {
      final bridge = _FakeBridge();
      final asr = _fakeAsr('hello');
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: _options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async => true,
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
        ),
      );
      addTearDown(() async {
        await engine.stop();
        await bridge.dispose();
      });

      await engine.start();
      expect(engine.visualSignal.value.phase, VoiceVisualPhase.listening);
      expect(engine.visualSignal.value.active, isTrue);

      bridge.levelController.add(0.7);
      bridge.playbackController.add(0.35);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.visualSignal.value.micLevel, closeTo(0.7, 0.001));
      expect(engine.visualSignal.value.micLevelCertain, isTrue);
      expect(engine.visualSignal.value.assistantLevel, closeTo(0.35, 0.001));
      expect(engine.visualSignal.value.assistantLevelCertain, isTrue);

      // Invalid playback frames never fabricate motion.
      bridge.playbackController.add(double.nan);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(engine.visualSignal.value.assistantLevel, closeTo(0.35, 0.001));

      await engine.stop();
      expect(engine.visualSignal.value.phase, VoiceVisualPhase.idle);
      expect(engine.visualSignal.value.micLevel, 0);
      expect(engine.visualSignal.value.assistantLevel, 0);
    },
  );

  test(
    'thinking depth follows the verified reply probe, not random motion',
    () async {
      final bridge = _FakeBridge();
      final asr = _fakeAsr('hello there');
      var replyText = '';
      var replyActive = false;
      var probe = const VoiceReplyActivity(reasoningActive: true, toolCalls: 1);
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: _options,
        ttsAvailable: () => true,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async {
          replyActive = true;
          replyText = '';
          return true;
        },
        cancelReply: () async {
          replyActive = false;
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        readReplyActivity: () => probe,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          replyStartTimeout: Duration(milliseconds: 60),
        ),
      );
      addTearDown(() async {
        await engine.stop();
        await bridge.dispose();
      });

      await engine.start();
      // Quiet baseline: listening is never a thinking bucket.
      expect(engine.visualSignal.value.thinkingLevel, VoiceThinkingLevel.none);
      expect(engine.visualSignal.value.micLevel, 0);

      bridge.levelController.add(0.5);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(engine.state, FullDuplexVoiceState.thinking);

      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(engine.visualSignal.value.phase, VoiceVisualPhase.thinking);
      expect(engine.visualSignal.value.thinkingLevel, VoiceThinkingLevel.deep);

      probe = const VoiceReplyActivity();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(engine.visualSignal.value.thinkingLevel, VoiceThinkingLevel.quick);

      probe = const VoiceReplyActivity(toolCalls: 2);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        engine.visualSignal.value.thinkingLevel,
        VoiceThinkingLevel.extreme,
      );

      // Leaving thinking clears the depth bucket.
      replyActive = false;
      replyText = 'Done.';
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(engine.visualSignal.value.phase, isNot(VoiceVisualPhase.thinking));
      expect(engine.visualSignal.value.thinkingLevel, VoiceThinkingLevel.none);
    },
  );

  test(
    'real barge-in pulses the visual interrupt signal immediately',
    () async {
      final bridge = _FakeBridge();
      final asr = _fakeAsr('interrupt me');
      final speechStarted = Completer<void>();
      final speechGate = Completer<void>();
      var replyActive = false;
      var replyText = '';
      var stopSpeechCalls = 0;
      var sentCount = 0;

      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: _options,
        ttsAvailable: () => true,
        speak: (_) async {
          if (!speechStarted.isCompleted) speechStarted.complete();
          await speechGate.future;
        },
        stopSpeech: () async {
          stopSpeechCalls++;
        },
        sendUtterance: (_) async {
          sentCount++;
          if (sentCount == 1) {
            replyActive = true;
            replyText = 'A long assistant answer.';
          } else {
            replyActive = false;
          }
          return true;
        },
        cancelReply: () async {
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
      addTearDown(() async {
        if (!speechGate.isCompleted) speechGate.complete();
        await engine.stop();
        await bridge.dispose();
      });

      await engine.start();
      expect(engine.visualSignal.value.interruptPulse, 0);
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 240));
      await speechStarted.future.timeout(const Duration(seconds: 2));
      expect(engine.state, FullDuplexVoiceState.speaking);
      expect(engine.visualSignal.value.phase, VoiceVisualPhase.speaking);

      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      expect(engine.visualSignal.value.interruptPulse, 1);
      // The pulse is emitted once per real interruption, not per frame.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.visualSignal.value.interruptPulse, 1);

      speechGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    },
  );

  test('controller pause and tool activity reach the visual signal', () async {
    final bridge = _FakeBridge();
    final asr = _fakeAsr('hello there');
    final engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: asr,
      selectedAsr: _options,
      ttsAvailable: () => true,
      speak: (_) async {},
      stopSpeech: () async {},
      sendUtterance: (_) async => true,
      cancelReply: () async {},
      readReplyText: () => '',
      isReplyActive: () => false,
      config: const FullDuplexVoiceConfig(
        tickInterval: Duration(milliseconds: 10),
      ),
    );
    final controller = VoiceSessionController(
      engine: engine,
      bridge: bridge,
      foregroundService: _FakeForegroundService(),
      timingInterval: const Duration(milliseconds: 10),
    );
    addTearDown(() async {
      controller.dispose();
      engine.dispose();
      await bridge.dispose();
    });

    expect(identical(controller.visualSignal, engine.visualSignal), isTrue);
    await controller.start();
    expect(controller.visualSignal.value.phase, VoiceVisualPhase.listening);

    bridge.levelController.add(0.6);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(controller.visualSignal.value.micLevel, closeTo(0.6, 0.001));

    await controller.togglePause();
    expect(controller.visualSignal.value.phase, VoiceVisualPhase.paused);
    expect(controller.visualSignal.value.active, isFalse);

    await controller.togglePause();
    expect(controller.visualSignal.value.phase, VoiceVisualPhase.listening);

    await controller.hangUp();
    expect(controller.visualSignal.value, const VoiceVisualSignal.silent());
  });
}
