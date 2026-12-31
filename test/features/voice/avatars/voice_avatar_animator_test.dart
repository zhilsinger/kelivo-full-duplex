import 'dart:async';
import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeFrameSource implements VoiceAvatarFrameSource {
  _FakeFrameSource(this.avatar, {this.loadGate, this.loadFailure});

  @override
  final VoiceAvatarId avatar;

  Completer<void>? nextMoveGate;
  Completer<void>? loadGate;
  Completer<void>? loadFailure;

  int _current = -1;
  bool loadCalled = false;
  bool disposed = false;
  final List<int> moveRequests = <int>[];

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
    loadCalled = true;
    if (loadGate != null) await loadGate!.future;
    if (loadFailure != null) {
      await loadFailure!.future;
    }
    if (disposed) return;
    _current = 0;
  }

  @override
  Future<bool> moveToFrame(
    int target, {
    bool Function()? shouldContinue,
  }) async {
    moveRequests.add(target);
    final gate = nextMoveGate;
    if (gate != null) {
      nextMoveGate = null;
      await gate.future;
    }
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

Future<void> _settle() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

VoiceAvatarAnimator _animator(
  _FakeFrameSource source, {
  VoiceAvatarPositionStore? store,
}) => VoiceAvatarAnimator(
  avatar: source.avatar,
  frameSource: source,
  positionStore: store ?? VoiceAvatarPositionStore(),
);

void main() {
  test('start loads frame 0 and advancing presents approved frames', () async {
    final source = _FakeFrameSource(VoiceAvatarId.kelivo);
    final animator = _animator(source);
    addTearDown(animator.dispose);

    expect(animator.isHolding, isTrue);
    await animator.start();
    expect(source.loadCalled, isTrue);
    expect(animator.isReady, isTrue);
    expect(animator.presentedFrameIndex, 0);

    animator.applySignal(active: true, activity: 0.0);
    expect(animator.isHolding, isFalse);
    animator.advance(const Duration(milliseconds: 50));
    await _settle();
    expect(animator.frameIndex, 1);
    expect(animator.presentedFrameIndex, 1);
  });

  test(
    'inactive freezes the presented frame and resumes same position',
    () async {
      final source = _FakeFrameSource(VoiceAvatarId.kelivo);
      final animator = _animator(source);
      addTearDown(animator.dispose);
      await animator.start();
      animator.applySignal(active: true, activity: 0.0);
      animator.advance(const Duration(milliseconds: 150));
      await _settle();
      expect(animator.presentedFrameIndex, 3);

      var notifications = 0;
      animator.addListener(() => notifications++);

      animator.applySignal(active: false, activity: 0.0);
      expect(animator.isHolding, isTrue);
      expect(animator.rate, 0.0);
      animator.advance(const Duration(seconds: 10));
      await _settle();
      expect(animator.presentedFrameIndex, 3);
      expect(animator.frameIndex, 3);
      expect(notifications, 0);
      expect(source.moveRequests.last, 3);

      animator.applySignal(active: true, activity: 0.0);
      animator.advance(const Duration(milliseconds: 50));
      await _settle();
      expect(animator.presentedFrameIndex, 4);
      expect(notifications, 1);
    },
  );

  test(
    'uncertain activity holds the frame until a valid signal returns',
    () async {
      final source = _FakeFrameSource(VoiceAvatarId.kelivo);
      final animator = _animator(source);
      addTearDown(animator.dispose);
      await animator.start();
      animator.applySignal(active: true, activity: 0.0);
      animator.advance(const Duration(milliseconds: 100));
      await _settle();
      expect(animator.presentedFrameIndex, 2);

      for (final bad in <double>[double.nan, double.infinity, -1.0]) {
        animator.applySignal(active: true, activity: bad);
        expect(animator.isHolding, isTrue, reason: '$bad');
        animator.advance(const Duration(seconds: 4));
        await _settle();
        expect(animator.presentedFrameIndex, 2, reason: '$bad');
        expect(animator.frameIndex, 2, reason: '$bad');
      }

      animator.applySignal(active: true, activity: 0.5);
      animator.advance(const Duration(milliseconds: 20)); // 50ms worth at 2.5x
      await _settle();
      expect(animator.presentedFrameIndex, 3);
    },
  );

  test(
    'pending decode is discarded when the avatar freezes mid-frame',
    () async {
      final source = _FakeFrameSource(VoiceAvatarId.kelivo);
      final animator = _animator(source);
      addTearDown(animator.dispose);
      await animator.start();
      animator.applySignal(active: true, activity: 0.0);
      animator.advance(const Duration(milliseconds: 50));
      await _settle();
      expect(animator.presentedFrameIndex, 1);

      final gate = Completer<void>();
      source.nextMoveGate = gate;
      animator.advance(const Duration(milliseconds: 100)); // target frame 3
      await _settle();
      expect(source.moveRequests.last, 3);
      expect(animator.presentedFrameIndex, 1);

      animator.applySignal(active: false, activity: 0.0);
      gate.complete();
      await _settle();
      expect(
        animator.presentedFrameIndex,
        1,
        reason: 'freeze must not swap to the in-flight frame',
      );
      expect(animator.frameIndex, 3);

      animator.applySignal(active: true, activity: 0.0);
      animator.advance(const Duration(milliseconds: 50));
      await _settle();
      expect(animator.presentedFrameIndex, 4);
    },
  );

  test('lava band changes resync the presented frame immediately', () async {
    final source = _FakeFrameSource(VoiceAvatarId.lavaLamp);
    final animator = _animator(source);
    addTearDown(animator.dispose);
    await animator.start();
    animator.applySignal(active: true, activity: 0.05);
    await _settle();
    expect(animator.presentedFrameIndex, 0);
    expect(animator.bandIndex, 0);

    animator.applySignal(active: true, activity: 0.9);
    await _settle();
    expect(animator.bandIndex, 3);
    expect(animator.frameIndex, 70);
    expect(animator.presentedFrameIndex, 70);
  });

  test(
    'position store lets a new mount resume the same frozen frame',
    () async {
      final store = VoiceAvatarPositionStore();
      final firstSource = _FakeFrameSource(VoiceAvatarId.kelivo);
      final first = _animator(firstSource, store: store);
      await first.start();
      first.applySignal(active: true, activity: 0.0);
      first.advance(const Duration(milliseconds: 250));
      await _settle();
      expect(first.presentedFrameIndex, 5);
      first.dispose();
      expect(store.read(VoiceAvatarId.kelivo), isNotNull);

      final secondSource = _FakeFrameSource(VoiceAvatarId.kelivo);
      final second = _animator(secondSource, store: store);
      addTearDown(second.dispose);
      await second.start();
      expect(second.isHolding, isTrue);
      expect(second.frameIndex, 5);
      expect(second.presentedFrameIndex, 5);

      second.applySignal(active: true, activity: 0.0);
      second.advance(const Duration(milliseconds: 50));
      await _settle();
      expect(second.presentedFrameIndex, 6);
    },
  );

  test('start waits for load and positions at the restored frame', () async {
    final store = VoiceAvatarPositionStore()
      ..write(
        VoiceAvatarId.deepseek,
        const VoiceAvatarPlaybackSnapshot(
          loopPositionUs: 700000, // 10 frames at 70ms
          bandIndex: 0,
          bandPhaseFrames: 0,
        ),
      );
    final source = _FakeFrameSource(
      VoiceAvatarId.deepseek,
      loadGate: Completer<void>(),
    );
    final animator = _animator(source, store: store);
    addTearDown(animator.dispose);
    final future = animator.start();
    await _settle();
    expect(source.loadCalled, isTrue);
    expect(source.isReady, isFalse);
    source.loadGate!.complete();
    await future;
    await _settle();
    expect(animator.frameIndex, 10);
    expect(animator.presentedFrameIndex, 10);
  });

  test(
    'load failure is reported and leaves the avatar holding frame 0',
    () async {
      final source = _FakeFrameSource(
        VoiceAvatarId.sun,
        loadFailure: Completer<void>(),
      );
      final animator = _animator(source);
      addTearDown(animator.dispose);
      final future = animator.start();
      source.loadFailure!.completeError(StateError('missing asset'));
      await future;
      expect(animator.loadError, isA<StateError>());
      expect(animator.isReady, isFalse);
      expect(animator.frameIndex, 0);
      animator.applySignal(active: true, activity: 1.0);
      animator.advance(const Duration(seconds: 1));
      await _settle();
      expect(animator.presentedFrameIndex, -1);
    },
  );

  test('dispose saves position once and disposes the frame source', () async {
    final store = VoiceAvatarPositionStore();
    final source = _FakeFrameSource(VoiceAvatarId.coralBlossom);
    final animator = _animator(source, store: store);
    await animator.start();
    animator.applySignal(active: true, activity: 0.0);
    animator.advance(const Duration(milliseconds: 140)); // 2 frames at 70ms
    await _settle();
    animator.dispose();
    expect(source.disposed, isTrue);
    final snapshot = store.read(VoiceAvatarId.coralBlossom);
    expect(snapshot, isNotNull);
    expect(snapshot!.loopPositionUs, closeTo(140000, 1e-6));
  });
}
