/// Keys and defaults for saved voice input recordings.
///
/// The preference lives in the existing business-preferences store; see
/// `BusinessKeyRegistry.preferenceKeys`.
abstract final class VoiceRecordingSettings {
  /// `save_voice_recordings_v1`: when on, the user's transcribed voice input
  /// is kept as a local WAV attached to the sent message so it can be replayed
  /// without another model request. Off by default (privacy and storage).
  static const String saveVoiceRecordingsKey = 'save_voice_recordings_v1';

  static const bool defaultSaveVoiceRecordings = false;
}
