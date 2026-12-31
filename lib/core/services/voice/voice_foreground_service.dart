import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Snapshot pushed to the Android voice foreground service notification.
class VoiceCallNotificationState {
  const VoiceCallNotificationState({
    required this.stateLabel,
    required this.detail,
    required this.muted,
    required this.speakerMuted,
    required this.elapsed,
  });

  final String stateLabel;
  final String detail;
  final bool muted;
  final bool speakerMuted;
  final Duration elapsed;

  Map<String, Object?> toMap() => <String, Object?>{
    'stateLabel': stateLabel,
    'detail': detail,
    'muted': muted,
    'speakerMuted': speakerMuted,
    'elapsedMs': elapsed.inMilliseconds,
  };
}

/// Host boundary for the Android voice call foreground service.
///
/// Implementations must never throw from [start]/[update]/[stop]: on
/// unsupported platforms (desktop/tests) the call is a no-op so the voice
/// engine still works exactly as before.
abstract interface class VoiceForegroundServiceHost {
  bool get isSupported;

  /// Registers the handler invoked when the user taps a notification action
  /// ("hangup", "mute", "speaker").
  void setActionHandler(Future<void> Function(String action)? handler);

  Future<bool> start(VoiceCallNotificationState state);
  Future<void> update(VoiceCallNotificationState state);
  Future<void> stop();

  /// Requests Android 13+ POST_NOTIFICATIONS so the call notification can be
  /// shown. Implementations must treat this as best effort: any missing
  /// platform support or plugin error is swallowed.
  Future<void> requestNotificationPermission();
}

/// Platform-channel host for `VoiceForegroundService` on Android.
///
/// Channel: `com.psyche.kelivo/voice_session`
/// - Dart -> native: `start`, `update`, `stop` (maps shaped like
///   [VoiceCallNotificationState.toMap]) and `requestNotificationPermission`.
/// - native -> Dart: `onNativeAction` with "hangup" | "mute" | "speaker".
///   Payload is restricted to those allowlisted action ids; no user data is
///   accepted from the platform side.
class MethodChannelVoiceForegroundService
    implements VoiceForegroundServiceHost {
  MethodChannelVoiceForegroundService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.psyche.kelivo/voice_session';
  static const Set<String> allowlistedActions = <String>{
    'hangup',
    'mute',
    'speaker',
  };

  final MethodChannel _channel;
  Future<void> Function(String action)? _actionHandler;

  @override
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {
    _actionHandler = handler;
    _channel.setMethodCallHandler(handler == null ? null : _handleCall);
  }

  Future<Object?> _handleCall(MethodCall call) async {
    if (call.method == 'onNativeAction') {
      final action = call.arguments?.toString();
      if (action != null && allowlistedActions.contains(action)) {
        final handler = _actionHandler;
        if (handler != null) await handler(action);
      }
      return null;
    }
    return null;
  }

  @override
  Future<bool> start(VoiceCallNotificationState state) async {
    if (!isSupported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('start', state.toMap());
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('Voice foreground service start failed: ${error.message}');
      return false;
    }
  }

  @override
  Future<void> update(VoiceCallNotificationState state) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('update', state.toMap());
    } on MissingPluginException {
      // Non-Android host or unit test.
    } on PlatformException catch (error) {
      debugPrint('Voice foreground service update failed: ${error.message}');
    }
  }

  @override
  Future<void> stop() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Non-Android host or unit test.
    } on PlatformException catch (error) {
      debugPrint('Voice foreground service stop failed: ${error.message}');
    }
  }

  @override
  Future<void> requestNotificationPermission() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('requestNotificationPermission');
    } on MissingPluginException {
      // Older/unsupported host: the call still works without the prompt.
    } on PlatformException catch (error) {
      debugPrint(
        'Voice notification permission request failed: ${error.message}',
      );
    }
  }
}

/// No-op host used by tests and unsupported platforms.
class NoopVoiceForegroundServiceHost implements VoiceForegroundServiceHost {
  @override
  bool get isSupported => false;

  @override
  void setActionHandler(Future<void> Function(String action)? handler) {}

  @override
  Future<bool> start(VoiceCallNotificationState state) async => false;

  @override
  Future<void> update(VoiceCallNotificationState state) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestNotificationPermission() async {}
}
