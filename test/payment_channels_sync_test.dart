import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/transaksi.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/services/order_state_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleMenu = MenuItemData(
    id: '1',
    title: 'Ayam Geprek Bakar + Es Teh',
    category: 'Paket Menu',
    price: 18200,
    imageUrl: '',
    description: 'Paket geprek',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
    ApiService.clearOperationalStatusCache();
  });

  tearDown(() {
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  test('StoreSettingsConfig parses channelTunai and channelQris flags with safe fallback', () {
    final qrisDisabled = StoreSettingsConfig.fromJson({
      'channelTunai': true,
      'channelQris': false,
    });
    expect(qrisDisabled.channelTunai, isTrue);
    expect(qrisDisabled.channelQris, isFalse);
    expect(qrisDisabled.isPaymentMethodEnabled('Tunai'), isTrue);
    expect(qrisDisabled.isPaymentMethodEnabled('QRIS'), isFalse);
    expect(qrisDisabled.preferredPaymentMethod, equals('Tunai'));

    final tunaiDisabled = StoreSettingsConfig.fromJson({
      'channel_tunai': 0,
      'channel_qris': 1,
    });
    expect(tunaiDisabled.channelTunai, isFalse);
    expect(tunaiDisabled.channelQris, isTrue);
    expect(tunaiDisabled.isPaymentMethodEnabled('Tunai'), isFalse);
    expect(tunaiDisabled.isPaymentMethodEnabled('QRIS'), isTrue);
    expect(tunaiDisabled.preferredPaymentMethod, equals('QRIS'));

    // Fail-safe jika kedua channel bernilai false -> Tunai tetap aktif
    final bothDisabled = StoreSettingsConfig.fromJson({
      'channelTunai': false,
      'channelQris': false,
    });
    expect(bothDisabled.channelTunai, isTrue);
  });

  testWidgets(
    'TransaksiPage disables QRIS option when channelQris is false and prevents selecting QRIS',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: const [sampleMenu],
            initialItemCounts: const {'Ayam Geprek Bakar + Es Teh': 1},
            fetchStoreSettings: ({bool forceRefresh = false}) async =>
                const StoreSettingsConfig(
                  channelTunai: true,
                  channelQris: false,
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tunai'), findsOneWidget);
      expect(find.text('QRIS (Nonaktif)'), findsOneWidget);
      expect(find.text('QRIS'), findsNothing);

      // Tap pada opsi QRIS yang nonaktif tidak mengubah metode terpilih dari Tunai
      await tester.tap(find.text('QRIS (Nonaktif)'));
      await tester.pump();
      expect(find.text('Pembulatan Tunai'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TransaksiPage switches automatically from Tunai to QRIS when channelTunai is disabled',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: const [sampleMenu],
            initialItemCounts: const {'Ayam Geprek Bakar + Es Teh': 1},
            fetchStoreSettings: ({bool forceRefresh = false}) async =>
                const StoreSettingsConfig(
                  channelTunai: false,
                  channelQris: true,
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tunai (Nonaktif)'), findsOneWidget);
      expect(find.text('QRIS'), findsOneWidget);
      expect(find.text('Pembulatan Tunai'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
