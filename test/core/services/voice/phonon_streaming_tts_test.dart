import 'dart:async';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/phonon_tts_host.dart';
import 'package:Kelivo/core/services/voice/streaming_tts_adapter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBridge implements FullDuplexAudioBridge {
  final captureController = StreamController<Uint8List>.broadcast();
  final levelController = StreamController<double>.broadcast();
  final statusController = StreamController<FullDuplexAecStatus>.broadcast();
  final List<DateTime> enqueueTimes = <DateTime>[];
  final List<int> enqueueBytes = <int>[];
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
    enqueueTimes.add(DateTime.now());
    enqueueBytes.add(pcm16.length);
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

class _FakePhononHost implements PhononTtsHost {
  _FakePhononHost({
    this.ready = true,
    this.failSynthesis = false,
    this.chunkBytes = 1600,
    this.chunksPerUtterance = 1,
    this.manual = false,
  });

  bool ready;
  bool failSynthesis;
  int chunkBytes;
  int chunksPerUtterance;
  bool manual;

  int prepareCalls = 0;
  int cancelCalls = 0;
  int synthCalls = 0;
  final List<String> synthTexts = <String>[];
  final List<int> synthRates = <int>[];
  final List<StreamController<Uint8List>> controllers =
      <StreamController<Uint8List>>[];

  PhononSynthStats? _lastStats;

  @override
  bool get isSupported => true;

  @override
  PhononSynthStats? get lastStats => _lastStats;

  @override
  void Function(PhononSynthStats stats)? onStats;

  @override
  Future<PhononTtsStatus> status() async => PhononTtsStatus(
    available: ready,
    loaded: ready,
    libraryPresent: ready,
    modelBundled: true,
    sourceRate: 24000,
    targetRate: 16000,
    voices: const <String>['default'],
  );

  @override
  Future<bool> prepare() async {
    prepareCalls++;
    return ready;
  }

  @override
  Stream<Uint8List> synthesize(String text, {int sampleRate = 16000}) {
    synthCalls++;
    synthTexts.add(text);
    synthRates.add(sampleRate);
    if (failSynthesis) {
      return Stream<Uint8List>.error(StateError('native synthesis failed'));
    }
    final controller = StreamController<Uint8List>();
    controllers.add(controller);
    if (!manual) {
      scheduleMicrotask(() {
        for (var i = 0; i < chunksPerUtterance; i++) {
          if (controller.isClosed) break;
          controller.add(Uint8List(chunkBytes));
        }
        if (!controller.isClosed) unawaited(controller.close());
      });
    }
    return controller.stream;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    for (final controller in controllers) {
      if (!controller.isClosed) unawaited(controller.close());
    }
  }

  @override
  Future<void> dispose() async {
    await cancel();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Phonon status exposes resampler and gain quality config', () {
    const defaults = PhononTtsStatus(available: true, loaded: true);
    expect(defaults.voice, 'default');
    expect(defaults.outputGain, 1.5);
    expect(defaults.limiterKnee, 0.9);
    expect(defaults.resamplerTaps, 49);
    expect(defaults.resamplerCutoff, 0.62);
    expect(defaults.resamplerPhases, 128);

    final parsed = PhononTtsStatus.fromMap(<Object?, Object?>{
      'available': true,
      'loaded': true,
      'voice': 'default',
      'outputGain': 1.5,
      'limiterKnee': 0.9,
      'resamplerTaps': 49,
      'resamplerCutoff': 0.62,
      'resamplerPhases': 128,
    });
    expect(parsed.voice, 'default');
    expect(parsed.outputGain, 1.5);
    expect(parsed.limiterKnee, 0.9);
    expect(parsed.resamplerTaps, 49);
    expect(parsed.resamplerCutoff, 0.62);
    expect(parsed.resamplerPhases, 128);

    // Older hosts without the quality keys still parse to safe defaults.
    final partial = PhononTtsStatus.fromMap(<Object?, Object?>{
      'available': true,
      'loaded': true,
      'outputGain': 2,
    });
    expect(partial.outputGain, 2.0);
    expect(partial.resamplerTaps, 49);
    expect(partial.resamplerCutoff, 0.62);
  });

  test('voice config default tail guard covers the native prebuffer', () {
    const config = FullDuplexVoiceConfig();
    expect(config.playbackTailGuard, const Duration(milliseconds: 200));
    expect(config.playbackSampleRate, 16000);
    const overridden = FullDuplexVoiceConfig(
      playbackTailGuard: Duration(milliseconds: 350),
    );
    expect(overridden.playbackTailGuard, const Duration(milliseconds: 350));
  });

  test(
    'resolveStreamingTtsAdapter prefers explicit PCM then Phonon then provider',
    () {
      final host = _FakePhononHost();
      final provider = resolveStreamingTtsAdapter(
        speak: (_) async {},
        stop: () async {},
      );
      expect(provider, isA<ProviderTtsAdapter>());
      expect(provider.isStreaming, isFalse);

      final phonon = resolveStreamingTtsAdapter(
        speak: (_) async {},
        stop: () async {},
        phononHost: host,
      );
      expect(phonon, isA<PhononStreamingTtsAdapter>());
      expect(phonon.isStreaming, isTrue);

      final pcm = resolveStreamingTtsAdapter(
        speak: (_) async {},
        stop: () async {},
        phononHost: host,
        pcmSource: (_) => const Stream<Uint8List>.empty(),
      );
      expect(pcm, isA<PcmStreamingTtsAdapter>());
      expect(pcm.isStreaming, isTrue);
      expect(pcm.name, 'pcm-streaming');
    },
  );

  test('Phonon adapter streams PCM chunks and prepares once', () async {
    final host = _FakePhononHost(chunkBytes: 640, chunksPerUtterance: 3);
    var fallbackSpeaks = 0;
    final adapter = PhononStreamingTtsAdapter(
      host: host,
      fallbackSpeak: (_) async => fallbackSpeaks++,
      fallbackStop: () async {},
    );

    expect(adapter.isStreaming, isTrue);
    expect(adapter.name, contains('phonon-cpu-streaming'));
    expect(await adapter.prepare(), isTrue);
    expect(await adapter.prepare(), isTrue);
    expect(host.prepareCalls, 1);

    final chunks = await adapter.synthesize('hello').toList();
    expect(chunks.map((c) => c.length), <int>[640, 640, 640]);
    expect(host.synthTexts, <String>['hello']);
    expect(host.synthRates, <int>[16000]);
    expect(fallbackSpeaks, 0);
    expect(adapter.lastStatus?.resamplerTaps, 49);
    expect(adapter.lastStatus?.outputGain, 1.5);
  });

  test('Phonon adapter targets the resolved session playback rate', () async {
    final host = _FakePhononHost();
    var rate = 24000;
    final adapter = PhononStreamingTtsAdapter(
      host: host,
      fallbackSpeak: (_) async {},
      fallbackStop: () async {},
      sampleRateResolver: () => rate,
    );
    await adapter.prepare();
    expect(adapter.name, contains('24k→24000'));
    await adapter.synthesize('hello').drain<void>();
    expect(host.synthRates, <int>[24000]);
    rate = 16000;
    await adapter.synthesize('again').drain<void>();
    expect(host.synthRates, <int>[24000, 16000]);
  });

  test('Phonon adapter degrades to provider when prepare fails', () async {
    final host = _FakePhononHost(ready: false);
    final spoken = <String>[];
    var fallbackStops = 0;
    final adapter =
        resolveStreamingTtsAdapter(
              speak: (text) async => spoken.add(text),
              stop: () async => fallbackStops++,
              phononHost: host,
            )
            as PhononStreamingTtsAdapter;
    expect(adapter.isStreaming, isTrue);

    expect(await adapter.prepare(), isFalse);
    expect(adapter.isStreaming, isFalse);
    expect(adapter.name, contains('non-streaming'));

    await adapter.synthesize('fallback please').drain<void>();
    expect(spoken, <String>['fallback please']);
    expect(host.synthCalls, 0);
    await adapter.cancel();
    expect(fallbackStops, 1);
  });

  test('Phonon adapter falls back when synthesis fails before audio', () async {
    final host = _FakePhononHost(failSynthesis: true);
    final spoken = <String>[];
    final adapter = PhononStreamingTtsAdapter(
      host: host,
      fallbackSpeak: (text) async => spoken.add(text),
      fallbackStop: () async {},
    );
    expect(await adapter.prepare(), isTrue);
    await adapter.synthesize('first').drain<void>();
    expect(spoken, <String>['first']);
    expect(adapter.isFallbackActive, isTrue);
    expect(adapter.isStreaming, isFalse);

    await adapter.synthesize('second').drain<void>();
    expect(spoken, <String>['first', 'second']);
    expect(host.synthCalls, 1);
  });

  test('cancel closes the Phonon stream and stops fallback speech', () async {
    final host = _FakePhononHost(manual: true);
    var fallbackStops = 0;
    final adapter = PhononStreamingTtsAdapter(
      host: host,
      fallbackSpeak: (_) async {},
      fallbackStop: () async => fallbackStops++,
    );
    await adapter.prepare();
    final received = <Uint8List>[];
    final done = Completer<void>();
    final sub = adapter
        .synthesize('stream me')
        .listen(received.add, onDone: done.complete);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    host.controllers.single.add(Uint8List(320));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(received, hasLength(1));

    await adapter.cancel();
    await done.future.timeout(const Duration(seconds: 1));
    expect(host.cancelCalls, 1);
    expect(fallbackStops, 1);
    await sub.cancel();
  });

  test(
    'engine enqueues Phonon PCM into the AEC bridge and overlaps sentences',
    () async {
      final bridge = _FakeBridge();
      final options = SherpaOnnxAsrOptions(
        modelId: 'test-model',
        sampleRate: 16000,
      );
      final asr = AsrProvider(
        localModelInstalledChecker: (_) async => true,
        localTranscriber: (_, _) async => 'hello there',
      );
      final host = _FakePhononHost(chunkBytes: 6400, chunksPerUtterance: 1);
      final spoken = <String>[];
      final adapter =
          resolveStreamingTtsAdapter(
                speak: (text) async => spoken.add(text),
                stop: () async {},
                phononHost: host,
              )
              as PhononStreamingTtsAdapter;
      final replyText = 'First sentence. Second sentence.';
      var replyActive = false;

      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => options,
        ttsAvailable: () => true,
        speak: (text) async => spoken.add(text),
        stopSpeech: () async {},
        sendUtterance: (_) async {
          replyActive = true;
          return true;
        },
        cancelReply: () async {
          replyActive = false;
        },
        readReplyText: () => replyActive ? replyText : '',
        isReplyActive: () => replyActive,
        ttsAdapter: adapter,
        config: const FullDuplexVoiceConfig(
          tickInterval: Duration(milliseconds: 10),
          endpointSilence: Duration(milliseconds: 40),
          bargeInFrames: 2,
          playbackTailGuard: Duration(milliseconds: 20),
        ),
      );
      unawaited(adapter.prepare());

      await engine.start();
      bridge.levelController.add(0.4);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(
        engine.state,
        anyOf(FullDuplexVoiceState.thinking, FullDuplexVoiceState.speaking),
      );
      // Both sentences are synthesized and enqueued before playback ends:
      // 6400 bytes = 200 ms of audio each, yet the second enqueue follows the
      // first immediately (prefetch/overlap rather than serialized wait).
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(bridge.enqueueBytes, <int>[6400, 6400]);
      final gap = bridge.enqueueTimes[1].difference(bridge.enqueueTimes[0]);
      expect(gap.inMilliseconds, lessThan(120));
      expect(spoken, isEmpty);
      expect(engine.ttsAdapterName, contains('phonon-cpu-streaming'));
      expect(engine.ttsAdapterIsStreaming, isTrue);

      // Playback completion tracking: the engine waits out the queued audio
      // (2 x 200 ms + tail guard), then resumes listening.
      expect(engine.state, FullDuplexVoiceState.speaking);
      replyActive = false;
      await Future<void>.delayed(const Duration(milliseconds: 560));
      expect(engine.state, FullDuplexVoiceState.listening);
      expect(spoken, isEmpty);

      await engine.stop();
      await bridge.dispose();
    },
  );

  test(
    'MethodChannelPhononTtsHost decodes chunks, stats, prepare and cancel',
    () async {
      const channel = MethodChannel(MethodChannelPhononTtsHost.channelName);
      final outgoing = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            outgoing.add(call);
            switch (call.method) {
              case 'status':
                return <String, Object?>{
                  'available': true,
                  'loaded': true,
                  'modelVersion': 'phonon-31m-en@test',
                  'sourceRate': 24000,
                  'targetRate': 16000,
                  'voices': <String>['default'],
                };
              case 'prepare':
                return <String, Object?>{
                  'ok': true,
                  'available': true,
                  'loaded': true,
                  'voices': <String>['default'],
                };
              case 'synthesize':
                return true;
              case 'cancel':
                return true;
              case 'shutdown':
                return true;
            }
            return null;
          });

      Future<void> fromNative(String method, Object? args) async {
        final data = const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, args),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              MethodChannelPhononTtsHost.channelName,
              data,
              (_) {},
            );
      }

      final stats = <PhononSynthStats>[];
      final host = MethodChannelPhononTtsHost(
        supported: true,
        onStats: stats.add,
      );
      final status = await host.status();
      expect(status.ready, isTrue);
      expect(status.voices, <String>['default']);
      expect(await host.prepare(), isTrue);

      final received = <Uint8List>[];
      final done = Completer<void>();
      final sub = host
          .synthesize('hello')
          .listen(received.add, onDone: done.complete);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await fromNative('onChunk', <String, Object?>{
        'id': 1,
        'pcm': Uint8List.fromList(<int>[1, 2, 3, 4]),
      });
      await fromNative('onChunk', <String, Object?>{
        'id': 1,
        'pcm': Uint8List.fromList(<int>[5, 6]),
      });
      await fromNative('onDone', <String, Object?>{
        'id': 1,
        'cancelled': false,
        'chunks': 2,
        'samples': 3,
        'sampleRate': 16000,
        'ttfaMs': 120.5,
        'totalMs': 480.0,
        'resultTtfaMs': 118.0,
        'resultTotalMs': 470.0,
      });
      await done.future.timeout(const Duration(seconds: 1));
      expect(received.map((c) => c.toList()), <List<int>>[
        <int>[1, 2, 3, 4],
        <int>[5, 6],
      ]);
      expect(stats, hasLength(1));
      expect(stats.single.chunks, 2);
      expect(stats.single.samples, 3);
      expect(stats.single.ttfaMs, 120.5);
      expect(host.lastStats?.totalMs, 480.0);
      expect(
        outgoing.where((c) => c.method == 'synthesize').single.arguments,
        containsPair('text', 'hello'),
      );

      await host.cancel();
      expect(outgoing.any((c) => c.method == 'cancel'), isTrue);
      await sub.cancel();
      await host.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'MethodChannelPhononTtsHost surfaces native errors before audio',
    () async {
      const channel = MethodChannel(MethodChannelPhononTtsHost.channelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'synthesize') return true;
            return null;
          });
      final host = MethodChannelPhononTtsHost(supported: true);
      final errors = <Object>[];
      final done = Completer<void>();
      final sub = host
          .synthesize('fail')
          .listen((_) {}, onError: errors.add, onDone: done.complete);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final data = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onDone', <String, Object?>{
          'id': 1,
          'cancelled': false,
          'chunks': 0,
          'samples': 0,
          'sampleRate': 16000,
          'ttfaMs': -1.0,
          'totalMs': 15.0,
          'error': 'model exploded',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            MethodChannelPhononTtsHost.channelName,
            data,
            (_) {},
          );
      await done.future.timeout(const Duration(seconds: 1));
      expect(errors, hasLength(1));
      expect(errors.single.toString(), contains('model exploded'));
      await sub.cancel();
      await host.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    },
  );

  test(
    'Phonon adapter converts empty host output into provider fallback',
    () async {
      final host = _FakePhononHost(chunkBytes: 0, chunksPerUtterance: 0);
      final spoken = <String>[];
      final adapter = PhononStreamingTtsAdapter(
        host: host,
        fallbackSpeak: (text) async => spoken.add(text),
        fallbackStop: () async {},
      );
      await adapter.prepare();
      await adapter.synthesize('silent host').drain<void>();
      expect(spoken, <String>['silent host']);
      expect(adapter.isFallbackActive, isTrue);
    },
  );

  test('provider fallback reports external playback while speaking', () async {
    final gate = Completer<void>();
    final adapter = ProviderTtsAdapter(
      speak: (_) async => gate.future,
      stop: () async {},
    );
    expect(adapter.isExternalPlaybackActive, isFalse);
    final done = adapter.synthesize('hello').drain<void>();
    await Future<void>.delayed(Duration.zero);
    expect(adapter.isExternalPlaybackActive, isTrue);
    gate.complete();
    await done;
    expect(adapter.isExternalPlaybackActive, isFalse);
  });

  test(
    'Phonon provider fallback reports external playback while speaking',
    () async {
      final host = _FakePhononHost(ready: false);
      final gate = Completer<void>();
      final adapter = PhononStreamingTtsAdapter(
        host: host,
        fallbackSpeak: (_) async => gate.future,
        fallbackStop: () async {},
      );
      await adapter.prepare();
      expect(adapter.isExternalPlaybackActive, isFalse);
      final done = adapter.synthesize('hello').drain<void>();
      await Future<void>.delayed(Duration.zero);
      expect(adapter.isExternalPlaybackActive, isTrue);
      gate.complete();
      await done;
      expect(adapter.isExternalPlaybackActive, isFalse);
    },
  );
}
