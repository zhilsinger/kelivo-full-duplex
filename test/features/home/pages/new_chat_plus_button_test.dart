import 'package:Kelivo/core/database/generation_run.dart';
import 'package:Kelivo/core/models/composer_draft.dart';
import 'package:Kelivo/core/models/message_part.dart';
import 'package:Kelivo/core/providers/asr_provider.dart';
import 'package:Kelivo/core/providers/tts_provider.dart';
import 'package:Kelivo/core/services/chat/chat_service.dart';
import 'package:Kelivo/core/services/voice/full_duplex_voice_engine.dart';
import 'package:Kelivo/core/services/voice/voice_call_host.dart';
import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/home/pages/home_mobile_layout.dart';
import 'package:Kelivo/features/home/pages/home_page.dart';
import 'package:Kelivo/features/home/widgets/message_list_view.dart';
import 'package:Kelivo/shared/widgets/app_overlays.dart';
import 'package:Kelivo/shared/widgets/ios_tactile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../../support/home_page_test_app.dart';
import '../../voice/voice_ui_test_support.dart';

/// Minimal host that renders the minimized call bar with an idle controller.
/// The bar's controls are not under test here; only its presence/geometry
/// above the home route matters.
class _MinimizedVoiceHost extends VoiceCallHost {
  _MinimizedVoiceHost(this._controller);

  final VoiceSessionController _controller;

  @override
  bool get hasSession => true;

  @override
  bool get isMinimized => true;

  @override
  VoiceSessionController? get controller => _controller;
}

Finder _topRightPlusButton() => find
    .descendant(of: find.byType(AppBar), matching: find.byType(IosIconButton))
    .last;

HomeMobileScaffold _home(WidgetTester tester) =>
    tester.widget<HomeMobileScaffold>(find.byType(HomeMobileScaffold));

MessageListView _timeline(WidgetTester tester) =>
    tester.widget<MessageListView>(find.byType(MessageListView));

String? _homeConversationId(WidgetTester tester) =>
    find.byType(HomeMobileScaffold).evaluate().isEmpty
    ? null
    : _home(tester).conversationId;

bool _showsEmptyTimeline(WidgetTester tester) {
  final finder = find.byType(MessageListView);
  if (finder.evaluate().isEmpty) return false;
  final timeline = tester.widget<MessageListView>(finder);
  return timeline.messages.isEmpty && !timeline.isLoadingWindow;
}

Future<void> _drainPendingTimers(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

/// Runs the same generation-begin path as a full-duplex voice or suggestion
/// send (no [DraftSubmission]) and completes the turn.
Future<void> _completeVoiceStyleTurn(
  ChatService chat, {
  required String conversationId,
}) async {
  final generation = await chat.beginSendGeneration(
    conversationId: conversationId,
    userParts: const [TextPart('voice turn')],
    modelId: 'model',
    providerId: 'provider',
  );
  var run = await chat.transitionGenerationRun(
    id: generation.run.id,
    expectedState: generation.run.state,
    expectedStateRevision: generation.run.stateRevision,
    nextState: GenerationRunState.requesting,
  );
  run = await chat.transitionGenerationRun(
    id: run.id,
    expectedState: run.state,
    expectedStateRevision: run.stateRevision,
    nextState: GenerationRunState.streaming,
  );
  await chat.finalizeGenerationRunSilent(
    message: generation.assistantMessage.copyWith(
      content: 'spoken reply',
      isStreaming: false,
    ),
    toolEvents: const [],
    generationRunId: run.id,
    expectedState: run.state,
    expectedStateRevision: run.stateRevision,
    terminalState: GenerationRunState.completed,
  );
}

void main() {
  testWidgets(
    'top-right plus creates a fresh New Chat after a voice-style send',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tts = VoiceUiFakeTtsProvider();
      addTearDown(tts.dispose);
      late String seededId;
      late String? assistantId;
      late ChatService chatRef;
      await pumpHomePage(
        tester,
        home: ChangeNotifierProvider<TtsProvider>.value(
          value: tts,
          child: const HomePage(),
        ),
        seed: (chat, id) async {
          chatRef = chat;
          assistantId = id;
          final draft = await chat.createDraftConversation(
            title: 'Testing the system',
            assistantId: id,
            reuseNewEntry: true,
          );
          seededId = draft.id;
          await _completeVoiceStyleTurn(chat, conversationId: draft.id);
        },
      );

      expect(_home(tester).conversationId, seededId);
      expect(_timeline(tester).messages, isNotEmpty);
      expect(chatRef.composerDrafts!.newEntry(assistantId), isNull);

      await tester.tap(_topRightPlusButton());
      await pumpHomeUntil(
        tester,
        () =>
            _homeConversationId(tester) != seededId &&
            _showsEmptyTimeline(tester),
      );

      final freshId = _home(tester).conversationId!;
      expect(freshId, isNot(seededId));
      expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, freshId);
      await _drainPendingTimers(tester);
    },
  );

  testWidgets('top-right plus retires a legacy stale new-entry seed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tts = VoiceUiFakeTtsProvider();
    addTearDown(tts.dispose);
    late String seededId;
    late String? assistantId;
    late ChatService chatRef;
    await pumpHomePage(
      tester,
      home: ChangeNotifierProvider<TtsProvider>.value(
        value: tts,
        child: const HomePage(),
      ),
      seed: (chat, id) async {
        chatRef = chat;
        assistantId = id;
        final conversation = await chat.createConversation(
          title: 'Testing the system',
          assistantId: id,
        );
        seededId = conversation.id;
        await chat.addMessage(
          conversationId: seededId,
          role: 'user',
          content: 'persisted user turn',
        );
        await chat.addMessage(
          conversationId: seededId,
          role: 'assistant',
          content: 'persisted reply',
          modelId: 'model',
          providerId: 'provider',
        );
        // Earlier builds left the persisted conversation in the reusable
        // new-entry slot; a restart loads that stale seed.
        chat.composerDrafts!.registerNewEntry(chat.getConversation(seededId)!);
        await chat.composerDrafts!.flush();
      },
    );

    expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, seededId);
    expect(_home(tester).conversationId, seededId);

    await tester.tap(_topRightPlusButton());
    await pumpHomeUntil(
      tester,
      () =>
          _homeConversationId(tester) != seededId &&
          _showsEmptyTimeline(tester),
    );

    final freshId = _home(tester).conversationId!;
    expect(freshId, isNot(seededId));
    expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, freshId);
    await _drainPendingTimers(tester);
  });

  testWidgets(
    'top-right plus creates a fresh New Chat while the minimized call bar is shown',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tts = VoiceUiFakeTtsProvider();
      final bridge = VoiceUiFakeAudioBridge();
      final asr = AsrProvider();
      final engine = FullDuplexVoiceEngine(
        bridge: bridge,
        asr: asr,
        selectedAsr: () => null,
        ttsAvailable: () => false,
        speak: (_) async {},
        stopSpeech: () async {},
        sendUtterance: (_) async => true,
        cancelReply: () async {},
        readReplyText: () => '',
        isReplyActive: () => false,
      );
      final controller = VoiceSessionController(engine: engine, bridge: bridge);
      final host = _MinimizedVoiceHost(controller);
      addTearDown(() async {
        host.dispose();
        controller.dispose();
        engine.dispose();
        await tester.runAsync(bridge.dispose);
        asr.dispose();
        tts.dispose();
      });
      late String seededId;
      late String? assistantId;
      late ChatService chatRef;
      await pumpHomePage(
        tester,
        home: ChangeNotifierProvider<TtsProvider>.value(
          value: tts,
          child: AppOverlays(voiceCallHost: host, child: const HomePage()),
        ),
        seed: (chat, id) async {
          chatRef = chat;
          assistantId = id;
          final draft = await chat.createDraftConversation(
            title: 'Testing the system',
            assistantId: id,
            reuseNewEntry: true,
          );
          seededId = draft.id;
          await _completeVoiceStyleTurn(chat, conversationId: draft.id);
        },
      );

      final bar = find.byKey(const ValueKey('voiceMinimizedBar'));
      expect(bar, findsOneWidget);
      final plus = _topRightPlusButton();
      final plusRect = tester.getRect(plus);
      final barRect = tester.getRect(bar);
      expect(barRect.top, greaterThanOrEqualTo(plusRect.bottom));
      expect(_home(tester).conversationId, seededId);

      await tester.tap(plus);
      await pumpHomeUntil(
        tester,
        () =>
            _homeConversationId(tester) != seededId &&
            _showsEmptyTimeline(tester),
      );

      final freshId = _home(tester).conversationId!;
      expect(freshId, isNot(seededId));
      expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, freshId);
      expect(bar, findsOneWidget);
      await _drainPendingTimers(tester);
    },
  );

  testWidgets(
    'top-right plus toggles temporary chat on a blank New Chat and keeps the old draft',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tts = VoiceUiFakeTtsProvider();
      addTearDown(tts.dispose);
      late String seededId;
      late String? assistantId;
      late ChatService chatRef;
      await pumpHomePage(
        tester,
        home: ChangeNotifierProvider<TtsProvider>.value(
          value: tts,
          child: const HomePage(),
        ),
        seed: (chat, id) async {
          chatRef = chat;
          assistantId = id;
          final conversation = await chat.createConversation(
            title: 'Testing the system',
            assistantId: id,
          );
          seededId = conversation.id;
          await chat.addMessage(
            conversationId: seededId,
            role: 'user',
            content: 'existing turn',
          );
          await chat.addMessage(
            conversationId: seededId,
            role: 'assistant',
            content: 'existing reply',
            modelId: 'model',
            providerId: 'provider',
          );
          final drafts = chat.composerDrafts!;
          await drafts.load(seededId);
          drafts.setInput(
            seededId,
            const ComposerDraftInput(text: 'keep this draft'),
          );
          await drafts.flush();
        },
      );

      await tester.tap(_topRightPlusButton());
      await pumpHomeUntil(
        tester,
        () =>
            _homeConversationId(tester) != seededId &&
            _showsEmptyTimeline(tester),
      );
      final freshId = _home(tester).conversationId!;
      expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, freshId);
      final restoredDraft = await tester.runAsync(
        () => chatRef.composerDrafts!.load(seededId),
      );
      expect(restoredDraft!.compose.text, 'keep this draft');

      // Plus on a blank New Chat enters temporary chat (existing behavior).
      final plusFinder = _topRightPlusButton();
      await tester.tap(plusFinder);
      await pumpHomeUntil(tester, () => _homeConversationId(tester) != freshId);
      final temporaryId = _home(tester).conversationId!;
      expect(chatRef.isTemporaryConversation(temporaryId), isTrue);

      // Plus again leaves temporary chat and reuses the blank new-entry seed.
      await tester.tap(_topRightPlusButton());
      await pumpHomeUntil(
        tester,
        () =>
            _homeConversationId(tester) == freshId &&
            _showsEmptyTimeline(tester),
      );
      expect(chatRef.isTemporaryConversation(freshId), isFalse);
      expect(chatRef.composerDrafts!.newEntry(assistantId)?.id, freshId);
      await _drainPendingTimers(tester);
    },
  );
}
