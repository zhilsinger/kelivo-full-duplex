import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../features/safe_launch/safe_launch.dart';
import '../../../shared/widgets/audio_clip_player.dart';
import '../../../shared/widgets/tts_floating_player.dart';
import '../../providers/asr_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/tts_provider.dart';
import 'adaptive_turn_taking.dart';
import 'full_duplex_audio_bridge.dart';
import 'full_duplex_call_state.dart';
import 'full_duplex_voice_engine.dart';
import 'phonon_tts_host.dart';
import 'streaming_tts_adapter.dart';
import 'voice_foreground_service.dart';
import 'voice_session_controller.dart';
import 'voice_visual_signal.dart';

/// Everything the page can supply when it starts a full-duplex call.
class VoiceCallStartRequest {
  const VoiceCallStartRequest({
    required this.asr,
    required this.tts,
    required this.settings,
    required this.sendText,
    required this.cancelReply,
    required this.readReplyText,
    required this.isReplyActive,
    this.readReplyActivity,
  });

  final AsrProvider asr;
  final TtsProvider tts;
  final SettingsProvider settings;
  final Future<bool> Function(String text) sendText;
  final Future<void> Function() cancelReply;
  final String Function() readReplyText;
  final bool Function() isReplyActive;

  /// Optional verified probe of the streaming reply (reasoning active/elapsed
  /// and observed tool-call parts) for deterministic thinking depth.
  final VoiceReplyActivity Function()? readReplyActivity;
}

/// Owned resources of one running full-duplex call.
class VoiceCallSession {
  const VoiceCallSession({
    required this.controller,
    required this.engine,
    required this.bridge,
    this.adaptiveModel,
  });

  final VoiceSessionController controller;
  final FullDuplexVoiceEngine engine;
  final FullDuplexAudioBridge bridge;
  final AdaptiveTurnTakingModel? adaptiveModel;
}

typedef VoiceCallSessionFactory =
    VoiceCallSession Function(VoiceCallStartRequest request);

/// Process-wide owner of the active full-duplex call.
///
/// The call must outlive the full-screen route: minimizing pops the route back
/// to the live chat and shows the compact black call bar (rendered by
/// `AppOverlays`), and Android home-screen / notification re-entry lands on
/// that same bar. Keeping the session here — rather than inside
/// `FullDuplexVoicePage` — is what makes both work. The page and the bar both
/// observe the same [VoiceSessionController].
class VoiceCallHost extends ChangeNotifier {
  VoiceCallHost({
    VoiceCallSessionFactory? sessionFactory,
    Future<void> Function()? backgroundApp,
  }) : _sessionFactory = sessionFactory ?? _defaultSessionFactory,
       _backgroundApp = backgroundApp ?? _defaultBackgroundApp;

  /// Shared host used by the app.
  static final VoiceCallHost instance = VoiceCallHost();

  /// Compile-time feature flag for the adaptive DuplexTurn-Nano v2.1 CPU ONNX
  /// turn-taking model. Off by default (deterministic fallback only).
  static const bool adaptiveTurnFlag = bool.fromEnvironment(
    'KELIVO_ADAPTIVE_TURN_TAKING',
    defaultValue: false,
  );

  final VoiceCallSessionFactory _sessionFactory;
  final Future<void> Function() _backgroundApp;

  VoiceCallSession? _session;
  StreamSubscription<VoiceCallState>? _stateSub;
  bool _minimized = false;
  bool _ending = false;

  bool get hasSession => _session != null;
  bool get isMinimized => _session != null && _minimized;
  VoiceSessionController? get controller => _session?.controller;
  FullDuplexVoiceEngine? get engine => _session?.engine;

  /// Starts a new call. Does nothing when a call is already running (the page
  /// then simply re-attaches to the session).
  Future<void> start(VoiceCallStartRequest request) async {
    if (_session != null) {
      expand();
      return;
    }
    final session = _sessionFactory(request);
    _session = session;
    _minimized = false;
    _ending = false;
    fullDuplexCallActive.value = true;
    // The call surfaces host the embedded TtsFloatingPlayer; hide the global
    // overlay copy for the whole session, not just while the page is mounted,
    // so the two player surfaces never stack.
    TtsFloatingPlayer.suppressed.value = true;
    // A native notification "hang up" stops the controller without going
    // through this host; observing the controller's idle state lets the host
    // release the session and remove the minimized bar in that path too.
    _stateSub = session.controller.stateStream.listen(_onControllerState);
    notifyListeners();
    await session.controller.start();
  }

  void _onControllerState(VoiceCallState state) {
    if (state != VoiceCallState.idle) return;
    if (_session == null || _ending) return;
    unawaited(end());
  }

  /// Hides the full-screen call in favour of the compact bar without ending
  /// the session.
  void minimize() {
    if (_session == null || _minimized) return;
    _minimized = true;
    notifyListeners();
  }

  /// Returns to the full-screen call.
  void expand() {
    if (_session == null || !_minimized) return;
    _minimized = false;
    notifyListeners();
  }

  /// Handles system back while the call is minimized.
  ///
  /// Back on a minimized live call must not end the session: the Android task
  /// is moved to the background exactly like HOME (which keeps the call FGS
  /// and microphone alive), and the explicit End/hang-up controls remain the
  /// only way back ends a call. Returns `true` when the back was consumed.
  Future<bool> handleMinimizedBack() async {
    if (_session == null || !_minimized || _ending) return false;
    try {
      await _backgroundApp();
    } catch (_) {
      // Backgrounding is best effort; the live call stays alive either way.
    }
    return true;
  }

  static Future<void> _defaultBackgroundApp() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await SafeLaunchShortcut.backgroundAndroidTask();
    } catch (_) {
      // Best effort: keeping Dart state alive is what matters here.
    }
  }

  /// Ends the call, releases audio ownership and stops the foreground service.
  Future<void> end() async {
    final session = _session;
    if (session == null || _ending) return;
    _ending = true;
    _session = null;
    _minimized = false;
    final stateSub = _stateSub;
    _stateSub = null;
    await stateSub?.cancel();
    notifyListeners();
    try {
      await session.controller.stop();
    } catch (_) {
      // The controller already tears the engine down; never surface a stop
      // failure as an unhandled error from a UI action.
    }
    session.controller.dispose();
    session.engine.dispose();
    try {
      await session.bridge.dispose();
    } catch (_) {
      // Bridge teardown best effort on unsupported platforms.
    }
    await session.adaptiveModel?.dispose();
    _ending = false;
    fullDuplexCallActive.value = false;
    TtsFloatingPlayer.suppressed.value = false;
  }

  static VoiceCallSession _defaultSessionFactory(VoiceCallStartRequest r) {
    final bridge = PluginFullDuplexAudioBridge();
    final adaptiveModel = adaptiveTurnFlag
        ? createPlatformAdaptiveTurnTakingModel()
        : null;
    // On Android, Phonon CPU (bundled libptts_ffi.so + Apache-2.0
    // phonon-31m-en) streams mono PCM16 chunks that the engine enqueues into
    // the native AEC playback session. Where the library/model is missing or
    // fails to load, the adapter degrades to the existing provider TTS path.
    final phononHost =
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        ? MethodChannelPhononTtsHost()
        : null;
    final adapter = resolveStreamingTtsAdapter(
      speak: (text) => r.tts.speak(
        text,
        flush: true,
        waitForCompletion: true,
        plainText: true,
      ),
      stop: r.tts.stop,
      phononHost: phononHost,
      // The native audio session runs at the selected ASR provider's rate;
      // Phonon's 24 kHz output is resampled to that rate by the host.
      sampleRateResolver: () => bridge.sampleRate,
    );
    if (adapter is PhononStreamingTtsAdapter) {
      // Warm the model while the call starts listening, so the first reply
      // does not pay the full load cost.
      unawaited(adapter.prepare());
    }
    final engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: r.asr,
      selectedAsr: () => r.settings.selectedAsrService,
      ttsAvailable: () => r.tts.isAvailable,
      speak: (text) => r.tts.speak(
        text,
        flush: true,
        waitForCompletion: true,
        plainText: true,
      ),
      stopSpeech: r.tts.stop,
      sendUtterance: r.sendText,
      cancelReply: r.cancelReply,
      readReplyText: r.readReplyText,
      isReplyActive: r.isReplyActive,
      readReplyActivity: r.readReplyActivity,
      // Provider/system TTS and recorded-clip playback use the media stream,
      // outside the call's AEC session. Treat them as echo sources so their
      // speaker output cannot barge in or be transcribed as user speech.
      externalPlaybackActive: () =>
          r.tts.playbackState.isActive ||
          (AudioClipPlayback.instance.status.value?.playing ?? false),
      stopExternalPlayback: () async {
        await AudioClipPlayback.instance.stopAll();
      },
      ttsAdapter: adapter,
      adaptiveTurnModel: adaptiveModel,
      config: FullDuplexVoiceConfig(adaptiveTurnTaking: adaptiveTurnFlag),
      defaultLanguage: () => r.settings.responseLanguageDefault,
    );
    final controller = VoiceSessionController(
      engine: engine,
      bridge: bridge,
      foregroundService: MethodChannelVoiceForegroundService(),
    );
    return VoiceCallSession(
      controller: controller,
      engine: engine,
      bridge: bridge,
      adaptiveModel: adaptiveModel,
    );
  }
}
