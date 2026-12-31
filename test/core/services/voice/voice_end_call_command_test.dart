import 'dart:async';
import 'dart:typed_data';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/asr/cloud_asr_service.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/voice_call_command.dart';
import 'package:Kelivo/core/services/voice/voice_foreground_service.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge implements FullDuplexAudioBridge {
  final StreamController<Uint8List> captureController =
      StreamController<Uint8List>.broadcast();
  final StreamController<double> levelController =
      StreamController<double>.broadcast();
  final StreamController<FullDuplexAecStatus> statusController =
      StreamController<FullDuplexAecStatus>.broadcast();

  int startCalls = 0;
  int stopCalls = 0;
  int clearPlaybackCalls = 0;
  bool running = false;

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
    running = true;
    return true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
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
    await statusController.close();
  }
}

class _FakeCloudAsrSession implements CloudAsrSession {
  final StreamController<String> _partials =
      StreamController<String>.broadcast();
  String finalTranscript = '';

  @override
  Stream<String> get partialTranscripts => _partials.stream;

  @override
  Future<void> addPcm16(Uint8List chunk) async {}

  @override
  Future<String> finish() async => finalTranscript;

  @override
  Future<void> cancel() async {}

  void partial(String text) => _partials.add(text);

  void dispose() => _partials.close();
}

class _FakeServiceHost implements VoiceForegroundServiceHost {
  int startCalls = 0;
  int stopCalls = 0;
  int permissionRequestCalls = 0;

  @override
  bool get isSupported => true;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {}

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
  }
}

Future<void> _noopSpeak(String text) async {}

Future<void> _noopStopSpeech() async {}

FullDuplexVoiceEngine _buildEngine({
  required _FakeBridge bridge,
  required AsrProvider asr,
  required AsrServiceOptions? options,
  required Future<bool> Function(String text) sendUtterance,
  required Future<void> Function() cancelReply,
  required String Function() readReplyText,
  required bool Function() isReplyActive,
  Future<void> Function(String text) speak = _noopSpeak,
  Future<void> Function() stopSpeech = _noopStopSpeech,
  FullDuplexVoiceConfig config = const FullDuplexVoiceConfig(
    tickInterval: Duration(milliseconds: 10),
    endpointSilence: Duration(milliseconds: 120),
    bargeInFrames: 2,
    bargeInThreshold: 0.5,
  ),
}) {
  return FullDuplexVoiceEngine(
    bridge: bridge,
    asr: asr,
    selectedAsr: () => options,
    ttsAvailable: () => true,
    speak: speak,
    stopSpeech: stopSpeech,
    sendUtterance: sendUtterance,
    cancelReply: cancelReply,
    readReplyText: readReplyText,
    isReplyActive: isReplyActive,
    config: config,
  );
}

Future<void> _waitFor(
  bool Function() condition, {
  String? reason,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: reason);
}

void main() {
  test(
    'final end-call command while listening dispatches once and never sends or cancels',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final transcript = <String>['please end the call and continue your work'];
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => transcript[0],
      );
      final received = <VoiceCallCommandMatch>[];
      final sent = <String>[];
      final spoken = <String>[];
      var cancelReplyCalls = 0;

      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
        speak: (text) async => spoken.add(text),
        sendUtterance: (text) async {
          sent.add(text);
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
        },
        readReplyText: () => '',
        isReplyActive: () => false,
      );
      engine.onVoiceCommand = (match) async {
        received.add(match);
      };
      addTearDown(() async {
        await engine.stop();
        engine.dispose();
        await bridge.dispose();
        asr.dispose();
      });

      await engine.start();
      expect(engine.state, FullDuplexVoiceState.listening);
      await _waitFor(
        () => asr.state == AsrSessionState.listening,
        reason: 'local ASR reaches listening',
      );

      bridge.levelController.add(0.4);
      await _waitFor(
        () => received.isNotEmpty,
        reason: 'final end-call command dispatched',
      );

      expect(received, hasLength(1));
      final match = received.single;
      expect(match.command, VoiceCallCommand.endCall);
      expect(match.continueWork, isTrue);
      expect(match.text, 'please end the call and continue your work');
      expect(
        engine.lastUtterance,
        'please end the call and continue your work',
      );
      expect(sent, isEmpty);
      expect(cancelReplyCalls, 0);
      expect(spoken, isEmpty);
    },
  );

  test(
    'a question about ending the call is sent as a normal turn, not a command',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      const question = 'Are you able to end this call?';
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => question,
      );
      final received = <VoiceCallCommandMatch>[];
      final sent = <String>[];
      var cancelReplyCalls = 0;
      var replyActive = false;

      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
        sendUtterance: (text) async {
          sent.add(text);
          replyActive = true;
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
        },
        readReplyText: () => '',
        isReplyActive: () => replyActive,
      );
      engine.onVoiceCommand = (match) async {
        received.add(match);
      };
      addTearDown(() async {
        await engine.stop();
        engine.dispose();
        await bridge.dispose();
        asr.dispose();
      });

      await engine.start();
      await _waitFor(
        () => asr.state == AsrSessionState.listening,
        reason: 'local ASR reaches listening',
      );

      bridge.levelController.add(0.4);
      await _waitFor(
        () => sent.isNotEmpty,
        reason: 'question sent as a normal turn',
      );

      expect(received, isEmpty);
      expect(sent, <String>[question]);
      expect(cancelReplyCalls, 0);
      expect(engine.lastUtterance, question);
    },
  );

  test(
    'cloud partial end-call command while the assistant speaks keeps paired tools and active reply',
    () async {
      final bridge = _FakeBridge();
      final session = _FakeCloudAsrSession()..finalTranscript = 'first turn';
      final options = OpenAiRealtimeAsrOptions(apiKey: 'test-key');
      final asr = AsrProvider(cloudSessionStarter: (_) async => session);
      final received = <VoiceCallCommandMatch>[];
      final sent = <String>[];
      final spoken = <String>[];
      final pairedTools = <String, String>{'call_1': 'result_1'};
      var replyActive = false;
      var replyText = '';
      var cancelReplyCalls = 0;
      var stopSpeechCalls = 0;
      final speechStarted = Completer<void>();
      final speechGate = Completer<void>();

      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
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
            replyText = 'Calling tool...';
          }
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
          pairedTools.clear();
          replyActive = false;
          replyText = '';
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 400),
          bargeInFrames: 2,
          bargeInThreshold: 0.5,
          commandPartialConfirm: Duration(milliseconds: 20),
        ),
      );
      engine.onVoiceCommand = (match) async {
        received.add(match);
      };
      addTearDown(() async {
        if (!speechGate.isCompleted) speechGate.complete();
        await engine.stop();
        engine.dispose();
        await bridge.dispose();
        session.dispose();
        asr.dispose();
      });

      await engine.start();
      await _waitFor(
        () => asr.state == AsrSessionState.listening,
        reason: 'cloud ASR reaches listening',
      );

      // First turn starts an active assistant reply that is speaking when the
      // user barges in with the end-call command.
      bridge.levelController.add(0.4);
      await _waitFor(() => sent.isNotEmpty, reason: 'first turn sent');
      await speechStarted.future.timeout(const Duration(seconds: 3));
      expect(engine.state, FullDuplexVoiceState.speaking);
      expect(sent, <String>['first turn']);

      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await _waitFor(
        () =>
            engine.state == FullDuplexVoiceState.listening &&
            asr.state == AsrSessionState.listening,
        reason: 'barge-in stops speech and restarts cloud ASR',
      );
      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      expect(cancelReplyCalls, 0);

      session.partial('end the call and continue your work');
      await _waitFor(
        () => received.isNotEmpty,
        reason: 'partial end-call command dispatched after confirmation',
      );

      expect(received, hasLength(1));
      expect(received.single.command, VoiceCallCommand.endCall);
      expect(received.single.continueWork, isTrue);
      expect(engine.lastUtterance, 'end the call and continue your work');
      // The command never submitted a chat turn and never cancelled the
      // active reply, so paired tool call/results and reply text stay intact.
      expect(sent, <String>['first turn']);
      expect(cancelReplyCalls, 0);
      expect(pairedTools, <String, String>{'call_1': 'result_1'});
      expect(replyActive, isTrue);
      expect(replyText, 'Calling tool...');
      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);

      speechGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    },
  );

  test(
    'final end-call command over a speaking assistant with local ASR preserves active work',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final transcript = <String>['hello'];
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => transcript[0],
      );
      final received = <VoiceCallCommandMatch>[];
      final sent = <String>[];
      final spoken = <String>[];
      final pairedTools = <String, String>{'call_1': 'result_1'};
      var replyActive = false;
      var replyText = '';
      var cancelReplyCalls = 0;
      var stopSpeechCalls = 0;
      final speechStarted = Completer<void>();
      final speechGate = Completer<void>();

      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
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
            replyText = 'Working on it.';
          }
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
          pairedTools.clear();
          replyActive = false;
          replyText = '';
        },
        readReplyText: () => replyText,
        isReplyActive: () => replyActive,
      );
      engine.onVoiceCommand = (match) async {
        received.add(match);
      };
      addTearDown(() async {
        if (!speechGate.isCompleted) speechGate.complete();
        await engine.stop();
        engine.dispose();
        await bridge.dispose();
        asr.dispose();
      });

      await engine.start();
      await _waitFor(
        () => asr.state == AsrSessionState.listening,
        reason: 'local ASR reaches listening',
      );

      bridge.levelController.add(0.4);
      await _waitFor(() => sent.isNotEmpty, reason: 'first turn sent');
      await speechStarted.future.timeout(const Duration(seconds: 3));
      expect(engine.state, FullDuplexVoiceState.speaking);
      expect(sent, <String>['hello']);

      transcript[0] = 'end the call';
      bridge.levelController.add(0.8);
      bridge.levelController.add(0.8);
      await _waitFor(
        () => received.isNotEmpty,
        reason: 'final end-call command dispatched over speaking assistant',
      );

      expect(received, hasLength(1));
      expect(received.single.command, VoiceCallCommand.endCall);
      expect(received.single.continueWork, isFalse);
      expect(engine.lastUtterance, 'end the call');
      expect(stopSpeechCalls, 1);
      expect(bridge.clearPlaybackCalls, 1);
      expect(sent, <String>['hello']);
      expect(cancelReplyCalls, 0);
      expect(pairedTools, <String, String>{'call_1': 'result_1'});
      expect(replyActive, isTrue);
      expect(replyText, 'Working on it.');
      expect(spoken, hasLength(1));

      speechGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    },
  );

  test(
    'ambient weak "thank you" is gated without a reply cancel while real speech still sends',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final transcript = <String>['thank you'];
      var transcribeCalls = 0;
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async {
          transcribeCalls++;
          return transcript[0];
        },
      );
      final sent = <String>[];
      var cancelReplyCalls = 0;

      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
        sendUtterance: (text) async {
          sent.add(text);
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
        },
        readReplyText: () => '',
        isReplyActive: () => false,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 60),
          bargeInFrames: 2,
        ),
      );
      addTearDown(() async {
        await engine.stop();
        engine.dispose();
        await bridge.dispose();
        asr.dispose();
      });

      await engine.start();
      await _waitFor(
        () => asr.state == AsrSessionState.listening,
        reason: 'local ASR reaches listening',
      );

      // One weak frame (peak 0.15) yields a stock hallucination transcript.
      bridge.levelController.add(0.15);
      await _waitFor(
        () => transcribeCalls == 1,
        reason: 'ambient utterance finalized',
      );
      await _waitFor(
        () =>
            engine.state == FullDuplexVoiceState.listening &&
            asr.state == AsrSessionState.listening,
        reason: 'engine returns to listening after gated utterance',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sent, isEmpty);
      expect(cancelReplyCalls, 0);
      expect(engine.lastUtterance, isEmpty);

      // A later clearly voiced request is accepted and sent normally.
      transcript[0] = 'what time is it';
      bridge.levelController.add(0.4);
      await _waitFor(
        () => sent.isNotEmpty,
        reason: 'voiced speech sent after gate rejection',
      );
      expect(sent, <String>['what time is it']);
      expect(cancelReplyCalls, 0);
      expect(engine.lastUtterance, 'what time is it');
    },
  );

  test(
    'controller handles an end-call voice command by ending the session and foreground service',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => 'end the call',
      );
      final sent = <String>[];
      var cancelReplyCalls = 0;
      final engine = _buildEngine(
        bridge: bridge,
        asr: asr,
        options: options,
        sendUtterance: (text) async {
          sent.add(text);
          return true;
        },
        cancelReply: () async {
          cancelReplyCalls++;
        },
        readReplyText: () => '',
        isReplyActive: () => false,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 100),
          bargeInFrames: 2,
          bargeInThreshold: 0.5,
        ),
      );
      final service = _FakeServiceHost();
      final controller = VoiceSessionController(
        engine: engine,
        bridge: bridge,
        foregroundService: service,
        timingInterval: const Duration(milliseconds: 25),
      );
      addTearDown(() async {
        controller.dispose();
        engine.dispose();
        await bridge.dispose();
        asr.dispose();
      });

      await controller.start();
      expect(controller.state, VoiceCallState.listening);
      expect(service.startCalls, 1);
      expect(service.permissionRequestCalls, 1);

      bridge.levelController.add(0.4);
      await _waitFor(
        () => controller.state == VoiceCallState.idle,
        reason: 'voice command ends the session',
      );

      expect(controller.lastVoiceCommand, isNotNull);
      expect(controller.lastVoiceCommand!.command, VoiceCallCommand.endCall);
      expect(controller.lastVoiceCommand!.continueWork, isFalse);
      expect(controller.lastVoiceCommand!.text, 'end the call');
      expect(service.stopCalls, greaterThanOrEqualTo(1));
      expect(engine.state, FullDuplexVoiceState.idle);
      expect(sent, isEmpty);
      expect(cancelReplyCalls, 0);
    },
  );
}
