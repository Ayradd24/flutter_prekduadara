import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/services/notification_service.dart';

void main() {
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android notification icon drawables and keep.xml exist', () {
    final expectedFiles = [
      'android/app/src/main/res/drawable-mdpi/ic_stat_prekduadara.png',
      'android/app/src/main/res/drawable-hdpi/ic_stat_prekduadara.png',
      'android/app/src/main/res/drawable-xhdpi/ic_stat_prekduadara.png',
      'android/app/src/main/res/drawable-xxhdpi/ic_stat_prekduadara.png',
      'android/app/src/main/res/drawable-xxxhdpi/ic_stat_prekduadara.png',
      'android/app/src/main/res/drawable-nodpi/ic_notification_large.png',
      'android/app/src/main/res/raw/keep.xml',
    ];

    for (final relativePath in expectedFiles) {
      expect(
        File(relativePath).existsSync(),
        isTrue,
        reason: 'Missing Android notification resource: $relativePath',
      );
    }
  });

  test('NotificationService sends monochrome smallIcon and full-color largeIcon',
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
        equals(NotificationService.androidSmallIcon),
      );

      final showCall = calls.firstWhere((c) => c.method == 'show');
      final showArgs = Map<String, dynamic>.from(showCall.arguments as Map);
      final platformSpecifics = Map<String, dynamic>.from(
        showArgs['platformSpecifics'] as Map,
      );

      expect(
        platformSpecifics['icon'],
        equals(NotificationService.androidSmallIcon),
      );
      expect(
        platformSpecifics['largeIcon'],
        equals(NotificationService.androidLargeIcon),
      );
      expect(platformSpecifics['largeIconBitmapSource'], isNotNull);
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
