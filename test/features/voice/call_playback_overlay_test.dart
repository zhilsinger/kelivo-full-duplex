import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/services/tts/tts_playback_models.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:Kelivo/shared/widgets/tts_floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeTtsProvider extends ChangeNotifier implements TtsProvider {
  _FakeTtsProvider({TtsPlaybackState? state, this.canSaveNetworkAudio = false})
    : _state =
          state ??
          const TtsPlaybackState(
            status: TtsPlaybackStatus.paused,
            position: Duration(seconds: 12),
            duration: Duration(seconds: 48),
            speed: 1.0,
            currentChunkIndex: 0,
            totalChunks: 2,
          );

  int rewindCount = 0;
  int playPauseCount = 0;
  int forwardCount = 0;
  int speedCount = 0;
  int stopCount = 0;
  int replayCount = 0;
  final TtsPlaybackState _state;

  @override
  final bool canSaveNetworkAudio;

  @override
  TtsPlaybackState get playbackState => _state;

  @override
  Future<void> togglePause() async {
    playPauseCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> seekBackward() async {
    rewindCount++;
  }

  @override
  Future<void> seekForward() async {
    forwardCount++;
  }

  @override
  Future<void> cyclePlaybackSpeed() async {
    speedCount++;
  }

  @override
  Future<void> replay() async {
    replayCount++;
  }

  @override
  Future<void> seekTo(Duration position) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrap(Widget child, _FakeTtsProvider tts) {
  return ChangeNotifierProvider<TtsProvider>.value(
    value: tts,
    child: MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  tearDown(() {
    TtsFloatingPlayer.suppressed.value = false;
  });

  testWidgets('embedded player reuses every TtsProvider playback handler', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(420, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final tts = _FakeTtsProvider();
    await tester.pumpWidget(
      _wrap(
        const TtsFloatingPlayer.embedded(autoHide: false, showReplay: true),
        tts,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    for (final key in <String>[
      'ttsControlPlayPause',
      'ttsControlStop',
      'ttsControlRewind',
      'ttsControlReplay',
      'ttsControlSpeed',
      'ttsControlForward',
    ]) {
      expect(find.byKey(ValueKey<String>(key)), findsOneWidget, reason: key);
    }

    await tester.tap(find.byKey(const ValueKey('ttsControlPlayPause')));
    await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
    await tester.tap(find.byKey(const ValueKey('ttsControlRewind')));
    await tester.tap(find.byKey(const ValueKey('ttsControlReplay')));
    await tester.tap(find.byKey(const ValueKey('ttsControlSpeed')));
    await tester.tap(find.byKey(const ValueKey('ttsControlForward')));
    await tester.pump();

    expect(tts.playPauseCount, 1);
    expect(tts.stopCount, 1);
    expect(tts.rewindCount, 1);
    expect(tts.replayCount, 1);
    expect(tts.speedCount, 1);
    expect(tts.forwardCount, 1);
  });

  testWidgets(
    'embedded autoHide overlay hides while idle and shows on playback',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final idle = _FakeTtsProvider(
        state: const TtsPlaybackState(status: TtsPlaybackStatus.idle),
      );
      await tester.pumpWidget(
        _wrap(const TtsFloatingPlayer.embedded(autoHide: true), idle),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('ttsControlPlayPause')), findsNothing);

      final playing = _FakeTtsProvider(
        state: const TtsPlaybackState(
          status: TtsPlaybackStatus.playing,
          position: Duration(seconds: 2),
          duration: Duration(seconds: 10),
        ),
      );
      await tester.pumpWidget(
        _wrap(const TtsFloatingPlayer.embedded(autoHide: true), playing),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ttsControlPlayPause')), findsOneWidget);
      expect(find.byKey(const ValueKey('ttsControlReplay')), findsOneWidget);
    },
  );

  testWidgets(
    'suppressed global player hides while the call host overlays it',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final tts = _FakeTtsProvider();
      await tester.pumpWidget(_wrap(const TtsFloatingPlayer(), tts));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        findsOneWidget,
      );

      TtsFloatingPlayer.suppressed.value = true;
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        findsNothing,
      );

      TtsFloatingPlayer.suppressed.value = false;
      await tester.pump();
      expect(
        find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        findsOneWidget,
      );
    },
  );

  testWidgets('embedded stop invokes TtsProvider then the call stop hook', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(420, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final tts = _FakeTtsProvider();
    final order = <String>[];
    await tester.pumpWidget(
      _wrap(
        TtsFloatingPlayer.embedded(
          autoHide: false,
          showReplay: true,
          onStop: () async {
            order.add('call-stop');
          },
        ),
        tts,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
    await tester.pump();
    expect(tts.stopCount, 1);
    expect(order, <String>['call-stop']);
  });

  testWidgets('embedded stop hook failure does not break provider stop', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(420, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final tts = _FakeTtsProvider();
    await tester.pumpWidget(
      _wrap(
        TtsFloatingPlayer.embedded(
          autoHide: false,
          onStop: () async => throw StateError('bridge cleanup failed'),
        ),
        tts,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
    await tester.pump();
    expect(tts.stopCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('embedded controls stay tappable on a narrow phone overlay', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(280, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final tts = _FakeTtsProvider(canSaveNetworkAudio: true);
    await tester.pumpWidget(
      _wrap(
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: TtsFloatingPlayer.embedded(autoHide: false, showReplay: true),
        ),
        tts,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('ttsControlRewind')));
    await tester.tap(find.byKey(const ValueKey('ttsControlReplay')));
    await tester.tap(find.byKey(const ValueKey('ttsControlForward')));
    await tester.tap(find.byKey(const ValueKey('ttsControlSpeed')));
    await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
    await tester.pump();
    expect(tts.rewindCount, 1);
    expect(tts.replayCount, 1);
    expect(tts.forwardCount, 1);
    expect(tts.speedCount, 1);
    expect(tts.stopCount, 1);
  });
}
