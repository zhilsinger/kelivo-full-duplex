import 'dart:async';
import 'dart:typed_data';

import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/services/asr/asr_service_options.dart';
import 'package:Kelivo/core/services/asr/cloud_asr_service.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/voice_call_host.dart';
import 'package:Kelivo/core/services/voice/voice_foreground_service.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_visual_scope.dart';
import 'package:Kelivo/features/voice/pages/full_duplex_voice_page.dart';
import 'package:Kelivo/features/voice/widgets/voice_wave_line.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/app_overlays.dart';
import 'package:Kelivo/shared/widgets/snackbar.dart' show rootNavigatorKey;
import 'package:Kelivo/shared/widgets/tts_floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../support/business_test_harness.dart';
import 'voice_ui_test_support.dart';

class _FakeVoiceForegroundServiceHost implements VoiceForegroundServiceHost {
  int startCalls = 0;
  int updateCalls = 0;
  int stopCalls = 0;
  int permissionRequestCalls = 0;
  bool throwOnPermissionRequest = false;
  bool handlerAttached = false;
  Future<void> Function(String action)? _handler;

  @override
  bool get isSupported => true;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {
    _handler = handler;
    handlerAttached = handler != null;
  }

  Future<void> emitAction(String action) async {
    await _handler?.call(action);
  }

  @override
  Future<bool> start(VoiceCallNotificationState state) async {
    startCalls++;
    return true;
  }

  @override
  Future<void> update(VoiceCallNotificationState state) async {
    updateCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> requestNotificationPermission() async {
    permissionRequestCalls++;
    if (throwOnPermissionRequest) {
      throw StateError('permission prompt unavailable');
    }
  }
}

class _FakeCloudAsrSession implements CloudAsrSession {
  final StreamController<String> _partials =
      StreamController<String>.broadcast();
  String finalTranscript = '';
  int cancelCalls = 0;

  @override
  Stream<String> get partialTranscripts => _partials.stream;

  @override
  Future<void> addPcm16(Uint8List chunk) async {}

  @override
  Future<String> finish() async => finalTranscript;

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  void partial(String text) => _partials.add(text);

  void dispose() => _partials.close();
}

class _CallRig {
  _CallRig({
    required this.settings,
    required this.asr,
    required this.tts,
    required this.transcriptHolder,
  }) {
    host = VoiceCallHost(
      sessionFactory: _factory,
      backgroundApp: () async {
        backgroundCalls++;
      },
    );
  }

  final SettingsProvider settings;
  final AsrProvider asr;
  final VoiceUiFakeTtsProvider tts;
  final List<String> transcriptHolder;
  final VoiceUiFakeAudioBridge bridge = VoiceUiFakeAudioBridge();
  final _FakeVoiceForegroundServiceHost service =
      _FakeVoiceForegroundServiceHost();
  late final VoiceCallHost host;

  int engineBuilds = 0;
  int speakCalls = 0;
  int stopSpeechCalls = 0;
  int cancelReplyCalls = 0;
  int backgroundCalls = 0;
  void Function()? onCancelReply;
  final List<String> sent = <String>[];
  String replyText = '';
  bool replyActive = false;

  String get transcript => transcriptHolder[0];
  set transcript(String value) => transcriptHolder[0] = value;

  static Future<_CallRig> create({
    AsrServiceOptions? asrService,
    CloudAsrSessionStarter? cloudSessionStarter,
  }) async {
    final harness = await createBusinessTestHarness();
    final settings = SettingsProvider(harness.preferences);
    await settings.loaded;
    await settings.setAsrServices(<AsrServiceOptions>[
      asrService ??
          SherpaOnnxAsrOptions(modelId: 'test-model', sampleRate: 16000),
    ]);
    final transcriptHolder = <String>['check status'];
    final asr = AsrProvider(
      localModelInstalledChecker: (_) async => true,
      localTranscriber: (_, _) async => transcriptHolder[0],
      cloudSessionStarter: cloudSessionStarter,
    );
    final tts = VoiceUiFakeTtsProvider();
    return _CallRig(
      settings: settings,
      asr: asr,
      tts: tts,
      transcriptHolder: transcriptHolder,
    );
  }

  VoiceCallSession _factory(VoiceCallStartRequest request) {
    engineBuilds++;
    final options = request.settings.selectedAsrService;
    final engine = FullDuplexVoiceEngine(
      bridge: bridge,
      asr: asr,
      selectedAsr: () => options,
      ttsAvailable: () => true,
      speak: (_) async {
        speakCalls++;
      },
      stopSpeech: () async {
        stopSpeechCalls++;
      },
      sendUtterance: request.sendText,
      cancelReply: request.cancelReply,
      readReplyText: request.readReplyText,
      isReplyActive: request.isReplyActive,
      config: const FullDuplexVoiceConfig(
        tickInterval: Duration(milliseconds: 20),
        endpointSilence: Duration(milliseconds: 60),
        replyStartTimeout: Duration(milliseconds: 120),
      ),
    );
    final controller = VoiceSessionController(
      engine: engine,
      bridge: bridge,
      foregroundService: service,
      timingInterval: const Duration(milliseconds: 25),
    );
    return VoiceCallSession(
      controller: controller,
      engine: engine,
      bridge: bridge,
    );
  }

  void dispose() {
    if (host.hasSession) unawaited(host.end());
    tts.dispose();
    asr.dispose();
    settings.dispose();
  }
}

class _TestHome extends StatelessWidget {
  const _TestHome({required this.rig});

  final _CallRig rig;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const SizedBox(height: 260),
          const Text(
            'Live chat message',
            key: ValueKey('liveChatMessage'),
            style: TextStyle(fontSize: 16),
          ),
          ElevatedButton(
            key: const ValueKey('startCallButton'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => FullDuplexVoicePage(
                    host: rig.host,
                    sendText: (text) async {
                      rig.sent.add(text);
                      return true;
                    },
                    cancelReply: () async {
                      rig.cancelReplyCalls++;
                      rig.onCancelReply?.call();
                    },
                    readReplyText: () => rig.replyText,
                    isReplyActive: () => rig.replyActive,
                  ),
                ),
              );
            },
            child: const Text('Start call'),
          ),
          TextButton(
            key: const ValueKey('pushOtherRoute'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: Center(
                      child: Text('Another route', key: ValueKey('otherRoute')),
                    ),
                  ),
                ),
              );
            },
            child: const Text('Other route'),
          ),
        ],
      ),
    );
  }
}

Future<void> _pumpCallApp(WidgetTester tester, _CallRig rig) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(411, 822);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsProvider>.value(value: rig.settings),
        ChangeNotifierProvider<TtsProvider>.value(value: rig.tts),
        ChangeNotifierProvider<AsrProvider>.value(value: rig.asr),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: rootNavigatorKey,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
        builder: (context, child) => AppOverlays(
          voiceCallHost: rig.host,
          child: child ?? const SizedBox.shrink(),
        ),
        home: _TestHome(rig: rig),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _waitForCondition(
  WidgetTester tester,
  bool Function() condition, {
  String? reason,
  int maxPumps = 80,
}) async {
  for (var i = 0; i < maxPumps; i++) {
    if (condition()) {
      await tester.pump(const Duration(milliseconds: 25));
      return;
    }
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue, reason: reason);
}

/// The real engine/ASR teardown awaits single-subscription stream cancels,
/// whose completion needs the real event loop; interleave short real-async
/// waits with fake-time pumps until the session is fully released.
Future<void> _waitForTeardown(
  WidgetTester tester,
  bool Function() condition, {
  String? reason,
  int maxIterations = 60,
}) async {
  for (var i = 0; i < maxIterations; i++) {
    if (condition()) {
      await tester.pump(const Duration(milliseconds: 25));
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(condition(), isTrue, reason: reason);
}

Future<void> _startCall(WidgetTester tester, _CallRig rig) async {
  await tester.tap(find.byKey(const ValueKey('startCallButton')));
  await _letRouteTransition(tester);
  await _waitForCondition(
    tester,
    () =>
        rig.host.hasSession &&
        rig.host.controller?.state == VoiceCallState.listening,
    reason: 'call reaches listening',
  );
  expect(find.byType(FullDuplexVoicePage), findsOneWidget);
  expect(find.byKey(const ValueKey('voiceCallBody')), findsOneWidget);
}

const Duration _routeSettle = Duration(milliseconds: 900);

Future<void> _letRouteTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(_routeSettle);
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _minimize(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('voiceCallMinimize')));
  await _letRouteTransition(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => TtsFloatingPlayer.suppressed.value = false);

  testWidgets(
    'minimize keeps the session alive, controls drive the real controller/bridge, expand returns, End stops session + FGS',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(find.byType(FullDuplexVoicePage), findsNothing);

      await _startCall(tester, rig);
      final controller = rig.host.controller!;

      // Real engine/controller/bridge/FGS started once.
      expect(rig.engineBuilds, 1);
      expect(rig.bridge.startCalls, 1);
      expect(rig.service.startCalls, 1);
      // POST_NOTIFICATIONS is requested from the visible call screen without
      // blocking call start (DEFECT-07).
      expect(rig.service.permissionRequestCalls, 1);
      expect(rig.service.handlerAttached, isTrue);
      expect(TtsFloatingPlayer.suppressed.value, isTrue);

      // Full-screen controls drive the real controller and bridge.
      await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
      await _waitForCondition(tester, () => controller.isPaused);
      expect(controller.state, VoiceCallState.paused);
      expect(rig.bridge.micMuteCalls.last, isTrue);
      await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
      await _waitForCondition(tester, () => !controller.isPaused);

      await tester.tap(find.byKey(const ValueKey('voiceCallMute')));
      await _waitForCondition(tester, () => controller.isMuted);
      expect(rig.bridge.micMuteCalls.last, isTrue);
      await tester.tap(find.byKey(const ValueKey('voiceCallMute')));
      await _waitForCondition(tester, () => !controller.isMuted);

      // Minimize pops the route but keeps the session and FGS alive.
      await _minimize(tester);
      expect(find.byType(FullDuplexVoicePage), findsNothing);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isTrue);
      expect(identical(rig.host.controller, controller), isTrue);
      expect(controller.state, VoiceCallState.listening);
      expect(rig.bridge.running, isTrue);
      expect(rig.service.stopCalls, 0);

      // Minimized bar controls drive the real controller/bridge.
      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await _waitForCondition(tester, () => controller.isMuted);
      expect(rig.bridge.micMuteCalls.last, isTrue);
      expect(find.byTooltip('Unmute'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await _waitForCondition(tester, () => !controller.isMuted);

      await tester.tap(find.byKey(const ValueKey('voiceBarSpeaker')));
      await _waitForCondition(tester, () => controller.isSpeakerMuted);
      expect(rig.bridge.speakerMuteCalls.last, isTrue);

      // The reused embedded player stop also clears call-owned playback.
      await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
      await tester.pump();
      expect(rig.tts.stopCount, 1);
      expect(rig.stopSpeechCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.clearPlaybackCalls, greaterThanOrEqualTo(1));

      // Expand returns to the same full-screen session (no second engine).
      await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
      await _letRouteTransition(tester);
      expect(find.byType(FullDuplexVoicePage), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceCallBody')), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(rig.host.isMinimized, isFalse);
      expect(rig.engineBuilds, 1);
      expect(rig.bridge.startCalls, 1);
      expect(identical(rig.host.controller, controller), isTrue);

      // End stops the session, releases audio and stops the FGS.
      await tester.tap(find.byKey(const ValueKey('voiceCallEnd')));
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'End releases the session',
      );
      expect(rig.host.hasSession, isFalse);
      expect(rig.host.controller, isNull);
      expect(rig.bridge.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.disposeCalls, 1);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
      expect(find.byType(FullDuplexVoicePage), findsNothing);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
    },
  );

  testWidgets(
    'movable minimized bar drags, keeps controls working, persists across routes and expand/collapse, and resets for a new call',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);
      await _minimize(tester);
      final barFinder = find.byKey(const ValueKey('voiceMinimizedBar'));
      expect(barFinder, findsOneWidget);
      final defaultRect = tester.getRect(barFinder);
      // Standard placement in the 411 x 822 test viewport: 6 dp side inset
      // below the host app bar (56 + 8 = 64 dp).
      expect(defaultRect.left, closeTo(6, 0.01));
      expect(defaultRect.top, closeTo(kToolbarHeight + 8, 0.01));
      expect(defaultRect.width, closeTo(399, 0.01));

      Future<void> dragHeader(Offset delta) async {
        final bar = tester.getRect(barFinder);
        final gesture = await tester.startGesture(
          Offset(bar.left + 30, bar.top + 30),
        );
        await gesture.moveBy(const Offset(0, kDragSlopDefault));
        await tester.pump();
        await gesture.moveBy(delta);
        await tester.pump();
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 50));
      }

      await dragHeader(const Offset(4, 180));
      final movedRect = tester.getRect(barFinder);
      expect(movedRect.left, closeTo(defaultRect.left + 4, 0.01));
      expect(movedRect.top, closeTo(defaultRect.top + 180, 0.5));
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isTrue);

      // Real controls still drive the controller immediately after a drag.
      final controller = rig.host.controller!;
      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await _waitForCondition(tester, () => controller.isMuted);
      expect(rig.bridge.micMuteCalls.last, isTrue);
      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await _waitForCondition(tester, () => !controller.isMuted);

      // Route changes (home-screen / notification re-entry) keep the same
      // host-owned bar at the same moved position. Push directly so the moved
      // bar is allowed to sit over the home-screen test buttons.
      rootNavigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
            body: Center(
              child: Text('Another route', key: ValueKey('otherRoute')),
            ),
          ),
        ),
      );
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('otherRoute')), findsOneWidget);
      expect(tester.getRect(barFinder).top, closeTo(movedRect.top, 0.5));
      rootNavigatorKey.currentState!.pop();
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('liveChatMessage')), findsOneWidget);
      expect(tester.getRect(barFinder).top, closeTo(movedRect.top, 0.5));

      // Expand to full screen and minimize again: same session, same bar
      // position, no second engine.
      await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
      await _letRouteTransition(tester);
      expect(find.byType(FullDuplexVoicePage), findsOneWidget);
      expect(barFinder, findsNothing);
      expect(rig.engineBuilds, 1);
      await _minimize(tester);
      expect(barFinder, findsOneWidget);
      final resumedRect = tester.getRect(barFinder);
      expect(resumedRect.left, closeTo(movedRect.left, 0.5));
      expect(resumedRect.top, closeTo(movedRect.top, 0.5));
      expect(identical(rig.host.controller, controller), isTrue);

      // Double-tapping the non-control header resets to the standard spot.
      final avatar = find.byKey(const ValueKey('voiceBarAvatar'));
      await tester.tap(avatar);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(avatar);
      await tester.pump(const Duration(milliseconds: 400));
      final resetRect = tester.getRect(barFinder);
      expect(resetRect.left, closeTo(defaultRect.left, 0.01));
      expect(resetRect.top, closeTo(defaultRect.top, 0.01));

      // Move again, end the call, start a fresh call: the new session starts
      // at the standard position rather than inheriting the old placement.
      await dragHeader(const Offset(0, 150));
      expect(tester.getRect(barFinder).top, greaterThan(defaultRect.top + 100));
      await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'End releases the session',
      );

      await _startCall(tester, rig);
      await _minimize(tester);
      final newSessionRect = tester.getRect(barFinder);
      expect(newSessionRect.left, closeTo(defaultRect.left, 0.01));
      expect(newSessionRect.top, closeTo(defaultRect.top, 0.01));

      await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 2,
        reason: 'End releases the second session',
      );
    },
  );

  testWidgets(
    'minimized bar is host/overlay-owned and survives route changes and notification re-entry',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);
      final controller = rig.host.controller!;
      await _minimize(tester);

      final barFinder = find.byKey(const ValueKey('voiceMinimizedBar'));
      expect(barFinder, findsOneWidget);
      // The floating bar sits at the top, above the live chat content.
      final barRect = tester.getRect(barFinder);
      final chatRect = tester.getRect(
        find.byKey(const ValueKey('liveChatMessage')),
      );
      expect(barRect.top, lessThan(chatRect.top));
      expect(barRect.bottom, lessThan(chatRect.top));

      // Push another route on top of the home/live chat while minimized.
      await tester.tap(find.byKey(const ValueKey('pushOtherRoute')));
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('otherRoute')), findsOneWidget);
      // Same overlay-owned bar is still visible above the new route.
      expect(barFinder, findsOneWidget);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isTrue);
      expect(rig.engineBuilds, 1);
      expect(rig.service.stopCalls, 0);

      // Pop back to the live chat (matching home-screen/notification
      // re-entry): the very same bar remains, same session.
      rootNavigatorKey.currentState!.pop();
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('otherRoute')), findsNothing);
      expect(find.byKey(const ValueKey('liveChatMessage')), findsOneWidget);
      expect(barFinder, findsOneWidget);
      expect(identical(rig.host.controller, controller), isTrue);
      expect(rig.host.isMinimized, isTrue);

      // Native notification actions route through the real controller to the
      // visible bar; the bar reflects the changed mute state.
      await rig.service.emitAction('mute');
      await _waitForCondition(tester, () => controller.isMuted);
      expect(find.byTooltip('Unmute'), findsOneWidget);

      // Native notification hang-up ends the host session and removes the bar
      // instead of leaving an orphaned idle bar behind.
      // Not awaited: native hang-up awaits the real engine teardown, whose
      // stream cancels need the real event loop driven by _waitForTeardown.
      unawaited(rig.service.emitAction('hangup'));
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'notification hang-up releases the session',
      );
      expect(rig.host.hasSession, isFalse);
      expect(barFinder, findsNothing);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.disposeCalls, 1);
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
    },
  );

  testWidgets(
    'full-screen and minimized bar share one selected avatar store (default Kelivo)',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);

      VoiceAvatarView callAvatar() => tester.widget<VoiceAvatarView>(
        find.byKey(const ValueKey('voiceCallAvatar')),
      );
      VoiceAvatarView barAvatar() => tester.widget<VoiceAvatarView>(
        find.byKey(const ValueKey('voiceBarAvatar')),
      );

      // Default selection is Kelivo in the full-screen upper-right slot.
      expect(rig.settings.voiceAvatarId, 'kelivo');
      expect(rig.settings.voiceAvatarStore.selected, VoiceAvatarId.kelivo);
      expect(callAvatar().avatar, VoiceAvatarId.kelivo);
      // Prominent upper-right hero slot (was 36 dp; now 88 dp).
      expect(callAvatar().size, 88);
      expect(callAvatar().active, isTrue);

      // Minimize: the bar renders the same selected avatar.
      await _minimize(tester);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);
      expect(barAvatar().avatar, VoiceAvatarId.kelivo);
      expect(barAvatar().size, 40);

      // The picker writes the shared store; settings and the bar both update.
      await rig.settings.voiceAvatarStore.select(VoiceAvatarId.galaxy);
      await tester.pump();
      expect(rig.settings.voiceAvatarId, 'galaxy');
      expect(barAvatar().avatar, VoiceAvatarId.galaxy);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('voiceBarName'))).data,
        'Galaxy',
      );

      // Expanding shows the same selection in the full-screen slot.
      await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('voiceCallBody')), findsOneWidget);
      expect(callAvatar().avatar, VoiceAvatarId.galaxy);

      // Settings/provider writes propagate through the same store too.
      await rig.settings.setVoiceAvatarId('lavaLamp');
      await tester.pump();
      expect(rig.settings.voiceAvatarStore.selected, VoiceAvatarId.lavaLamp);
      expect(callAvatar().avatar, VoiceAvatarId.lavaLamp);

      await tester.tap(find.byKey(const ValueKey('voiceCallEnd')));
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'End releases the session',
      );
    },
  );

  testWidgets(
    'back navigation ends the session and stops the foreground service',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isFalse);

      // System back (same path as the AppBar/back gesture) pops the route.
      await tester.binding.handlePopRoute();
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'back navigation releases the session',
      );

      expect(rig.host.hasSession, isFalse);
      expect(find.byType(FullDuplexVoicePage), findsNothing);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.disposeCalls, 1);
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
    },
  );

  testWidgets(
    'system back while minimized backgrounds the task and keeps the live call; explicit End still ends it',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);
      final controller = rig.host.controller!;
      await _minimize(tester);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isTrue);

      // System back on the minimized call backgrounds the task instead of
      // finishing the activity / ending the session (DEFECT-08).
      await tester.binding.handlePopRoute();
      await _letRouteTransition(tester);
      expect(rig.backgroundCalls, 1);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.isMinimized, isTrue);
      expect(find.byType(FullDuplexVoicePage), findsNothing);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);
      expect(identical(rig.host.controller, controller), isTrue);
      expect(controller.state, VoiceCallState.listening);
      expect(rig.bridge.running, isTrue);
      expect(rig.service.stopCalls, 0);

      // A route pushed above the minimized call still pops normally.
      await tester.tap(find.byKey(const ValueKey('pushOtherRoute')));
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('otherRoute')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await _letRouteTransition(tester);
      expect(find.byKey(const ValueKey('otherRoute')), findsNothing);
      expect(rig.backgroundCalls, 1);
      expect(rig.host.hasSession, isTrue);
      expect(find.byKey(const ValueKey('liveChatMessage')), findsOneWidget);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);

      // Explicit End remains the way a minimized back flow ends the call.
      await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
      await _letRouteTransition(tester);
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'explicit End after minimized back releases the session',
      );
      expect(rig.host.hasSession, isFalse);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
    },
  );

  testWidgets(
    'voice end-call command closes the full-screen call, stops the FGS, and preserves active chat/tool work',
    (tester) async {
      final session = _FakeCloudAsrSession();
      final rig = await _CallRig.create(
        asrService: OpenAiRealtimeAsrOptions(apiKey: 'test-key'),
        cloudSessionStarter: (_) async => session,
      );
      addTearDown(() {
        session.dispose();
        rig.dispose();
      });

      // An active assistant turn with a paired tool call/result. Cancelling
      // the reply would clear the pair and stop the chat loop.
      final pairedTools = <String, String>{'call_1': 'result_1'};
      rig.replyActive = true;
      rig.replyText = 'Calling tool...';
      rig.onCancelReply = () {
        pairedTools.clear();
        rig.replyActive = false;
        rig.replyText = '';
      };

      await _pumpCallApp(tester, rig);
      await _startCall(tester, rig);
      await _waitForCondition(
        tester,
        () => rig.asr.state == AsrSessionState.listening,
        reason: 'ASR session reaches listening',
      );
      expect(find.byType(FullDuplexVoicePage), findsOneWidget);

      session.partial('end the call and continue your work');
      await tester.pump();
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'voice end-call command releases the session',
      );
      await _letRouteTransition(tester);

      expect(rig.host.hasSession, isFalse);
      expect(rig.host.isMinimized, isFalse);
      expect(find.byType(FullDuplexVoicePage), findsNothing);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.disposeCalls, 1);
      // No chat turn was submitted and the active chat/tool loop was never
      // cancelled, so paired tool calls/results stay intact.
      expect(rig.sent, isEmpty);
      expect(rig.cancelReplyCalls, 0);
      expect(rig.replyActive, isTrue);
      expect(rig.replyText, 'Calling tool...');
      expect(pairedTools, <String, String>{'call_1': 'result_1'});
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
    },
  );

  testWidgets(
    'voice end-call command while minimized removes the bar and stops the session',
    (tester) async {
      final session = _FakeCloudAsrSession();
      final rig = await _CallRig.create(
        asrService: OpenAiRealtimeAsrOptions(apiKey: 'test-key'),
        cloudSessionStarter: (_) async => session,
      );
      addTearDown(() {
        session.dispose();
        rig.dispose();
      });

      await _pumpCallApp(tester, rig);
      await _startCall(tester, rig);
      await _waitForCondition(
        tester,
        () => rig.asr.state == AsrSessionState.listening,
        reason: 'ASR session reaches listening',
      );
      await _minimize(tester);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsOneWidget);

      session.partial('hang up');
      await tester.pump();
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'minimized voice hang-up releases the session',
      );
      expect(rig.host.hasSession, isFalse);
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
      expect(rig.service.stopCalls, greaterThanOrEqualTo(1));
      expect(rig.bridge.disposeCalls, 1);
      expect(rig.sent, isEmpty);
      expect(rig.cancelReplyCalls, 0);
      expect(TtsFloatingPlayer.suppressed.value, isFalse);
    },
  );

  testWidgets(
    'a failing notification permission request does not break call start',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      rig.service.throwOnPermissionRequest = true;
      await _pumpCallApp(tester, rig);

      await _startCall(tester, rig);
      expect(rig.service.permissionRequestCalls, 1);
      expect(rig.host.hasSession, isTrue);
      expect(rig.host.controller?.state, VoiceCallState.listening);
      expect(rig.engineBuilds, 1);
      expect(rig.service.startCalls, 1);

      // Release the live session so no fake timers outlive the test.
      unawaited(rig.host.end());
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'teardown releases the session',
      );
    },
  );

  testWidgets(
    'voice-reactive line and avatar scope follow the live controller in full-screen and minimized bar',
    (tester) async {
      final rig = await _CallRig.create();
      addTearDown(rig.dispose);
      await _pumpCallApp(tester, rig);
      // Use the procedural robot so the live animator can be inspected
      // without decoding the GIF assets in the fake-async test zone.
      await rig.settings.setVoiceAvatarId('robot');
      await tester.pump();
      await _startCall(tester, rig);
      final controller = rig.host.controller!;

      // Full-screen header line receives the controller's live signal.
      final fullLineFinder = find.byKey(const ValueKey('voiceCallWaveLine'));
      expect(fullLineFinder, findsOneWidget);
      final fullLine = tester.widget<VoiceWaveLine>(fullLineFinder);
      expect(identical(fullLine.signal, controller.visualSignal), isTrue);
      expect(fullLine.variant, VoiceWaveLineVariant.fullScreen);

      // Avatar gets the same signal through the scope in full-screen layout.
      final fullScope = tester
          .element(find.byKey(const ValueKey('voiceCallAvatar')))
          .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
      expect(identical(fullScope?.notifier, controller.visualSignal), isTrue);
      expect(
        tester
            .widget<VoiceAvatarView>(
              find.byKey(const ValueKey('voiceCallAvatar')),
            )
            .avatar,
        VoiceAvatarId.robot,
      );
      VoiceAvatarAnimator robotAnimator() {
        final robotPaint = tester.widget<CustomPaint>(
          find.byKey(const ValueKey('voiceAvatarPaint-robot')),
        );
        final dynamic painter = robotPaint.painter;
        return painter.animator as VoiceAvatarAnimator;
      }

      var fullAnimator = robotAnimator();
      expect(fullAnimator.isActive, isTrue);

      // Verified bridge mic energy reaches the painter (stay below the speech
      // threshold so this stays a pure visual-signal observation).
      rig.bridge.levelController.add(0.07);
      await _waitForCondition(
        tester,
        () => controller.visualSignal.value.micLevel > 0.05,
        reason: 'verified mic level reaches the visual signal',
      );
      await tester.pump(const Duration(milliseconds: 60));
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(const ValueKey('voiceWaveLinePaint-fullScreen')),
                  )
                  .painter!
              as VoiceWavePainter;
      expect(painter.renderState.amplitude, greaterThan(0));
      expect(painter.renderState.hasEnergy, isTrue);

      // The same verified level drives the avatar dynamics (voiceLevel), not
      // just the wave line.
      final fullFrame = VoiceAvatarVisualFrame.fromSignal(
        controller.visualSignal.value,
      );
      expect(fullFrame.energy, greaterThan(0.05));
      expect(fullAnimator.dynamics.voiceLevel, closeTo(fullFrame.energy, 1e-6));
      expect(
        fullAnimator.modulation.voiceLevel,
        closeTo(fullFrame.energy, 1e-6),
      );

      // Pausing the real controller holds the line calm (stale levels hidden).
      await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
      await _waitForCondition(tester, () => controller.isPaused);
      await tester.pump(const Duration(milliseconds: 60));
      expect(painter.renderState.amplitude, 0);
      await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
      await _waitForCondition(tester, () => !controller.isPaused);
      await tester.pump(const Duration(milliseconds: 60));
      expect(painter.renderState.amplitude, greaterThan(0));

      // The expanded view keeps the same live signal and avatar scope.
      await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
      await tester.pump(const Duration(milliseconds: 60));
      final expandedFinder = find.byKey(
        const ValueKey('voiceCallExpandedWaveLine'),
      );
      expect(expandedFinder, findsOneWidget);
      expect(
        identical(
          tester.widget<VoiceWaveLine>(expandedFinder).signal,
          controller.visualSignal,
        ),
        isTrue,
      );
      final expandedScope = tester
          .element(find.byKey(const ValueKey('voiceCallAvatar')))
          .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
      expect(
        identical(expandedScope?.notifier, controller.visualSignal),
        isTrue,
      );
      fullAnimator = robotAnimator();
      expect(fullAnimator.isActive, isTrue);
      expect(
        fullAnimator.dynamics.voiceLevel,
        closeTo(controller.visualSignal.value.micLevel, 1e-6),
      );
      await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
      await tester.pump(const Duration(milliseconds: 60));

      // Minimized bar gets the same live signal behind its content, and its
      // avatar scope receives the signal too.
      await _minimize(tester);
      final barLineFinder = find.byKey(
        const ValueKey('voiceMinimizedBarWaveLine'),
      );
      expect(barLineFinder, findsOneWidget);
      final barLine = tester.widget<VoiceWaveLine>(barLineFinder);
      expect(identical(barLine.signal, controller.visualSignal), isTrue);
      expect(barLine.variant, VoiceWaveLineVariant.minimizedBar);
      final barScope = tester
          .element(find.byKey(const ValueKey('voiceBarAvatar')))
          .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
      expect(identical(barScope?.notifier, controller.visualSignal), isTrue);

      // Fresh verified mic energy drives the minimized bar line while active.
      rig.bridge.levelController.add(0.07);
      await _waitForCondition(
        tester,
        () => controller.visualSignal.value.micLevel > 0.05,
        reason: 'fresh verified mic level reaches the minimized bar signal',
      );
      await tester.pump(const Duration(milliseconds: 60));
      final barAnimator = robotAnimator();
      expect(barAnimator.isActive, isTrue);
      final barFrame = VoiceAvatarVisualFrame.fromSignal(
        controller.visualSignal.value,
      );
      expect(barAnimator.dynamics.voiceLevel, closeTo(barFrame.energy, 1e-6));

      final barPainter =
          tester
                  .widget<CustomPaint>(
                    find.byKey(
                      const ValueKey('voiceWaveLinePaint-minimizedBar'),
                    ),
                  )
                  .painter!
              as VoiceWavePainter;
      expect(barPainter.renderState.amplitude, greaterThan(0));

      // End the session so no fake timers outlive the test.
      unawaited(rig.host.end());
      await _waitForTeardown(
        tester,
        () => !rig.host.hasSession && rig.bridge.disposeCalls >= 1,
        reason: 'teardown releases the session',
      );
      expect(find.byKey(const ValueKey('voiceMinimizedBar')), findsNothing);
    },
  );
}
