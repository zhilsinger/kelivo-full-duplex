import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/services/tts/tts_playback_models.dart';
import 'package:Kelivo/core/services/voice/full_duplex_audio_bridge.dart';
import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/core/services/voice/voice_visual_signal.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_call_body.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Shared fakes and screenshot helpers for the full-duplex voice UI tests.

/// Fake [TtsProvider] that records every reused player handler call.
class VoiceUiFakeTtsProvider extends ChangeNotifier implements TtsProvider {
  VoiceUiFakeTtsProvider({
    TtsPlaybackState? state,
    this.canSaveNetworkAudio = false,
  }) : _state =
           state ??
           const TtsPlaybackState(
             status: TtsPlaybackStatus.paused,
             position: Duration(seconds: 12),
             duration: Duration(seconds: 48),
             speed: 1.0,
             currentChunkIndex: 0,
             totalChunks: 2,
           );

  int rewindCount = 0;
  int playPauseCount = 0;
  int forwardCount = 0;
  int speedCount = 0;
  int stopCount = 0;
  int replayCount = 0;
  final TtsPlaybackState _state;

  @override
  final bool canSaveNetworkAudio;

  @override
  TtsPlaybackState get playbackState => _state;

  @override
  bool get isAvailable => true;

  @override
  Future<void> togglePause() async {
    playPauseCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> seekBackward() async {
    rewindCount++;
  }

  @override
  Future<void> seekForward() async {
    forwardCount++;
  }

  @override
  Future<void> cyclePlaybackSpeed() async {
    speedCount++;
  }

  @override
  Future<void> replay() async {
    replayCount++;
  }

  @override
  Future<void> seekTo(Duration position) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Fake full-duplex audio bridge. Records start/stop/mute/speaker/clear calls
/// so tests can prove the real controller drives the bridge boundary.
class VoiceUiFakeAudioBridge implements FullDuplexAudioBridge {
  final StreamController<Uint8List> captureController =
      StreamController<Uint8List>.broadcast();
  final StreamController<double> levelController =
      StreamController<double>.broadcast();
  final StreamController<FullDuplexAecStatus> statusController =
      StreamController<FullDuplexAecStatus>.broadcast();

  int startCalls = 0;
  int stopCalls = 0;
  int clearPlaybackCalls = 0;
  int disposeCalls = 0;
  int enqueuePlaybackCalls = 0;
  int? startedSampleRate;
  bool running = false;
  bool disposed = false;
  final List<bool> micMuteCalls = <bool>[];
  final List<bool> speakerMuteCalls = <bool>[];
  final List<String> events = <String>[];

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
    startedSampleRate = sampleRate;
    running = true;
    events.add('bridge.start:$sampleRate');
    return true;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    running = false;
    events.add('bridge.stop');
  }

  @override
  Future<void> enqueuePlayback(Uint8List pcm16) async {
    enqueuePlaybackCalls++;
    events.add('bridge.playback:${pcm16.length}');
  }

  @override
  Future<void> clearPlayback() async {
    clearPlaybackCalls++;
    events.add('bridge.clearPlayback');
  }

  @override
  Future<void> setMicrophoneMuted(bool muted) async {
    micMuteCalls.add(muted);
    events.add('bridge.micMute:$muted');
  }

  @override
  Future<void> setSpeakerMuted(bool muted) async {
    speakerMuteCalls.add(muted);
    events.add('bridge.speakerMute:$muted');
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    disposed = true;
    events.add('bridge.dispose');
    if (!captureController.isClosed) await captureController.close();
    if (!levelController.isClosed) await levelController.close();
    if (!statusController.isClosed) await statusController.close();
  }
}

/// Real controller wiring for the mounted call surfaces: real
/// [VoiceSessionController] + real [SettingsProvider], fake bridge/service.
class VoiceUiFakes {
  VoiceUiFakes(this.settings, this.tts, this.bridge);

  final SettingsProvider settings;
  final VoiceUiFakeTtsProvider tts;
  final VoiceUiFakeAudioBridge bridge;
}

/// Builds an immutable view snapshot with explicit values for pure UI tests.
VoiceCallViewState voiceUiState({
  VoiceCallState state = VoiceCallState.thinking,
  Duration elapsed = const Duration(seconds: 25),
  String partialTranscript = '',
  String finalTranscript = '',
  List<VoiceTranscriptEvent> transcriptHistory = const <VoiceTranscriptEvent>[],
  List<VoiceActivityEvent> activities = const <VoiceActivityEvent>[],
  VoiceTimingSnapshot? timing,
  bool isMuted = false,
  bool isSpeakerMuted = false,
  bool isPaused = false,
  FullDuplexAecStatus? aecStatus = const FullDuplexAecStatus(
    enabled: true,
    supported: true,
    type: 'AcousticEchoCanceler',
  ),
  String adaptiveTurnStatusLabel = 'off',
  String? error,
  int completedTurns = 0,
  int minTurnSamplesForEstimate = 3,
}) {
  return VoiceCallViewState(
    state: state,
    elapsed: elapsed,
    partialTranscript: partialTranscript,
    finalTranscript: finalTranscript,
    transcriptHistory: transcriptHistory,
    activities: activities,
    timing: timing,
    isMuted: isMuted,
    isSpeakerMuted: isSpeakerMuted,
    isPaused: isPaused,
    aecStatus: aecStatus,
    adaptiveTurnStatusLabel: adaptiveTurnStatusLabel,
    error: error,
    completedTurns: completedTurns,
    minTurnSamplesForEstimate: minTurnSamplesForEstimate,
  );
}

/// The timing snapshot the approved mockup shows: 25 s elapsed, 12 s estimate
/// (10–14 s measured range), measured listening/thinking/speaking.
VoiceTimingSnapshot voiceUiMockupTiming({
  Duration elapsed = const Duration(seconds: 25),
  Duration stateElapsed = const Duration(seconds: 25),
  DurationRange? remainingRange = const DurationRange(
    min: Duration(seconds: 10),
    max: Duration(seconds: 14),
  ),
  Map<String, Duration> measured = const <String, Duration>{
    'listening': Duration(milliseconds: 5600),
    'thinking': Duration(milliseconds: 2000),
    'speaking': Duration(milliseconds: 7400),
  },
  int completedTurns = 3,
  String currentState = 'thinking',
  DateTime? at,
}) {
  return VoiceTimingSnapshot(
    elapsed: elapsed,
    stateElapsed: stateElapsed,
    measured: measured,
    completedTurns: completedTurns,
    remainingRange: remainingRange,
    currentState: currentState,
    at: at ?? DateTime(2026, 12, 30, 20, 50, 45),
  );
}

/// Deterministic activity events (oldest first) used by activity tests.
List<VoiceActivityEvent> voiceUiActivityEvents(int count) {
  const keys = <String>[
    'starting',
    'listening',
    'transcribing',
    'thinking',
    'speaking',
    'calling_tool',
    'waiting_for_tool',
    'searching',
    'reading',
    'acting',
    'interrupted',
    'muted',
  ];
  final base = DateTime(2026, 12, 30, 20, 50, 35);
  return <VoiceActivityEvent>[
    for (var i = 0; i < count; i++)
      VoiceActivityEvent(
        key: keys[i % keys.length],
        label: VoiceActivityEvent.labels[keys[i % keys.length]]!,
        at: base.add(Duration(seconds: i)),
      ),
  ];
}

/// Deterministic finalized utterances (oldest first).
List<VoiceTranscriptEvent> voiceUiTranscriptHistory(int count) {
  final base = DateTime(2026, 12, 30, 20, 49, 5);
  return <VoiceTranscriptEvent>[
    for (var i = 0; i < count; i++)
      VoiceTranscriptEvent(
        text:
            'Spoken utterance ${i + 1}: can you check the latest status of '
            'the long running task and summarize what changed for me?',
        isFinal: true,
        at: base.add(Duration(seconds: i * 17)),
      ),
  ];
}

/// Captured callbacks for [VoiceCallActions] / [VoiceCallBarActions].
class VoiceUiActionLog {
  int minimize = 0;
  int end = 0;
  int pause = 0;
  int mute = 0;
  int speaker = 0;
  int stopSpeaking = 0;
  int retry = 0;
  int expand = 0;

  VoiceCallActions callActions() => VoiceCallActions(
    onMinimize: () => minimize++,
    onEnd: () => end++,
    onPause: () => pause++,
    onMute: () => mute++,
    onSpeaker: () => speaker++,
    onStopSpeaking: () async => stopSpeaking++,
    onRetry: () => retry++,
  );

  VoiceCallBarActions barActions() => VoiceCallBarActions(
    onMute: () => mute++,
    onSpeaker: () => speaker++,
    onExpand: () => expand++,
    onEnd: () => end++,
    onStopSpeaking: () async => stopSpeaking++,
  );
}

/// Wraps a widget with the app localizations and providers the reused
/// `TtsFloatingPlayer.embedded` surface requires.
Widget voiceUiHarness({
  required Widget home,
  required TtsProvider tts,
  SettingsProvider? settings,
  GlobalKey<NavigatorState>? navigatorKey,
  ThemeData? theme,
}) {
  Widget app = MaterialApp(
    navigatorKey: navigatorKey,
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme:
        theme ??
        ThemeData(
          useMaterial3: true,
          fontFamily: 'Roboto',
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E69F5)),
        ),
    home: home,
  );
  return ChangeNotifierProvider<TtsProvider>.value(
    value: tts,
    child: settings == null
        ? app
        : ChangeNotifierProvider<SettingsProvider>.value(
            value: settings,
            child: app,
          ),
  );
}

/// Full-screen body wrapped with providers and a RepaintBoundary keyed
/// [evidenceKey] so a test can capture the rendered frame.
Widget voiceUiCallBodyHarness({
  required VoiceCallViewState state,
  required VoiceCallActions actions,
  required TtsProvider tts,
  VoiceAvatarId avatar = VoiceAvatarId.kelivo,
  VoiceProgressDisplayMode progressMode = VoiceProgressDisplayMode.afterDelay,
  int progressDelaySeconds = 5,
  required GlobalKey evidenceKey,
  EdgeInsets mediaQueryPadding = EdgeInsets.zero,
  Size logicalSize = const Size(411, 822),
  ValueListenable<VoiceVisualSignal>? visualSignal,
}) {
  return voiceUiHarness(
    tts: tts,
    home: MediaQuery(
      data: MediaQueryData(
        size: logicalSize,
        padding: mediaQueryPadding,
        viewPadding: mediaQueryPadding,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFFFCFCFE),
        body: RepaintBoundary(
          key: evidenceKey,
          child: VoiceCallBody(
            state: state,
            actions: actions,
            avatar: avatar,
            progressMode: progressMode,
            progressDelaySeconds: progressDelaySeconds,
            visualSignal: visualSignal,
          ),
        ),
      ),
    ),
  );
}

/// Writes the rendered [RepaintBoundary] identified by [key] to
/// `build/voice_ui_evidence/<fileName>` and returns the PNG size in pixels.
Future<Size> captureVoiceUiEvidence(
  WidgetTester tester,
  GlobalKey key,
  String fileName, {
  double pixelRatio = 2.0,
}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final size = Size(image.width.toDouble(), image.height.toDouble());
    image.dispose();
    return (data: data!.buffer.asUint8List(), size: size);
  });
  final dir = Directory('build/voice_ui_evidence');
  dir.createSync(recursive: true);
  File('${dir.path}/$fileName').writeAsBytesSync(bytes!.data);
  return bytes.size;
}

/// Fixes the test view to [logicalSize] at [pixelRatio] and restores it on
/// teardown.
void useVoiceUiViewport(
  WidgetTester tester, {
  Size logicalSize = const Size(411, 822),
  double pixelRatio = 2.0,
}) {
  tester.view.devicePixelRatio = pixelRatio;
  tester.view.physicalSize = Size(
    logicalSize.width * pixelRatio,
    logicalSize.height * pixelRatio,
  );
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

/// Lets the real approved avatar GIF decode and present its first frame.
///
/// Widget tests run in a fake-async zone where image decoding only completes
/// inside [WidgetTester.runAsync]; this helper waits for the decode, then
/// pumps one frame so the repaint lands. No frames are pumped while waiting,
/// so an active avatar stays on its first presented frame (deterministic
/// evidence).
Future<void> settleRealVoiceAvatarAsset(
  WidgetTester tester, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  final paintFinder = find.byKey(const ValueKey('voiceAvatarPaint-kelivo'));
  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    if (tester.any(paintFinder)) {
      final painter =
          tester.widget<CustomPaint>(paintFinder).painter as dynamic;
      if (painter.animator.image != null) break;
    }
  }
}

bool _voiceUiFontsLoaded = false;

/// Loads real Roboto + MaterialIcons + Lucide fonts for rendering evidence so
/// screenshots use real glyph metrics instead of the Ahem test font.
Future<void> loadVoiceUiFonts() async {
  if (_voiceUiFontsLoaded) return;
  final materialFonts = _materialFontsDirectory();
  Future<ByteData> readFont(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());

  if (materialFonts != null) {
    final roboto = FontLoader('Roboto');
    var added = false;
    for (final name in const <String>[
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
      'Roboto-Italic.ttf',
    ]) {
      final file = File('${materialFonts.path}/$name');
      if (file.existsSync()) {
        roboto.addFont(readFont(file.path));
        added = true;
      }
    }
    if (added) await roboto.load();
    final materialIcons = File(
      '${materialFonts.path}/MaterialIcons-Regular.otf',
    );
    if (materialIcons.existsSync()) {
      await (FontLoader(
        'MaterialIcons',
      )..addFont(readFont(materialIcons.path))).load();
    }
  } else {
    // Portable fallback: bundle a real font under the Roboto family so the
    // test still renders real metrics when the Flutter SDK cache is absent.
    final fixture = File('test/fixtures/fonts/JetBrainsMono-Regular.ttf');
    if (fixture.existsSync()) {
      await (FontLoader('Roboto')..addFont(readFont(fixture.path))).load();
    }
  }
  await (FontLoader('packages/lucide_icons_flutter/Lucide')..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      ))
      .load();
  _voiceUiFontsLoaded = true;
}

Directory? _materialFontsDirectory() {
  final candidates = <String>[];
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null && flutterRoot.isNotEmpty) {
    candidates.add('$flutterRoot/bin/cache/artifacts/material_fonts');
  }
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++) {
    candidates.add('${dir.path}/material_fonts');
    candidates.add('${dir.path}/bin/cache/artifacts/material_fonts');
    dir = dir.parent;
  }
  for (final candidate in candidates) {
    final directory = Directory(candidate);
    if (directory.existsSync() &&
        File('$candidate/Roboto-Regular.ttf').existsSync()) {
      return directory;
    }
  }
  return null;
}
