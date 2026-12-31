import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../providers/asr_provider.dart';
import '../asr/asr_service_options.dart';
import '../chat/response_language.dart';
import 'adaptive_turn_taking.dart';
import 'full_duplex_audio_bridge.dart';
import 'phrase_chunker.dart';
import 'plugin_asr_audio_capture.dart';
import 'streaming_tts_adapter.dart';
import 'turn_taking_policy.dart';
import 'voice_call_command.dart';
import 'voice_speech_gate.dart';
import 'voice_visual_signal.dart';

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
    this.playbackTailGuard = const Duration(milliseconds: 200),
    this.commandPartialConfirm = const Duration(milliseconds: 250),
    this.voicedThreshold = 0.25,
    this.minSustainedSpeechFrames = 3,
    this.strongPeakLevel = 0.5,
    this.echoBargeInThreshold = 0.7,
    this.echoBargeInFrames = 15,
    this.externalPlaybackGuard = const Duration(milliseconds: 350),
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
  /// jitter prebuffer (up to 120 ms before the first frame plays) plus the
  /// AudioTrack write-ahead, so the last words are not cut off when listening
  /// resumes. 200 ms covers the 120 ms prebuffer and one 20 ms frame with
  /// margin; overriding it downward can truncate tails.
  final Duration playbackTailGuard;

  /// How long a matching ASR *partial* end-call command must stay stable
  /// before it is dispatched, so a transient mis-recognition can be revised.
  final Duration commandPartialConfirm;

  /// Input peak level that proves voiced near-field speech for the ambient
  /// speech gate.
  final double voicedThreshold;

  /// Sustained speech-threshold frames that prove voiced speech for the
  /// ambient speech gate.
  final int minSustainedSpeechFrames;

  /// Peak level that makes stock ASR hallucinations acceptable because the
  /// user actually spoke loudly.
  final double strongPeakLevel;

  /// Input level required to interrupt the assistant while audio is playing
  /// outside the native AEC session (provider/system TTS fallback or an app
  /// media clip). Acoustic echo from that audio reaches the microphone
  /// uncancelled, so barge-in needs near-field speech-level evidence.
  final double echoBargeInThreshold;

  /// Sustained frames required at [echoBargeInThreshold] while non-AEC
  /// playback is active or still echoing out.
  final int echoBargeInFrames;

  /// How long after non-AEC playback stops its acoustic tail and metadata
  /// latency are still treated as echo.
  final Duration externalPlaybackGuard;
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
    bool Function()? externalPlaybackActive,
    Future<void> Function()? stopExternalPlayback,
    StreamingTtsAdapter? ttsAdapter,
    TurnTakingPolicy? turnTakingPolicy,
    AdaptiveTurnTakingModel? adaptiveTurnModel,
    FullDuplexVoiceConfig config = const FullDuplexVoiceConfig(),
    String Function()? defaultLanguage,
    VoiceVisualSignalController? visualSignal,
    VoiceReplyActivity Function()? readReplyActivity,
  }) : _bridge = bridge,
       _visualSignal = visualSignal ?? VoiceVisualSignalController(),
       _ownsVisualSignal = visualSignal == null,
       _readReplyActivity = readReplyActivity,
       _defaultLanguage = defaultLanguage,
       _asr = asr,
       _selectedAsr = selectedAsr,
       _ttsAvailable = ttsAvailable,
       _speak = speak,
       _stopSpeech = stopSpeech,
       _sendUtterance = sendUtterance,
       _cancelReply = cancelReply,
       _readReplyText = readReplyText,
       _isReplyActive = isReplyActive,
       _externalPlaybackActive = externalPlaybackActive,
       _stopExternalPlayback = stopExternalPlayback,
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
  final bool Function()? _externalPlaybackActive;
  final Future<void> Function()? _stopExternalPlayback;
  final StreamingTtsAdapter? _ttsAdapter;
  final AdaptiveTurnTakingModel? _adaptiveModel;
  final TurnTakingPolicy _turnPolicy;
  final SpeechPhraseChunker _phraseChunker;
  final FullDuplexVoiceConfig _config;
  final String Function()? _defaultLanguage;
  final VoiceVisualSignalController _visualSignal;
  final bool _ownsVisualSignal;
  final VoiceReplyActivity Function()? _readReplyActivity;

  /// Invoked when the user speaks an explicit end-call command such as
  /// "end the call" or "end the call and continue your work".
  ///
  /// The command path intentionally never calls [cancelReply], so active chat
  /// generation, tool loops, and paired tool call/results keep running while
  /// the voice session tears itself down. The session controller wires this
  /// callback to its normal hang-up path.
  Future<void> Function(VoiceCallCommandMatch match)? onVoiceCommand;

  FullDuplexVoiceState _state = FullDuplexVoiceState.idle;
  String? _error;
  double _inputLevel = 0;
  FullDuplexAecStatus? _aecStatus;
  bool _stopped = false;
  bool _disposed = false;

  Timer? _tickTimer;
  StreamSubscription<double>? _levelSub;
  StreamSubscription<double>? _playbackLevelSub;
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
  DateTime? _thinkingStartedAt;

  bool _awaitingReply = false;
  int _replyOffset = 0;
  String _pendingSpeech = '';
  DateTime? _replyStartedAt;
  String _lastUtterance = '';
  String? _turnTargetLanguage;
  bool _speechSuppressed = false;

  /// Snapshot of assistant speech still queued when a barge-in stops
  /// playback. If the interrupting utterance is later rejected by the speech
  /// gate, the reply is resumed from this snapshot instead of being cut off.
  bool _bargeInDuringReply = false;
  String _bargeInPendingSpeech = '';
  List<String> _bargeInSpeechQueue = const <String>[];

  /// Non-AEC playback tracking (provider/system TTS fallback or app media
  /// clips). Its echo can reach the microphone uncancelled.
  bool _externalPlaybackWasActive = false;
  DateTime? _externalPlaybackGuardUntil;
  bool _asrSuspendedForExternalPlayback = false;

  /// Set once an end-call command has been dispatched; the engine stops
  /// reading levels/ASR and lets the command handler stop the session.
  bool _endingCommand = false;

  /// Deferred barge-in cancellation: stopping TTS happens immediately on
  /// barge-in, but cancelling the assistant reply is delayed until the
  /// interrupting utterance is accepted as a real user turn. That keeps an
  /// end-call command spoken over the assistant from cancelling chat work.
  bool _replyCancelPending = false;

  /// Per-utterance evidence for [VoiceSpeechGate].
  int _utteranceSpeechFrames = 0;
  double _utterancePeakLevel = 0;
  bool _utteranceFromBargeIn = false;

  /// Pending ASR-partial end-call command and its confirmation tick count.
  VoiceCallCommandMatch? _pendingCommandMatch;
  int _pendingCommandTicks = 0;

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

  /// Smoothed, throttled visual signal for the wave line and avatar dynamics.
  /// Driven only by verified mic/playback levels, real interruption events,
  /// session state and deterministic thinking inputs.
  VoiceVisualSignalController get visualSignal => _visualSignal;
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
    _endingCommand = false;
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _externalPlaybackWasActive = false;
    _externalPlaybackGuardUntil = null;
    _asrSuspendedForExternalPlayback = false;
    _clearPendingCommand();
    _resetUtteranceEvidence();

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
    if (_bridge case final FullDuplexPlaybackLevelSource source) {
      _playbackLevelSub = source.playbackLevels.listen(_onAssistantLevel);
    }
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
    if (_disposed || _stopped || _endingCommand) return;
    final interrupting =
        _awaitingReply ||
        _speaking ||
        _state == FullDuplexVoiceState.speaking ||
        _state == FullDuplexVoiceState.thinking;
    if (interrupting) _visualSignal.pulseInterrupt();
    _speechEpoch++;
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _clearPendingCommand();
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
      await _stopExternalPlayback?.call();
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
    _replyCancelPending = false;
    _thinkingStartedAt = null;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _asrSuspendedForExternalPlayback = false;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
    _clearPendingCommand();
    _resetUtteranceEvidence();
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
    await _teardown();
    if (!_disposed) {
      _setState(FullDuplexVoiceState.idle);
      _visualSignal.reset();
    }
  }

  Future<void> _teardown() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    await _levelSub?.cancel();
    _levelSub = null;
    await _playbackLevelSub?.cancel();
    _playbackLevelSub = null;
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
    if (_disposed ||
        _stopped ||
        _endingCommand ||
        _asrStarting ||
        _finishing ||
        _asrReady) {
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
    if (_disposed || _stopped || _endingCommand) return;
    if (_asr.state == AsrSessionState.error && _error == null) {
      _fail(_asr.error ?? 'Speech recognition failed.');
      return;
    }
    if (_asrReady && !_finishing) {
      final partialMatch = VoiceCallCommandMatcher.match(
        _asr.transcript,
        allowPartial: true,
      );
      if (partialMatch != null) {
        _pendingCommandMatch = partialMatch;
      } else {
        _clearPendingCommand();
      }
    } else {
      _clearPendingCommand();
    }
    notifyListeners();
  }

  bool get _hasNonAecPlayback =>
      (_ttsAdapter?.isExternalPlaybackActive ?? false) ||
      (_externalPlaybackActive?.call() ?? false);

  /// Tracks non-AEC playback and returns whether its echo must currently be
  /// treated as self-audio (active playback or its acoustic tail guard).
  bool _refreshExternalPlayback(DateTime now) {
    final active = _hasNonAecPlayback;
    if (active) {
      _externalPlaybackGuardUntil = now.add(_config.externalPlaybackGuard);
      if (!_externalPlaybackWasActive) {
        _externalPlaybackWasActive = true;
        _bargeFrames = 0;
        _suspendForExternalPlayback();
      }
    } else if (_externalPlaybackWasActive) {
      _externalPlaybackWasActive = false;
      _bargeFrames = 0;
      _externalPlaybackGuardUntil = now.add(_config.externalPlaybackGuard);
    }
    final until = _externalPlaybackGuardUntil;
    return active || (until != null && now.isBefore(until));
  }

  void _suspendForExternalPlayback() {
    if (_finishing ||
        _assistantBusy ||
        _disposed ||
        _stopped ||
        _endingCommand) {
      return;
    }
    _speechActive = false;
    _lastVoiceAt = null;
    _clearPendingCommand();
    _resetUtteranceEvidence();
    if (_asrReady) {
      _asrReady = false;
      _asrSuspendedForExternalPlayback = true;
      unawaited(_asr.cancel());
    }
  }

  void _onLevel(double level) {
    if (_disposed || _stopped || _endingCommand) return;
    _inputLevel = level;
    _visualSignal.setMicLevel(level);
    final now = DateTime.now();
    final echoGuard = _refreshExternalPlayback(now);
    if (_asrReady && !_finishing && !echoGuard) {
      if (level >= _config.speechThreshold) {
        if (!_speechActive) {
          // New turn: clear per-turn adaptive latches; streaming model state
          // stays continuous.
          _adaptiveDecision = null;
          _adaptiveModel?.resetTurn();
          _clearPendingCommand();
          _resetUtteranceEvidence();
        }
        _speechActive = true;
        _lastVoiceAt = now;
      }
      if (_speechActive) {
        if (level >= _config.speechThreshold) _utteranceSpeechFrames++;
        if (level > _utterancePeakLevel) _utterancePeakLevel = level;
      }
    }
    final bargeThreshold = echoGuard
        ? _config.echoBargeInThreshold
        : _config.bargeInThreshold;
    final bargeFrames = echoGuard
        ? _config.echoBargeInFrames
        : _config.bargeInFrames;
    if (_assistantBusy && level >= bargeThreshold) {
      _bargeFrames++;
      if (_bargeFrames >= bargeFrames) {
        _bargeFrames = 0;
        unawaited(_bargeIn());
      }
    } else {
      _bargeFrames = 0;
    }
    if (!_disposed) notifyListeners();
  }

  /// Native playback-level frames (RMS of PCM actually written to the output
  /// AudioTrack). Missing frames hold the last value and then calm.
  void _onAssistantLevel(double level) {
    if (_disposed || _stopped || _endingCommand) return;
    _visualSignal.setAssistantLevel(level);
  }

  void _tick() {
    if (_disposed || _stopped || _endingCommand) return;
    final now = DateTime.now();
    final echoGuard = _refreshExternalPlayback(now);
    if (_asrSuspendedForExternalPlayback &&
        !echoGuard &&
        !_finishing &&
        !_assistantBusy &&
        _state == FullDuplexVoiceState.listening) {
      _asrSuspendedForExternalPlayback = false;
      _resumeListening();
    }
    final pendingCommand = _pendingCommandMatch;
    if (pendingCommand != null) {
      _pendingCommandTicks++;
      if (_pendingCommandTicks >= _commandConfirmTicks) {
        _clearPendingCommand();
        _dispatchVoiceCommand(pendingCommand);
        return;
      }
    }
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
    if (_state == FullDuplexVoiceState.thinking || _awaitingReply) {
      _updateVisualThinking(now);
    }
    if (_awaitingReply || _speaking) _pollReply(now);
  }

  Future<void> _completeUtterance() async {
    if (_finishing || _disposed || _stopped || _endingCommand) return;
    _finishing = true;
    _clearPendingCommand();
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
      if (!_disposed && !_stopped && !_endingCommand) {
        _fail('Transcription failed: $error');
      }
      return;
    }
    _finishing = false;
    if (_disposed || _stopped || _endingCommand) return;

    // Explicit end-call commands end the voice session without cancelling the
    // active chat/tool loop and are never submitted as a chat turn.
    final command = VoiceCallCommandMatcher.match(text);
    if (command != null) {
      _lastUtterance = text;
      _dispatchVoiceCommand(command);
      return;
    }

    final gate = VoiceSpeechGate.evaluate(
      transcript: text,
      evidence: VoiceUtteranceEvidence(
        speechFrames: _utteranceSpeechFrames,
        peakLevel: _utterancePeakLevel,
        fromBargeIn: _utteranceFromBargeIn,
      ),
      config: VoiceSpeechGateConfig(
        speechThreshold: _config.speechThreshold,
        voicedThreshold: _config.voicedThreshold,
        minSustainedSpeechFrames: _config.minSustainedSpeechFrames,
        strongPeakLevel: _config.strongPeakLevel,
      ),
    );
    if (!gate.accepted) {
      // Ambient/noise transcriptions are dropped silently: no chat turn, no
      // reply cancellation, and return to listening for the next real turn.
      _lastUtterance = '';
      _replyCancelPending = false;
      if (_bargeInDuringReply) {
        _resumeInterruptedReply();
        return;
      }
      _setState(FullDuplexVoiceState.listening);
      await _startAsr();
      return;
    }

    _lastUtterance = text;
    final cancelPending = _replyCancelPending && !_endingCommand;
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _resetReplyTracking();
    _turnTargetLanguage = ResponseLanguagePolicy.resolveTargetLanguage(
      latestUserText: text,
      appLocaleTag: _defaultLanguage?.call() ?? 'en',
    );
    _setState(FullDuplexVoiceState.thinking);
    if (cancelPending) {
      // Legitimate barge-in: the interrupting turn was accepted as a real
      // user utterance, so now cancel the interrupted assistant reply.
      try {
        await _cancelReply();
      } catch (_) {}
      if (_disposed || _stopped || _endingCommand) return;
    }
    bool accepted;
    try {
      accepted = await _sendUtterance(text);
    } catch (error) {
      if (!_disposed && !_stopped && !_endingCommand) {
        _fail('Could not send message: $error');
      }
      return;
    }
    if (_disposed || _stopped || _endingCommand) return;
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
    _turnTargetLanguage = null;
    _speechSuppressed = false;
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
  }

  /// Resumes the assistant reply that a false/noise barge-in interrupted.
  ///
  /// The interrupting utterance was rejected by [VoiceSpeechGate], so it must
  /// not cancel the reply or drop the rest of the assistant's answer. Restore
  /// queued speech, pick up any reply text emitted meanwhile, and resume the
  /// normal pump.
  void _resumeInterruptedReply() {
    final replyActive = _isReplyActive();
    final hasRemainingText = _readReplyText().length > _replyOffset;
    if (_bargeInPendingSpeech.isNotEmpty) {
      _pendingSpeech = '$_bargeInPendingSpeech$_pendingSpeech';
    }
    _speechQueue.addAll(_bargeInSpeechQueue);
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    final hasSpeech =
        _speechQueue.isNotEmpty || _pendingSpeech.trim().isNotEmpty;
    if (!replyActive && !hasRemainingText && !hasSpeech) {
      _setState(FullDuplexVoiceState.listening);
      unawaited(_startAsr());
      return;
    }
    final now = DateTime.now();
    _awaitingReply = true;
    _replyStartedAt = now;
    _setState(FullDuplexVoiceState.thinking);
    _pollReply(now);
    if (_speechQueue.isNotEmpty) unawaited(_pumpSpeech());
  }

  void _pollReply(DateTime now) {
    final active = _isReplyActive();
    final text = _readReplyText();
    if (text.length > _replyOffset) {
      final delta = text.substring(_replyOffset);
      _replyOffset = text.length;
      _pendingSpeech += delta;
      if (!_speechSuppressed &&
          !ResponseLanguagePolicy.maySpeak(
            text,
            targetLanguage: _turnTargetLanguage,
          )) {
        _suppressTurnSpeech();
      }
      if (!_speechSuppressed) _drainReadySpeech(force: false);
    }
    final startedAt = _replyStartedAt;
    final finished =
        !active &&
        (_replyOffset > 0 ||
            (startedAt != null &&
                now.difference(startedAt) >= _config.replyStartTimeout));
    if (!finished) return;
    _awaitingReply = false;
    if (!_speechSuppressed) _drainReadySpeech(force: true);
    if (!_speaking &&
        _speechQueue.isEmpty &&
        _activePumpEpoch != _speechEpoch) {
      _resumeListening();
    }
  }

  /// A relay notice or a Chinese reply on a non-Chinese turn must not be
  /// spoken. Stop whatever is already playing and ignore the rest of the turn.
  void _suppressTurnSpeech() {
    if (_speechSuppressed) return;
    _speechSuppressed = true;
    _speechEpoch++;
    _speechQueue.clear();
    _pendingSpeech = '';
    _queuedUntil = null;
    _speaking = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    unawaited(_cancelAdapterQuietly());
    unawaited(_stopSpeechQuietly());
    unawaited(_clearPlaybackQuietly());
    if (_state == FullDuplexVoiceState.speaking) {
      _setState(FullDuplexVoiceState.thinking);
    }
  }

  Future<void> _cancelAdapterQuietly() async {
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
  }

  Future<void> _stopSpeechQuietly() async {
    try {
      await _stopSpeech();
    } catch (_) {}
  }

  Future<void> _clearPlaybackQuietly() async {
    try {
      await _bridge.clearPlayback();
    } catch (_) {}
  }

  void _drainReadySpeech({required bool force}) {
    while (true) {
      final boundary = _sentenceBoundary(_pendingSpeech, force: force);
      if (boundary <= 0) break;
      final chunk = _pendingSpeech.substring(0, boundary).trim();
      _pendingSpeech = _pendingSpeech.substring(boundary);
      if (chunk.isNotEmpty &&
          ResponseLanguagePolicy.maySpeak(
            chunk,
            targetLanguage: _turnTargetLanguage,
          )) {
        _speechQueue.add(chunk);
      }
    }
    if (force && _pendingSpeech.trim().isNotEmpty) {
      final remainder = _pendingSpeech.trim();
      _pendingSpeech = '';
      if (ResponseLanguagePolicy.maySpeak(
        remainder,
        targetLanguage: _turnTargetLanguage,
      )) {
        _speechQueue.add(remainder);
      }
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
    if (!ResponseLanguagePolicy.maySpeak(
      chunk,
      targetLanguage: _turnTargetLanguage,
    )) {
      return;
    }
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
        if (_playbackLevelSub == null) {
          // No native output-level source (e.g. test bridges): derive verified
          // assistant energy from the actual PCM chunk being enqueued.
          _visualSignal.setAssistantLevel(
            VoiceVisualSignalController.pcm16Level(pcm),
          );
        }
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
    if (_disposed ||
        _stopped ||
        _endingCommand ||
        _state == FullDuplexVoiceState.error) {
      return;
    }
    if (_state != FullDuplexVoiceState.listening) {
      _setState(FullDuplexVoiceState.listening);
    }
    unawaited(_startAsr());
  }

  Future<void> _bargeIn() async {
    if (_disposed || _stopped || _endingCommand || !_assistantBusy) return;
    // Real user barge-in: emit the interruption pulse immediately, before any
    // async teardown, so the visual reaction is tied to the exact moment.
    _visualSignal.pulseInterrupt();
    final replyActive = _isReplyActive();
    final cancelPending = _replyCancelPending || _awaitingReply || replyActive;
    _bargeInDuringReply = _awaitingReply || _speaking || replyActive;
    _bargeInPendingSpeech = _pendingSpeech;
    _bargeInSpeechQueue = List<String>.unmodifiable(_speechQueue);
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
    _replyCancelPending = cancelPending;
    _clearPendingCommand();
    _resetUtteranceEvidence(fromBargeIn: true);
    _setState(FullDuplexVoiceState.listening);
    try {
      await _ttsAdapter?.cancel();
    } catch (_) {}
    try {
      await _stopSpeech();
    } catch (_) {}
    try {
      await _stopExternalPlayback?.call();
    } catch (_) {}
    try {
      await _bridge.clearPlayback();
    } catch (_) {}
    // Intentionally NOT calling _cancelReply() here: if the interrupting
    // phrase is an end-call command, active chat generation and its paired
    // tool loop must keep running. A normal interrupting utterance cancels
    // the old reply when it is accepted in _completeUtterance.
    await _startAsr();
  }

  void _dispatchVoiceCommand(VoiceCallCommandMatch match) {
    if (_disposed || _stopped || _endingCommand) return;
    _endingCommand = true;
    _clearPendingCommand();
    _speechEpoch++;
    _speechQueue.clear();
    _pendingSpeech = '';
    _queuedUntil = null;
    _awaitingReply = false;
    _speaking = false;
    _speechActive = false;
    _bargeFrames = 0;
    _adaptiveDecision = null;
    _adaptiveModel?.resetTurn();
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _resetUtteranceEvidence();
    _lastUtterance = match.text;
    final handler = onVoiceCommand;
    if (handler == null) {
      unawaited(stop());
    } else {
      unawaited(_runVoiceCommand(handler, match));
    }
  }

  Future<void> _runVoiceCommand(
    Future<void> Function(VoiceCallCommandMatch match) handler,
    VoiceCallCommandMatch match,
  ) async {
    try {
      await handler(match);
    } catch (_) {
      // A failing command handler must never leave the audio engine running.
      if (!_disposed && !_stopped) {
        try {
          await stop();
        } catch (_) {}
      }
    }
  }

  int get _commandConfirmTicks {
    final tickMs = _config.tickInterval.inMilliseconds;
    if (tickMs <= 0) return 1;
    final required =
        (_config.commandPartialConfirm.inMilliseconds + tickMs - 1) ~/ tickMs;
    return required < 1 ? 1 : required;
  }

  void _clearPendingCommand() {
    _pendingCommandMatch = null;
    _pendingCommandTicks = 0;
  }

  void _resetUtteranceEvidence({bool fromBargeIn = false}) {
    _utteranceSpeechFrames = 0;
    _utterancePeakLevel = 0;
    _utteranceFromBargeIn = fromBargeIn;
  }

  void _fail(String message) {
    if (_disposed) return;
    _error = message;
    _asrReady = false;
    _awaitingReply = false;
    _speaking = false;
    _replyCancelPending = false;
    _bargeInDuringReply = false;
    _bargeInPendingSpeech = '';
    _bargeInSpeechQueue = const <String>[];
    _asrSuspendedForExternalPlayback = false;
    _clearPendingCommand();
    _resetUtteranceEvidence();
    _tickTimer?.cancel();
    _tickTimer = null;
    _setState(FullDuplexVoiceState.error);
    unawaited(_teardown());
  }

  void _setState(FullDuplexVoiceState next) {
    if (_state == next || _disposed) return;
    _state = next;
    _syncVisualPhase(next);
    notifyListeners();
  }

  static VoiceVisualPhase _visualPhaseFor(FullDuplexVoiceState state) =>
      switch (state) {
        FullDuplexVoiceState.idle => VoiceVisualPhase.idle,
        FullDuplexVoiceState.starting => VoiceVisualPhase.starting,
        FullDuplexVoiceState.listening => VoiceVisualPhase.listening,
        FullDuplexVoiceState.transcribing => VoiceVisualPhase.transcribing,
        FullDuplexVoiceState.thinking => VoiceVisualPhase.thinking,
        FullDuplexVoiceState.speaking => VoiceVisualPhase.speaking,
        FullDuplexVoiceState.error => VoiceVisualPhase.error,
      };

  void _syncVisualPhase(FullDuplexVoiceState state) {
    if (_disposed) return;
    if (state == FullDuplexVoiceState.thinking) {
      _thinkingStartedAt ??= DateTime.now();
      _visualSignal.setEnginePhase(VoiceVisualPhase.thinking);
      _updateVisualThinking(_thinkingStartedAt!);
      return;
    }
    _thinkingStartedAt = null;
    _visualSignal.setEnginePhase(_visualPhaseFor(state));
    _visualSignal.updateThinking(const VoiceThinkingInput.none());
  }

  /// Recomputes deterministic thinking depth from the live working state and
  /// the host reply probe (reasoning/tool parts). No percentage is produced.
  void _updateVisualThinking(DateTime now) {
    if (_disposed) return;
    if (_state != FullDuplexVoiceState.thinking) {
      _visualSignal.updateThinking(const VoiceThinkingInput.none());
      return;
    }
    final started = _thinkingStartedAt;
    final elapsed = started == null || now.isBefore(started)
        ? Duration.zero
        : now.difference(started);
    final probe = _readReplyActivity?.call() ?? VoiceReplyActivity.none;
    _visualSignal.updateThinking(
      VoiceThinkingInput(
        working: true,
        reasoningActive: probe.reasoningActive,
        reasoningElapsed: probe.reasoningElapsed.isNegative
            ? Duration.zero
            : probe.reasoningElapsed,
        toolCalls: probe.toolCalls < 0 ? 0 : probe.toolCalls,
        workingElapsed: elapsed,
      ),
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _tickTimer?.cancel();
    unawaited(_teardown());
    if (_ownsVisualSignal) _visualSignal.dispose();
    super.dispose();
  }
}
