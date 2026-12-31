import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/theme/voice_call_colors.dart';
import 'package:Kelivo/features/voice/widgets/voice_minimized_call_bar.dart';
import 'package:Kelivo/icons/lucide_adapter.dart';
import 'package:Kelivo/shared/widgets/tts_floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

/// Static chat backdrop mirroring the minimized mockup (live chat behind the
/// floating black bar). It is a presentation fixture, not a real chat screen.
Widget _fakeLiveChat() {
  Widget bubble(String text, {required bool mine}) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 18),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? const Color(0xFF1AA3FF) : const Color(0xFFF0F0F2),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 15,
          color: mine ? Colors.white : const Color(0xFF111111),
        ),
      ),
    ),
  );

  return ColoredBox(
    color: const Color(0xFFFFFFFF),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 190),
        bubble('Can you check the status?', mine: true),
        const Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: EdgeInsets.only(right: 22),
            child: Text(
              '8:39 AM',
              style: TextStyle(fontSize: 11, color: Color(0xFF8A8F98)),
            ),
          ),
        ),
        bubble('I’m checking the latest results.', mine: false),
        const Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(left: 22),
            child: Text(
              '8:39 AM',
              style: TextStyle(fontSize: 11, color: Color(0xFF8A8F98)),
            ),
          ),
        ),
        bubble(
          'Still working on it. It’s a longer task than usual, but it’s '
          'progressing well.',
          mine: false,
        ),
        const Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(left: 22),
            child: Text(
              '8:40 AM',
              style: TextStyle(fontSize: 11, color: Color(0xFF8A8F98)),
            ),
          ),
        ),
        _keyed(
          key: const ValueKey('fakeChatMessage'),
          child: bubble('Great, let me know when it’s ready.', mine: true),
        ),
        const Spacer(),
        Container(
          height: 46,
          margin: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: const Color(0xFFE3E5EA)),
          ),
          child: const Row(
            children: [
              Icon(Lucide.Plus, size: 20, color: Color(0xFF111111)),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Message Kelivo',
                  style: TextStyle(fontSize: 15, color: Color(0xFF8A8F98)),
                ),
              ),
              Icon(Lucide.Mic, size: 20, color: Color(0xFF111111)),
            ],
          ),
        ),
      ],
    ),
  );
}

// Tiny helper so the bubble keeps its key outside of the bubble widget itself.
Widget _keyed({required Key key, required Widget child}) =>
    KeyedSubtree(key: key, child: child);

Widget _barSurface({
  required VoiceCallViewState state,
  required VoiceCallBarActions actions,
  required VoiceUiFakeTtsProvider tts,
  VoiceAvatarId avatar = VoiceAvatarId.kelivo,
  VoiceProgressDisplayMode progressMode = VoiceProgressDisplayMode.always,
  int progressDelaySeconds = 5,
  GlobalKey? evidenceKey,
}) {
  final surface = SizedBox(
    width: 411,
    height: 914,
    child: MediaQuery(
      data: const MediaQueryData(
        size: Size(411, 914),
        padding: EdgeInsets.only(top: 49),
        viewPadding: EdgeInsets.only(top: 49),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: _fakeLiveChat()),
          // Same placement as VoiceCallOverlay: 6 dp side insets, top safe
          // area + 8 dp (49 + 8 = 57 dp, matching the mockup).
          Positioned(
            left: 6,
            right: 6,
            top: 57,
            child: VoiceMinimizedCallBar(
              state: state,
              actions: actions,
              avatar: avatar,
              progressMode: progressMode,
              progressDelaySeconds: progressDelaySeconds,
            ),
          ),
        ],
      ),
    ),
  );
  if (evidenceKey == null) return surface;
  return RepaintBoundary(key: evidenceKey, child: surface);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);
  tearDown(() => TtsFloatingPlayer.suppressed.value = false);

  testWidgets(
    'minimized black call bar renders above live chat with the reused player',
    (tester) async {
      // 841x1870 px mockup surface: 411x914 dp at 2.04595 px/dp.
      const ratio = 1870 / 914;
      useVoiceUiViewport(
        tester,
        logicalSize: const Size(411, 914),
        pixelRatio: ratio,
      );
      final evidenceKey = GlobalKey();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = voiceUiState(
        state: VoiceCallState.thinking,
        elapsed: const Duration(minutes: 3, seconds: 5),
        timing: voiceUiMockupTiming(),
        completedTurns: 3,
      );

      await tester.pumpWidget(
        voiceUiHarness(
          tts: tts,
          home: Scaffold(
            body: _barSurface(
              state: state,
              actions: actions.barActions(),
              tts: tts,
              avatar: VoiceAvatarId.kelivo,
              evidenceKey: evidenceKey,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      // Black rounded bar surface (#101010, radius 30).
      final barContainer = tester.widget<Container>(
        find.byKey(const ValueKey('voiceMinimizedBar')),
      );
      final barDecoration = barContainer.decoration! as BoxDecoration;
      expect(barDecoration.color, VoiceCallColors.barBackground);
      expect(barDecoration.color, const Color(0xFF101010));
      expect(barDecoration.borderRadius, BorderRadius.circular(30));

      // Selected avatar replaces the robot; no Lucide.Bot glyph anywhere.
      expect(find.byType(VoiceAvatarView), findsOneWidget);
      expect(
        find.byKey(const ValueKey('voiceAvatarPaint-kelivo')),
        findsOneWidget,
      );
      expect(find.byIcon(Lucide.Bot), findsNothing);

      // Name + `mm:ss • State`.
      expect(find.text('Kelivo'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('voiceBarName'))).data,
        'Kelivo',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('voiceBarState'))).data,
        '03:05 • Working',
      );

      // Six-cell progress + measured estimate inside the bar.
      final cells = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(const ValueKey('voiceLongTaskCells')),
              matching: find.byType(Container),
            ),
          )
          .toList();
      expect(cells, hasLength(6));
      for (var i = 0; i < cells.length; i++) {
        final decoration = cells[i].decoration! as BoxDecoration;
        expect(
          decoration.color,
          i < 4 ? VoiceCallColors.barCellOn : VoiceCallColors.barCellOff,
          reason: 'bar cell $i',
        );
      }
      expect(find.text('EST 12s'), findsOneWidget);

      // Mute / speaker / expand / end circles exist and fire their callbacks.
      for (final key in const [
        'voiceBarMute',
        'voiceBarSpeaker',
        'voiceBarExpand',
        'voiceBarEnd',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      final mute = tester.getRect(find.byKey(const ValueKey('voiceBarMute')));
      final speaker = tester.getRect(
        find.byKey(const ValueKey('voiceBarSpeaker')),
      );
      final expand = tester.getRect(
        find.byKey(const ValueKey('voiceBarExpand')),
      );
      final endButton = tester.getRect(
        find.byKey(const ValueKey('voiceBarEnd')),
      );
      expect(mute.width, closeTo(35, 0.01));
      expect(speaker.width, closeTo(35, 0.01));
      expect(expand.width, closeTo(35, 0.01));
      expect(endButton.width, closeTo(35, 0.01));
      expect(endButton.center.dx, greaterThan(expand.center.dx));
      expect(expand.center.dx, greaterThan(speaker.center.dx));
      expect(speaker.center.dx, greaterThan(mute.center.dx));

      await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
      await tester.tap(find.byKey(const ValueKey('voiceBarSpeaker')));
      await tester.tap(find.byKey(const ValueKey('voiceBarExpand')));
      await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
      await tester.pump();
      expect(actions.mute, 1);
      expect(actions.speaker, 1);
      expect(actions.expand, 1);
      expect(actions.end, 1);

      // Reused TtsFloatingPlayer.embedded (not a fork) with its controls.
      expect(
        find.byWidgetPredicate(
          (widget) => widget is TtsFloatingPlayer && widget.embedded,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        findsOneWidget,
      );
      for (final control in const [
        'ttsControlPlayPause',
        'ttsControlStop',
        'ttsControlRewind',
        'ttsControlReplay',
        'ttsControlSpeed',
        'ttsControlForward',
      ]) {
        expect(find.byKey(ValueKey(control)), findsOneWidget, reason: control);
      }
      await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
      await tester.pump();
      expect(tts.stopCount, 1);
      expect(actions.stopSpeaking, 1);

      // Bar sits at the top, above the live chat content it floats over.
      final barRect = tester.getRect(
        find.byKey(const ValueKey('voiceMinimizedBar')),
      );
      final chatRect = tester.getRect(
        find.byKey(const ValueKey('fakeChatMessage')),
      );
      expect(barRect.left, closeTo(6, 0.01));
      expect(barRect.top, closeTo(57, 0.01));
      expect(barRect.width, closeTo(399, 0.01));
      expect(barRect.top, lessThan(chatRect.top));
      expect(barRect.bottom, lessThan(chatRect.top));
      // Mockup-tuned bar: 115 dp tall (was 122); 399 dp wide.
      expect(barRect.bottom, closeTo(barRect.top + 115, 1));

      // Reused embedded player renders the compact 362 x 35 dp mockup pill
      // (was ~297 x 51; uniform scaling could not match both axes).
      final pillRect = tester.getRect(
        find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
      );
      expect(pillRect.width, closeTo(362, 0.5));
      expect(pillRect.height, closeTo(35, 0.5));
      expect(pillRect.left, closeTo(24.5, 0.5));
      expect(pillRect.right, closeTo(386.5, 0.5));
      expect(pillRect.left, greaterThanOrEqualTo(barRect.left));
      expect(pillRect.right, lessThanOrEqualTo(barRect.right));

      // Progress cells: 6.8 x 8 dp with a 1.8 dp gap (50 dp block), tuned
      // toward the approved ~9.3/1.4/8 spec and the mockup bar footprint.
      final cellsRect = tester.getRect(
        find.byKey(const ValueKey('voiceLongTaskCells')),
      );
      expect(cellsRect.width, closeTo(49.8, 0.05));
      expect(cellsRect.height, closeTo(8, 0.01));
      final cellRects = <Rect>[
        for (final element
            in find
                .descendant(
                  of: find.byKey(const ValueKey('voiceLongTaskCells')),
                  matching: find.byType(DecoratedBox),
                )
                .evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ];
      expect(cellRects, hasLength(6));
      for (var i = 0; i < cellRects.length; i++) {
        expect(cellRects[i].width, closeTo(6.8, 0.01), reason: 'cell $i width');
        expect(cellRects[i].height, closeTo(8, 0.01), reason: 'cell $i height');
        if (i > 0) {
          // Visible cells: 6.8 dp wide with a 1.8 dp gap → 8.6 dp step.
          expect(
            cellRects[i].left - cellRects[i - 1].left,
            closeTo(8.6, 0.01),
            reason: 'cell $i step',
          );
        }
      }

      // Let the real approved avatar GIF decode so the evidence captures the
      // actual avatar artwork (not an empty slot); the frame is frozen at 0
      // because no test frames are pumped inside runAsync.
      await settleRealVoiceAvatarAsset(tester);
      final pngSize = await captureVoiceUiEvidence(
        tester,
        evidenceKey,
        'minimized_bar.png',
        pixelRatio: ratio,
      );
      // 841x1870 px mockup surface (integer rounding may add one row).
      expect(pngSize.width, closeTo(841, 1));
      expect(pngSize.height, closeTo(1870, 1));
    },
  );

  for (final width in const [360.0, 320.0]) {
    testWidgets(
      'minimized bar fits ${width.toInt()} dp width without overflow',
      (tester) async {
        useVoiceUiViewport(tester, logicalSize: Size(width, 640));
        final tts = VoiceUiFakeTtsProvider();
        final actions = VoiceUiActionLog();
        final state = voiceUiState(
          state: VoiceCallState.thinking,
          elapsed: const Duration(minutes: 3, seconds: 5),
          timing: voiceUiMockupTiming(),
          completedTurns: 3,
        );

        await tester.pumpWidget(
          voiceUiHarness(
            tts: tts,
            home: Scaffold(
              body: SizedBox(
                width: width,
                height: 640,
                child: Stack(
                  children: [
                    Positioned(
                      left: 6,
                      right: 6,
                      top: 57,
                      child: VoiceMinimizedCallBar(
                        state: state,
                        actions: actions.barActions(),
                        avatar: VoiceAvatarId.kelivo,
                        progressMode: VoiceProgressDisplayMode.always,
                        progressDelaySeconds: 5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        final bar = tester.getRect(
          find.byKey(const ValueKey('voiceMinimizedBar')),
        );
        expect(bar.left, closeTo(6, 0.01));
        expect(bar.width, closeTo(width - 12, 0.01));
        expect(bar.right, lessThanOrEqualTo(width));
        final pill = tester.getRect(
          find.byKey(const ValueKey('ttsFloatingPlayerSurface')),
        );
        expect(pill.left, greaterThanOrEqualTo(bar.left));
        expect(pill.right, lessThanOrEqualTo(bar.right));
        // FittedBox scales the compact 362 x 35 pill down on narrow phones.
        expect(pill.width, lessThan(362));
        expect(pill.height, lessThan(35));

        await tester.tap(find.byKey(const ValueKey('voiceBarMute')));
        await tester.tap(find.byKey(const ValueKey('voiceBarEnd')));
        await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
        await tester.pump();
        expect(actions.mute, 1);
        expect(actions.end, 1);
        expect(actions.stopSpeaking, 1);
        expect(tts.stopCount, 1);
      },
    );
  }

  testWidgets(
    'minimized bar shows the selected avatar, muted labels and frozen idle avatar',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 914));
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = voiceUiState(
        state: VoiceCallState.paused,
        elapsed: const Duration(seconds: 42),
        isMuted: true,
        isSpeakerMuted: true,
        timing: voiceUiMockupTiming(
          elapsed: const Duration(seconds: 42),
          stateElapsed: const Duration(seconds: 2),
          remainingRange: null,
        ),
      );

      await tester.pumpWidget(
        voiceUiHarness(
          tts: tts,
          home: Scaffold(
            body: _barSurface(
              state: state,
              actions: actions.barActions(),
              tts: tts,
              avatar: VoiceAvatarId.galaxy,
              progressMode: VoiceProgressDisplayMode.afterDelay,
              progressDelaySeconds: 5,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('voiceAvatarPaint-galaxy')),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('voiceBarName'))).data,
        'Galaxy',
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('voiceBarState'))).data,
        '00:42 • Paused',
      );
      // Paused freezes the avatar (active=false).
      final avatar = tester.widget<VoiceAvatarView>(
        find.byType(VoiceAvatarView),
      );
      expect(avatar.active, isFalse);
      expect(avatar.activity, VoiceAvatarActivity.idle);
      // Paused → progress indicator is hidden.
      expect(find.byKey(const ValueKey('voiceLongTaskCells')), findsNothing);

      // Muted + speaker-muted states show unmute / speaker-off affordances.
      expect(find.byTooltip('Unmute'), findsOneWidget);
      expect(find.byTooltip('Speaker on'), findsOneWidget);
      final bar = find.byKey(const ValueKey('voiceMinimizedBar'));
      expect(
        find.descendant(of: bar, matching: find.byIcon(Lucide.Mic)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.byIcon(Lucide.VolumeX)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: bar, matching: find.byIcon(Lucide.MicOff)),
        findsNothing,
      );
    },
  );
}
