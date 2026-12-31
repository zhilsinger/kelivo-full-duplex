import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/core/services/voice/voice_visual_signal.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_visual_scope.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_minimized_call_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../voice_ui_test_support.dart';

class _FakeAvatarSource implements VoiceAvatarFrameSource {
  _FakeAvatarSource(this.avatar);

  @override
  final VoiceAvatarId avatar;

  int _current = -1;

  @override
  int get frameCount => voiceAvatarSpec(avatar).frameCount;

  @override
  int get currentFrameIndex => _current;

  @override
  ui.Image? get currentImage => null;

  @override
  bool get isReady => _current >= 0;

  @override
  Future<void> load() async {
    _current = 0;
  }

  @override
  Future<bool> moveToFrame(
    int target, {
    bool Function()? shouldContinue,
  }) async {
    if (shouldContinue != null && !shouldContinue()) return false;
    _current = target;
    return true;
  }

  @override
  void dispose() {}
}

VoiceVisualSignal _signal({
  VoiceVisualPhase phase = VoiceVisualPhase.listening,
  double mic = 0,
  double assistant = 0,
  bool micCertain = true,
  bool assistantCertain = true,
  VoiceThinkingLevel thinking = VoiceThinkingLevel.none,
  int pulse = 0,
}) {
  return VoiceVisualSignal(
    phase: phase,
    micLevel: mic,
    assistantLevel: assistant,
    micLevelCertain: micCertain,
    assistantLevelCertain: assistantCertain,
    thinkingLevel: thinking,
    interruptPulse: pulse,
  );
}

VoiceAvatarAnimator _robotAnimator() => VoiceAvatarAnimator(
  avatar: VoiceAvatarId.robot,
  frameSource: _FakeAvatarSource(VoiceAvatarId.robot),
  positionStore: VoiceAvatarPositionStore(),
);

/// Reads the live animator of the mounted robot avatar through its painter,
/// exactly like the production surface renders it (no test-only seams).
VoiceAvatarAnimator _mountedRobotAnimator(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const ValueKey<String>('voiceAvatarPaint-robot')),
  );
  final dynamic painter = paint.painter;
  return painter.animator as VoiceAvatarAnimator;
}

Widget _scopeHarness({
  required ValueListenable<VoiceVisualSignal> signal,
  required Widget child,
}) {
  return MediaQuery(
    data: const MediaQueryData(disableAnimations: false),
    child: MaterialApp(
      home: Scaffold(
        body: Center(
          child: VoiceAvatarVisualScope(signal: signal, child: child),
        ),
      ),
    ),
  );
}

Widget _minimizedBarSurface({
  required VoiceCallViewState state,
  required VoiceCallBarActions actions,
  required VoiceUiFakeTtsProvider tts,
  required ValueListenable<VoiceVisualSignal> signal,
}) {
  return voiceUiHarness(
    tts: tts,
    home: MediaQuery(
      data: const MediaQueryData(
        size: Size(411, 914),
        padding: EdgeInsets.only(top: 49),
        viewPadding: EdgeInsets.only(top: 49),
      ),
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.only(top: 57, left: 6, right: 6),
            child: VoiceMinimizedCallBar(
              state: state,
              actions: actions,
              avatar: VoiceAvatarId.robot,
              progressMode: VoiceProgressDisplayMode.always,
              progressDelaySeconds: 5,
              visualSignal: signal,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoiceAvatarVisualFrame dynamics adapter', () {
    test('maps verified signal fields onto VoiceAvatarDynamics', () {
      final frame = VoiceAvatarVisualFrame.fromSignal(
        _signal(
          mic: 0.8,
          assistant: 0.25,
          thinking: VoiceThinkingLevel.deep,
          pulse: 4,
        ),
      );
      final expectedEnergy = math.min(
        1.0,
        0.8 + 0.25 * VoiceAvatarVisualFrame.assistantGain,
      );
      expect(frame.energy, closeTo(expectedEnergy, 1e-9));
      final dynamics = frame.toDynamics();
      expect(dynamics.voiceLevel, closeTo(expectedEnergy, 1e-9));
      expect(dynamics.thinkingLevel, VoiceAvatarThinkingLevel.deep);
      expect(dynamics.interruptPulse, 0);
      expect(dynamics.isCertain, isTrue);
      expect(frame.toDynamics(interruptPulse: 1).interruptPulse, 1);
    });

    test('maps every thinking band and clamps combined energy', () {
      const cases = <VoiceThinkingLevel, VoiceAvatarThinkingLevel>{
        VoiceThinkingLevel.none: VoiceAvatarThinkingLevel.none,
        VoiceThinkingLevel.quick: VoiceAvatarThinkingLevel.quick,
        VoiceThinkingLevel.deep: VoiceAvatarThinkingLevel.deep,
        VoiceThinkingLevel.extreme: VoiceAvatarThinkingLevel.extreme,
      };
      for (final entry in cases.entries) {
        final frame = VoiceAvatarVisualFrame.fromSignal(
          _signal(mic: 1.0, assistant: 1.0, thinking: entry.key),
        );
        expect(frame.energy, 1.0);
        expect(frame.toDynamics().thinkingLevel, entry.value);
      }
    });

    test('inactive phases stay calm with no voice, thinking or pulse edge', () {
      for (final phase in <VoiceVisualPhase>[
        VoiceVisualPhase.idle,
        VoiceVisualPhase.paused,
        VoiceVisualPhase.error,
      ]) {
        final frame = VoiceAvatarVisualFrame.fromSignal(
          _signal(
            phase: phase,
            mic: 0.9,
            assistant: 0.9,
            thinking: VoiceThinkingLevel.extreme,
            pulse: 2,
          ),
        );
        expect(frame.active, isFalse, reason: phase.name);
        expect(frame.energy, 0, reason: phase.name);
        final dynamics = frame.toDynamics();
        expect(dynamics.voiceLevel, 0, reason: phase.name);
        expect(dynamics.thinkingLevel, VoiceAvatarThinkingLevel.none);
        expect(dynamics.isCertain, isTrue);
      }
    });
  });

  group('VoiceAvatarView scope wiring', () {
    testWidgets(
      'consumes live scope signal for voiceLevel, thinkingLevel and barge-in',
      (tester) async {
        final notifier = ValueNotifier<VoiceVisualSignal>(
          _signal(mic: 0.6, thinking: VoiceThinkingLevel.quick),
        );
        addTearDown(notifier.dispose);
        final animator = _robotAnimator();
        addTearDown(animator.dispose);

        await tester.pumpWidget(
          _scopeHarness(
            signal: notifier,
            child: VoiceAvatarView(
              avatar: VoiceAvatarId.robot,
              active: true,
              activity: 0.5,
              size: 96,
              debugAnimator: animator,
            ),
          ),
        );
        await tester.pump();

        expect(animator.isReady, isTrue);
        expect(animator.isActive, isTrue);
        expect(animator.dynamics.voiceLevel, closeTo(0.6, 1e-9));
        expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.quick);
        expect(animator.modulation.engaged, isTrue);
        expect(animator.modulation.voiceLevel, closeTo(0.6, 1e-9));
        expect(
          animator.modulation.thinkingLevel,
          VoiceAvatarThinkingLevel.quick,
        );

        // Assistant playback energy is attenuated by the shared assistant
        // gain, matching the wave line.
        notifier.value = _signal(
          phase: VoiceVisualPhase.speaking,
          assistant: 0.9,
          thinking: VoiceThinkingLevel.deep,
        );
        await tester.pump();
        expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.deep);
        expect(
          animator.dynamics.voiceLevel,
          closeTo(0.9 * VoiceAvatarVisualFrame.assistantGain, 1e-9),
        );
        expect(
          animator.modulation.thinkingLevel,
          VoiceAvatarThinkingLevel.deep,
        );

        // A real interruption counter increment becomes a one-frame rising
        // edge that triggers the friendly acknowledgment, then decays.
        expect(animator.modulation.interruptEnergy, 0);
        notifier.value = notifier.value.copyWith(interruptPulse: 1);
        await tester.pump();
        expect(animator.modulation.interruptEnergy, greaterThan(0));
        expect(animator.modulation.interruptEnergy, greaterThan(0));
        expect(animator.dynamics.interruptPulse, 0);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(animator.modulation.interruptEnergy, 0);

        // The next real interruption (counter 2) is a fresh rising edge, not
        // swallowed by a clamped/steady counter value.
        notifier.value = notifier.value.copyWith(interruptPulse: 2);
        await tester.pump();
        expect(animator.modulation.interruptEnergy, greaterThan(0));
        expect(animator.dynamics.interruptPulse, 0);
      },
    );

    testWidgets('explicit dynamics and per-field overrides take precedence', (
      tester,
    ) async {
      final notifier = ValueNotifier<VoiceVisualSignal>(
        _signal(mic: 1.0, assistant: 1.0, thinking: VoiceThinkingLevel.extreme),
      );
      addTearDown(notifier.dispose);
      final explicit = _robotAnimator();
      final overridden = _robotAnimator();
      addTearDown(explicit.dispose);
      addTearDown(overridden.dispose);

      await tester.pumpWidget(
        _scopeHarness(
          signal: notifier,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VoiceAvatarView(
                avatar: VoiceAvatarId.robot,
                active: true,
                size: 64,
                dynamics: const VoiceAvatarDynamics(
                  voiceLevel: 0.2,
                  thinkingLevel: VoiceAvatarThinkingLevel.quick,
                ),
                debugAnimator: explicit,
              ),
              VoiceAvatarView(
                avatar: VoiceAvatarId.robot,
                active: true,
                size: 64,
                voiceLevel: 0.15,
                debugAnimator: overridden,
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      // An explicit dynamics model wins over the live scope entirely.
      expect(explicit.dynamics.voiceLevel, 0.2);
      expect(explicit.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.quick);

      // A single per-field override wins for that field while the remaining
      // fields still come from the live scope frame.
      expect(overridden.dynamics.voiceLevel, 0.15);
      expect(
        overridden.dynamics.thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
    });
  });

  group('call surface scope wiring', () {
    testWidgets(
      'full-screen and expanded avatars respond to the live signal scope',
      (tester) async {
        final notifier = ValueNotifier<VoiceVisualSignal>(
          _signal(mic: 0.6, thinking: VoiceThinkingLevel.quick),
        );
        addTearDown(notifier.dispose);
        final actions = VoiceUiActionLog();
        await tester.pumpWidget(
          voiceUiCallBodyHarness(
            state: voiceUiState(state: VoiceCallState.listening),
            actions: actions.callActions(),
            tts: VoiceUiFakeTtsProvider(),
            avatar: VoiceAvatarId.robot,
            evidenceKey: GlobalKey(),
            visualSignal: notifier,
          ),
        );
        await tester.pump();

        var animator = _mountedRobotAnimator(tester);
        expect(animator.isActive, isTrue);
        expect(animator.dynamics.voiceLevel, closeTo(0.6, 1e-9));
        expect(animator.modulation.voiceLevel, closeTo(0.6, 1e-9));
        expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.quick);

        notifier.value = _signal(
          phase: VoiceVisualPhase.thinking,
          thinking: VoiceThinkingLevel.extreme,
        );
        await tester.pump();
        expect(animator.dynamics.voiceLevel, 0);
        expect(
          animator.dynamics.thinkingLevel,
          VoiceAvatarThinkingLevel.extreme,
        );
        expect(
          animator.modulation.thinkingLevel,
          VoiceAvatarThinkingLevel.extreme,
        );

        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsOneWidget,
        );
        animator = _mountedRobotAnimator(tester);
        expect(
          animator.dynamics.thinkingLevel,
          VoiceAvatarThinkingLevel.extreme,
        );

        notifier.value = _signal(
          phase: VoiceVisualPhase.speaking,
          assistant: 0.75,
          pulse: 1,
        );
        await tester.pump();
        expect(
          animator.dynamics.voiceLevel,
          closeTo(0.75 * VoiceAvatarVisualFrame.assistantGain, 1e-9),
        );
        expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.none);
        expect(animator.modulation.interruptEnergy, greaterThan(0));
      },
    );

    testWidgets('minimized bar avatar responds to the live signal scope', (
      tester,
    ) async {
      final notifier = ValueNotifier<VoiceVisualSignal>(
        _signal(mic: 0.55, thinking: VoiceThinkingLevel.deep),
      );
      addTearDown(notifier.dispose);
      final actions = VoiceUiActionLog();
      await tester.pumpWidget(
        _minimizedBarSurface(
          state: voiceUiState(state: VoiceCallState.listening),
          actions: actions.barActions(),
          tts: VoiceUiFakeTtsProvider(),
          signal: notifier,
        ),
      );
      await tester.pump();

      final scope = tester
          .element(find.byKey(const ValueKey('voiceBarAvatar')))
          .dependOnInheritedWidgetOfExactType<VoiceAvatarVisualScope>();
      expect(identical(scope?.notifier, notifier), isTrue);

      final animator = _mountedRobotAnimator(tester);
      expect(animator.isActive, isTrue);
      expect(animator.dynamics.voiceLevel, closeTo(0.55, 1e-9));
      expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.deep);
      expect(animator.modulation.voiceLevel, closeTo(0.55, 1e-9));

      notifier.value = _signal(
        phase: VoiceVisualPhase.speaking,
        assistant: 1.0,
      );
      await tester.pump();
      expect(
        animator.dynamics.voiceLevel,
        closeTo(VoiceAvatarVisualFrame.assistantGain, 1e-9),
      );
      expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.none);

      notifier.value = notifier.value.copyWith(interruptPulse: 1);
      await tester.pump();
      expect(animator.modulation.interruptEnergy, greaterThan(0));
    });
  });
}
