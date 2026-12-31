import 'dart:async';

import 'package:Kelivo/features/voice/avatars/voice_avatars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _DelayedStorage implements VoiceAvatarSelectionStorage {
  final Completer<String?> _read = Completer<String?>();
  String? value;

  void complete(String? stored) => _read.complete(stored);

  @override
  Future<String?> read() => _read.future;

  @override
  Future<void> write(String value) async {
    this.value = value;
  }
}

class _MemoryStorage implements VoiceAvatarSelectionStorage {
  _MemoryStorage({this.value});

  String? value;
  int reads = 0;
  int writes = 0;
  bool failRead = false;
  bool failWrite = false;

  @override
  Future<String?> read() async {
    reads++;
    if (failRead) throw StateError('read failed');
    return value;
  }

  @override
  Future<void> write(String value) async {
    writes++;
    if (failWrite) throw StateError('write failed');
    this.value = value;
  }
}

void main() {
  group('VoiceAvatarStore', () {
    test('defaults to Kelivo before and after an empty load', () async {
      final storage = _MemoryStorage();
      final store = VoiceAvatarStore(storage: storage);
      addTearDown(store.dispose);
      expect(store.selected, VoiceAvatarId.kelivo);
      expect(store.isLoaded, isFalse);

      var notifications = 0;
      store.addListener(() => notifications++);
      await store.load();
      expect(store.selected, VoiceAvatarId.kelivo);
      expect(store.isLoaded, isTrue);
      expect(notifications, 0);
      expect(storage.reads, 1);
    });

    test('loads a persisted selection and notifies once', () async {
      final storage = _MemoryStorage(value: 'galaxy');
      final store = VoiceAvatarStore(storage: storage);
      addTearDown(store.dispose);
      var notifications = 0;
      store.addListener(() => notifications++);
      await store.load();
      expect(store.selected, VoiceAvatarId.galaxy);
      expect(notifications, 1);
      await store.load();
      expect(storage.reads, 1, reason: 'load is cached');
    });

    test('unrecognized persisted values fall back to Kelivo', () async {
      for (final raw in <String>['bogus', '', 'LAVENDER_LOTUS']) {
        final store = VoiceAvatarStore(storage: _MemoryStorage(value: raw));
        addTearDown(store.dispose);
        await store.load();
        expect(store.selected, VoiceAvatarId.kelivo, reason: raw);
      }
    });

    test('select updates, notifies, and persists the enum name', () async {
      final storage = _MemoryStorage();
      final store = VoiceAvatarStore(storage: storage);
      addTearDown(store.dispose);
      var notifications = 0;
      store.addListener(() => notifications++);

      await store.select(VoiceAvatarId.lavaLamp);
      expect(store.selected, VoiceAvatarId.lavaLamp);
      expect(store.isLoaded, isTrue);
      expect(storage.value, 'lavaLamp');
      expect(notifications, 1);

      await store.select(VoiceAvatarId.lavaLamp);
      expect(notifications, 1, reason: 'same selection does not notify');
      expect(storage.value, 'lavaLamp');
    });

    test(
      'selection made while load is in flight wins over stored state',
      () async {
        final storage = _DelayedStorage();
        final store = VoiceAvatarStore(storage: storage);
        addTearDown(store.dispose);
        final loading = store.load();
        await store.select(VoiceAvatarId.sun);
        storage.complete('galaxy');
        await loading;
        expect(store.selected, VoiceAvatarId.sun);
        expect(storage.value, 'sun');
      },
    );

    test('storage failures degrade gracefully', () async {
      final readFailure = _MemoryStorage()..failRead = true;
      final store = VoiceAvatarStore(storage: readFailure);
      addTearDown(store.dispose);
      await store.load();
      expect(store.selected, VoiceAvatarId.kelivo);
      expect(store.isLoaded, isTrue);

      final writeFailure = _MemoryStorage()..failWrite = true;
      final store2 = VoiceAvatarStore(storage: writeFailure);
      addTearDown(store2.dispose);
      await store2.select(VoiceAvatarId.sun);
      expect(store2.selected, VoiceAvatarId.sun);
    });

    test('tryParseVoiceAvatarId accepts names and display names only', () {
      for (final id in VoiceAvatarId.values) {
        expect(tryParseVoiceAvatarId(id.name), id);
      }
      expect(tryParseVoiceAvatarId('Kelivo'), VoiceAvatarId.kelivo);
      expect(
        tryParseVoiceAvatarId('lavender lotus'),
        VoiceAvatarId.lavenderLotus,
      );
      expect(tryParseVoiceAvatarId('Plasma Globe'), VoiceAvatarId.plasmaGlobe);
      expect(tryParseVoiceAvatarId(null), isNull);
      expect(tryParseVoiceAvatarId(''), isNull);
      expect(tryParseVoiceAvatarId('unknown'), isNull);
    });
  });

  group('VoiceAvatarScope', () {
    testWidgets('rebuilds dependents when the shared selection changes', (
      tester,
    ) async {
      final store = VoiceAvatarStore(storage: _MemoryStorage());
      addTearDown(store.dispose);
      await tester.pumpWidget(
        VoiceAvatarScope(
          store: store,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  final selected = VoiceAvatarScope.of(context).selected;
                  return Text('selected:${selected.name}');
                },
              ),
            ),
          ),
        ),
      );
      expect(find.text('selected:kelivo'), findsOneWidget);

      await store.select(VoiceAvatarId.earth);
      await tester.pump();
      expect(find.text('selected:earth'), findsOneWidget);
    });

    testWidgets('full-screen and minimized layouts share one selected avatar', (
      tester,
    ) async {
      final store = VoiceAvatarStore(storage: _MemoryStorage());
      addTearDown(store.dispose);
      Widget layout(String label) => Builder(
        builder: (context) =>
            Text('$label:${VoiceAvatarScope.of(context).selected.name}'),
      );

      await tester.pumpWidget(
        VoiceAvatarScope(
          store: store,
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: <Widget>[layout('full'), layout('minimized')],
              ),
            ),
          ),
        ),
      );
      expect(find.text('full:kelivo'), findsOneWidget);
      expect(find.text('minimized:kelivo'), findsOneWidget);

      await store.select(VoiceAvatarId.lavaLamp);
      await tester.pump();
      expect(find.text('full:lavaLamp'), findsOneWidget);
      expect(find.text('minimized:lavaLamp'), findsOneWidget);
    });

    testWidgets('of() reports a clear error without a scope', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              expect(VoiceAvatarScope.maybeOf(context), isNull);
              expect(
                () => VoiceAvatarScope.of(context),
                throwsA(isA<FlutterError>()),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    });
  });
}
