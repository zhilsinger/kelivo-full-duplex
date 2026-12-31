import 'dart:async';
// ignore_for_file: prefer_initializing_formals

import 'dart:typed_data';

import 'phonon_tts_host.dart';

/// Streaming text-to-speech boundary for full-duplex voice.
///
/// Implementations yield little-endian mono PCM16 chunks (at the audio
/// session's sample rate, normally 16 kHz) while synthesis is still running.
/// The engine enqueues those chunks through
/// `FullDuplexAudioBridge.enqueuePlayback` so playback shares the recording
/// audio session and Android's `AcousticEchoCanceler` can cancel it.
///
/// A non-streaming provider (Kelivo's existing TTS path) is wrapped by
/// [ProviderTtsAdapter], which advertises `isStreaming == false` and yields no
/// PCM; the engine then falls back to the provider's own playback so existing
/// behaviour is unchanged.
abstract interface class StreamingTtsAdapter {
  /// Whether [synthesize] yields PCM chunks that the engine should route into
  /// the native AEC playback session.
  bool get isStreaming;

  /// Short diagnostic label surfaced in logs/activity.
  String get name;

  /// Whether audio is currently being played through a non-AEC output path
  /// (for example the provider/system TTS fallback), so the microphone can
  /// hear it as acoustic echo.
  bool get isExternalPlaybackActive;

  /// Returns PCM16 mono chunks. The stream completes when synthesis (and, for
  /// the non-streaming fallback, playback) finishes. Cancelling the returned
  /// stream must stop synthesis as soon as possible.
  Stream<Uint8List> synthesize(String text);

  /// Cancels any in-flight synthesis. Safe to call when idle.
  Future<void> cancel();
}

/// Explicit non-streaming fallback around Kelivo's current TTS provider.
///
/// This preserves the working provider path (`speak(waitForCompletion: true)`
/// plus `stop`) until a real streaming PCM source (Phonon CPU `libptts_ffi.so`
/// or a streaming network TTS) is wired into the app. It is NOT streaming:
/// sentence N+1 still waits for sentence N playback to finish.
class ProviderTtsAdapter implements StreamingTtsAdapter {
  ProviderTtsAdapter({
    required Future<void> Function(String text) speak,
    required Future<void> Function() stop,
  }) : _speak = speak,
       _stop = stop;

  final Future<void> Function(String text) _speak;
  final Future<void> Function() _stop;
  bool _speaking = false;

  @override
  bool get isStreaming => false;

  @override
  bool get isExternalPlaybackActive => _speaking;

  @override
  String get name => 'provider-fallback (non-streaming)';

  @override
  Stream<Uint8List> synthesize(String text) async* {
    _speaking = true;
    try {
      await _speak(text);
    } finally {
      _speaking = false;
    }
  }

  @override
  Future<void> cancel() => _stop();
}

/// Adapter for a real PCM-producing streaming source (Phonon CPU on Android or
/// a server-streaming TTS that returns PCM16). The [pcmSource] callback must
/// yield mono PCM16 chunks at the session sample rate.
class PcmStreamingTtsAdapter implements StreamingTtsAdapter {
  PcmStreamingTtsAdapter({
    required Stream<Uint8List> Function(String text) pcmSource,
    required Future<void> Function() stop,
    this.name = 'pcm-streaming',
  }) : _pcmSource = pcmSource,
       _stop = stop;

  final Stream<Uint8List> Function(String text) _pcmSource;
  final Future<void> Function() _stop;

  @override
  final String name;

  @override
  bool get isStreaming => true;

  @override
  bool get isExternalPlaybackActive => false;

  @override
  Stream<Uint8List> synthesize(String text) => _pcmSource(text);

  @override
  Future<void> cancel() => _stop();
}

/// On-device Phonon CPU streaming adapter (Android `libptts_ffi.so` plus the
/// bundled Apache-2.0 `phonon-31m-en` model).
///
/// While Phonon is usable, [isStreaming] is true and [synthesize] yields
/// resampled mono PCM16 chunks that the engine enqueues into the native AEC
/// playback session. On devices without the native library/model, or if
/// loading/synthesis fails before any audio is produced, the adapter degrades
/// to Kelivo's existing TTS provider ([fallbackSpeak]/[fallbackStop]) and
/// reports `isStreaming == false` so the engine takes the non-streaming path.
class PhononStreamingTtsAdapter implements StreamingTtsAdapter {
  PhononStreamingTtsAdapter({
    required PhononTtsHost host,
    required Future<void> Function(String text) fallbackSpeak,
    required Future<void> Function() fallbackStop,
    this.sampleRate = 16000,
    int Function()? sampleRateResolver,
    this.onLog,
  }) : _host = host,
       _fallbackSpeak = fallbackSpeak,
       _fallbackStop = fallbackStop,
       _sampleRateResolver = sampleRateResolver;

  final PhononTtsHost _host;
  final Future<void> Function(String text) _fallbackSpeak;
  final Future<void> Function() _fallbackStop;

  /// Fallback session playback rate; Phonon's 24 kHz float output is resampled
  /// to the active rate.
  final int sampleRate;
  final int Function()? _sampleRateResolver;
  final void Function(String message)? onLog;

  /// Active playback rate: the native audio session's started rate when the
  /// resolver is supplied (ASR providers may use 16 kHz or 24 kHz).
  int get targetSampleRate {
    final resolved = _sampleRateResolver?.call();
    if (resolved != null && resolved > 0) return resolved;
    return sampleRate;
  }

  bool _fallbackActive = false;
  bool _prepared = false;
  Future<bool>? _prepareFuture;
  bool _cancelled = false;
  bool _fallbackSpeaking = false;
  PhononTtsStatus? _lastStatus;

  PhononTtsStatus? get lastStatus => _lastStatus;
  bool get isFallbackActive => _fallbackActive;
  bool get isPrepared => _prepared;

  @override
  bool get isStreaming => !_fallbackActive;

  @override
  bool get isExternalPlaybackActive => _fallbackSpeaking;

  @override
  String get name => _fallbackActive
      ? 'provider-fallback (non-streaming)'
      : 'phonon-cpu-streaming (24k→$targetSampleRate pcm16)';

  void _log(String message) => onLog?.call(message);

  Future<void> _speakFallback(String text) async {
    _fallbackSpeaking = true;
    try {
      await _fallbackSpeak(text);
    } finally {
      _fallbackSpeaking = false;
    }
  }

  /// Best-effort warm-up: extracts/loads the model ahead of the first reply.
  /// Single-flight; returns true when Phonon is ready to stream.
  Future<bool> prepare() {
    if (_prepared && !_fallbackActive) return Future<bool>.value(true);
    if (_fallbackActive) return Future<bool>.value(false);
    return _prepareFuture ??= _prepareOnce();
  }

  Future<bool> _prepareOnce() async {
    try {
      final ok = await _host.prepare();
      if (ok) {
        _prepared = true;
        _fallbackActive = false;
        _lastStatus = await _host.status();
        _log('Phonon ready: $name');
        return true;
      }
    } catch (error) {
      _log('Phonon prepare failed: $error');
    }
    _prepared = false;
    _fallbackActive = true;
    _prepareFuture = null;
    _log('Phonon unavailable; using provider TTS fallback');
    return false;
  }

  @override
  Stream<Uint8List> synthesize(String text) async* {
    _cancelled = false;
    if (_fallbackActive) {
      await _speakFallback(text);
      return;
    }
    if (!_prepared) {
      final ready = await prepare();
      if (_cancelled) return;
      if (!ready) {
        await _speakFallback(text);
        return;
      }
    }
    var produced = false;
    try {
      await for (final chunk in _host.synthesize(
        text,
        sampleRate: targetSampleRate,
      )) {
        if (_cancelled) break;
        if (chunk.isEmpty) continue;
        produced = true;
        yield chunk;
      }
    } catch (error) {
      if (_cancelled) return;
      if (!produced) {
        _fallbackActive = true;
        _log('Phonon synthesis failed before audio ($error); falling back');
        await _speakFallback(text);
        return;
      }
      _log('Phonon synthesis stopped after partial audio: $error');
      return;
    }
    if (_cancelled) return;
    if (!produced) {
      // Host finished without producing audio (for example, model unavailable
      // after the readiness check). Fall back so the turn is not silent.
      _fallbackActive = true;
      _prepared = false;
      _log('Phonon produced no audio; falling back to provider TTS');
      await _speakFallback(text);
    }
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
    try {
      await _host.cancel();
    } catch (error) {
      _log('Phonon cancel failed: $error');
    }
    try {
      await _fallbackStop();
    } catch (_) {}
  }
}

/// Resolves the best available streaming TTS source.
///
/// Order: explicit PCM source, then the Android Phonon CPU host
/// ([PhononStreamingTtsAdapter], which itself degrades to the provider
/// fallback), then the clearly-marked non-streaming [ProviderTtsAdapter].
StreamingTtsAdapter resolveStreamingTtsAdapter({
  required Future<void> Function(String text) speak,
  required Future<void> Function() stop,
  Stream<Uint8List> Function(String text)? pcmSource,
  PhononTtsHost? phononHost,
  int sampleRate = 16000,
  int Function()? sampleRateResolver,
  void Function(String message)? onLog,
}) {
  if (pcmSource != null) {
    return PcmStreamingTtsAdapter(pcmSource: pcmSource, stop: stop);
  }
  if (phononHost != null) {
    return PhononStreamingTtsAdapter(
      host: phononHost,
      fallbackSpeak: speak,
      fallbackStop: stop,
      sampleRate: sampleRate,
      sampleRateResolver: sampleRateResolver,
      onLog: onLog,
    );
  }
  return ProviderTtsAdapter(speak: speak, stop: stop);
}
