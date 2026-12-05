import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/pages/login.dart';
import 'package:prekduadara/pages/transaksi.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/services/order_state_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  tearDown(() {
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  test(
    'isMatchedKasirSessionValid detects Standby status and bumped passkeyVersion',
    () {
      final activeKasirV1 = KasirModel.fromJson({
        'id': '#KSR-001',
        'name': 'Rian',
        'shift': 'Shift Pagi (08:00 - 12:00)',
        'statusLive': 'Aktif Melayani',
        'isActive': true,
        'passkeyVersion': 1,
      });

      final loggedOutByPasskeyChange = KasirModel.fromJson({
        'id': '#KSR-001',
        'name': 'Rian',
        'shift': 'Shift Pagi (08:00 - 12:00)',
        'statusLive': 'Standby / Rehat',
        'isActive': true,
        'passkeyVersion': 2,
      });

      final reloggedWithNewPasskey = KasirModel.fromJson({
        'id': '#KSR-001',
        'name': 'Rian',
        'shift': 'Shift Pagi (08:00 - 12:00)',
        'statusLive': 'Aktif Melayani',
        'isActive': true,
        'passkeyVersion': 2,
      });

      expect(
        ApiService.isMatchedKasirSessionValid(
          activeKasirV1,
          expectedPasskeyVersion: 1,
        ),
        isTrue,
      );
      expect(
        ApiService.isMatchedKasirSessionValid(
          loggedOutByPasskeyChange,
          expectedPasskeyVersion: 1,
        ),
        isFalse,
      );
      expect(
        ApiService.isMatchedKasirSessionValid(
          reloggedWithNewPasskey,
          expectedPasskeyVersion: 1,
        ),
        isFalse,
      );
      expect(
        ApiService.isMatchedKasirSessionValid(
          reloggedWithNewPasskey,
          expectedPasskeyVersion: 2,
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'BerandaPage automatically logs out cashier to LoginPage when passkey is updated',
    (WidgetTester tester) async {
      bool sessionStillValid = true;
      bool clearedLocalSession = false;
      int? checkedPasskeyVersion;

      await tester.pumpWidget(
        MaterialApp(
          home: BerandaPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            sessionCheckInterval: const Duration(milliseconds: 50),
            readPasskeyVersion: () async => 1,
            checkSessionActive: (cashier, expectedPv) async {
              checkedPasskeyVersion = expectedPv;
              return sessionStillValid;
            },
            clearSession: () async {
              clearedLocalSession = true;
            },
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(BerandaPage), findsOneWidget);

      // Admin mengganti passkey kasir di Web Dashboard -> sesi menjadi invalid
      sessionStillValid = false;
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(checkedPasskeyVersion, equals(1));
      expect(clearedLocalSession, isTrue);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byType(BerandaPage), findsNothing);
      expect(
        find.text(
          'Sesi Rian berakhir (shift ditutup atau passkey diperbarui). Silakan login ulang.',
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TransaksiPage automatically logs out cashier and clears cart when passkey is updated',
    (WidgetTester tester) async {
      const sampleMenu = MenuItemData(
        id: '1',
        title: 'Ayam Geprek Biasa + Es Teh',
        category: 'Paket Menu',
        price: 17000,
        imageUrl: '',
        description: 'Paket geprek',
      );
      OrderStateService.setMenuCatalog([sampleMenu]);
      OrderStateService.addItem(sampleMenu.title);

      bool sessionStillValid = false;
      bool clearedLocalSession = false;

      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: const [sampleMenu],
            initialItemCounts: const {'Ayam Geprek Biasa + Es Teh': 1},
            sessionCheckInterval: const Duration(milliseconds: 50),
            readPasskeyVersion: () async => 1,
            checkSessionActive: (cashier, expectedPv) async => sessionStillValid,
            clearSession: () async {
              clearedLocalSession = true;
            },
          ),
        ),
      );
      await tester.pump();
      expect(OrderStateService.hasActiveOrder, isTrue);

      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(clearedLocalSession, isTrue);
      expect(OrderStateService.hasActiveOrder, isFalse);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byType(TransaksiPage), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
