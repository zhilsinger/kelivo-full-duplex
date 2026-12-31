/// The owner-approved full-duplex voice avatars plus the original robot.
///
/// The first nine entries are the owner-approved GIF avatars; [robot] is the
/// original code-drawn tenth option. The enum names are part of the agreed
/// avatar API and are persisted by [VoiceAvatarStore] (via `.name`), so they
/// must not be renamed. The default stays [VoiceAvatarId.kelivo].
enum VoiceAvatarId {
  kelivo,
  deepseek,
  lavenderLotus,
  coralBlossom,
  earth,
  sun,
  galaxy,
  plasmaGlobe,
  lavaLamp,
  robot;

  /// Stable storage identifier (the enum [name]), used by the persisted
  /// selection (`voice_avatar_v1`).
  String get storageName => name;

  /// Resolves a persisted storage id. Missing or unrecognized values fall
  /// back to the default [VoiceAvatarId.kelivo].
  static VoiceAvatarId fromStorage(String? value) {
    if (value == null || value.isEmpty) return VoiceAvatarId.kelivo;
    for (final avatar in values) {
      if (avatar.name == value) return avatar;
    }
    final lower = value.toLowerCase();
    for (final avatar in values) {
      if (avatar.name.toLowerCase() == lower) return avatar;
    }
    return VoiceAvatarId.kelivo;
  }
}
