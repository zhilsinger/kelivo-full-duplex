import 'dart:typed_data';

import 'package:Kelivo/core/services/voice/voice_visual_signal.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClock {
  _FakeClock([DateTime? start])
    : now = start ?? DateTime(2026, 12, 30, 20, 0, 0);

  DateTime now;

  DateTime call() => now;

  void advance(Duration duration) {
    now = now.add(duration);
  }
}

const _quietConfig = VoiceVisualSignalConfig(
  // Manual ticks only: no periodic timer interferes with deterministic steps.
  tickInterval: Duration(hours: 1),
  levelHoldTimeout: Duration(milliseconds: 300),
  micAttackTau: Duration(milliseconds: 40),
  micReleaseTau: Duration(milliseconds: 180),
  assistantAttackTau: Duration(milliseconds: 90),
  assistantReleaseTau: Duration(milliseconds: 220),
  toolActivityWindow: Duration(seconds: 20),
);

VoiceVisualSignal _activeSignal({
  VoiceVisualPhase phase = VoiceVisualPhase.listening,
  double micLevel = 0,
  double assistantLevel = 0,
  bool micLevelCertain = false,
  bool assistantLevelCertain = false,
  VoiceThinkingLevel thinkingLevel = VoiceThinkingLevel.none,
  int interruptPulse = 0,
}) {
  return VoiceVisualSignal(
    phase: phase,
    micLevel: micLevel,
    assistantLevel: assistantLevel,
    micLevelCertain: micLevelCertain,
    assistantLevelCertain: assistantLevelCertain,
    thinkingLevel: thinkingLevel,
    interruptPulse: interruptPulse,
  );
}

Uint8List _constantPcm16(int amplitude, {int samples = 160}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < samples; i++) {
    data.setInt16(i * 2, amplitude, Endian.little);
  }
  return bytes;
}

void main() {
  group('VoiceThinkingLevelPolicy', () {
    test('non-working states always resolve to none', () {
      expect(
        VoiceThinkingLevelPolicy.resolve(
          const VoiceThinkingInput(working: false, toolCalls: 9),
          toolActivityActive: true,
        ),
        VoiceThinkingLevel.none,
      );
    });

    test('quick, deep and extreme derive from verified inputs only', () {
      VoiceThinkingLevel resolve(
        VoiceThinkingInput input, {
        bool toolActivityActive = false,
      }) => VoiceThinkingLevelPolicy.resolve(
        input,
        toolActivityActive: toolActivityActive,
      );

      // Working with no verified evidence: quick.
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            workingElapsed: Duration(seconds: 3),
          ),
        ),
        VoiceThinkingLevel.quick,
      );
      // Elapsed thresholds.
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            workingElapsed: Duration(seconds: 4),
          ),
        ),
        VoiceThinkingLevel.deep,
      );
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            workingElapsed: Duration(seconds: 19),
          ),
        ),
        VoiceThinkingLevel.deep,
      );
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            workingElapsed: Duration(seconds: 20),
          ),
        ),
        VoiceThinkingLevel.extreme,
      );
      // Reasoning active -> deep; long reasoning -> extreme.
      expect(
        resolve(const VoiceThinkingInput(working: true, reasoningActive: true)),
        VoiceThinkingLevel.deep,
      );
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            reasoningActive: true,
            reasoningElapsed: Duration(seconds: 8),
          ),
        ),
        VoiceThinkingLevel.extreme,
      );
      // Tool calls -> deep; multi-step -> extreme.
      expect(
        resolve(const VoiceThinkingInput(working: true, toolCalls: 1)),
        VoiceThinkingLevel.deep,
      );
      expect(
        resolve(const VoiceThinkingInput(working: true, toolCalls: 2)),
        VoiceThinkingLevel.extreme,
      );
      expect(
        resolve(
          const VoiceThinkingInput(
            working: true,
            toolCalls: 1,
            workingElapsed: Duration(seconds: 8),
          ),
        ),
        VoiceThinkingLevel.extreme,
      );
      // Allowlisted tool activity alone counts as deep.
      expect(
        resolve(
          const VoiceThinkingInput(working: true),
          toolActivityActive: true,
        ),
        VoiceThinkingLevel.deep,
      );
    });

    test('negative durations and counts are clamped, not trusted', () {
      final level = VoiceThinkingLevelPolicy.resolve(
        const VoiceThinkingInput(
          working: true,
          reasoningElapsed: Duration(seconds: -30),
          workingElapsed: Duration(seconds: -5),
          toolCalls: -4,
        ),
        toolActivityActive: false,
      );
      expect(level, VoiceThinkingLevel.quick);
    });
  });

  group('VoiceVisualSignalController levels', () {
    test('silent baseline is calm and idle ignores stray samples', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);

      expect(controller.value, const VoiceVisualSignal.silent());
      expect(controller.value.idle, isTrue);
      expect(controller.value.active, isFalse);
      expect(controller.value.micLevel, 0);
      expect(controller.value.assistantLevel, 0);

      controller.setMicLevel(0.9);
      controller.setAssistantLevel(0.9);
      expect(controller.value, const VoiceVisualSignal.silent());
    });

    test('mic primes on first verified sample then smooths and holds', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.listening);

      controller.setMicLevel(0.6);
      expect(controller.value.micLevel, closeTo(0.6, 1e-9));
      expect(controller.value.micLevelCertain, isTrue);
      expect(controller.value.phase, VoiceVisualPhase.listening);
      expect(controller.value.active, isTrue);

      // A subsequent verified sample updates the target only; the published
      // value is smoothed/throttled by the controller tick.
      clock.advance(const Duration(milliseconds: 100));
      controller.setMicLevel(0.9);
      expect(controller.value.micLevel, closeTo(0.6, 1e-9));
      expect(controller.value.micLevelCertain, isTrue);
      controller.debugStep();
      final mid = controller.value.micLevel;
      expect(mid, greaterThan(0.6));
      expect(mid, lessThan(0.9));

      // Missing samples hold through the hold window, then decay to calm.
      clock.advance(const Duration(milliseconds: 320));
      controller.debugStep();
      expect(controller.value.micLevelCertain, isFalse);
      expect(controller.value.micLevel, greaterThan(0));
      expect(controller.value.micLevel, lessThan(mid));
      for (var i = 0; i < 60; i++) {
        clock.advance(const Duration(milliseconds: 50));
        controller.debugStep();
      }
      expect(controller.value.micLevel, 0);
      expect(controller.value.phase, VoiceVisualPhase.listening);
    });

    test('invalid samples are ignored and do not refresh the hold timer', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.listening);
      controller.setMicLevel(0.7);
      clock.advance(const Duration(milliseconds: 250));

      controller.setMicLevel(double.nan);
      controller.setMicLevel(double.infinity);
      controller.setMicLevel(-0.4);
      controller.setAssistantLevel(double.nan);
      controller.setAssistantLevel(-1);
      expect(controller.value.micLevel, closeTo(0.7, 1e-9));
      expect(controller.value.micLevelCertain, isTrue);

      clock.advance(const Duration(milliseconds: 60));
      controller.debugStep();
      // Hold timer expired at 300 ms from the real sample, not from the
      // ignored invalid samples.
      expect(controller.value.micLevelCertain, isFalse);
    });

    test('assistant level is independent and smoother than mic attack', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.speaking);
      controller.setAssistantLevel(0.5);
      expect(controller.value.assistantLevel, closeTo(0.5, 1e-9));
      expect(controller.value.assistantLevelCertain, isTrue);
      expect(controller.value.micLevel, 0);
      expect(controller.value.micLevelCertain, isFalse);

      // Jump from 0 when already observed within the hold window, using
      // identical timing for both sources.
      final micClock = _FakeClock();
      final micController = VoiceVisualSignalController(
        config: _quietConfig,
        clock: micClock.call,
      );
      addTearDown(micController.dispose);
      micController.setEnginePhase(VoiceVisualPhase.listening);
      micController.setMicLevel(0);
      micClock.advance(const Duration(milliseconds: 40));
      micController.setMicLevel(0.8);
      micClock.advance(const Duration(milliseconds: 90));
      micController.debugStep();

      final assistantClock = _FakeClock();
      final assistantController = VoiceVisualSignalController(
        config: _quietConfig,
        clock: assistantClock.call,
      );
      addTearDown(assistantController.dispose);
      assistantController.setEnginePhase(VoiceVisualPhase.speaking);
      assistantController.setAssistantLevel(0);
      assistantClock.advance(const Duration(milliseconds: 40));
      assistantController.setAssistantLevel(0.8);
      assistantClock.advance(const Duration(milliseconds: 90));
      assistantController.debugStep();

      expect(micController.value.micLevel, greaterThan(0));
      expect(assistantController.value.assistantLevel, greaterThan(0));
      // Same step: mic attack tau 40 ms is faster than assistant 90 ms.
      expect(
        micController.value.micLevel,
        greaterThan(assistantController.value.assistantLevel),
      );
    });

    test('pcm16Level mirrors the bridge scale and clamps to 0..1', () {
      expect(VoiceVisualSignalController.pcm16Level(Uint8List(0)), 0);
      expect(VoiceVisualSignalController.pcm16Level(Uint8List(320)), 0);
      // 3277 / 32768 * 10 == 1.0 -> clamped.
      expect(
        VoiceVisualSignalController.pcm16Level(_constantPcm16(3277)),
        closeTo(1.0, 1e-9),
      );
      // 3276 / 32768 * 10 ≈ 0.9997.
      expect(
        VoiceVisualSignalController.pcm16Level(_constantPcm16(3276)),
        closeTo(0.9997, 0.001),
      );
      // 655 / 32768 * 10 = 0.2 (both signs squared).
      expect(
        VoiceVisualSignalController.pcm16Level(_constantPcm16(-655)),
        closeTo(0.2, 0.001),
      );
      // Odd trailing byte is ignored; a single full-scale sample is 1.0.
      expect(
        VoiceVisualSignalController.pcm16Level(
          Uint8List.fromList(<int>[0xFF, 0x7F, 0x00]),
        ),
        closeTo(1.0, 1e-9),
      );
    });

    test('interruption pulses emit immediately and bypass smoothing', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.speaking);
      controller.setAssistantLevel(0.4);

      final values = <VoiceVisualSignal>[];
      controller.addListener(() => values.add(controller.value));

      controller.pulseInterrupt();
      expect(controller.value.interruptPulse, 1);
      expect(controller.value.assistantLevel, closeTo(0.4, 1e-9));
      expect(values, hasLength(1));
      expect(values.single.interruptPulse, 1);

      controller.pulseInterrupt();
      expect(controller.value.interruptPulse, 2);
      expect(values, hasLength(2));
    });

    test('pause overrides engine phase and holds calm until resumed', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.listening);
      controller.setMicLevel(0.6);
      expect(controller.value.phase, VoiceVisualPhase.listening);

      controller.setPaused(true);
      expect(controller.value.phase, VoiceVisualPhase.paused);
      expect(controller.value.paused, isTrue);
      expect(controller.value.active, isFalse);
      // Samples during pause are ignored; the held level eases to zero.
      controller.setMicLevel(0.9);
      expect(controller.value.micLevel, closeTo(0.6, 1e-9));
      for (var i = 0; i < 40; i++) {
        clock.advance(const Duration(milliseconds: 50));
        controller.debugStep();
      }
      expect(controller.value.micLevel, 0);

      controller.setPaused(false);
      expect(controller.value.phase, VoiceVisualPhase.listening);
      expect(controller.value.active, isTrue);
    });

    test('engine idle phase releases pause override', () {
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: _FakeClock().call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.listening);
      controller.setPaused(true);
      controller.setEnginePhase(VoiceVisualPhase.idle);
      expect(controller.value.phase, VoiceVisualPhase.idle);
      expect(controller.value.paused, isFalse);
    });
  });

  group('VoiceVisualSignalController thinking and reset', () {
    test('thinking depth only derives while the engine phase is thinking', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);

      controller.setEnginePhase(VoiceVisualPhase.listening);
      controller.updateThinking(
        const VoiceThinkingInput(
          working: true,
          reasoningActive: true,
          toolCalls: 2,
        ),
      );
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.none);

      controller.setEnginePhase(VoiceVisualPhase.thinking);
      controller.updateThinking(const VoiceThinkingInput(working: true));
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.quick);

      controller.updateThinking(
        const VoiceThinkingInput(working: true, reasoningActive: true),
      );
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.deep);

      controller.updateThinking(
        const VoiceThinkingInput(working: true, toolCalls: 2),
      );
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.extreme);

      // Leaving thinking clears the bucket: no fabricated depth elsewhere.
      controller.setEnginePhase(VoiceVisualPhase.speaking);
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.none);
      expect(controller.value.speaking, isTrue);
    });

    test('only allowlisted tool activity boosts thinking depth', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.thinking);
      controller.updateThinking(const VoiceThinkingInput(working: true));
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.quick);

      controller.noteToolActivity('secret_raw_tool_argument');
      controller.updateThinking(const VoiceThinkingInput(working: true));
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.quick);

      controller.noteToolActivity('calling_tool');
      controller.updateThinking(const VoiceThinkingInput(working: true));
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.deep);

      // Recency window expires.
      clock.advance(const Duration(seconds: 21));
      controller.updateThinking(const VoiceThinkingInput(working: true));
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.quick);
    });

    test('reset returns the silent baseline and clears depth/pulse', () {
      final clock = _FakeClock();
      final controller = VoiceVisualSignalController(
        config: _quietConfig,
        clock: clock.call,
      );
      addTearDown(controller.dispose);
      controller.setEnginePhase(VoiceVisualPhase.thinking);
      controller.updateThinking(
        const VoiceThinkingInput(working: true, toolCalls: 2),
      );
      controller.setMicLevel(0.5);
      controller.pulseInterrupt();
      expect(controller.value, isNot(const VoiceVisualSignal.silent()));

      controller.reset();
      expect(controller.value, const VoiceVisualSignal.silent());
      expect(controller.value.thinkingLevel, VoiceThinkingLevel.none);
      expect(controller.value.interruptPulse, 0);
    });

    test('dispose cancels the smoothing ticker and ignores later calls', () {
      fakeAsync((async) {
        final controller = VoiceVisualSignalController();
        controller.setEnginePhase(VoiceVisualPhase.listening);
        controller.setMicLevel(0.5);
        expect(async.pendingTimers, isNotEmpty);
        controller.dispose();
        expect(async.pendingTimers, isEmpty);

        // Late calls after dispose are ignored instead of throwing.
        controller.setMicLevel(0.9);
        controller.setEnginePhase(VoiceVisualPhase.speaking);
        controller.pulseInterrupt();
      });
    });

    test('ticker settles and stops once the level decays', () {
      fakeAsync((async) {
        final controller = VoiceVisualSignalController(
          config: const VoiceVisualSignalConfig(),
          clock: () => DateTime(2026, 1, 1).add(async.elapsed),
        );
        controller.setEnginePhase(VoiceVisualPhase.listening);
        controller.setMicLevel(0.4);
        expect(async.pendingTimers, isNotEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(controller.value.micLevel, 0);
        expect(controller.value.micLevelCertain, isFalse);
        expect(async.pendingTimers, isEmpty);
        controller.dispose();
      });
    });
  });

  group('VoiceVisualSignal value helpers', () {
    test('phase helpers cover active/idle/paused semantics', () {
      expect(const VoiceVisualSignal.silent().active, isFalse);
      expect(_activeSignal(phase: VoiceVisualPhase.starting).active, isTrue);
      expect(_activeSignal(phase: VoiceVisualPhase.paused).active, isFalse);
      expect(_activeSignal(phase: VoiceVisualPhase.error).active, isFalse);
      expect(_activeSignal(phase: VoiceVisualPhase.thinking).working, isTrue);
      expect(_activeSignal(phase: VoiceVisualPhase.speaking).working, isTrue);
      expect(_activeSignal(phase: VoiceVisualPhase.listening).working, isFalse);
    });

    test('copyWith, equality and toString expose the verified fields', () {
      final base = _activeSignal(micLevel: 0.2);
      final next = base.copyWith(
        phase: VoiceVisualPhase.speaking,
        assistantLevel: 0.3,
        assistantLevelCertain: true,
        thinkingLevel: VoiceThinkingLevel.deep,
        interruptPulse: 4,
      );
      expect(next.phase, VoiceVisualPhase.speaking);
      expect(next.micLevel, 0.2);
      expect(next.assistantLevel, 0.3);
      expect(next.thinkingLevel, VoiceThinkingLevel.deep);
      expect(next.interruptPulse, 4);
      expect(next == base, isFalse);
      expect(next == next.copyWith(), isTrue);
      expect(next.hashCode, next.copyWith().hashCode);
      expect(next.toString(), contains('phase: speaking'));
      expect(next.toString(), contains('thinking: deep'));
    });
  });
}
