import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../providers/asr_provider.dart';
import '../asr/asr_service_options.dart';
import 'full_duplex_audio_bridge.dart';
import 'plugin_asr_audio_capture.dart';

// ignore_for_file: prefer_initializing_formals

enum FullDuplexVoiceState {
  idle,
  starting,
  listening,
  transcribing,
  thinking,
  speaking,
  error,
}

/// Tunables for endpointing and barge-in. Defaults target natural conversation
/// with a 20 ms PCM frame source and 16 kHz mono speech.
class FullDuplexVoiceConfig {
  const FullDuplexVoiceConfig({
    this.speechThreshold = 0.12,
    this.bargeInThreshold = 0.22,
    this.bargeInFrames = 5,
    this.endpointSilence = const Duration(milliseconds: 900),
    this.tickInterval = const Duration(milliseconds: 50),
    this.replyStartTimeout = const Duration(seconds: 6),
    this.maxSpeechChunkLength = 180,
  });

  /// Input RMS level (0–1, plugin scale) that counts as user speech.
  final double speechThreshold;

  /// Input level sustained for [bargeInFrames] frames that interrupts the
  /// assistant while it is thinking or speaking.
  final double bargeInThreshold;
  final int bargeInFrames;

  /// Silence after speech that ends the user's turn.
  final Duration endpointSilence;
  final Duration tickInterval;

  /// How long to wait for an accepted chat message to start streaming before
  /// returning to plain listening.
  final Duration replyStartTimeout;

  /// Upper bound for a single streamed sentence sent to TTS.
  final int maxSpeechChunkLength;
}

/// Coordinates continuous post-AEC listening, the existing ASR provider, the
/// existing chat send/cancel pipeline, and sentence-chunked TTS playback.
///
/// The engine never selects or mutates a provider; it uses whatever the app's
/// current ASR and TTS settings resolve to. Pending assistant work is cancelled
/// through [cancelReply], which is the app's normal cancel path, so pending
/// tool approvals are withdrawn and paired tool-state handling stays in one
/// place.
class FullDuplexVoiceEngine extends ChangeNotifier {
  FullDuplexVoiceEngine({
    required FullDuplexAudioBridge bridge,
    required AsrProvider asr,
    required AsrServiceOptions? Function() selectedAsr,
    required bool Function() ttsAvailable,
    required Future<void> Function(String text) speak,
    required Future<void> Function() stopSpeech,
    required Future<bool> Function(String text) sendUtterance,
    required Future<void> Function() cancelReply,
    required String Function() readReplyText,
    required bool Function() isReplyActive,
    FullDuplexVoiceConfig config = const FullDuplexVoiceConfig(),
  }) : _bridge = bridge,
       _asr = asr,
       _selectedAsr = selectedAsr,
       _ttsAvailable = ttsAvailable,
       _speak = speak,
       _stopSpeech = stopSpeech,
       _sendUtterance = sendUtterance,
       _cancelReply = cancelReply,
       _readReplyText = readReplyText,
       _isReplyActive = isReplyActive,
       _config = config;

  final FullDuplexAudioBridge _bridge;
  final AsrProvider _asr;
  final AsrServiceOptions? Function() _selectedAsr;
  final bool Function() _ttsAvailable;
  final Future<void> Function(String text) _speak;
  final Future<void> Function() _stopSpeech;
  final Future<bool> Function(String text) _sendUtterance;
  final Future<void> Function() _cancelReply;
  final String Function() _readReplyText;
  final bool Function() _isReplyActive;
  final FullDuplexVoiceConfig _config;

  FullDuplexVoiceState _state = FullDuplexVoiceState.idle;
  String? _error;
  double _inputLevel = 0;
  FullDuplexAecStatus? _aecStatus;
  bool _stopped = false;
  bool _disposed = false;

  Timer? _tickTimer;
  StreamSubscription<double>? _levelSub;
  StreamSubscription<FullDuplexAecStatus>? _statusSub;
  bool _asrListenerAttached = false;

  bool _asrReady = false;
  bool _asrStarting = false;
  bool _finishing = false;
  bool _speechActive = false;
  DateTime? _lastVoiceAt;
  int _bargeFrames = 0;

  bool _awaitingReply = false;
  int _replyOffset = 0;
  String _pendingSpeech = '';
  DateTime? _replyStartedAt;

  final Queue<String> _speechQueue = Queue<String>();
  bool _speaking = false;
  int? _activePumpEpoch;
  int _speechEpoch = 0;

  FullDuplexVoiceState get state => _state;
  String? get error => _error;
  double get inputLevel => _inputLevel;
  FullDuplexAecStatus? get aecStatus => _aecStatus;
  String get partialTranscript => _asr.transcript;
  bool get isActive =>
      _state == FullDuplexVoiceState.starting ||
      _state == FullDuplexVoiceState.listening ||
      _state == FullDuplexVoiceState.transcribing ||
      _state == FullDuplexVoiceState.thinking ||
      _state == FullDuplexVoiceState.speaking;

  bool get _assistantBusy =>
      _awaitingReply ||
      _speaking ||
      _state == FullDuplexVoiceState.thinking ||
      _state == FullDuplexVoiceState.speaking;

  /// Starts a full-duplex conversation. Throws no further than the UI's
  /// error state: failures are published through [error].
  Future<void> start() async {
    if (_disposed || _stopped) return;
    if (isActive) return;
    _error = null;

    final options = _selectedAsr();
    if (options == null || !options.isConfigured) {
      _fail('Full-duplex voice needs a configured ASR provider.');
      return;
    }
    if (options is SystemAsrOptions) {
      _fail(
        'Full-duplex voice cannot use system speech recognition because it '
        'cannot consume the echo-cancelled microphone stream. Select a local '
        'or cloud ASR provider.',
      );
      return;
    }
    if (!_asr.canUse(options)) {
      await _asr.refreshAvailability(options);
      if (_disposed || _stopped) return;
      if (!_asr.canUse(options)) {
        _fail('${options.name} is not available.');
        return;
      }
    }
    if (!_ttsAvailable()) {
      _fail('Text-to-speech is not ready. Check the selected TTS provider.');
      return;
    }

    _setState(FullDuplexVoiceState.starting);
    _asr.audioCaptureOverride = () => PluginAsrAudioCapture(bridge: _bridge);
    _levelSub = _bridge.inputLevels.listen(_onLevel);
    _statusSub = _bridge.aecStatus.listen((status) {
      _aecStatus = status;
      if (!_disposed) notifyListeners();
    });
    _asr.addListener(_onAsrChanged);
    _asrListenerAttached = true;

    final started = await _bridge.start(
      sampleRate: AsrProvider.sampleRateOf(options),
    );
    if (_disposed || _stopped) {
      await _teardown();
      return;
    }
    if (!started) {
      _fail('Microphone permission was denied or the audio engine failed.');
      return;
    }

    _tickTimer = Timer.periodic(_config.tickInterval, (_) => _tick());
    _setState(FullDuplexVoiceState.listening);
    await _startAsr();
  }

  /// Ends the session and releases microphone/audio ownership.
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _tickTimer?.cancel();
    _tickTimer = null;
    _speechEpoch++;
    _speechQueue.clear();
    _pendingSpeech = '';
    _awaitingReply = false;
    _speaking = false;
    _speechActive = false;
    await _teardown();
    if (!_disposed) {
      _setState(FullDuplexVoiceState.idle);
    }
  }

  Future<void> _teardown() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    await _levelSub?.cancel();
    _levelSub = null;
    await _statusSub?.cancel();
    _statusSub = null;
    if (_asrListenerAttached) {
      _asr.removeListener(_onAsrChanged);
      _asrListenerAttached = false;
    }
    try {
      await _stopSpeech();
    } catch (_) {}
    try {
      await _bridge.clearPlayback();
    } catch (_) {}
    try {
      if (_asr.isActive) await _asr.cancel();
    } catch (_) {}
    _asr.audioCaptureOverride = null;
    _asrReady = false;
    try {
      await _bridge.stop();
    } catch (_) {}
  }

  Future<void> _startAsr() async {
    if (_disposed || _stopped || _asrStarting || _finishing || _asrReady) {
      return;
    }
    final options = _selectedAsr();
    if (options == null ||
        !options.isConfigured ||
        options is SystemAsrOptions) {
      return;
    }
    _asrStarting = true;
    try {
      await _asr.start(options);
      if (_disposed || _stopped) {
        await _asr.cancel();
        return;
      }
      _asrReady = true;
    } catch (error) {
      if (!_disposed && !_stopped) {
        _fail('Could not start listening: $error');
      }
    } finally {
      _asrStarting = false;
    }
  }

  void _onAsrChanged() {
    if (_disposed) return;
    if (_asr.state == AsrSessionState.error && _error == null) {
      _fail(_asr.error ?? 'Speech recognition failed.');
      return;
    }
    notifyListeners();
  }

  void _onLevel(double level) {
    if (_disposed || _stopped) return;
    _inputLevel = level;
    if (_asrReady && !_finishing) {
      if (level >= _config.speechThreshold) {
        _speechActive = true;
        _lastVoiceAt = DateTime.now();
      }
    }
    if (_assistantBusy && level >= _config.bargeInThreshold) {
      _bargeFrames++;
      if (_bargeFrames >= _config.bargeInFrames) {
        _bargeFrames = 0;
        unawaited(_bargeIn());
      }
    } else {
      _bargeFrames = 0;
    }
    if (!_disposed) notifyListeners();
  }

  void _tick() {
    if (_disposed || _stopped) return;
    final now = DateTime.now();
    if (_asrReady &&
        !_finishing &&
        _speechActive &&
        _lastVoiceAt != null &&
        now.difference(_lastVoiceAt!) >= _config.endpointSilence) {
      unawaited(_completeUtterance());
      return;
    }
    if (_awaitingReply || _speaking) _pollReply(now);
  }

  Future<void> _completeUtterance() async {
    if (_finishing || _disposed || _stopped) return;
    _finishing = true;
    _speechActive = false;
    _bargeFrames = 0;
    _asrReady = false;
    _setState(FullDuplexVoiceState.transcribing);

    final String text;
    try {
      text = (await _asr.finish()).trim();
    } catch (error) {
      _finishing = false;
      if (!_disposed && !_stopped) {
        _fail('Transcription failed: $error');
      }
      return;
    }
    _finishing = false;
    if (_disposed || _stopped) return;

    if (text.isEmpty) {
      _setState(FullDuplexVoiceState.listening);
      await _startAsr();
      return;
    }

    _resetReplyTracking();
    _setState(FullDuplexVoiceState.thinking);
    bool accepted;
    try {
      accepted = await _sendUtterance(text);
    } catch (error) {
      if (!_disposed && !_stopped) _fail('Could not send message: $error');
      return;
    }
    if (_disposed || _stopped) return;
    if (!accepted) {
      _setState(FullDuplexVoiceState.listening);
      await _startAsr();
      return;
    }
    _awaitingReply = true;
    _replyStartedAt = DateTime.now();
    // The native AEC engine keeps streaming levels while the assistant works;
    // ASR stays idle so the assistant's own voice is never transcribed. A
    // detected barge-in starts a fresh recognition session immediately.
  }

  void _resetReplyTracking() {
    _replyOffset = 0;
    _pendingSpeech = '';
    _speechQueue.clear();
    _awaitingReply = false;
    _speaking = false;
  }

  void _pollReply(DateTime now) {
    final active = _isReplyActive();
    final text = _readReplyText();
    if (text.length > _replyOffset) {
      final delta = text.substring(_replyOffset);
      _replyOffset = text.length;
      _pendingSpeech += delta;
      _drainReadySpeech(force: false);
    }
    final startedAt = _replyStartedAt;
    final finished =
        !active &&
        (_replyOffset > 0 ||
            (startedAt != null &&
                now.difference(startedAt) >= _config.replyStartTimeout));
    if (!finished) return;
    _awaitingReply = false;
    _drainReadySpeech(force: true);
    if (!_speaking &&
        _speechQueue.isEmpty &&
        _activePumpEpoch != _speechEpoch) {
      _resumeListening();
    }
  }

  void _drainReadySpeech({required bool force}) {
    while (true) {
      final boundary = _sentenceBoundary(_pendingSpeech, force: force);
      if (boundary <= 0) break;
      final chunk = _pendingSpeech.substring(0, boundary).trim();
      _pendingSpeech = _pendingSpeech.substring(boundary);
      if (chunk.isNotEmpty) _speechQueue.add(chunk);
    }
    if (force && _pendingSpeech.trim().isNotEmpty) {
      _speechQueue.add(_pendingSpeech.trim());
      _pendingSpeech = '';
    }
    if (_speechQueue.isNotEmpty) unawaited(_pumpSpeech());
  }

  int _sentenceBoundary(String text, {required bool force}) {
    const hardStop = '。！？';
    const softStop = '.!?';
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      final isHard = hardStop.contains(char);
      final isSoft = softStop.contains(char);
      if (!isHard && !isSoft) {
        if (char == '\n' && i + 1 >= 8) return i + 1;
        continue;
      }
      final next = i + 1 < text.length ? text[i + 1] : null;
      // A soft stop only ends a sentence when followed by whitespace or end of
      // the currently received text; this avoids splitting decimals like 3.14.
      final endsHere = isHard || next == null || _isSpace(next);
      if (!endsHere) continue;
      var end = i + 1;
      while (end < text.length && _isSpace(text[end])) {
        end++;
      }
      if (isHard || next != null || force) return end;
      // Soft stop at the current end of stream: wait for more text unless
      // forced at reply end.
      if (i + 1 >= 8) return end;
    }
    if (text.length >= _config.maxSpeechChunkLength) {
      final whitespace = text.lastIndexOf(
        RegExp(r'\s'),
        _config.maxSpeechChunkLength,
      );
      return whitespace > 0 ? whitespace + 1 : _config.maxSpeechChunkLength;
    }
    return force ? text.length : -1;
  }

  static bool _isSpace(String char) =>
      char == ' ' || char == '\n' || char == '\t' || char == '\r';

  Future<void> _pumpSpeech() async {
    if (_activePumpEpoch == _speechEpoch) return;
    final epoch = _speechEpoch;
    _activePumpEpoch = epoch;
    try {
      while (!_disposed &&
          !_stopped &&
          epoch == _speechEpoch &&
          _speechQueue.isNotEmpty) {
        final chunk = _speechQueue.removeFirst();
        if (chunk.trim().isEmpty) continue;
        _speaking = true;
        _setState(FullDuplexVoiceState.speaking);
        await _speak(chunk);
      }
    } catch (error) {
      if (!_disposed && !_stopped) {
        _error = error.toString();
      }
    } finally {
      if (_activePumpEpoch == epoch) _activePumpEpoch = null;
    }
    if (_disposed || _stopped || epoch != _speechEpoch) return;
    _speaking = false;
    if (!_awaitingReply && _speechQueue.isEmpty) {
      _resumeListening();
    } else if (_state == FullDuplexVoiceState.speaking) {
      _setState(FullDuplexVoiceState.thinking);
    }
  }

  void _resumeListening() {
    if (_disposed || _stopped || _state == FullDuplexVoiceState.error) return;
    if (_state != FullDuplexVoiceState.listening) {
      _setState(FullDuplexVoiceState.listening);
    }
    unawaited(_startAsr());
  }

  Future<void> _bargeIn() async {
    if (_disposed || _stopped || !_assistantBusy) return;
    _speechEpoch++;
    _speechQueue.clear();
    _pendingSpeech = '';
    _awaitingReply = false;
    _speaking = false;
    _bargeFrames = 0;
    _speechActive = true;
    _lastVoiceAt = DateTime.now();
    _setState(FullDuplexVoiceState.listening);
    try {
      await _stopSpeech();
    } catch (_) {}
    try {
      await _bridge.clearPlayback();
    } catch (_) {}
    try {
      await _cancelReply();
    } catch (_) {}
    await _startAsr();
  }

  void _fail(String message) {
    if (_disposed) return;
    _error = message;
    _asrReady = false;
    _awaitingReply = false;
    _speaking = false;
    _tickTimer?.cancel();
    _tickTimer = null;
    _setState(FullDuplexVoiceState.error);
    unawaited(_teardown());
  }

  void _setState(FullDuplexVoiceState next) {
    if (_state == next || _disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _tickTimer?.cancel();
    unawaited(_teardown());
    super.dispose();
  }
}
