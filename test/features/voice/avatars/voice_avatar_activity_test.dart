import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter_test/flutter_test.dart';

const VoiceAvatarActivityResolver _resolver = VoiceAvatarActivityResolver();

final DateTime _t0 = DateTime.utc(2026, 12, 30, 12);

VoiceActivityEvent _event(String key, {Duration age = Duration.zero}) =>
    VoiceActivityEvent(key: key, label: key, at: _t0.subtract(age));

VoiceAvatarActivitySignal _resolve(
  VoiceCallState state, {
  bool isPaused = false,
  List<VoiceActivityEvent> activities = const <VoiceActivityEvent>[],
}) => _resolver.resolve(
  state: state,
  isPaused: isPaused,
  activities: activities,
  now: _t0,
);

void main() {
  group('VoiceAvatarActivityResolver', () {
    test('idle, paused, and error states are inactive (freeze)', () {
      for (final state in <VoiceCallState>[
        VoiceCallState.idle,
        VoiceCallState.paused,
        VoiceCallState.error,
      ]) {
        final signal = _resolve(state);
        expect(signal.isActive, isFalse, reason: state.name);
        expect(signal.isCertain, isTrue, reason: state.name);
        expect(signal.shouldAnimate, isFalse, reason: state.name);
        expect(signal.intensity, 0.0, reason: state.name);
      }
    });

    test('paused flag overrides any live state', () {
      final signal = _resolve(
        VoiceCallState.thinking,
        isPaused: true,
        activities: <VoiceActivityEvent>[_event('calling_tool')],
      );
      expect(signal.isActive, isFalse);
      expect(signal.shouldAnimate, isFalse);
    });

    test('live call states map to deterministic base intensity', () {
      const expected = <VoiceCallState, double>{
        VoiceCallState.starting: 0.0,
        VoiceCallState.listening: 0.0,
        VoiceCallState.transcribing: 1 / 3,
        VoiceCallState.thinking: 1 / 3,
        VoiceCallState.speaking: 1.0,
      };
      for (final entry in expected.entries) {
        final signal = _resolve(entry.key);
        expect(signal.isActive, isTrue, reason: entry.key.name);
        expect(signal.isCertain, isTrue, reason: entry.key.name);
        expect(signal.shouldAnimate, isTrue, reason: entry.key.name);
        expect(
          signal.intensity,
          closeTo(entry.value, 1e-9),
          reason: entry.key.name,
        );
      }
    });

    test('recent allowlisted tool activity raises workload', () {
      final signal = _resolve(
        VoiceCallState.thinking,
        activities: <VoiceActivityEvent>[
          _event('calling_tool', age: const Duration(seconds: 10)),
        ],
      );
      // 1/3 base + 0.30 weight * 0.5 remaining window.
      expect(signal.intensity, closeTo(1 / 3 + 0.15, 1e-9));
      expect(signal.shouldAnimate, isTrue);
    });

    test('tool activity decays with age and expires after the window', () {
      final fresh = _resolve(
        VoiceCallState.listening,
        activities: <VoiceActivityEvent>[_event('searching')],
      );
      final aged = _resolve(
        VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          _event('searching', age: const Duration(seconds: 15)),
        ],
      );
      final expired = _resolve(
        VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          _event('searching', age: const Duration(seconds: 20)),
        ],
      );
      expect(fresh.intensity, closeTo(0.22, 1e-9));
      expect(aged.intensity, closeTo(0.22 * 0.25, 1e-9));
      expect(expired.intensity, closeTo(0.0, 1e-9));
      expect(fresh.intensity, greaterThan(aged.intensity));
      expect(aged.intensity, greaterThan(expired.intensity));
    });

    test('future timestamps count as fresh (clock skew safe)', () {
      final signal = _resolve(
        VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          _event('reading', age: const Duration(seconds: -5)),
        ],
      );
      expect(signal.intensity, closeTo(0.08, 1e-9));
    });

    test('tool boost is capped and intensity clamps to 1', () {
      final thinking = _resolve(
        VoiceCallState.thinking,
        activities: <VoiceActivityEvent>[
          _event('calling_tool'),
          _event('calling_tool'),
          _event('acting'),
          _event('acting'),
        ],
      );
      expect(thinking.intensity, closeTo(1 / 3 + 0.45, 1e-9));
      expect(thinking.intensity, lessThanOrEqualTo(1.0));

      final speaking = _resolve(
        VoiceCallState.speaking,
        activities: <VoiceActivityEvent>[_event('calling_tool')],
      );
      expect(speaking.intensity, closeTo(1.0, 1e-9));
      expect(speaking.intensity, lessThanOrEqualTo(1.0));
    });

    test('non-tool activity keys do not affect workload', () {
      final signal = _resolve(
        VoiceCallState.listening,
        activities: <VoiceActivityEvent>[
          _event('listening'),
          _event('thinking'),
          _event('speaking'),
          _event('paused'),
          _event('muted'),
          _event('unknown_key'),
        ],
      );
      expect(signal.intensity, closeTo(0.0, 1e-6));
    });

    test('unknown signal never animates', () {
      const signal = VoiceAvatarActivitySignal.unknown();
      expect(signal.isActive, isFalse);
      expect(signal.isCertain, isFalse);
      expect(signal.shouldAnimate, isFalse);

      final fromNull = _resolver.fromController(null, now: _t0);
      expect(fromNull, const VoiceAvatarActivitySignal.unknown());
      expect(fromNull.shouldAnimate, isFalse);
    });

    test('activity signal equality is value based', () {
      expect(
        const VoiceAvatarActivitySignal(
          isActive: true,
          intensity: 0.5,
          isCertain: true,
        ),
        const VoiceAvatarActivitySignal(
          isActive: true,
          intensity: 0.5,
          isCertain: true,
        ),
      );
      expect(
        const VoiceAvatarActivitySignal.unknown().hashCode,
        isNot(const VoiceAvatarActivitySignal.inactive().hashCode),
      );
    });
  });

  group('VoiceAvatarActivity bands', () {
    test('bands are double-compatible and line up with approved speeds', () {
      expect(VoiceAvatarActivity.idle, 0.0);
      expect(VoiceAvatarActivity.low, 0.0);
      expect(VoiceAvatarActivity.moderate, closeTo(1 / 3, 1e-12));
      expect(VoiceAvatarActivity.high, 1.0);
      expect(VoiceAvatarActivity.moderate, isA<double>());

      expect(VoiceAvatarActivity.fromLevel(0), VoiceAvatarActivity.idle);
      expect(VoiceAvatarActivity.fromLevel(1), VoiceAvatarActivity.low);
      expect(VoiceAvatarActivity.fromLevel(2), VoiceAvatarActivity.moderate);
      expect(VoiceAvatarActivity.fromLevel(3), VoiceAvatarActivity.high);
      expect(VoiceAvatarActivity.fromLevel(-5), VoiceAvatarActivity.idle);
      expect(VoiceAvatarActivity.fromLevel(42), VoiceAvatarActivity.high);
      expect(VoiceAvatarActivity.high.level, 3);
      expect(VoiceAvatarActivity.moderate.level, 2);

      // Kelivo reference: light 4.8s, active 2.4s, intense 1.2s.
      const loopMs = 4800;
      final kelivo = voiceAvatarPlaybackProfile(VoiceAvatarId.kelivo);
      expect(
        loopMs / kelivo.rateAt(VoiceAvatarActivity.low),
        closeTo(4800, 1e-6),
      );
      expect(
        loopMs / kelivo.rateAt(VoiceAvatarActivity.moderate),
        closeTo(2400, 1e-6),
      );
      expect(
        loopMs / kelivo.rateAt(VoiceAvatarActivity.high),
        closeTo(1200, 1e-6),
      );
    });

    test('bands map to lava colors and plasma filament windows', () {
      final lava = VoiceAvatarPlaybackModel(avatar: VoiceAvatarId.lavaLamp);
      lava.applySignal(active: true, activity: VoiceAvatarActivity.low);
      expect(lava.currentBand!.label, 'blue');
      lava.applySignal(active: true, activity: VoiceAvatarActivity.moderate);
      expect(lava.currentBand!.label, 'green');
      lava.applySignal(active: true, activity: VoiceAvatarActivity.high);
      expect(lava.currentBand!.label, 'red');

      final plasma = VoiceAvatarPlaybackModel(
        avatar: VoiceAvatarId.plasmaGlobe,
      );
      plasma.applySignal(active: true, activity: VoiceAvatarActivity.low);
      expect(plasma.currentBand!.label, 'sparse');
      plasma.applySignal(active: true, activity: VoiceAvatarActivity.moderate);
      expect(plasma.currentBand!.label, 'medium');
      plasma.applySignal(active: true, activity: VoiceAvatarActivity.high);
      expect(plasma.currentBand!.label, 'dense');
    });
  });
}
