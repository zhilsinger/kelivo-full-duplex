import 'dart:ui' as ui;

import 'package:Kelivo/core/services/voice/voice_progress_settings.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:Kelivo/features/voice/models/voice_call_view_state.dart';
import 'package:Kelivo/features/voice/widgets/voice_call_body.dart';
import 'package:Kelivo/features/voice/theme/voice_call_colors.dart';
import 'package:Kelivo/features/voice/widgets/voice_call_card.dart';
import 'package:Kelivo/shared/widgets/tts_floating_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

VoiceCallViewState _richCallState() => voiceUiState(
  state: VoiceCallState.thinking,
  elapsed: const Duration(seconds: 25),
  transcriptHistory: <VoiceTranscriptEvent>[
    VoiceTranscriptEvent(
      text: 'Can you check that for me?',
      isFinal: true,
      at: DateTime(2026, 12, 30, 20, 49, 5),
    ),
  ],
  activities: voiceUiActivityEvents(3),
  timing: voiceUiMockupTiming(),
  adaptiveTurnStatusLabel: 'active: duplexturn-nano-v21-eou-int8',
  completedTurns: 3,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadVoiceUiFonts);

  testWidgets(
    'full-screen white layout renders the approved geometry and order',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 822));
      final evidenceKey = GlobalKey();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = voiceUiState(
        state: VoiceCallState.thinking,
        elapsed: const Duration(seconds: 25),
        transcriptHistory: <VoiceTranscriptEvent>[
          VoiceTranscriptEvent(
            text: 'Can you check that for me?',
            isFinal: true,
            at: DateTime(2026, 12, 30, 20, 49, 5),
          ),
        ],
        // Controller activities are oldest-first and the card reverses them;
        // labels come from the real allowlist (thinking -> Working).
        activities: <VoiceActivityEvent>[
          VoiceActivityEvent(
            key: 'listening',
            label: VoiceActivityEvent.labels['listening']!,
            at: DateTime(2026, 12, 30, 20, 50, 35),
          ),
          VoiceActivityEvent(
            key: 'searching',
            label: VoiceActivityEvent.labels['searching']!,
            at: DateTime(2026, 12, 30, 20, 50, 37),
          ),
          VoiceActivityEvent(
            key: 'thinking',
            label: VoiceActivityEvent.labels['thinking']!,
            at: DateTime(2026, 12, 30, 20, 50, 45),
          ),
        ],
        timing: voiceUiMockupTiming(),
        adaptiveTurnStatusLabel: 'active: duplexturn-nano-v21-eou-int8',
        completedTurns: 3,
      );

      await tester.pumpWidget(
        voiceUiCallBodyHarness(
          state: state,
          actions: actions.callActions(),
          tts: tts,
          progressMode: VoiceProgressDisplayMode.always,
          evidenceKey: evidenceKey,
          mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
        ),
      );
      await tester.pump();

      expect(find.byType(VoiceCallBody), findsOneWidget);
      expect(tester.takeException(), isNull);

      // White full-screen surface (approved mockup background/card palette).
      final bodyMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(VoiceCallBody),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(bodyMaterial.color, VoiceCallColors.background);
      expect(VoiceCallColors.background.computeLuminance(), greaterThan(0.9));
      expect(VoiceCallColors.card, const Color(0xFFFFFFFF));

      // The playback strip reuses the embedded TtsFloatingPlayer (no fork).
      expect(
        find.byWidgetPredicate(
          (widget) => widget is TtsFloatingPlayer && widget.embedded,
        ),
        findsOneWidget,
      );

      Rect rect(String key) =>
          tester.getRect(find.byKey(ValueKey<String>(key)));

      final minimize = rect('voiceCallMinimize');
      final title = rect('voiceCallTitle');
      final avatar = rect('voiceCallAvatar');
      final status = rect('voiceCallStatusLabel');
      final echo = rect('voiceCallEchoStatus');
      final pause = rect('voiceCallPause');
      final mute = rect('voiceCallMute');
      final speaker = rect('voiceCallSpeaker');
      final end = rect('voiceCallEnd');
      final playback = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget.key == const ValueKey('ttsFloatingPlayerSurface'),
        ),
      );
      final progressCells = rect('voiceLongTaskCells');
      final estimate = rect('voiceLongTaskEstimate');

      // Minimize is the top-left-most control and above the status block.
      expect(minimize.left, lessThanOrEqualTo(title.left));
      expect(minimize.left, lessThan(pause.left));
      expect(minimize.top, lessThan(status.top));
      expect(minimize.left, lessThan(status.left));

      // Selected avatar sits upper-right as a prominent 88 dp hero
      // (80-96 dp requested; previously 36 dp).
      expect(avatar.width, 88);
      expect(avatar.height, 88);
      expect(avatar.width, inInclusiveRange(80, 96));
      expect(avatar.right, closeTo(397, 0.5));
      expect(avatar.right, lessThanOrEqualTo(411));
      expect(avatar.top, closeTo(40, 0.5));
      expect(avatar.top, lessThan(status.top));
      expect(avatar.left, greaterThan(status.left));
      expect(minimize.right, lessThanOrEqualTo(avatar.left));
      expect(title.right, lessThanOrEqualTo(avatar.left));

      // Six-cell progress (9.3 x 8 dp cells, 1.4 dp gap = 62.8 dp block) + EST
      // sit left of the avatar in the header under the title.
      expect(progressCells.width, closeTo(62.8, 0.05));
      expect(progressCells.height, closeTo(8, 0.01));
      final progressCellWidgets = tester
          .widgetList<Container>(
            find.descendant(
              of: find.byKey(const ValueKey('voiceLongTaskCells')),
              matching: find.byType(Container),
            ),
          )
          .toList();
      expect(progressCellWidgets, hasLength(6));
      for (var i = 0; i < progressCellWidgets.length; i++) {
        final cell = progressCellWidgets[i];
        expect(cell.constraints?.maxWidth, 9.3, reason: 'cell $i width');
        expect(cell.constraints?.maxHeight, 8, reason: 'cell $i height');
        final margin = cell.margin as EdgeInsets?;
        expect(
          margin?.left ?? 0,
          closeTo(i == 0 ? 0 : 1.4, 0.001),
          reason: 'cell $i gap',
        );
      }
      expect(progressCells.right, lessThanOrEqualTo(avatar.left));
      expect(estimate.right, lessThanOrEqualTo(avatar.left));

      // Playback strip is above the Pause / Mute / Speaker row.
      expect(playback.bottom, lessThanOrEqualTo(pause.top));

      // Three equal-width controls with equal gaps.
      expect((pause.width - mute.width).abs(), lessThanOrEqualTo(0.5));
      expect((mute.width - speaker.width).abs(), lessThanOrEqualTo(0.5));
      final gap1 = mute.left - pause.right;
      final gap2 = speaker.left - mute.right;
      expect((gap1 - gap2).abs(), lessThanOrEqualTo(0.5));
      expect(gap1, closeTo(10, 0.5));
      expect((pause.top - mute.top).abs(), lessThanOrEqualTo(0.5));
      expect((mute.top - speaker.top).abs(), lessThanOrEqualTo(0.5));

      // Echo cancellation status is present.
      expect(find.byKey(const ValueKey('voiceCallEchoStatus')), findsOneWidget);
      expect(find.textContaining('Echo cancellation active'), findsOneWidget);
      expect(echo.bottom, lessThan(playback.top));

      // End is centered and the bottom-most control.
      expect(end.center.dx, closeTo(411 / 2, 1));
      expect(end.bottom, lessThanOrEqualTo(822));
      for (final control in [minimize, pause, mute, speaker, playback]) {
        expect(end.top, greaterThan(control.top));
        expect(end.bottom, greaterThanOrEqualTo(control.bottom));
      }

      // Everything the mockup shows fits above the End button at the
      // reference phone size (no scrolling needed for the 3-row layout).
      final activityCard = tester.getRect(
        find.ancestor(
          of: find.text('Activity'),
          matching: find.byType(VoiceCallCard),
        ),
      );
      final transcript = rect('voiceTranscriptNewest');
      final timing = rect('voiceTimingEstimate');
      expect(activityCard.bottom, lessThanOrEqualTo(end.top));
      expect(transcript.bottom, lessThan(timing.top));
      expect(timing.bottom, lessThan(activityCard.top));

      // The trimmed full layout fits the 411 x 822 reference without any
      // internal scrolling (Activity ends above the scroll viewport bottom).
      final scrollViewport = rect('voiceCallScroll');
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(const ValueKey('voiceCallScroll')),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.maxScrollExtent, 0);
      expect(activityCard.bottom, lessThanOrEqualTo(scrollViewport.bottom));
      expect(
        find.byKey(const ValueKey('voiceCallExpandedLayout')),
        findsNothing,
      );

      // Let the real approved avatar GIF decode so the evidence captures the
      // actual avatar artwork (not an empty slot); the frame is frozen at 0
      // because no test frames are pumped inside runAsync.
      await settleRealVoiceAvatarAsset(tester);
      final evidenceSize = await captureVoiceUiEvidence(
        tester,
        evidenceKey,
        'full_screen.png',
      );
      expect(evidenceSize.width, 822);
      expect(evidenceSize.height, 1644);
    },
  );

  testWidgets(
    'tapping the hero avatar expands to the avatar-fill layout and collapses back with state intact',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(411, 822));
      final evidenceKey = GlobalKey();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = _richCallState();
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          voiceUiCallBodyHarness(
            state: state,
            actions: actions.callActions(),
            tts: tts,
            progressMode: VoiceProgressDisplayMode.always,
            evidenceKey: evidenceKey,
            mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        Rect rect(String key) =>
            tester.getRect(find.byKey(ValueKey<String>(key)));
        final playbackFinder = find.byWidgetPredicate(
          (widget) => widget.key == const ValueKey('ttsFloatingPlayerSurface'),
        );

        // Collapsed: normal full layout with transcript/timing/activity.
        expect(
          find.byKey(const ValueKey('voiceCallFullLayout')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsNothing,
        );
        expect(find.byTooltip('Expand avatar view'), findsOneWidget);
        expect(rect('voiceCallAvatar').width, 88);
        final collapsedAvatar = tester.widget<VoiceAvatarView>(
          find.byKey(const ValueKey('voiceCallAvatar')),
        );
        expect(collapsedAvatar.active, isTrue);
        expect(collapsedAvatar.activity, state.avatarActivity);
        expect(find.text('Activity'), findsOneWidget);

        // Tap the avatar → expanded avatar-fill layout.
        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(tester.takeException(), isNull);

        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('voiceCallFullLayout')), findsNothing);
        // Only the header (minimize/title/progress), hero avatar, controls card
        // and End remain: no scroll body / transcript / timing / activity.
        expect(find.byKey(const ValueKey('voiceCallScroll')), findsNothing);
        expect(
          find.byKey(const ValueKey('voiceTranscriptNewest')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('voiceTimingEstimate')), findsNothing);
        expect(find.byKey(const ValueKey('voiceActivityRow-0')), findsNothing);
        expect(find.text('Activity'), findsNothing);
        expect(find.text('Timing'), findsNothing);
        expect(find.text('Transcript'), findsNothing);

        final hero = rect('voiceCallAvatar');
        expect(hero.width, greaterThanOrEqualTo(300));
        expect(hero.height, greaterThanOrEqualTo(300));
        expect((hero.width - hero.height).abs(), lessThanOrEqualTo(0.5));
        // The hero fills the main available width between the 15 dp gutters.
        expect(hero.left, closeTo(15, 0.5));
        expect(hero.right, closeTo(396, 0.5));
        expect(hero.width, closeTo(381, 0.5));

        final pause = rect('voiceCallPause');
        final mute = rect('voiceCallMute');
        final speaker = rect('voiceCallSpeaker');
        final end = rect('voiceCallEnd');
        final playback = tester.getRect(playbackFinder);
        final minimize = rect('voiceCallMinimize');
        expect(hero.bottom, lessThan(playback.top));
        expect(hero.bottom, lessThan(pause.top));
        expect(playback.bottom, lessThanOrEqualTo(pause.top));
        expect(pause.width, closeTo(mute.width, 0.5));
        expect(mute.width, closeTo(speaker.width, 0.5));
        expect(end.center.dx, closeTo(411 / 2, 1));
        expect(end.bottom, lessThanOrEqualTo(822));
        expect(minimize.left, greaterThanOrEqualTo(0));
        expect(minimize.left, lessThan(pause.left));
        for (final control in [hero, playback, pause, mute, speaker]) {
          expect(end.top, greaterThan(control.top));
          expect(end.bottom, greaterThanOrEqualTo(control.bottom));
        }

        // Tooltip + button/image/toggled semantics reflect the expanded state.
        expect(find.byTooltip('Collapse avatar view'), findsOneWidget);
        final semantics = tester
            .getSemantics(
              find.byKey(const ValueKey('voiceCallAvatarSemantics')),
            )
            .getSemanticsData();
        expect(semantics.flagsCollection.isButton, isTrue);
        expect(semantics.flagsCollection.isImage, isTrue);
        expect(semantics.flagsCollection.isToggled, ui.Tristate.isTrue);
        expect(semantics.label, 'Kelivo voice avatar');
        expect(semantics.hint, 'Tap to collapse the avatar view');

        // Session/avatar/activity state flows straight through unchanged.
        final heroAvatar = tester.widget<VoiceAvatarView>(
          find.byKey(const ValueKey('voiceCallAvatar')),
        );
        expect(heroAvatar.avatar, VoiceAvatarId.kelivo);
        expect(heroAvatar.active, isTrue);
        expect(heroAvatar.activity, state.avatarActivity);

        // Real avatar artwork is decoded for the expanded evidence screenshot.
        await settleRealVoiceAvatarAsset(tester);
        final expandedEvidence = await captureVoiceUiEvidence(
          tester,
          evidenceKey,
          'full_screen_expanded.png',
        );
        expect(expandedEvidence.width, 822);
        expect(expandedEvidence.height, 1644);

        // Controls stay wired to the same engine/controller actions.
        await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
        await tester.tap(find.byKey(const ValueKey('voiceCallMute')));
        await tester.tap(find.byKey(const ValueKey('voiceCallSpeaker')));
        await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
        await tester.pump();
        expect(actions.pause, 1);
        expect(actions.mute, 1);
        expect(actions.speaker, 1);
        expect(tts.stopCount, 1);
        expect(actions.stopSpeaking, 1);

        // A selection change from the shared store flows into the expanded hero
        // without collapsing it or losing call state.
        await tester.pumpWidget(
          voiceUiCallBodyHarness(
            state: state,
            actions: VoiceUiActionLog().callActions(),
            tts: tts,
            avatar: VoiceAvatarId.galaxy,
            progressMode: VoiceProgressDisplayMode.always,
            evidenceKey: evidenceKey,
            mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsOneWidget,
        );
        final galaxyHero = tester.widget<VoiceAvatarView>(
          find.byKey(const ValueKey('voiceCallAvatar')),
        );
        expect(galaxyHero.avatar, VoiceAvatarId.galaxy);
        expect(galaxyHero.active, isTrue);

        // Tap the hero again → normal full layout restored, state intact.
        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('voiceCallFullLayout')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('voiceCallScroll')), findsOneWidget);
        expect(find.text('Activity'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('voiceCallEchoStatus')),
          findsOneWidget,
        );
        expect(rect('voiceCallAvatar').width, 88);
        expect(find.byTooltip('Expand avatar view'), findsOneWidget);
        final restored = tester.widget<VoiceAvatarView>(
          find.byKey(const ValueKey('voiceCallAvatar')),
        );
        expect(restored.avatar, VoiceAvatarId.galaxy);
        expect(restored.active, isTrue);
        expect(restored.activity, state.avatarActivity);
        final collapsedSemantics = tester
            .getSemantics(
              find.byKey(const ValueKey('voiceCallAvatarSemantics')),
            )
            .getSemanticsData();
        expect(collapsedSemantics.flagsCollection.isButton, isTrue);
        expect(collapsedSemantics.flagsCollection.isImage, isTrue);
        expect(
          collapsedSemantics.flagsCollection.isToggled,
          ui.Tristate.isFalse,
        );
        expect(collapsedSemantics.label, 'Galaxy voice avatar');
        expect(collapsedSemantics.hint, 'Tap to expand the avatar view');
      } finally {
        handle.dispose();
      }
    },
  );

  for (final viewport in const <Size>[
    Size(411, 822),
    Size(360, 640),
    Size(320, 568),
  ]) {
    final label = '${viewport.width.toInt()}x${viewport.height.toInt()}';
    testWidgets(
      'normal and expanded avatar layouts stay usable without overflow at $label',
      (tester) async {
        useVoiceUiViewport(tester, logicalSize: viewport);
        final tts = VoiceUiFakeTtsProvider();
        final actions = VoiceUiActionLog();
        final state = _richCallState();

        await tester.pumpWidget(
          voiceUiCallBodyHarness(
            state: state,
            actions: actions.callActions(),
            tts: tts,
            progressMode: VoiceProgressDisplayMode.always,
            evidenceKey: GlobalKey(),
            logicalSize: viewport,
            mediaQueryPadding: const EdgeInsets.only(top: 34, bottom: 24),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        Rect rect(String key) =>
            tester.getRect(find.byKey(ValueKey<String>(key)));
        final normalAvatar = rect('voiceCallAvatar');
        expect(normalAvatar.width, 88);
        expect(normalAvatar.height, 88);
        expect(normalAvatar.left, greaterThanOrEqualTo(0));
        expect(normalAvatar.right, lessThanOrEqualTo(viewport.width));
        expect(normalAvatar.top, lessThan(rect('voiceCallStatusLabel').top));
        expect(
          rect('voiceCallTitle').right,
          lessThanOrEqualTo(normalAvatar.left),
        );

        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('voiceCallExpandedLayout')),
          findsOneWidget,
        );

        final hero = rect('voiceCallAvatar');
        final pause = rect('voiceCallPause');
        final mute = rect('voiceCallMute');
        final speaker = rect('voiceCallSpeaker');
        final end = rect('voiceCallEnd');
        final minimize = rect('voiceCallMinimize');
        final playback = tester.getRect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key == const ValueKey('ttsFloatingPlayerSurface'),
          ),
        );
        expect((hero.width - hero.height).abs(), lessThanOrEqualTo(0.5));
        expect(hero.width, greaterThanOrEqualTo(240));
        expect(hero.left, greaterThanOrEqualTo(0));
        expect(hero.right, lessThanOrEqualTo(viewport.width));
        expect(hero.bottom, lessThan(playback.top));
        expect(hero.bottom, lessThan(pause.top));
        expect(playback.bottom, lessThanOrEqualTo(pause.top));
        expect(pause.width, closeTo(mute.width, 0.5));
        expect(mute.width, closeTo(speaker.width, 0.5));
        expect(end.center.dx, closeTo(viewport.width / 2, 1));
        expect(end.bottom, lessThanOrEqualTo(viewport.height));
        expect(minimize.left, greaterThanOrEqualTo(0));
        for (final control in [hero, playback, pause, mute, speaker]) {
          expect(control.left, greaterThanOrEqualTo(0));
          expect(control.right, lessThanOrEqualTo(viewport.width));
          expect(end.top, greaterThan(control.top));
          expect(end.bottom, greaterThanOrEqualTo(control.bottom));
        }

        await tester.tap(find.byKey(const ValueKey('voiceCallPause')));
        await tester.tap(find.byKey(const ValueKey('voiceCallMute')));
        await tester.tap(find.byKey(const ValueKey('voiceCallSpeaker')));
        await tester.tap(find.byKey(const ValueKey('ttsControlStop')));
        await tester.pump();
        expect(actions.pause, 1);
        expect(actions.mute, 1);
        expect(actions.speaker, 1);
        expect(tts.stopCount, 1);
        expect(actions.stopSpeaking, 1);

        // Collapse back; the full layout restores without overflow.
        await tester.tap(find.byKey(const ValueKey('voiceCallAvatarTap')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('voiceCallFullLayout')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('voiceCallScroll')), findsOneWidget);
      },
    );
  }

  testWidgets(
    'constrained phone viewport keeps controls usable and scrolls without overflow',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(360, 640));
      final evidenceKey = GlobalKey();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = voiceUiState(
        state: VoiceCallState.speaking,
        elapsed: const Duration(seconds: 63),
        transcriptHistory: voiceUiTranscriptHistory(2),
        partialTranscript: 'and then check the build status',
        activities: voiceUiActivityEvents(4),
        timing: voiceUiMockupTiming(
          elapsed: const Duration(seconds: 63),
          stateElapsed: const Duration(seconds: 9),
          currentState: 'speaking',
        ),
        completedTurns: 3,
      );

      await tester.pumpWidget(
        voiceUiCallBodyHarness(
          state: state,
          actions: actions.callActions(),
          tts: tts,
          progressMode: VoiceProgressDisplayMode.afterDelay,
          evidenceKey: evidenceKey,
          logicalSize: const Size(360, 640),
          mediaQueryPadding: const EdgeInsets.only(top: 24),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      Rect rect(String key) =>
          tester.getRect(find.byKey(ValueKey<String>(key)));
      final pause = rect('voiceCallPause');
      final mute = rect('voiceCallMute');
      final speaker = rect('voiceCallSpeaker');
      final end = rect('voiceCallEnd');
      expect((pause.width - mute.width).abs(), lessThanOrEqualTo(0.5));
      expect((mute.width - speaker.width).abs(), lessThanOrEqualTo(0.5));
      expect(pause.width, greaterThan(70));
      expect(end.center.dx, closeTo(180, 1));
      expect(end.bottom, lessThanOrEqualTo(640));
      expect(pause.right, lessThanOrEqualTo(360));
      final avatar = rect('voiceCallAvatar');
      expect(avatar.width, 88);
      expect(avatar.height, 88);
      expect(avatar.right, lessThanOrEqualTo(360));
      expect(rect('voiceCallTitle').right, lessThanOrEqualTo(avatar.left));
      expect(rect('voiceCallMinimize').left, greaterThanOrEqualTo(0));

      // The body scrolls internally so Activity rows are reachable, while the
      // End button stays pinned at the bottom of the viewport.
      await tester.drag(
        find.byKey(const ValueKey('voiceCallScroll')),
        const Offset(0, -400),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(rect('voiceCallEnd').bottom, lessThanOrEqualTo(640));
      expect(find.byKey(const ValueKey('voiceActivityRow-0')), findsOneWidget);
    },
  );

  testWidgets(
    'narrow 320 dp phone does not overflow the reused playback strip',
    (tester) async {
      useVoiceUiViewport(tester, logicalSize: const Size(320, 568));
      final evidenceKey = GlobalKey();
      final tts = VoiceUiFakeTtsProvider();
      final actions = VoiceUiActionLog();
      final state = voiceUiState(
        state: VoiceCallState.listening,
        elapsed: const Duration(seconds: 5),
        timing: voiceUiMockupTiming(
          elapsed: const Duration(seconds: 5),
          stateElapsed: const Duration(seconds: 5),
          remainingRange: null,
          measured: const <String, Duration>{},
          completedTurns: 0,
          currentState: 'listening',
        ),
      );

      await tester.pumpWidget(
        voiceUiCallBodyHarness(
          state: state,
          actions: actions.callActions(),
          tts: tts,
          progressMode: VoiceProgressDisplayMode.always,
          evidenceKey: evidenceKey,
          logicalSize: const Size(320, 568),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final playback = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget.key == const ValueKey('ttsFloatingPlayerSurface'),
        ),
      );
      expect(playback.left, greaterThanOrEqualTo(0));
      expect(playback.right, lessThanOrEqualTo(320));
      final avatar = tester.getRect(
        find.byKey(const ValueKey('voiceCallAvatar')),
      );
      expect(avatar.width, 88);
      expect(avatar.height, 88);
      expect(avatar.right, lessThanOrEqualTo(320));
      expect(
        tester.getRect(find.byKey(const ValueKey('voiceCallTitle'))).right,
        lessThanOrEqualTo(avatar.left),
      );
    },
  );
}
