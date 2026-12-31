import 'dart:async';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/voice/adaptive_turn_taking.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/turn_taking_policy.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge implements FullDuplexAudioBridge {
  final captureController = StreamController<Uint8List>.broadcast();
  final levelController = StreamController<double>.broadcast();
  final statusController = StreamController<FullDuplexAecStatus>.broadcast();
  final List<String> events = <String>[];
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
    running = true;
    events.add('start:$sampleRate');
    return true;
  }

  @override
  Future<void> stop() async {
    running = false;
    events.add('stop');
  }

  @override
  Future<void> enqueuePlayback(Uint8List pcm16) async {
    events.add('playback:${pcm16.length}');
  }

  @override
  Future<void> clearPlayback() async {
    clearPlaybackCalls++;
    events.add('clearPlayback');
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

class _FakeAdaptiveModel implements AdaptiveTurnTakingModel {
  _FakeAdaptiveModel({
    this.ready = true,
    this.initializeResult = true,
    this.action = AdaptiveTurnAction.wait,
  });

  bool ready;
  bool initializeResult;
  AdaptiveTurnAction action;
  int initializeCalls = 0;
  int pushCalls = 0;
  int resetTurnCalls = 0;
  final List<double> probs = <double>[0.2, 0.7, 0.1];

  @override
  String get modelId => 'fake-duplexturn-nano';

  @override
  String get license => 'Apache-2.0';

  @override
  int get modelBytes => 21047374;

  @override
  bool get isReady => ready;

  @override
  String? get lastError => initializeResult ? null : 'fake model load failed';

  @override
  Future<bool> initialize() async {
    initializeCalls++;
    await Future<void>.delayed(Duration.zero);
    ready = initializeResult;
    return ready;
  }

  @override
  void pushAudioChunk(Uint8List pcm16) {
    pushCalls++;
  }

  @override
  AdaptiveTurnDecision? evaluate({
    required bool agentSpeaking,
    required bool hasUserSpeech,
  }) {
    if (!ready) return null;
    return AdaptiveTurnDecision(
      action: action,
      pComplete: probs[0],
      pIncompleteHold: probs[1],
      pFillerHesitation: probs[2],
    );
  }

  @override
  void resetTurn() {
    resetTurnCalls++;
  }

  @override
  Future<void> reset() async {}

  @override
  Future<void> dispose() async {}
}

FullDuplexVoiceEngine _engine({
  required _FakeBridge bridge,
  required AsrProvider asr,
  required List<String> sent,
  AdaptiveTurnTakingModel? adaptiveModel,
  bool adaptiveTurnTaking = true,
  Duration endpointSilence = const Duration(milliseconds: 30),
  Duration extendedEndpointSilence = const Duration(milliseconds: 300),
  bool replyActive = false,
  String Function()? readReply,
  bool Function()? isActive,
  Future<void> Function()? cancelReply,
  Future<void> Function()? stopSpeech,
}) {
  var active = replyActive;
  var text = '';
  return FullDuplexVoiceEngine(
    bridge: bridge,
    asr: asr,
    selectedAsr: () =>
        SherpaOnnxAsrOptions(modelId: 'test-model', sampleRate: 16000),
    ttsAvailable: () => true,
    speak: (_) async {},
    stopSpeech: stopSpeech ?? () async {},
    sendUtterance: (utterance) async {
      sent.add(utterance);
      active = true;
      text = readReply?.call() ?? '';
      return true;
    },
    cancelReply:
        cancelReply ??
        () async {
          active = false;
          text = '';
        },
    readReplyText: () => isActive != null ? (readReply?.call() ?? '') : text,
    isReplyActive: () => isActive != null ? isActive() : active,
    adaptiveTurnModel: adaptiveModel,
    config: FullDuplexVoiceConfig(
      tickInterval: const Duration(milliseconds: 10),
      endpointSilence: endpointSilence,
      extendedEndpointSilence: extendedEndpointSilence,
      bargeInFrames: 2,
      bargeInThreshold: 0.5,
      replyStartTimeout: const Duration(milliseconds: 50),
      adaptiveTurnTaking: adaptiveTurnTaking,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DuplexTurnTwoStageTrigger', () {
    test('emits PREFILL, COMMIT, and CANCEL_PREFILL around thresholds', () {
      final trigger = DuplexTurnTwoStageTrigger();
      var d = trigger.step(
        eouProbs: const [0.2, 0.7, 0.1],
        agentSpeaking: false,
        hasUserSpeech: true,
      );
      expect(d.action, AdaptiveTurnAction.wait);

      d = trigger.step(
        eouProbs: const [0.70, 0.25, 0.05],
        agentSpeaking: false,
        hasUserSpeech: true,
      );
      expect(d.action, AdaptiveTurnAction.prefill);

      d = trigger.step(
        eouProbs: const [0.20, 0.75, 0.05],
        agentSpeaking: false,
        hasUserSpeech: true,
      );
      expect(d.action, AdaptiveTurnAction.cancelPrefill);

      d = trigger.step(
        eouProbs: const [0.90, 0.08, 0.02],
        agentSpeaking: false,
        hasUserSpeech: true,
      );
      expect(d.action, AdaptiveTurnAction.commit);
      expect(trigger.committed, isTrue);
    });

    test('filler hesitation raises the commit threshold to 0.95', () {
      final trigger = DuplexTurnTwoStageTrigger();
      final d = trigger.step(
        eouProbs: const [0.90, 0.03, 0.50],
        agentSpeaking: false,
        hasUserSpeech: true,
      );
      // p_complete 0.90 >= prefills but is below the 0.95 filler-guarded commit.
      expect(d.action, AdaptiveTurnAction.prefill);
    });

    test('agent-speaking branch honors warmup and backchannel gating', () {
      final trigger = DuplexTurnTwoStageTrigger();
      // Warmup gate: first 7 ticks (280 ms) stay WAIT even with interrupt 1.0.
      for (var i = 0; i < 7; i++) {
        final d = trigger.step(
          eouProbs: const [0.1, 0.8, 0.1],
          bargeinProbs: const [0.05, 0.05, 0.90],
          agentSpeaking: true,
          hasUserSpeech: true,
        );
        expect(d.action, AdaptiveTurnAction.wait);
      }
      // After warmup, backchannel wins when interrupt is below threshold.
      final bc = trigger.step(
        eouProbs: const [0.1, 0.8, 0.1],
        bargeinProbs: const [0.1, 0.8, 0.1],
        agentSpeaking: true,
        hasUserSpeech: true,
      );
      expect(bc.action, AdaptiveTurnAction.backchannel);
      // Three confirmed interrupt ticks emit BARGE_IN.
      AdaptiveTurnAction action = AdaptiveTurnAction.wait;
      for (var i = 0; i < 3; i++) {
        action = trigger
            .step(
              eouProbs: const [0.1, 0.8, 0.1],
              bargeinProbs: const [0.05, 0.05, 0.90],
              agentSpeaking: true,
              hasUserSpeech: true,
            )
            .action;
      }
      expect(action, AdaptiveTurnAction.bargeIn);
    });
  });

  group('TurnTakingPolicy adaptive decisions', () {
    const policy = TurnTakingPolicy(
      normalSilence: Duration(milliseconds: 900),
      extendedSilence: Duration(milliseconds: 2200),
    );

    AdaptiveTurnDecision decision(AdaptiveTurnAction action) =>
        AdaptiveTurnDecision(
          action: action,
          pComplete: 0.5,
          pIncompleteHold: 0.4,
          pFillerHesitation: 0.1,
        );

    test('maps adaptive actions to endpoint windows', () {
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.commit),
        ),
        Duration.zero,
      );
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.prefill),
        ),
        const Duration(milliseconds: 900),
      );
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.wait),
        ),
        const Duration(milliseconds: 2200),
      );
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.cancelPrefill),
        ),
        const Duration(milliseconds: 2200),
      );
      // Barge-in / backchannel actions never alter endpointing.
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.bargeIn),
        ),
        const Duration(milliseconds: 900),
      );
      expect(
        policy.silenceFor(
          'hello',
          adaptiveDecision: decision(AdaptiveTurnAction.backchannel),
        ),
        const Duration(milliseconds: 900),
      );
    });

    test(
      'deterministic phrase guard still extends even with prefill/commit',
      () {
        expect(
          policy.silenceFor(
            'hold on',
            adaptiveDecision: decision(AdaptiveTurnAction.commit),
          ),
          const Duration(milliseconds: 2200),
        );
        expect(
          policy.silenceFor(
            'give me a second',
            adaptiveDecision: decision(AdaptiveTurnAction.prefill),
          ),
          const Duration(milliseconds: 2200),
        );
      },
    );

    test('adaptiveEnabled only reflects a ready model or hook', () {
      final model = _FakeAdaptiveModel(ready: false);
      final p = TurnTakingPolicy(adaptiveModel: model);
      expect(p.adaptiveEnabled, isFalse);
      model.ready = true;
      expect(p.adaptiveEnabled, isTrue);
    });
  });

  group('DuplexTurnNanoModel channel boundary', () {
    const channel = MethodChannel(DuplexTurnNanoModel.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test(
      'initialize + pushPcm + evaluate commit latch + fallback on error',
      () async {
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'initialize':
              return <String, Object?>{
                'ready': true,
                'model': 'duplexturn-nano-v21-eou-int8',
                'license': 'Apache-2.0',
                'bytes': 21047374,
              };
            case 'pushPcm':
              return <double>[0.93, 0.05, 0.02, 1.0];
            case 'reset':
              return true;
            case 'release':
              return true;
            default:
              return null;
          }
        });

        final model = DuplexTurnNanoModel(channel: channel);
        expect(await model.initialize(), isTrue);
        expect(model.isReady, isTrue);
        expect(
          model.evaluate(agentSpeaking: false, hasUserSpeech: true),
          isNull,
        );

        model.pushAudioChunk(Uint8List.fromList(List<int>.filled(1280, 0)));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final decision = model.evaluate(
          agentSpeaking: false,
          hasUserSpeech: true,
        );
        expect(decision?.action, AdaptiveTurnAction.commit);
        expect(decision?.pComplete, closeTo(0.93, 1e-6));
        // Latched COMMIT survives polling until the turn resets.
        final again = model.evaluate(agentSpeaking: false, hasUserSpeech: true);
        expect(again?.action, AdaptiveTurnAction.commit);

        model.resetTurn();
        await model.dispose();
        expect(
          calls,
          containsAll(<String>['initialize', 'pushPcm', 'release']),
        );

        // Initialization failure -> not ready, deterministic fallback remains.
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'duplex_turn_error', message: 'no ort');
        });
        final failing = DuplexTurnNanoModel(channel: channel);
        expect(await failing.initialize(), isFalse);
        expect(failing.isReady, isFalse);
        expect(failing.lastError, isNotNull);
        expect(
          failing.evaluate(agentSpeaking: false, hasUserSpeech: true),
          isNull,
        );
      },
    );
  });

  group('Engine adaptive turn-taking integration', () {
    test(
      'WAIT extends the endpoint window; fallback when model rejects',
      () async {
        final bridge = _FakeBridge();
        final sent = <String>[];
        final asr = AsrProvider(
          localModelInstalledChecker: (_) async => true,
          localTranscriber: (opts, pcm16) async => 'hello there',
        );
        final model = _FakeAdaptiveModel(action: AdaptiveTurnAction.wait);
        final engine = _engine(
          bridge: bridge,
          asr: asr,
          sent: sent,
          adaptiveModel: model,
        );
        await engine.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(engine.adaptiveTurnTakingActive, isTrue);
        expect(engine.adaptiveTurnStatusLabel, startsWith('active:'));

        // Capture PCM reaches the model while barge-in stays on its own path.
        bridge.captureController.add(Uint8List(640));
        bridge.levelController.add(0.4);
        await Future<void>.delayed(const Duration(milliseconds: 110));
        // Normal silence (30 ms) passed, but WAIT holds until extended (300 ms).
        expect(sent, isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 280));
        expect(sent, <String>['hello there']);
        expect(model.pushCalls, greaterThan(0));
        await engine.stop();
        await bridge.dispose();
      },
    );

    test(
      'COMMIT finishes the turn quickly inside the extended window',
      () async {
        final bridge = _FakeBridge();
        final sent = <String>[];
        final asr = AsrProvider(
          localModelInstalledChecker: (_) async => true,
          localTranscriber: (opts, pcm16) async => 'done now',
        );
        final model = _FakeAdaptiveModel(action: AdaptiveTurnAction.commit);
        final engine = _engine(
          bridge: bridge,
          asr: asr,
          sent: sent,
          adaptiveModel: model,
        );
        await engine.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        bridge.levelController.add(0.4);
        await Future<void>.delayed(const Duration(milliseconds: 90));
        expect(sent, <String>['done now']);
        expect(model.pushCalls, 0);
        await engine.stop();
        await bridge.dispose();
      },
    );

    test(
      'unavailable adaptive model falls back to deterministic timing',
      () async {
        final bridge = _FakeBridge();
        final sent = <String>[];
        final asr = AsrProvider(
          localModelInstalledChecker: (_) async => true,
          localTranscriber: (opts, pcm16) async => 'plain utterance',
        );
        final model = _FakeAdaptiveModel(
          ready: false,
          initializeResult: false,
          action: AdaptiveTurnAction.commit,
        );
        final engine = _engine(
          bridge: bridge,
          asr: asr,
          sent: sent,
          adaptiveModel: model,
          endpointSilence: const Duration(milliseconds: 40),
          extendedEndpointSilence: const Duration(milliseconds: 400),
        );
        await engine.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(engine.adaptiveTurnTakingActive, isFalse);
        expect(engine.adaptiveTurnStatusLabel, startsWith('fallback:'));
        bridge.levelController.add(0.4);
        // Deterministic normal window (40 ms) applies, not the 400 ms extended.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(sent, <String>['plain utterance']);
        expect(model.initializeCalls, 1);
        await engine.stop();
        await bridge.dispose();
      },
    );

    test('feature flag off never initializes the model', () async {
      final bridge = _FakeBridge();
      final sent = <String>[];
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (opts, pcm16) async => 'flag off',
      );
      final model = _FakeAdaptiveModel(action: AdaptiveTurnAction.commit);
      final engine = _engine(
        bridge: bridge,
        asr: asr,
        sent: sent,
        adaptiveModel: model,
        adaptiveTurnTaking: false,
      );
      expect(engine.adaptiveTurnStatusLabel, 'off');
      await engine.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(model.initializeCalls, 0);
      expect(engine.adaptiveTurnTakingActive, isFalse);
      expect(engine.adaptiveTurnStatusLabel, 'off');
      await engine.stop();
      await bridge.dispose();
    });

    test(
      'barge-in stays independent and untouched while adaptive model is live',
      () async {
        final bridge = _FakeBridge();
        final asr = AsrProvider(
          localModelInstalledChecker: (_) async => true,
          localTranscriber: (opts, pcm16) async => 'interrupt me',
        );
        final spoken = <String>[];
        final sent = <String>[];
        final speechStarted = Completer<void>();
        final speechGate = Completer<void>();
        var replyText = '';
        var replyActive = false;
        var stopSpeechCalls = 0;
        var cancelReplyCalls = 0;
        final model = _FakeAdaptiveModel(
          action: AdaptiveTurnAction.backchannel,
        );

        final engine = FullDuplexVoiceEngine(
          bridge: bridge,
          asr: asr,
          selectedAsr: () =>
              SherpaOnnxAsrOptions(modelId: 'test-model', sampleRate: 16000),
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
          adaptiveTurnModel: model,
          config: const FullDuplexVoiceConfig(
            tickInterval: Duration(milliseconds: 10),
            endpointSilence: Duration(milliseconds: 100),
            extendedEndpointSilence: Duration(milliseconds: 400),
            bargeInFrames: 2,
            bargeInThreshold: 0.5,
            replyStartTimeout: Duration(milliseconds: 50),
            adaptiveTurnTaking: true,
          ),
        );

        await engine.start();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(engine.adaptiveTurnTakingActive, isTrue);
        bridge.levelController.add(0.4);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await speechStarted.future.timeout(const Duration(seconds: 2));
        expect(engine.state, FullDuplexVoiceState.speaking);

        // Model advertises BACKCHANNEL, but barge-in is level-driven and must
        // still interrupt immediately (TTS stops now; reply cancel is deferred
        // until the interrupting utterance is accepted).
        bridge.levelController.add(0.8);
        bridge.levelController.add(0.8);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(stopSpeechCalls, 1);
        expect(bridge.clearPlaybackCalls, 1);
        expect(cancelReplyCalls, 0);
        expect(spoken, <String>['A long assistant answer.']);

        // The interrupting utterance is accepted as a real turn ~100 ms later,
        // preserving legitimate barge-in cancellation.
        await Future<void>.delayed(const Duration(milliseconds: 180));
        expect(cancelReplyCalls, 1);

        speechGate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await engine.stop();
        await bridge.dispose();
      },
    );
  });
}
