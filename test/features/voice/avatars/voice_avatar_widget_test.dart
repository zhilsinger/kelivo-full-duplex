import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _WidgetFakeSource implements VoiceAvatarFrameSource {
  _WidgetFakeSource(this.avatar);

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
  frameSource: _WidgetFakeSource(id),
  positionStore: VoiceAvatarPositionStore(),
);

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('every avatar occupies the same matched square footprint', (
    tester,
  ) async {
    for (final id in VoiceAvatarId.values) {
      final animator = _fakeAnimator(id);
      addTearDown(animator.dispose);
      await tester.pumpWidget(
        _wrap(
          VoiceAvatarView(
            avatar: id,
            active: false,
            size: 100,
            debugAnimator: animator,
          ),
        ),
      );
      await tester.pump();
      final size = tester.getSize(find.byType(VoiceAvatarView));
      expect(size, const Size(100, 100), reason: id.name);
    }
  });

  testWidgets('null size uses a square footprint inside constraints', (
    tester,
  ) async {
    for (final id in <VoiceAvatarId>[
      VoiceAvatarId.earth,
      VoiceAvatarId.lavaLamp,
    ]) {
      final animator = _fakeAnimator(id);
      addTearDown(animator.dispose);
      await tester.pumpWidget(
        _wrap(
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120, maxHeight: 120),
            child: VoiceAvatarView(
              avatar: id,
              active: false,
              debugAnimator: animator,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        tester.getSize(find.byType(VoiceAvatarView)),
        const Size(120, 120),
        reason: id.name,
      );
    }
  });

  testWidgets('changing avatar swaps footprint and animator', (tester) async {
    final kelivo = _fakeAnimator(VoiceAvatarId.kelivo);
    final lava = _fakeAnimator(VoiceAvatarId.lavaLamp);
    addTearDown(kelivo.dispose);
    addTearDown(lava.dispose);

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.kelivo,
          active: false,
          size: 100,
          debugAnimator: kelivo,
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(VoiceAvatarView)), const Size(100, 100));

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.lavaLamp,
          active: false,
          size: 100,
          debugAnimator: lava,
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(VoiceAvatarView)), const Size(100, 100));
    expect(lava.isReady, isTrue);
  });

  testWidgets('border radius clips only when requested', (tester) async {
    final animator = _fakeAnimator(VoiceAvatarId.kelivo);
    addTearDown(animator.dispose);
    Widget build({BorderRadius? radius}) => _wrap(
      VoiceAvatarView(
        avatar: VoiceAvatarId.kelivo,
        active: false,
        size: 80,
        borderRadius: radius,
        debugAnimator: animator,
      ),
    );

    await tester.pumpWidget(build());
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(VoiceAvatarView),
        matching: find.byType(ClipRRect),
      ),
      findsNothing,
    );

    await tester.pumpWidget(build(radius: BorderRadius.circular(16)));
    await tester.pump();
    final clip = tester.widget<ClipRRect>(
      find.descendant(
        of: find.byType(VoiceAvatarView),
        matching: find.byType(ClipRRect),
      ),
    );
    expect(clip.borderRadius, BorderRadius.circular(16));
  });

  testWidgets('VoiceAvatarActivity bands work through the double API', (
    tester,
  ) async {
    final animator = _fakeAnimator(VoiceAvatarId.kelivo);
    addTearDown(animator.dispose);
    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.kelivo,
          active: true,
          activity: VoiceAvatarActivity.moderate,
          size: 36,
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    expect(animator.intensity, closeTo(1 / 3, 1e-12));
    expect(animator.rate, closeTo(2.0, 1e-9));
    expect(tester.getSize(find.byType(VoiceAvatarView)), const Size(36, 36));

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.kelivo,
          active: true,
          activity: VoiceAvatarActivity.high,
          size: 36,
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    expect(animator.intensity, 1.0);
    expect(animator.rate, 4.0);

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.kelivo,
          active: false,
          activity: VoiceAvatarActivity.idle,
          size: 36,
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    expect(animator.isHolding, isTrue);
  });

  testWidgets('semantics expose the avatar name or custom label', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final animator = _fakeAnimator(VoiceAvatarId.deepseek);
    addTearDown(animator.dispose);

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.deepseek,
          active: false,
          size: 64,
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    expect(find.bySemanticsLabel('DeepSeek voice avatar'), findsOneWidget);

    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.deepseek,
          active: false,
          size: 64,
          semanticsLabel: 'Assistant is thinking',
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    expect(find.bySemanticsLabel('Assistant is thinking'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('active animation advances and inactive freezes the frame', (
    tester,
  ) async {
    final animator = _fakeAnimator(VoiceAvatarId.kelivo);
    addTearDown(animator.dispose);
    Widget build({required bool active, double activity = 0.0}) => _wrap(
      VoiceAvatarView(
        avatar: VoiceAvatarId.kelivo,
        active: active,
        activity: activity,
        size: 80,
        debugAnimator: animator,
      ),
    );

    await tester.pumpWidget(build(active: true));
    await tester.pump();
    expect(animator.isReady, isTrue);
    await tester.pump(const Duration(milliseconds: 16)); // ticker origin
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump();
    expect(animator.presentedFrameIndex, greaterThan(0));
    final frozenFrame = animator.presentedFrameIndex;

    await tester.pumpWidget(build(active: false));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(animator.presentedFrameIndex, frozenFrame);
    expect(animator.isHolding, isTrue);

    await tester.pumpWidget(build(active: true));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(animator.presentedFrameIndex, greaterThan(frozenFrame));
  });

  testWidgets('uncertain activity never starts the animation', (tester) async {
    final animator = _fakeAnimator(VoiceAvatarId.earth);
    addTearDown(animator.dispose);
    await tester.pumpWidget(
      _wrap(
        VoiceAvatarView(
          avatar: VoiceAvatarId.earth,
          active: true,
          activity: double.nan,
          size: 80,
          debugAnimator: animator,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(animator.isHolding, isTrue);
    expect(animator.presentedFrameIndex, 0);
  });

  testWidgets('picker selects through the shared store and persists', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
    addTearDown(store.dispose);

    await tester.pumpWidget(
      VoiceAvatarScope(
        store: store,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VoiceAvatarPicker(
                debugThumbnailBuilder: (spec) =>
                    SizedBox(width: 56, height: 56, child: Text(spec.id.name)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(_isSelected(tester, 'voiceAvatarOption-kelivo'), isTrue);

    await tester.tap(
      find.byKey(const ValueKey<String>('voiceAvatarOption-galaxy')),
    );
    await tester.pump();
    expect(store.selected, VoiceAvatarId.galaxy);
    expect(_isSelected(tester, 'voiceAvatarOption-galaxy'), isTrue);
    expect(_isSelected(tester, 'voiceAvatarOption-kelivo'), isFalse);
    handle.dispose();
  });

  testWidgets('picker notifies an external selection callback', (tester) async {
    final selected = <VoiceAvatarId>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: VoiceAvatarPicker(
              selected: VoiceAvatarId.kelivo,
              onSelected: selected.add,
              debugThumbnailBuilder: (spec) =>
                  SizedBox(width: 56, height: 56, child: Text(spec.id.name)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('voiceAvatarOption-sun')),
    );
    await tester.pump();
    expect(selected, <VoiceAvatarId>[VoiceAvatarId.sun]);
  });
}

bool _isSelected(WidgetTester tester, String key) {
  final node = tester.getSemantics(find.byKey(ValueKey<String>(key)));
  return node.getSemanticsData().flagsCollection.isSelected ==
      ui.Tristate.isTrue;
}

class _PickerMemoryStorage implements VoiceAvatarSelectionStorage {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}
