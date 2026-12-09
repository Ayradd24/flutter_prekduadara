import 'dart:ui' show Color;
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String _channelId = 'prekduadara_payment_channel';
  static const String _channelName = 'Notifikasi Pembayaran';
  static const String _channelDescription =
      'Notifikasi sistem saat transaksi pembayaran PrekDuaDara berhasil';

  static const String androidSmallIcon = '@drawable/ic_notification';
  static const String androidLargeIcon = '@mipmap/ic_launcher';
  static const Color androidAccentColor = Color(0xFF1B4D38);

  static bool _isInitialized = false;

  /// Inisialisasi plugin notifikasi lokal, izin Android 13+, dan channel heads-up.
  static Future<void> init() async {
    if (_isInitialized) return;

    try {
      const AndroidInitializationSettings androidSettings =
          AndroidInitializationSettings(androidSmallIcon);

      const DarwinInitializationSettings iosSettings =
          DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );

      const InitializationSettings initSettings = InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      );

      await _plugin.initialize(settings: initSettings);

      final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
          _plugin.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();

      if (androidImplementation != null) {
        await androidImplementation.requestNotificationsPermission();

        const AndroidNotificationChannel channel = AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDescription,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        );

        await androidImplementation.createNotificationChannel(channel);
      }

      final IOSFlutterLocalNotificationsPlugin? iosImplementation =
          _plugin.resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>();

      if (iosImplementation != null) {
        await iosImplementation.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
      }

      _isInitialized = true;
    } catch (e) {
      debugPrint('Gagal inisialisasi NotificationService: $e');
    }
  }

  static String _formatRupiahNumber(int amount) {
    return amount.toString().replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
          (Match m) => '${m[1]}.',
        );
  }

  /// Tampilkan notifikasi sistem Android (heads-up banner + notification bar)
  /// setiap kali transaksi pembayaran berhasil diproses.
  static Future<void> showPaymentSuccessNotification({
    required String receiptNumber,
    required String paymentMethod,
    required int totalAmount,
    required int cashReceived,
    required int changeAmount,
  }) async {
    try {
      if (!_isInitialized) {
        await init();
      }

      final bool isQris = paymentMethod.toUpperCase().contains('QRIS');
      final String title = 'Pembayaran Berhasil • $receiptNumber';
      final String body = isQris
          ? 'Total Rp ${_formatRupiahNumber(totalAmount)} • Pembayaran QRIS Lunas'
          : 'Total Rp ${_formatRupiahNumber(totalAmount)} • Tunai Rp ${_formatRupiahNumber(cashReceived)} (Kembalian Rp ${_formatRupiahNumber(changeAmount)})';

      final AndroidNotificationDetails androidDetails =
          AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        icon: androidSmallIcon,
        largeIcon: const DrawableResourceAndroidBitmap(androidLargeIcon),
        color: androidAccentColor,
        importance: Importance.max,
        priority: Priority.max,
        playSound: true,
        enableVibration: true,
        ticker: 'Pembayaran Berhasil',
        visibility: NotificationVisibility.public,
        styleInformation: BigTextStyleInformation(body),
      );

      const DarwinNotificationDetails iosDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentBanner: true,
        presentSound: true,
        presentList: true,
      );

      final NotificationDetails details = NotificationDetails(
        android: androidDetails,
        iOS: iosDetails,
      );

      // ID unik 32-bit berbasis timestamp agar riwayat notifikasi tidak saling menimpa
      final int notificationId =
          DateTime.now().millisecondsSinceEpoch.remainder(2147483647);

      await _plugin.show(
        id: notificationId,
        title: title,
        body: body,
        notificationDetails: details,
        payload: receiptNumber,
      );
    } catch (e) {
      debugPrint('Gagal menampilkan notifikasi pembayaran: $e');
    }
  }
}
