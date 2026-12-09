import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/services/notification_service.dart';

void main() {
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android vector notification icon drawable and keep.xml exist', () {
    final vectorIconFile =
        File('android/app/src/main/res/drawable/ic_notification.xml');
    expect(
      vectorIconFile.existsSync(),
      isTrue,
      reason: 'Missing Android vector notification icon: ic_notification.xml',
    );
    final vectorXml = vectorIconFile.readAsStringSync();
    expect(vectorXml, contains('android:width="24dp"'));
    expect(vectorXml, contains('android:height="24dp"'));
    expect(vectorXml, contains('#FFFFFF'));

    final keepFile = File('android/app/src/main/res/raw/keep.xml');
    expect(keepFile.existsSync(), isTrue);
    expect(keepFile.readAsStringSync(), contains('@drawable/ic_notification'));

    expect(
      File('android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png')
          .existsSync(),
      isTrue,
    );
  });

  test('NotificationService sends white vector smallIcon and launcher largeIcon',
      () async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final List<MethodCall> calls = [];

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      if (call.method == 'initialize' ||
          call.method == 'requestNotificationsPermission') {
        return true;
      }
      return null;
    });

    try {
      await NotificationService.init();
      await NotificationService.showPaymentSuccessNotification(
        receiptNumber: '#101',
        paymentMethod: 'QRIS',
        totalAmount: 18000,
        cashReceived: 18000,
        changeAmount: 0,
      );

      final initCall = calls.firstWhere((c) => c.method == 'initialize');
      final initArgs = Map<String, dynamic>.from(initCall.arguments as Map);
      expect(
        initArgs['defaultIcon'],
        equals('@drawable/ic_notification'),
      );

      final showCall = calls.firstWhere((c) => c.method == 'show');
      final showArgs = Map<String, dynamic>.from(showCall.arguments as Map);
      final platformSpecifics = Map<String, dynamic>.from(
        showArgs['platformSpecifics'] as Map,
      );

      expect(
        platformSpecifics['icon'],
        equals('@drawable/ic_notification'),
      );
      expect(
        platformSpecifics['largeIcon'],
        equals('@mipmap/ic_launcher'),
      );
      expect(platformSpecifics['largeIconBitmapSource'], isNotNull);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
