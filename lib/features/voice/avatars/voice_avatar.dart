/// Public integration surface for the full-duplex voice avatars.
///
/// This is the single import for UI code (the UI branch's
/// `voice_avatar_ref.dart` re-exports this file after its placeholder swap).
/// It exposes:
/// - [VoiceAvatarId] (with `displayName`, `storageName`, `fromStorage`);
/// - [VoiceAvatarActivity] (double-subtype workload bands) and
///   [VoiceAvatarActivitySignal] / [VoiceAvatarActivityResolver];
/// - [VoiceAvatarView];
/// - [VoiceAvatarStore] / [VoiceAvatarScope] and [VoiceAvatarPicker];
/// - asset metadata and playback helpers.
library;

export 'voice_avatar_activity.dart';
export 'voice_avatar_animator.dart';
export 'voice_avatar_assets.dart';
export 'voice_avatar_dynamics.dart';
export 'voice_avatar_effects.dart';
export 'voice_avatar_frame_source.dart';
export 'voice_avatar_id.dart';
export 'voice_avatar_modulation.dart';
export 'voice_avatar_picker.dart';
export 'voice_avatar_playback.dart';
export 'voice_avatar_robot.dart';
export 'voice_avatar_robot_painter.dart';
export 'voice_avatar_store.dart';
export 'voice_avatar_view.dart';
