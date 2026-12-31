import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _FakeSource implements VoiceAvatarFrameSource {
  _FakeSource(this.avatar);

  @override
  final VoiceAvatarId avatar;

  int _current = -1;
  bool disposed = false;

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
    if (disposed) return false;
    if (shouldContinue != null && !shouldContinue()) return false;
    _current = target;
    return true;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

VoiceAvatarAnimator _fakeAnimator(VoiceAvatarId id) => VoiceAvatarAnimator(
  avatar: id,
  frameSource: _FakeSource(id),
  positionStore: VoiceAvatarPositionStore(),
);

Widget _wrap(Widget child, {bool reduceMotion = false}) => MediaQuery(
  data: MediaQueryData(disableAnimations: reduceMotion),
  child: MaterialApp(
    home: Scaffold(body: Center(child: child)),
  ),
);

class _PickerMemoryStorage implements VoiceAvatarSelectionStorage {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

bool _isSelected(WidgetTester tester, String key) {
  final node = tester.getSemantics(find.byKey(ValueKey<String>(key)));
  return node.getSemanticsData().flagsCollection.isSelected ==
      ui.Tristate.isTrue;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoiceAvatarView dynamics wiring', () {
    testWidgets('robot is absolutely still when idle or inactive', (
      tester,
    ) async {
      final animator = _fakeAnimator(VoiceAvatarId.robot);
      addTearDown(animator.dispose);
      await tester.pumpWidget(
        _wrap(
          VoiceAvatarView(
            avatar: VoiceAvatarId.robot,
            active: false,
            activity: 0.8,
            voiceLevel: 1.0,
            thinkingLevel: VoiceAvatarThinkingLevel.extreme,
            interruptPulse: 1.0,
            size: 96,
            debugAnimator: animator,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('voiceAvatarPaint-robot')),
        findsOneWidget,
      );
      expect(animator.isReady, isTrue);
      expect(animator.isHolding, isTrue);
      expect(animator.modulation.engaged, isFalse);
      expect(animator.modulation.active, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(animator.modulation.elapsedSeconds, 0.0);
    });

    testWidgets('robot animates while active and stops on inactivity', (
      tester,
    ) async {
      final animator = _fakeAnimator(VoiceAvatarId.robot);
      addTearDown(animator.dispose);
      await tester.pumpWidget(
        _wrap(
          VoiceAvatarView(
            avatar: VoiceAvatarId.robot,
            active: true,
            activity: 0.4,
            voiceLevel: 0.7,
            size: 96,
            debugAnimator: animator,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      final elapsed = animator.modulation.elapsedSeconds;
      expect(elapsed, greaterThan(0.2));
      expect(animator.modulation.engaged, isTrue);
      expect(animator.modulation.voiceLevel, 0.7);

      await tester.pumpWidget(
        _wrap(
          VoiceAvatarView(
            avatar: VoiceAvatarId.robot,
            active: false,
            activity: 0.4,
            voiceLevel: 0.7,
            size: 96,
            debugAnimator: animator,
          ),
        ),
      );
      await tester.pump();
      expect(animator.isHolding, isTrue);
      expect(tester.binding.transientCallbackCount, 0);
      final frozen = animator.modulation.elapsedSeconds;
      await tester.pump(const Duration(seconds: 2));
      expect(animator.modulation.elapsedSeconds, frozen);
    });

    testWidgets('dynamics model and convenience overrides reach the animator', (
      tester,
    ) async {
      final animator = _fakeAnimator(VoiceAvatarId.robot);
      addTearDown(animator.dispose);
      const base = VoiceAvatarDynamics(
        voiceLevel: 0.2,
        thinkingLevel: VoiceAvatarThinkingLevel.quick,
      );

      Widget build({
        VoiceAvatarDynamics? dynamics,
        double? voiceLevel,
        VoiceAvatarThinkingLevel? thinkingLevel,
        double? interruptPulse,
      }) => _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.robot,
          active: true,
          activity: 0.2,
          dynamics: dynamics,
          voiceLevel: voiceLevel,
          thinkingLevel: thinkingLevel,
          interruptPulse: interruptPulse,
          size: 80,
          debugAnimator: animator,
        ),
      );

      await tester.pumpWidget(build(dynamics: base));
      await tester.pump();
      expect(animator.dynamics, base);
      expect(animator.modulation.voiceLevel, 0.2);
      expect(animator.modulation.thinkingLevel, VoiceAvatarThinkingLevel.quick);

      await tester.pumpWidget(
        build(
          dynamics: base,
          voiceLevel: 0.9,
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
          interruptPulse: 0.6,
        ),
      );
      await tester.pump();
      expect(
        animator.dynamics,
        const VoiceAvatarDynamics(
          voiceLevel: 0.9,
          thinkingLevel: VoiceAvatarThinkingLevel.extreme,
          interruptPulse: 0.6,
        ),
      );
      expect(animator.modulation.voiceLevel, 0.9);
      expect(
        animator.modulation.thinkingLevel,
        VoiceAvatarThinkingLevel.extreme,
      );
      expect(animator.modulation.interruptEnergy, closeTo(0.6, 1e-9));

      // Overrides alone work against the neutral default dynamics.
      await tester.pumpWidget(
        build(voiceLevel: 0.5, thinkingLevel: VoiceAvatarThinkingLevel.deep),
      );
      await tester.pump();
      expect(animator.dynamics.voiceLevel, 0.5);
      expect(animator.dynamics.thinkingLevel, VoiceAvatarThinkingLevel.deep);
      expect(animator.dynamics.interruptPulse, 0.0);
    });

    testWidgets('an uncertain dynamics override holds the active avatar', (
      tester,
    ) async {
      final animator = _fakeAnimator(VoiceAvatarId.robot);
      addTearDown(animator.dispose);
      await tester.pumpWidget(
        _wrap(
          VoiceAvatarView(
            avatar: VoiceAvatarId.robot,
            active: true,
            activity: 0.5,
            voiceLevel: double.nan,
            size: 80,
            debugAnimator: animator,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(animator.isHolding, isTrue);
      expect(animator.modulation.engaged, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
    });
  });

  group('reduced motion', () {
    testWidgets('never engages or ticks a reduced-motion active avatar', (
      tester,
    ) async {
      for (final id in <VoiceAvatarId>[
        VoiceAvatarId.robot,
        VoiceAvatarId.kelivo,
      ]) {
        final animator = _fakeAnimator(id);
        addTearDown(animator.dispose);
        await tester.pumpWidget(
          _wrap(
            VoiceAvatarView(
              avatar: id,
              active: true,
              activity: 0.8,
              voiceLevel: 0.8,
              thinkingLevel: VoiceAvatarThinkingLevel.deep,
              size: 80,
              debugAnimator: animator,
            ),
            reduceMotion: true,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(animator.isHolding, isTrue, reason: id.name);
        expect(animator.modulation.engaged, isFalse, reason: id.name);
        expect(animator.presentedFrameIndex, 0, reason: id.name);
        expect(tester.binding.transientCallbackCount, 0, reason: id.name);
        await tester.pump(const Duration(seconds: 2));
        expect(animator.presentedFrameIndex, 0, reason: id.name);
        expect(tester.binding.transientCallbackCount, 0, reason: id.name);
      }
    });

    testWidgets('toggling reduced motion freezes and resumes the same frame', (
      tester,
    ) async {
      final animator = _fakeAnimator(VoiceAvatarId.kelivo);
      addTearDown(animator.dispose);
      Widget build({required bool reduceMotion}) => _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.kelivo,
          active: true,
          activity: 0.0,
          size: 80,
          debugAnimator: animator,
        ),
        reduceMotion: reduceMotion,
      );

      await tester.pumpWidget(build(reduceMotion: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      final frame = animator.presentedFrameIndex;
      final elapsed = animator.modulation.elapsedSeconds;
      expect(frame, greaterThan(0));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(build(reduceMotion: true));
      await tester.pump();
      expect(animator.isHolding, isTrue);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(animator.presentedFrameIndex, frame);
      expect(animator.modulation.elapsedSeconds, elapsed);

      await tester.pumpWidget(build(reduceMotion: false));
      await tester.pump();
      expect(animator.isHolding, isFalse);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(animator.presentedFrameIndex, greaterThan(frame));
      expect(animator.modulation.elapsedSeconds, greaterThan(elapsed));
    });
  });

  group('robot picker, selection and persistence', () {
    setUp(() {
      final controller = VisibilityDetectorController.instance;
      final previous = controller.updateInterval;
      controller.updateInterval = Duration.zero;
      addTearDown(() => controller.updateInterval = previous);
    });

    testWidgets('picker exposes ten options including a live robot preview', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final storage = _PickerMemoryStorage();
      final store = VoiceAvatarStore(storage: storage);
      addTearDown(store.dispose);
      try {
        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: VoiceAvatarScope(
                store: store,
                child: VoiceAvatarPicker(store: store),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();

        for (final id in VoiceAvatarId.values) {
          expect(
            find.byKey(ValueKey<String>('voiceAvatarOption-${id.name}')),
            findsOneWidget,
            reason: id.name,
          );
        }
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key! as ValueKey<String>).value.startsWith(
                  'voiceAvatarOption-',
                ),
          ),
          findsNWidgets(10),
        );
        final robotNode = tester.getSemantics(
          find.byKey(const ValueKey<String>('voiceAvatarOption-robot')),
        );
        expect(robotNode.label, contains('Select Robot avatar'));
        expect(find.text('Robot'), findsOneWidget);

        final views = tester
            .widgetList<VoiceAvatarView>(find.byType(VoiceAvatarView))
            .toList();
        expect(views, hasLength(10));
        final robotView = views.singleWhere(
          (view) => view.avatar == VoiceAvatarId.robot,
        );
        expect(robotView.active, isTrue);
        expect(robotView.activity, VoiceAvatarActivity.low);

        await tester.tap(
          find.byKey(const ValueKey<String>('voiceAvatarOption-robot')),
        );
        await tester.pump();
        expect(store.selected, VoiceAvatarId.robot);
        expect(storage.value, 'robot');
        expect(_isSelected(tester, 'voiceAvatarOption-robot'), isTrue);
        expect(_isSelected(tester, 'voiceAvatarOption-kelivo'), isFalse);

        // Disposing the picker stops every preview ticker without leaks.
        await tester.pumpWidget(_wrap(const SizedBox.shrink()));
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('picker freezes the robot preview under reduced motion', (
      tester,
    ) async {
      final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
      addTearDown(store.dispose);
      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(child: VoiceAvatarPicker(store: store)),
          reduceMotion: true,
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      final views = tester
          .widgetList<VoiceAvatarView>(find.byType(VoiceAvatarView))
          .toList();
      expect(views, hasLength(10));
      expect(views.every((view) => !view.active), isTrue);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('robot selection persists and restores from storage', (
      tester,
    ) async {
      final storage = _PickerMemoryStorage();
      final first = VoiceAvatarStore(storage: storage);
      addTearDown(first.dispose);
      expect(first.selected, VoiceAvatarId.kelivo);
      await first.select(VoiceAvatarId.robot);
      expect(storage.value, 'robot');
      expect(VoiceAvatarId.robot.storageName, 'robot');
      expect(VoiceAvatarId.robot.displayName, 'Robot');
      expect(VoiceAvatarId.fromStorage('robot'), VoiceAvatarId.robot);
      expect(tryParseVoiceAvatarId('robot'), VoiceAvatarId.robot);
      expect(tryParseVoiceAvatarId('Robot'), VoiceAvatarId.robot);

      final restored = VoiceAvatarStore(storage: storage);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.selected, VoiceAvatarId.robot);
      expect(restored.isLoaded, isTrue);
    });
  });
}
