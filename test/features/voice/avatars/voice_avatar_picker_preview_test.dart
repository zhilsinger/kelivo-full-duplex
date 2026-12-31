import 'dart:ui' as ui;

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _PickerMemoryStorage implements VoiceAvatarSelectionStorage {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

Widget _host(Widget child, {Size size = const Size(411, 822)}) => MediaQuery(
  data: MediaQueryData(size: size),
  child: MaterialApp(home: Scaffold(body: child)),
);

bool _isSelected(WidgetTester tester, String key) {
  final node = tester.getSemantics(find.byKey(ValueKey<String>(key)));
  return node.getSemanticsData().flagsCollection.isSelected ==
      ui.Tristate.isTrue;
}

List<VoiceAvatarView> _avatarViews(WidgetTester tester) =>
    tester.widgetList<VoiceAvatarView>(find.byType(VoiceAvatarView)).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final controller = VisibilityDetectorController.instance;
    final previous = controller.updateInterval;
    controller.updateInterval = Duration.zero;
    addTearDown(() => controller.updateInterval = previous);
  });

  testWidgets('visible picker tiles run live previews and stay selectable', (
    tester,
  ) async {
    final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
    addTearDown(store.dispose);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        _host(
          VoiceAvatarScope(
            store: store,
            child: SingleChildScrollView(
              child: VoiceAvatarPicker(store: store),
            ),
          ),
        ),
      );
      // First frame renders; the VisibilityDetector callback reports visible
      // tiles at the end of the frame, the next frames start their tickers.
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final views = _avatarViews(tester);
      expect(views, isNotEmpty);
      expect(
        views.every((view) => view.active),
        isTrue,
        reason: 'every visible picker tile should animate its live preview',
      );
      expect(
        views.every((view) => view.activity == VoiceAvatarActivity.low),
        isTrue,
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Selection and persistence are unchanged with live previews enabled.
      expect(_isSelected(tester, 'voiceAvatarOption-kelivo'), isTrue);
      await tester.tap(
        find.byKey(const ValueKey<String>('voiceAvatarOption-galaxy')),
      );
      await tester.pump();
      expect(store.selected, VoiceAvatarId.galaxy);
      expect(_isSelected(tester, 'voiceAvatarOption-galaxy'), isTrue);
      expect(_isSelected(tester, 'voiceAvatarOption-kelivo'), isFalse);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'picker previews freeze under reduced motion and disabled tickers',
    (tester) async {
      final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
      addTearDown(store.dispose);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: VoiceAvatarPicker(store: store),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      var views = _avatarViews(tester);
      expect(views, isNotEmpty);
      expect(views.every((view) => !view.active), isTrue);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(
        _host(
          TickerMode(
            enabled: false,
            child: SingleChildScrollView(
              child: VoiceAvatarPicker(store: store),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      views = _avatarViews(tester);
      expect(views, isNotEmpty);
      expect(views.every((view) => !view.active), isTrue);
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(
        _host(
          SingleChildScrollView(
            child: VoiceAvatarPicker(store: store, animatePreviews: false),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      views = _avatarViews(tester);
      expect(views, isNotEmpty);
      expect(views.every((view) => !view.active), isTrue);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('picker previews only animate tiles inside the viewport', (
    tester,
  ) async {
    final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
    addTearDown(store.dispose);

    await tester.pumpWidget(
      _host(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 160,
            child: SingleChildScrollView(
              child: VoiceAvatarPicker(store: store),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    final views = _avatarViews(tester);
    expect(views, hasLength(VoiceAvatarId.values.length));
    final activeCount = views.where((view) => view.active).length;
    expect(activeCount, greaterThan(0));
    expect(activeCount, lessThan(views.length));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
  });

  testWidgets('disposing the picker stops preview tickers without leaks', (
    tester,
  ) async {
    final store = VoiceAvatarStore(storage: _PickerMemoryStorage());
    addTearDown(store.dispose);

    await tester.pumpWidget(
      _host(SingleChildScrollView(child: VoiceAvatarPicker(store: store))),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    await tester.pumpWidget(_host(const SizedBox.shrink()));
    await tester.pump();
    expect(find.byType(VoiceAvatarView), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });
}
