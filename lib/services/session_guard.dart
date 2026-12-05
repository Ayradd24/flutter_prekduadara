import 'package:flutter/material.dart';
import '../pages/login.dart';
import 'api_service.dart';
import 'order_state_service.dart';
import 'secure_storage_service.dart';

/// Penjaga sesi kasir aktif agar otomatis logout ke [LoginPage] jika shift ditutup
/// atau passkey kasir diperbarui oleh admin dari Web Dashboard.
class SessionGuard {
  static Future<bool> checkAndForceLogoutIfInvalid({
    required BuildContext context,
    required String cashierName,
    Future<bool> Function(String cashier, int? expectedPasskeyVersion)?
        checkSessionActive,
    Future<int?> Function()? readPasskeyVersion,
    Future<void> Function()? clearSession,
    VoidCallback? beforeRedirect,
  }) async {
    final expectedVersion = await (readPasskeyVersion?.call() ??
        SecureStorageService().getPasskeyVersion());

    final isActive = await (checkSessionActive?.call(
              cashierName,
              expectedVersion,
            ) ??
            ApiService.isKasirActive(
              cashierName,
              expectedPasskeyVersion: expectedVersion,
            ));

    if (isActive || !context.mounted) {
      return true;
    }

    beforeRedirect?.call();
    OrderStateService.clearOrder();
    await (clearSession?.call() ?? SecureStorageService().deleteAuthToken());
    if (!context.mounted) return false;

    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.maybeOf(context);

    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );

    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          'Sesi $cashierName berakhir (shift ditutup atau passkey diperbarui). Silakan login ulang.',
        ),
        backgroundColor: const Color(0xFFDC2626),
        duration: const Duration(seconds: 4),
      ),
    );
    return false;
  }
}
