import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../providers/asr_provider.dart';
import '../asr/asr_service_options.dart';
import 'adaptive_turn_taking.dart';
import 'full_duplex_audio_bridge.dart';
import 'phrase_chunker.dart';
import 'plugin_asr_audio_capture.dart';
import 'streaming_tts_adapter.dart';
import 'turn_taking_policy.dart';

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
    this.extendedEndpointSilence = const Duration(milliseconds: 2200),
    this.enablePhraseDetection = true,
    this.adaptiveTurnTaking = false,
    this.tickInterval = const Duration(milliseconds: 50),
    this.replyStartTimeout = const Duration(seconds: 6),
    this.maxSpeechChunkLength = 180,
    this.playbackSampleRate = 16000,
    this.playbackTailGuard = const Duration(milliseconds: 100),
  });

  /// Input RMS level (0–1, plugin scale) that counts as user speech.
  final double speechThreshold;

  /// Input level sustained for [bargeInFrames] frames that interrupts the
  /// assistant while it is thinking or speaking.
  final double bargeInThreshold;
  final int bargeInFrames;

  /// Silence after speech that ends the user's turn (normal wait).
  final Duration endpointSilence;

  /// Silence window applied when the partial transcript contains a
  /// thinking-aloud phrase such as "hold on" or "let me think".
  final Duration extendedEndpointSilence;

  /// Enables deterministic partial-transcript phrase detection.
  final bool enablePhraseDetection;

  /// Feature flag for the adaptive DuplexTurn-Nano v2.1 CPU ONNX turn-taking
  /// model. Off by default; when off, unavailable, or failing at runtime the
  /// deterministic VAD + configurable silence + phrase-detection policy stays
  /// active. Barge-in is never gated by this flag.
  final bool adaptiveTurnTaking;

  final Duration tickInterval;

  /// How long to wait for an accepted chat message to start streaming before
  /// returning to plain listening.
  final Duration replyStartTimeout;

  /// Upper bound for a single streamed sentence sent to TTS.
  final int maxSpeechChunkLength;

  /// Sample rate assumed for streamed PCM playback completion tracking.
  final int playbackSampleRate;

  /// Extra wait after the estimated end of queued PCM to cover the native
  /// AudioTrack buffer, so the last words are not cut off when listening
  /// resumes.
  final Duration playbackTailGuard;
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
    StreamingTtsAdapter? ttsAdapter,
    TurnTakingPolicy? turnTakingPolicy,
    AdaptiveTurnTakingModel? adaptiveTurnModel,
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
       _ttsAdapter = ttsAdapter,
       _adaptiveModel = config.adaptiveTurnTaking
           ? (adaptiveTurnModel ?? turnTakingPolicy?.adaptiveModel)
           : null,
       _turnPolicy =
           turnTakingPolicy ??
           TurnTakingPolicy(
             normalSilence: config.endpointSilence,
             extendedSilence: config.extendedEndpointSilence,
             enablePhraseDetection: config.enablePhraseDetection,
             adaptiveModel: config.adaptiveTurnTaking
                 ? adaptiveTurnModel
                 : null,
           ),
       _phraseChunker = SpeechPhraseChunker(
         maxChunkLength: config.maxSpeechChunkLength,
       ),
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
  final StreamingTtsAdapter? _ttsAdapter;
  final AdaptiveTurnTakingModel? _adaptiveModel;
  final TurnTakingPolicy _turnPolicy;
  final SpeechPhraseChunker _phraseChunker;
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
  StreamSubscription<Uint8List>? _adaptiveCaptureSub;
  bool _asrListenerAttached = false;
  bool _adaptiveInitStarted = false;
  String? _adaptiveError;
  AdaptiveTurnDecision? _adaptiveDecision;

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
  String _lastUtterance = '';

  final Queue<String> _speechQueue = Queue<String>();
  bool _speaking = false;
  int? _activePumpEpoch;
  int _speechEpoch = 0;

  /// Estimated wall-clock end of all PCM queued into the native playback
  /// session. Reset on reply reset, barge-in, and stop.
  DateTime? _queuedUntil;

  /// Sample rate the native bridge was actually started with (ASR provider's
  /// rate); streamed PCM is resampled to this rate by the TTS adapter.
  int _activePlaybackSampleRate = 0;

  FullDuplexVoiceState get state => _state;
  String? get error => _error;
  double get inputLevel => _inputLevel;
  FullDuplexAecStatus? get aecStatus => _aecStatus;
  String get partialTranscript => _asr.transcript;

  /// Last finalized user utterance sent to chat in this session.
  String get lastUtterance => _lastUtterance;

  /// Monotonic generation counter; increments on every barge-in and stop.
  int get speechEpoch => _speechEpoch;

  /// Sample rate streamed PCM plays at for the active session.
  int get playbackSampleRate => _activePlaybackSampleRate > 0
      ? _activePlaybackSampleRate
      : _config.playbackSampleRate;

  /// Diagnostic name of the active TTS adapter (if one was supplied).
  String? get ttsAdapterName => _ttsAdapter?.name;

  bool get ttsAdapterIsStreaming => _ttsAdapter?.isStreaming ?? false;

  /// Whether the adaptive turn-taking model is configured and ready.
  bool get adaptiveTurnTakingAvailable =>
      _config.adaptiveTurnTaking && (_adaptiveModel?.isReady ?? false);

  /// Feature flag is on and the model finished loading and is running.
  bool get adaptiveTurnTakingActive => adaptiveTurnTakingAvailable;

  /// Human-readable adaptive turn-taking state for diagnostics/UI.
  String get adaptiveTurnStatusLabel {
    if (!_config.adaptiveTurnTaking) return 'off';
    final model = _adaptiveModel;
    if (model == null) return 'fallback: model unavailable';
    if (model.isReady) return 'active: ${model.modelId}';
    final error = _adaptiveError ?? model.lastError;
    if (error != null && error.isNotEmpty) {
      final trimmed = error.length > 48 ? '${error.substring(0, 48)}…' : error;
      return 'fallback: $trimmed';
    }
    return 'initializing';
  }

  /// Latest adaptive turn-taking decision (null until a 40 ms tick ran).
  AdaptiveTurnDecision? get lastAdaptiveTurnDecision => _adaptiveDecision;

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
    if (_adaptiveModel != null) {
      // Feed the AEC-cancelled capture stream into the streaming model. This
      // only feeds turn-taking; the engine's barge-in path stays independent.
      _adaptiveCaptureSub = _bridge.captureStream.listen(_onAdaptiveAudio);
      unawaited(_initAdaptiveModel());
    }

    final sessionSampleRate = AsrProvider.sampleRateOf(options);
    final started = await _bridge.start(sampleRate: sessionSampleRate);
    if (_disposed || _stopped) {
      await _teardown();
      return;
    }
    if (!started) {
      _fail('Microphone permission was denied or the audio engine failed.');
      return;
    }
    _activePlaybackSampleRate = sessionSampleRate;

    _tickTimer = Timer.periodic(_config.tickInterval, (_) => _tick());
    _setState(FullDuplexVoiceState.listening);
    await _startAsr();
  }

  /// Stops assistant speech/playback for the current turn without ending the
  /// call or cancelling chat generation (used by the call overlay's stop
  /// control). Works for both provider playback and Phonon PCM streamed into
  /// the native AEC bridge: it invalidates the speech epoch so an in-flight
  /// synthesis/playback pump unwinds, cancels the adapter (Phonon or provider),
  /// calls the provider stop hook, clears the native AudioTrack queue, and
  /// resumes listening. Any reply text produced after this point is ignored
  /// until the next user turn.
  Future<void> stopSpeaking() async {
    if (_disposed || _stopped) return;
    _speechEpoch++;
    _speechQueue.clear();
    _pendingSpeech = '';
    _queuedUntil = null;
    _awaitingReply = false;
    _speaking = false;
    _bargeFrames = 0;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
    try {
      await _stopSpeech();
    } catch (_) {}
    try {
      await _bridge.clearPlayback();
    } catch (_) {}
    if (!_disposed && !_stopped) {
      _resumeListening();
      notifyListeners();
    }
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
    _queuedUntil = null;
    _awaitingReply = false;
    _speaking = false;
    _speechActive = false;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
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
    await _adaptiveCaptureSub?.cancel();
    _adaptiveCaptureSub = null;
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

  Future<void> _initAdaptiveModel() async {
    final model = _adaptiveModel;
    if (model == null || _adaptiveInitStarted) return;
    _adaptiveInitStarted = true;
    bool ready = false;
    try {
      ready = await model.initialize();
    } catch (error) {
      _adaptiveError = error.toString();
    }
    if (_disposed || _stopped) return;
    if (!ready) {
      _adaptiveError ??= model.lastError ?? 'model initialization failed';
    } else {
      _adaptiveError = null;
    }
    notifyListeners();
  }

  void _onAdaptiveAudio(Uint8List pcm16) {
    if (_disposed || _stopped) return;
    final model = _adaptiveModel;
    if (model == null || !model.isReady) return;
    model.pushAudioChunk(pcm16);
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
        if (!_speechActive) {
          // New turn: clear per-turn adaptive latches; streaming model state
          // stays continuous.
          _adaptiveDecision = null;
          _adaptiveModel?.resetTurn();
        }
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
    if (_asrReady && !_finishing && _speechActive && _lastVoiceAt != null) {
      // Adaptive model only influences the endpoint silence window. Barge-in
      // stays on its own independent level-threshold path above.
      final model = _adaptiveModel;
      if (model != null && model.isReady) {
        final decision = model.evaluate(
          agentSpeaking: _assistantBusy,
          hasUserSpeech: _speechActive,
        );
        if (decision != null) _adaptiveDecision = decision;
      }
      final silence = _turnPolicy.silenceFor(
        _asr.transcript,
        adaptiveDecision: _adaptiveDecision,
      );
      if (now.difference(_lastVoiceAt!) >= silence) {
        unawaited(_completeUtterance());
        return;
      }
    }
    if (_awaitingReply || _speaking) _pollReply(now);
  }

  Future<void> _completeUtterance() async {
    if (_finishing || _disposed || _stopped) return;
    _finishing = true;
    _speechActive = false;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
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

    _lastUtterance = text;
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
    _queuedUntil = null;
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

  int _sentenceBoundary(String text, {required bool force}) =>
      _phraseChunker.nextBoundary(text, force: force);

  Future<void> _pumpSpeech() async {
    if (_activePumpEpoch == _speechEpoch) return;
    final epoch = _speechEpoch;
    _activePumpEpoch = epoch;
    try {
      while (!_disposed && !_stopped && epoch == _speechEpoch) {
        // Synthesize/enqueue queued phrase chunks back-to-back: with the
        // streaming adapter, synthesis of chunk N+1 overlaps playback of N.
        while (!_disposed &&
            !_stopped &&
            epoch == _speechEpoch &&
            _speechQueue.isNotEmpty) {
          final chunk = _speechQueue.removeFirst();
          if (chunk.trim().isEmpty) continue;
          _speaking = true;
          _setState(FullDuplexVoiceState.speaking);
          await _speakChunk(chunk, epoch);
        }
        if (_disposed || _stopped || epoch != _speechEpoch) break;
        // Playback completion tracking: wait for everything enqueued into the
        // native AudioTrack (including a newly arrived chunk) to drain.
        await _awaitPlaybackDrained(epoch);
        if (_disposed || _stopped || epoch != _speechEpoch) break;
        if (_speechQueue.isEmpty) break;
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

  /// Speaks one phrase chunk. With a streaming PCM adapter, chunks are routed
  /// into the native AEC playback session; otherwise the existing provider
  /// `speak` path runs unchanged (non-streaming fallback).
  Future<void> _speakChunk(String chunk, int epoch) async {
    final adapter = _ttsAdapter;
    if (adapter == null) {
      await _speak(chunk);
      return;
    }
    if (!adapter.isStreaming) {
      await adapter.synthesize(chunk).drain<void>();
      return;
    }
    var bytes = 0;
    try {
      await for (final pcm in adapter.synthesize(chunk)) {
        if (_disposed || _stopped || epoch != _speechEpoch) break;
        if (pcm.isEmpty) continue;
        bytes += pcm.length;
        _scheduleQueuedPlayback(pcm.length);
        await _bridge.enqueuePlayback(pcm);
      }
    } catch (error) {
      // A streaming source that fails before yielding audio degrades to the
      // existing provider speak path so the reply is not lost.
      if (bytes == 0 && !_disposed && !_stopped && epoch == _speechEpoch) {
        await _speak(chunk);
      }
      return;
    }
    // When bytes == 0 the adapter either cancelled, or it ran the provider
    // fallback internally (which completes with playback).
  }

  /// Extends the playback-completion timeline by [bytes] of mono PCM16.
  void _scheduleQueuedPlayback(int bytes) {
    if (bytes <= 0) return;
    final now = DateTime.now();
    final bytesPerSecond = playbackSampleRate * 2;
    final duration = Duration(
      microseconds: (bytes * 1000000) ~/ bytesPerSecond,
    );
    final current = _queuedUntil;
    final base = (current != null && current.isAfter(now)) ? current : now;
    _queuedUntil = base.add(duration);
  }

  /// Waits until the queued PCM has had time to play out on the native
  /// AudioTrack, or until the epoch is invalidated. Aborts promptly on
  /// barge-in/stop because those increment [_speechEpoch] and clear playback.
  Future<void> _awaitPlaybackDrained(int epoch) async {
    bool valid() => !_disposed && !_stopped && epoch == _speechEpoch;
    var until = _queuedUntil;
    if (until == null) return;
    final guardEnd = until.add(_config.playbackTailGuard);
    while (valid() && DateTime.now().isBefore(guardEnd)) {
      final remaining = guardEnd.difference(DateTime.now());
      final step = remaining > const Duration(milliseconds: 20)
          ? const Duration(milliseconds: 20)
          : remaining;
      await Future<void>.delayed(step.isNegative ? Duration.zero : step);
    }
    if (epoch == _speechEpoch) _queuedUntil = null;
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
    _queuedUntil = null;
    _awaitingReply = false;
    _speaking = false;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
    _bargeFrames = 0;
    _speechActive = true;
    _lastVoiceAt = DateTime.now();
    _setState(FullDuplexVoiceState.listening);
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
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
