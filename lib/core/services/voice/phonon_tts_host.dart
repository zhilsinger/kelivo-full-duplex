// ignore_for_file: prefer_initializing_formals
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot of the native Phonon CPU TTS host (`com.psyche.kelivo/phonon_tts`).
///
/// Mirrors `PhononTtsEngine.statusMap()`: the bundled `libptts_ffi.so` and
/// Apache-2.0 `phonon-31m-en` model (24 kHz mono float, resampled to the
/// session rate) run entirely on-device.
class PhononTtsStatus {
  const PhononTtsStatus({
    required this.available,
    required this.loaded,
    this.preparing = false,
    this.libraryPresent = false,
    this.modelBundled = false,
    this.modelVersion = '',
    this.modelBytes = 0,
    this.sourceRate = 24000,
    this.targetRate = 16000,
    this.voices = const <String>[],
    this.error,
    this.rayonThreads = '4',
    this.license = '',
    this.mode = 'phonon-cpu-streaming',
    this.voice = 'default',
    this.outputGain = 1.5,
    this.limiterKnee = 0.9,
    this.resamplerTaps = 49,
    this.resamplerCutoff = 0.62,
    this.resamplerPhases = 128,
  });

  final bool available;
  final bool loaded;
  final bool preparing;
  final bool libraryPresent;
  final bool modelBundled;
  final String modelVersion;
  final int modelBytes;
  final int sourceRate;
  final int targetRate;
  final List<String> voices;
  final String? error;
  final String rayonThreads;
  final String license;
  final String mode;

  /// Phonon voice name selected by the native host (bundled model: `default`).
  final String voice;

  /// Fixed linear output gain applied before PCM16 conversion.
  final double outputGain;

  /// Soft-limiter knee above which tanh limiting compresses peaks.
  final double limiterKnee;

  /// 49-tap Kaiser polyphase resampler (24 kHz model -> session rate).
  final int resamplerTaps;
  final double resamplerCutoff;
  final int resamplerPhases;

  bool get ready => available && loaded;

  static int _asInt(Object? value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return fallback;
  }

  static double _asDouble(Object? value, double fallback) {
    if (value is num) return value.toDouble();
    return fallback;
  }

  factory PhononTtsStatus.fromMap(Map<Object?, Object?> map) {
    final rawVoices = map['voices'];
    return PhononTtsStatus(
      available: map['available'] == true,
      loaded: map['loaded'] == true,
      preparing: map['preparing'] == true,
      libraryPresent: map['libraryPresent'] == true,
      modelBundled: map['modelBundled'] == true,
      modelVersion: map['modelVersion']?.toString() ?? '',
      modelBytes: _asInt(map['modelBytes'], 0),
      sourceRate: _asInt(map['sourceRate'], 24000),
      targetRate: _asInt(map['targetRate'], 16000),
      voices: rawVoices is List
          ? rawVoices.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      error: map['error']?.toString(),
      rayonThreads: map['rayonThreads']?.toString() ?? '4',
      license: map['license']?.toString() ?? '',
      mode: map['mode']?.toString() ?? 'phonon-cpu-streaming',
      voice: map['voice']?.toString() ?? 'default',
      outputGain: _asDouble(map['outputGain'], 1.5),
      limiterKnee: _asDouble(map['limiterKnee'], 0.9),
      resamplerTaps: _asInt(map['resamplerTaps'], 49),
      resamplerCutoff: _asDouble(map['resamplerCutoff'], 0.62),
      resamplerPhases: _asInt(map['resamplerPhases'], 128),
    );
  }

  static const PhononTtsStatus unavailable = PhononTtsStatus(
    available: false,
    loaded: false,
    error: 'Phonon host is not available on this platform',
  );
}

/// Per-utterance synthesis statistics reported by the native host in `onDone`.
class PhononSynthStats {
  const PhononSynthStats({
    required this.id,
    required this.cancelled,
    required this.chunks,
    required this.samples,
    required this.sampleRate,
    required this.ttfaMs,
    required this.totalMs,
    required this.resultTtfaMs,
    required this.resultTotalMs,
    this.error,
  });

  final int id;
  final bool cancelled;
  final int chunks;

  /// PCM16 mono samples delivered at [sampleRate].
  final int samples;
  final int sampleRate;
  final double ttfaMs;
  final double totalMs;
  final double resultTtfaMs;
  final double resultTotalMs;
  final String? error;

  double get audioSeconds => sampleRate <= 0 ? 0 : samples / sampleRate;

  static double _asDouble(Object? value, double fallback) {
    if (value is num) return value.toDouble();
    return fallback;
  }

  factory PhononSynthStats.fromMap(Map<Object?, Object?> map) {
    return PhononSynthStats(
      id: PhononTtsStatus._asInt(map['id'], -1),
      cancelled: map['cancelled'] == true,
      chunks: PhononTtsStatus._asInt(map['chunks'], 0),
      samples: PhononTtsStatus._asInt(map['samples'], 0),
      sampleRate: PhononTtsStatus._asInt(map['sampleRate'], 16000),
      ttfaMs: _asDouble(map['ttfaMs'], -1),
      totalMs: _asDouble(map['totalMs'], -1),
      resultTtfaMs: _asDouble(map['resultTtfaMs'], -1),
      resultTotalMs: _asDouble(map['resultTotalMs'], -1),
      error: map['error']?.toString(),
    );
  }
}

/// Host boundary for the native Phonon CPU streaming synthesizer.
///
/// [synthesize] yields little-endian mono PCM16 chunks at the requested sample
/// rate (normally 16 kHz, the full-duplex audio session rate).
abstract interface class PhononTtsHost {
  bool get isSupported;

  Future<PhononTtsStatus> status();

  /// Extracts the bundled model on first use and loads `libptts_ffi.so`.
  /// Returns true when the host is ready to stream.
  Future<bool> prepare();

  Stream<Uint8List> synthesize(String text, {int sampleRate = 16000});

  /// Cancels the active or queued utterance and closes pending chunk streams.
  Future<void> cancel();

  /// Releases the channel handler. The native model stays loaded for reuse.
  Future<void> dispose();

  PhononSynthStats? get lastStats;

  /// Called when native reports per-utterance stats (timing/TTFA diagnostics).
  void Function(PhononSynthStats stats)? get onStats;
  set onStats(void Function(PhononSynthStats stats)? callback);
}

/// Platform-channel implementation over `com.psyche.kelivo/phonon_tts`.
///
/// Native -> Dart messages:
/// - `onChunk` `{id, pcm}`: PCM16 mono chunk.
/// - `onDone` `{id, cancelled, chunks, samples, sampleRate, ttfaMs, totalMs,
///   resultTtfaMs, resultTotalMs, error}`.
class MethodChannelPhononTtsHost implements PhononTtsHost {
  MethodChannelPhononTtsHost({
    MethodChannel? channel,
    bool? supported,
    void Function(PhononSynthStats stats)? onStats,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _supported = supported ?? _defaultSupported(),
       _onStats = onStats {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const String channelName = 'com.psyche.kelivo/phonon_tts';

  static bool _defaultSupported() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final MethodChannel _channel;
  final bool _supported;

  int _nextId = 0;
  final Map<int, StreamController<Uint8List>> _pending =
      <int, StreamController<Uint8List>>{};
  bool _disposed = false;

  void Function(PhononSynthStats stats)? _onStats;

  @override
  void Function(PhononSynthStats stats)? get onStats => _onStats;

  @override
  set onStats(void Function(PhononSynthStats stats)? callback) {
    _onStats = callback;
  }

  @override
  PhononSynthStats? lastStats;

  @override
  bool get isSupported => _supported;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (_disposed) return null;
    final args = call.arguments;
    if (args is! Map) return null;
    final id = PhononTtsStatus._asInt(args['id'], -1);
    if (call.method == 'onChunk') {
      final controller = _pending[id];
      final pcm = args['pcm'];
      if (controller != null && !controller.isClosed && pcm is Uint8List) {
        controller.add(pcm);
      }
      return null;
    }
    if (call.method == 'onDone') {
      final stats = PhononSynthStats.fromMap(args.cast<Object?, Object?>());
      lastStats = stats;
      _onStats?.call(stats);
      final controller = _pending.remove(id);
      if (controller != null && !controller.isClosed) {
        final error = stats.error;
        // Surface failures only when no audio was produced; partial audio is
        // completed normally so the engine does not duplicate speech.
        if (error != null && stats.chunks == 0 && !stats.cancelled) {
          controller.addError(StateError(error));
        }
        unawaited(controller.close());
      }
      return null;
    }
    return null;
  }

  @override
  Future<PhononTtsStatus> status() async {
    if (!_supported) return PhononTtsStatus.unavailable;
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('status');
      if (map == null) return PhononTtsStatus.unavailable;
      return PhononTtsStatus.fromMap(map);
    } on MissingPluginException {
      return const PhononTtsStatus(
        available: false,
        loaded: false,
        error: 'Phonon platform channel is not registered',
      );
    } on PlatformException catch (error) {
      return PhononTtsStatus(
        available: false,
        loaded: false,
        error: error.message ?? error.code,
      );
    }
  }

  @override
  Future<bool> prepare() async {
    if (!_supported) return false;
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('prepare');
      if (map == null) return false;
      final parsed = PhononTtsStatus.fromMap(map);
      return map['ok'] == true && parsed.loaded;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Stream<Uint8List> synthesize(String text, {int sampleRate = 16000}) {
    if (!_supported || _disposed) {
      return Stream<Uint8List>.error(
        StateError('Phonon host is not available'),
      );
    }
    final id = ++_nextId;
    final controller = StreamController<Uint8List>();
    _pending[id] = controller;
    controller.onListen = () {
      unawaited(_startSynthesis(id, text, sampleRate));
    };
    controller.onCancel = () {
      _pending.remove(id);
    };
    return controller.stream;
  }

  Future<void> _startSynthesis(int id, String text, int sampleRate) async {
    try {
      await _channel.invokeMethod<bool>('synthesize', <String, Object?>{
        'id': id,
        'text': text,
        'sampleRate': sampleRate,
      });
    } catch (error, stackTrace) {
      final controller = _pending.remove(id);
      if (controller != null && !controller.isClosed) {
        controller.addError(error, stackTrace);
        unawaited(controller.close());
      }
    }
  }

  @override
  Future<void> cancel() async {
    final pending = _pending.values.toList(growable: false);
    _pending.clear();
    for (final controller in pending) {
      if (!controller.isClosed) {
        unawaited(controller.close());
      }
    }
    if (!_supported || _disposed) return;
    try {
      await _channel.invokeMethod<bool>('cancel');
    } on MissingPluginException {
      // Host absent: nothing to cancel.
    } on PlatformException {
      // Cancellation is best-effort; the Dart stream is already closed.
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await cancel();
    _disposed = true;
    _channel.setMethodCallHandler(null);
  }
}
