import 'package:Kelivo/core/services/voice/voice_session_controller.dart';
import 'package:Kelivo/features/voice/avatars/voice_avatar_ref.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_ui_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('voice_avatar_ref exports the real avatar implementation', () {
    // The placeholder shim had no asset specs; the real subsystem resolves the
    // approved GIF assets through the same single integration import.
    final kelivo = voiceAvatarSpec(VoiceAvatarId.kelivo);
    expect(kelivo.assetPath, 'assets/avatars/kelivo_iris.gif');
    expect(kelivo.displayName, 'Kelivo');
    expect(kelivo.frameCount, greaterThan(0));
    for (final avatar in allGifVoiceAvatarSpecs) {
      expect(
        voiceAvatarSpec(avatar.id).assetPath,
        startsWith('assets/avatars/'),
        reason: avatar.id.name,
      );
      expect(voiceAvatarSpec(avatar.id).assetPath, endsWith('.gif'));
    }
    // The original tenth option is drawn procedurally, not from a GIF.
    final robot = voiceAvatarSpec(VoiceAvatarId.robot);
    expect(robot.isProcedural, isTrue);
    expect(robot.assetPath, isEmpty);
    expect(robot.displayName, 'Robot');
    expect(VoiceAvatarStore.defaultAvatar, VoiceAvatarId.kelivo);
  });

  test('all nine approved avatar ids plus robot keep their names', () {
    expect(VoiceAvatarId.values, hasLength(10));
    expect(
      VoiceAvatarId.values.map((avatar) => avatar.displayName).toList(),
      <String>[
        'Kelivo',
        'DeepSeek',
        'Lavender Lotus',
        'Coral Blossom',
        'Earth',
        'Sun',
        'Galaxy',
        'Plasma Globe',
        'Lava Lamp',
        'Robot',
      ],
    );
    for (final avatar in VoiceAvatarId.values) {
      expect(VoiceAvatarId.fromStorage(avatar.storageName), avatar);
      expect(VoiceAvatarId.fromStorage(avatar.name), avatar);
    }
    expect(VoiceAvatarId.fromStorage(null), VoiceAvatarId.kelivo);
    expect(VoiceAvatarId.fromStorage('nope'), VoiceAvatarId.kelivo);
  });

  testWidgets('real avatars render matched squares with frozen inactivity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Wrap(
            children: [
              for (final avatar in VoiceAvatarId.values)
                VoiceAvatarView(
                  avatar: avatar,
                  active: false,
                  activity: VoiceAvatarActivity.moderate,
                  size: 48,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    for (final avatar in VoiceAvatarId.values) {
      final finder = find.byKey(ValueKey('voiceAvatarPaint-${avatar.name}'));
      expect(finder, findsOneWidget, reason: avatar.name);
      final rect = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is VoiceAvatarView && widget.avatar == avatar,
        ),
      );
      expect(rect.width, 48);
      expect(rect.height, 48);
      final semantics = tester.getSemantics(
        find.byWidgetPredicate(
          (widget) => widget is VoiceAvatarView && widget.avatar == avatar,
        ),
      );
      expect(semantics.label, '${avatar.displayName} voice avatar');
    }

    // Inactive avatars freeze: nothing schedules transient frames.
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('active avatar starts and inactive avatar stops its ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VoiceAvatarView(
            avatar: VoiceAvatarId.kelivo,
            active: true,
            activity: VoiceAvatarActivity.high,
            size: 40,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));

    // Confirmed inactivity freezes the whole animation.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VoiceAvatarView(
            avatar: VoiceAvatarId.kelivo,
            active: false,
            activity: VoiceAvatarActivity.idle,
            size: 40,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('activity bands clamp arbitrary workload levels to 0..3', () {
    expect(VoiceAvatarActivity.fromLevel(-4), VoiceAvatarActivity.idle);
    expect(VoiceAvatarActivity.fromLevel(0), VoiceAvatarActivity.idle);
    expect(VoiceAvatarActivity.fromLevel(1), VoiceAvatarActivity.low);
    expect(VoiceAvatarActivity.fromLevel(2), VoiceAvatarActivity.moderate);
    expect(VoiceAvatarActivity.fromLevel(3), VoiceAvatarActivity.high);
    expect(VoiceAvatarActivity.fromLevel(99), VoiceAvatarActivity.high);
    // The approved three-speed reference maps idle and light work to 1x
    // (intensity 0.0); moderate is 1/3 and high is 1.0.
    expect(VoiceAvatarActivity.idle.intensity, 0.0);
    expect(VoiceAvatarActivity.low.intensity, 0.0);
    expect(VoiceAvatarActivity.moderate.intensity, closeTo(1 / 3, 1e-9));
    expect(VoiceAvatarActivity.high.intensity, 1.0);
    expect(VoiceAvatarActivity.moderate.level, 2);
    expect(VoiceAvatarActivity.high.level, 3);
  });

  test('call view state wires the verified avatar activity resolver', () {
    final idle = voiceUiState(state: VoiceCallState.idle);
    expect(idle.avatarActive, isFalse);
    expect(idle.avatarActivity, VoiceAvatarActivity.idle);

    final paused = voiceUiState(state: VoiceCallState.speaking, isPaused: true);
    expect(paused.avatarActive, isFalse);

    final listening = voiceUiState(state: VoiceCallState.listening);
    expect(listening.avatarActive, isTrue);
    expect(listening.avatarActivity, VoiceAvatarActivity.low);

    final thinking = voiceUiState(state: VoiceCallState.thinking);
    expect(thinking.avatarActive, isTrue);
    expect(thinking.avatarActivity.level, 2);

    final speaking = voiceUiState(state: VoiceCallState.speaking);
    expect(speaking.avatarActivity, VoiceAvatarActivity.high);

    // Recency-weighted allowlisted tool activity boosts the workload.
    final boosted = voiceUiState(
      state: VoiceCallState.thinking,
      activities: <VoiceActivityEvent>[
        VoiceActivityEvent(
          key: 'calling_tool',
          label: VoiceActivityEvent.labels['calling_tool']!,
          at: DateTime.now(),
        ),
      ],
    );
    expect(boosted.avatarActive, isTrue);
    expect(boosted.avatarActivity.intensity, greaterThan(1 / 3));
  });
}
