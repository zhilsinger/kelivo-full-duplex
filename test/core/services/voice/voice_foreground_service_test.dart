import 'package:Kelivo/core/services/voice/voice_foreground_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  MethodChannelVoiceForegroundService createService(
    List<String> calls,
    Future<Object?>? Function(MethodCall call) handler,
  ) {
    final channel = MethodChannel(
      '${MethodChannelVoiceForegroundService.channelName}.test',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          calls.add(call.method);
          return handler(call);
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    return MethodChannelVoiceForegroundService(channel: channel);
  }

  test(
    'requestNotificationPermission invokes the native method on Android',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final calls = <String>[];
      final service = createService(calls, (call) async {
        expect(call.method, 'requestNotificationPermission');
        return true;
      });

      expect(service.isSupported, isTrue);
      await service.requestNotificationPermission();

      expect(calls, <String>['requestNotificationPermission']);
    },
  );

  test('requestNotificationPermission swallows PlatformException', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <String>[];
    final service = createService(calls, (call) async {
      throw PlatformException(
        code: 'permission_denied',
        message: 'notification permission unavailable',
      );
    });

    await expectLater(service.requestNotificationPermission(), completes);
    expect(calls, <String>['requestNotificationPermission']);
  });

  test(
    'requestNotificationPermission swallows MissingPluginException',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final calls = <String>[];
      final service = createService(calls, (call) async {
        throw MissingPluginException();
      });

      await expectLater(service.requestNotificationPermission(), completes);
      expect(calls, <String>['requestNotificationPermission']);
    },
  );

  test(
    'requestNotificationPermission is a no-op when the platform is not Android',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final calls = <String>[];
      final service = createService(calls, (call) async => true);

      expect(service.isSupported, isFalse);
      await service.requestNotificationPermission();

      expect(calls, isEmpty);
    },
  );

  test('native actions route only allowlisted action ids', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <String>[];
    final channel = const MethodChannel(
      MethodChannelVoiceForegroundService.channelName,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final service = MethodChannelVoiceForegroundService();
    final received = <String>[];
    service.setActionHandler((action) async {
      received.add(action);
    });
    addTearDown(() => service.setActionHandler(null));

    const codec = StandardMethodCodec();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Future<void> nativeAction(String action) async {
      await messenger.handlePlatformMessage(
        MethodChannelVoiceForegroundService.channelName,
        codec.encodeMethodCall(MethodCall('onNativeAction', action)),
        (_) {},
      );
    }

    await nativeAction('hangup');
    await nativeAction('mute');
    await nativeAction('speaker');
    await nativeAction('not_allowlisted');

    expect(received, <String>['hangup', 'mute', 'speaker']);
    expect(calls, isEmpty);
  });
}
