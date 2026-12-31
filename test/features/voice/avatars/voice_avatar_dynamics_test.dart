import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter_test/flutter_test.dart';

void _expectDynamics(
  VoiceAvatarDynamics actual, {
  required double voiceLevel,
  required VoiceAvatarThinkingLevel thinking,
  required double interruptPulse,
}) {
  expect(actual.voiceLevel, voiceLevel);
  expect(actual.thinkingLevel, thinking, reason: actual.toString());
  expect(actual.interruptPulse, interruptPulse);
}

void main() {
  final now = DateTime(2026, 12, 30, 12);
  const resolver = VoiceAvatarDynamicsResolver();

  VoiceActivityEvent event(String key, Duration age) => VoiceActivityEvent(
    key: key,
    label: VoiceActivityEvent.labels[key]!,
    at: now.subtract(age),
  );

  VoiceAvatarDynamics resolve({
    VoiceCallState state = VoiceCallState.thinking,
    bool isPaused = false,
    List<VoiceActivityEvent> activities = const <VoiceActivityEvent>[],
    double voiceLevel = 0.0,
    bool reasoningActive = false,
    Duration? thinkingElapsed,
    DateTime? at,
  }) => resolver.resolve(
    state: state,
    isPaused: isPaused,
    activities: activities,
    now: at ?? now,
    voiceLevel: voiceLevel,
    reasoningActive: reasoningActive,
    thinkingElapsed: thinkingElapsed,
  );

  group('VoiceAvatarThinkingLevel', () {
    test('exposes ordered intensity, thinking flag and label', () {
      final intensities = VoiceAvatarThinkingLevel.values
          .map((l) => l.intensity)
          .toList();
      expect(intensities[0], 0.0);
      expect(intensities[1], closeTo(1 / 3, 1e-9));
      expect(intensities[2], closeTo(2 / 3, 1e-9));
      expect(intensities[3], 1.0);
      expect(
        VoiceAvatarThinkingLevel.values.map((l) => l.isThinking).toList(),
        <bool>[false, true, true, true],
      );
      expect(
        VoiceAvatarThinkingLevel.values.map((l) => l.label).toList(),
        <String>['none', 'quick', 'deep', 'extreme'],
      );
    });
  });

  group('VoiceAvatarDynamics', () {
    test('defaults are neutral, certain and additive', () {
      expect(VoiceAvatarDynamics.idle.voiceLevel, 0.0);
      expect(
        VoiceAvatarDynamics.idle.thinkingLevel,
        VoiceAvatarThinkingLevel.none,
      );
      expect(VoiceAvatarDynamics.idle.interruptPulse, 0.0);
      expect(VoiceAvatarDynamics.idle.isCertain, isTrue);
      expect(VoiceAvatarDynamics.idle.hasSignal, isFalse);
      expect(VoiceAvatarDynamics.idle.safeVoiceLevel, 0.0);
      expect(VoiceAvatarDynamics.idle.safeInterruptPulse, 0.0);
    });

    test('treats non-finite or negative signals as uncertain', () {
      expect(
        const VoiceAvatarDynamics(voiceLevel: double.nan).isCertain,
        isFalse,
      );
      expect(const VoiceAvatarDynamics(voiceLevel: -0.1).isCertain, isFalse);
      expect(
        const VoiceAvatarDynamics(voiceLevel: double.infinity).isCertain,
        isFalse,
      );
      expect(
        const VoiceAvatarDynamics(interruptPulse: double.nan).isCertain,
        isFalse,
      );
      expect(const VoiceAvatarDynamics(interruptPulse: -1).isCertain, isFalse);
      expect(const VoiceAvatarDynamics(voiceLevel: 0.5).isCertain, isTrue);
      expect(
        const VoiceAvatarDynamics(voiceLevel: double.nan).safeVoiceLevel,
        0.0,
      );
      expect(
        const VoiceAvatarDynamics(
          interruptPulse: double.nan,
        ).safeInterruptPulse,
        0.0,
      );
    });

    test('clamps safe values and supports copyWith/equality', () {
      const base = VoiceAvatarDynamics(
        voiceLevel: 0.4,
        thinkingLevel: VoiceAvatarThinkingLevel.deep,
        interruptPulse: 0.2,
      );
      expect(const VoiceAvatarDynamics(voiceLevel: 2.5).safeVoiceLevel, 1.0);
      expect(
        const VoiceAvatarDynamics(interruptPulse: 4).safeInterruptPulse,
        1.0,
      );
      final copy = base.copyWith(voiceLevel: 0.9);
      expect(copy.voiceLevel, 0.9);
      expect(copy.thinkingLevel, VoiceAvatarThinkingLevel.deep);
      expect(copy.interruptPulse, 0.2);
      expect(base.copyWith(), base);
      expect(base.copyWith(), isNot(const VoiceAvatarDynamics()));
      expect(base.hashCode, base.copyWith().hashCode);
      expect(base.hasSignal, isTrue);
    });
  });

  group('VoiceAvatarDynamicsResolver thinking depth', () {
    test('no thinking outside the thinking state or when paused', () {
      for (final state in <VoiceCallState>[
        VoiceCallState.idle,
        VoiceCallState.starting,
        VoiceCallState.listening,
        VoiceCallState.transcribing,
        VoiceCallState.speaking,
        VoiceCallState.paused,
        VoiceCallState.error,
      ]) {
        final dynamics = resolve(
          state: state,
          voiceLevel: 0.4,
          reasoningActive: true,
          thinkingElapsed: const Duration(seconds: 40),
          activities: <VoiceActivityEvent>[
            event('calling_tool', const Duration(seconds: 1)),
            event('searching', const Duration(seconds: 1)),
            event('interrupted', Duration.zero),
          ],
        );
        final live =
            state != VoiceCallState.idle &&
            state != VoiceCallState.paused &&
            state != VoiceCallState.error;
        _expectDynamics(
          dynamics,
          voiceLevel: 0.4,
          thinking: VoiceAvatarThinkingLevel.none,
          interruptPulse: live ? 1.0 : 0.0,
        );
      }
      // Paused in the thinking state is also not "working".
      final paused = resolve(
        state: VoiceCallState.thinking,
        isPaused: true,
        reasoningActive: true,
        activities: <VoiceActivityEvent>[
          event('calling_tool', const Duration(seconds: 1)),
        ],
      );
      expect(paused.thinkingLevel, VoiceAvatarThinkingLevel.none);
      expect(paused.interruptPulse, 0.0);
    });

    test('quick with no extra work signals', () {
      final dynamics = resolve(
        voiceLevel: 0.3,
        thinkingElapsed: const Duration(seconds: 2),
      );
      _expectDynamics(
        dynamics,
        voiceLevel: 0.3,
        thinking: VoiceAvatarThinkingLevel.quick,
        interruptPulse: 0.0,
      );
    });

    test('deep with reasoning, a recent tool event or 8s elapsed', () {
      expect(
        resolve(reasoningActive: true).thinkingLevel,
        VoiceAvatarThinkingLevel.deep,
      );
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('calling_tool', const Duration(seconds: 3)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.deep,
      );
      expect(
        resolve(thinkingElapsed: const Duration(seconds: 8)).thinkingLevel,
        VoiceAvatarThinkingLevel.deep,
      );
      expect(
        resolve(thinkingElapsed: const Duration(seconds: 7)).thinkingLevel,
        VoiceAvatarThinkingLevel.quick,
      );
    });

    test('extreme with combined, multi-step or 20s evidence', () {
      expect(
        resolve(
          reasoningActive: true,
          activities: <VoiceActivityEvent>[
            event('calling_tool', const Duration(seconds: 2)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('calling_tool', const Duration(seconds: 1)),
            event('calling_tool', const Duration(seconds: 2)),
            event('calling_tool', const Duration(seconds: 3)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('calling_tool', const Duration(seconds: 1)),
            event('searching', const Duration(seconds: 2)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      expect(
        resolve(thinkingElapsed: const Duration(seconds: 20)).thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      expect(
        resolve(thinkingElapsed: const Duration(seconds: 19)).thinkingLevel,
        VoiceAvatarThinkingLevel.deep,
      );
    });

    test('elapsed thinking time can come from the latest thinking event', () {
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('thinking', const Duration(seconds: 12)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.deep,
      );
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('thinking', const Duration(seconds: 25)),
          ],
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      // An explicit elapsed duration wins over event timestamps.
      expect(
        resolve(
          activities: <VoiceActivityEvent>[
            event('thinking', const Duration(seconds: 25)),
          ],
          thinkingElapsed: const Duration(seconds: 1),
        ).thinkingLevel,
        VoiceAvatarThinkingLevel.quick,
      );
    });

    test('stale tool events outside the window do not escalate', () {
      final dynamics = resolve(
        activities: <VoiceActivityEvent>[
          event('calling_tool', const Duration(seconds: 25)),
          event('searching', const Duration(seconds: 25)),
          event('acting', const Duration(seconds: 25)),
        ],
      );
      expect(dynamics.thinkingLevel, VoiceAvatarThinkingLevel.quick);
    });

    test('deep and extreme include every allowlisted tool key', () {
      for (final key in VoiceAvatarDynamicsResolver.toolActivityKeys) {
        expect(
          resolve(
            activities: <VoiceActivityEvent>[
              event(key, const Duration(seconds: 1)),
            ],
          ).thinkingLevel,
          VoiceAvatarThinkingLevel.deep,
          reason: key,
        );
      }
    });
  });

  group('VoiceAvatarDynamicsResolver interruption pulse', () {
    test('decays linearly from a real interrupted event within 750ms', () {
      final start = resolve(
        state: VoiceCallState.listening,
        activities: <VoiceActivityEvent>[event('interrupted', Duration.zero)],
      );
      expect(start.interruptPulse, closeTo(1.0, 1e-9));

      final mid = resolve(
        state: VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          event('interrupted', const Duration(milliseconds: 375)),
        ],
      );
      expect(mid.interruptPulse, closeTo(0.5, 1e-9));

      final late = resolve(
        state: VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          event('interrupted', const Duration(milliseconds: 700)),
        ],
      );
      expect(late.interruptPulse, closeTo(1 - 700 / 750, 1e-9));
    });

    test('expires after the interrupt window or without an event', () {
      final expired = resolve(
        state: VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          event('interrupted', const Duration(milliseconds: 750)),
        ],
      );
      expect(expired.interruptPulse, 0.0);
      expect(resolve(state: VoiceCallState.speaking).interruptPulse, 0.0);
      // Unrelated activity events never trigger an interruption.
      expect(
        resolve(
          state: VoiceCallState.speaking,
          activities: <VoiceActivityEvent>[
            event('speaking', Duration.zero),
            event('calling_tool', Duration.zero),
          ],
        ).interruptPulse,
        0.0,
      );
    });

    test('future timestamps clamp to the strongest edge', () {
      final future = resolve(
        state: VoiceCallState.speaking,
        activities: <VoiceActivityEvent>[
          event('interrupted', const Duration(seconds: -2)),
        ],
      );
      expect(future.interruptPulse, 1.0);
    });

    test('latest interrupt wins when multiple events are present', () {
      final mixed = resolve(
        state: VoiceCallState.speaking,
        activities: <VoiceActivityEvent>[
          event('interrupted', const Duration(milliseconds: 500)),
          event('interrupted', const Duration(milliseconds: 150)),
        ],
      );
      expect(mixed.interruptPulse, closeTo(1 - 150 / 750, 1e-9));
    });
  });

  test('fromController(null) is an uncertain hold signal', () {
    const resolver = VoiceAvatarDynamicsResolver();
    final dynamics = resolver.fromController(null, voiceLevel: 0.8);
    expect(dynamics.voiceLevel.isNaN, isTrue);
    expect(dynamics.isCertain, isFalse);
    expect(dynamics.thinkingLevel, VoiceAvatarThinkingLevel.none);
    expect(dynamics.interruptPulse, 0.0);
  });

  group('effectiveVoiceAvatarActivity', () {
    test('default dynamics preserve the exact verified baseline', () {
      for (final avatar in VoiceAvatarId.values) {
        for (final activity in <double>[0.0, 1 / 3, 0.5, 1.0]) {
          expect(
            effectiveVoiceAvatarActivity(
              avatar: avatar,
              activity: activity,
              dynamics: VoiceAvatarDynamics.idle,
            ),
            activity,
            reason: '${avatar.name} @ $activity',
          );
        }
      }
    });

    test('voice and thinking add per-avatar gains and clamp to 1', () {
      final base = effectiveVoiceAvatarActivity(
        avatar: VoiceAvatarId.kelivo,
        activity: 0.4,
        dynamics: VoiceAvatarDynamics.idle,
      );
      final voiced = effectiveVoiceAvatarActivity(
        avatar: VoiceAvatarId.kelivo,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(voiceLevel: 1.0),
      );
      final thinking = effectiveVoiceAvatarActivity(
        avatar: VoiceAvatarId.kelivo,
        activity: 0.4,
        dynamics: const VoiceAvatarDynamics(
          thinkingLevel: VoiceAvatarThinkingLevel.deep,
        ),
      );
      expect(voiced, greaterThan(base));
      expect(thinking, greaterThan(base));
      expect(
        effectiveVoiceAvatarActivity(
          avatar: VoiceAvatarId.kelivo,
          activity: 0.9,
          dynamics: const VoiceAvatarDynamics(
            voiceLevel: 1.0,
            thinkingLevel: VoiceAvatarThinkingLevel.extreme,
          ),
        ),
        1.0,
      );
      final sun = effectiveVoiceAvatarActivity(
        avatar: VoiceAvatarId.sun,
        activity: 0.0,
        dynamics: const VoiceAvatarDynamics(
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
        ),
      );
      final earth = effectiveVoiceAvatarActivity(
        avatar: VoiceAvatarId.earth,
        activity: 0.0,
        dynamics: const VoiceAvatarDynamics(
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
        ),
      );
      expect(sun, greaterThan(earth));
      expect(voiceAvatarDynamicsTuning(VoiceAvatarId.sun).thinkingGain, 0.42);
    });

    test('uncertain dynamics leave the base activity untouched', () {
      expect(
        effectiveVoiceAvatarActivity(
          avatar: VoiceAvatarId.sun,
          activity: 0.5,
          dynamics: const VoiceAvatarDynamics(voiceLevel: double.nan),
        ),
        0.5,
      );
    });
  });
}
