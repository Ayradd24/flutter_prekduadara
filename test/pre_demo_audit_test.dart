import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    ApiService.clearOperationalStatusCache();
  });

  tearDown(() {
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  test('OrderStateService isolates cart counts by unique product ID even when names match', () {
    const prodA = MenuItemData(
      id: '101',
      title: 'Es Teh Spesial',
      category: 'Minuman',
      price: 5000,
      imageUrl: 'uploads/es_teh_a.jpg',
      description: 'Es Teh Gelas Kecil',
    );
    const prodB = MenuItemData(
      id: '102',
      title: 'Es Teh Spesial',
      category: 'Minuman',
      price: 8000,
      imageUrl: 'uploads/es_teh_b.jpg',
      description: 'Es Teh Jumbo',
    );

    OrderStateService.setMenuCatalog([prodA, prodB]);
    OrderStateService.addProduct(prodA);
    OrderStateService.addProduct(prodA);
    OrderStateService.addProduct(prodB);

    expect(OrderStateService.getItemCountForProduct(prodA), equals(2));
    expect(OrderStateService.getItemCountForProduct(prodB), equals(1));
    expect(OrderStateService.itemCounts['101'], equals(2));
    expect(OrderStateService.itemCounts['102'], equals(1));
    expect(OrderStateService.totalItemCount, equals(3));

    final cartMapA = prodA.toCartItemMap(qty: 2);
    expect(cartMapA['id'], equals('101'));
    expect(cartMapA['name'], equals('Es Teh Spesial'));
    expect(cartMapA['price'], equals(5000));
    expect(cartMapA['qty'], equals(2));
    expect(cartMapA['image'], equals('uploads/es_teh_a.jpg'));
  });

  testWidgets(
    'TransaksiPage keeps distinct products with identical titles separate when keyed by product ID',
    (WidgetTester tester) async {
      const prodA = MenuItemData(
        id: '201',
        title: 'Es Teh',
        category: 'Minuman',
        price: 5000,
        imageUrl: '',
      );
      const prodB = MenuItemData(
        id: '202',
        title: 'Es Teh',
        category: 'Minuman',
        price: 7000,
        imageUrl: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            initialMenuItems: const [prodA, prodB],
            initialItemCounts: const {'201': 2, '202': 1},
            fetchStoreSettings: ({bool forceRefresh = false}) async =>
                const StoreSettingsConfig(),
            fetchOperationalStatus: ({bool forceRefresh = false}) async =>
                const OperationalSettingsStatus(autoCloseCashier: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('PESANAN (2 Jenis)'), findsOneWidget);
      expect(find.text('2x'), findsOneWidget);
      expect(find.text('1x'), findsOneWidget);
      expect(find.text('Rp 17.000'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TransaksiPage prevents duplicate submission on rapid double-tap of DONE',
    (WidgetTester tester) async {
      const sampleMenu = MenuItemData(
        id: '1',
        title: 'Ayam Geprek Bakar + Es Teh',
        category: 'Paket Menu',
        price: 18000,
        imageUrl: 'assets/images/geprek_bakar.jpg',
        description: 'Paket geprek bakar',
      );

      int submitCallCount = 0;
      final submitCompleter = Completer<Map<String, dynamic>>();

      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            initialMenuItems: const [sampleMenu],
            initialItemCounts: const {'1': 1},
            fetchStoreSettings: ({bool forceRefresh = false}) async =>
                const StoreSettingsConfig(),
            fetchOperationalStatus: ({bool forceRefresh = false}) async =>
                const OperationalSettingsStatus(autoCloseCashier: false),
            submitOrder: ({
              required int total,
              required String paymentMethod,
              String? cashier,
              String orderType = 'dine_in',
              int? subtotal,
              int packagingFee = 0,
              int roundingAmount = 0,
              String? notes,
              int? cashReceived,
              int? changeAmount,
              required List<Map<String, dynamic>> items,
            }) {
              submitCallCount++;
              return submitCompleter.future;
            },
          ),
        ),
      );
      await tester.pump();

      final payBtn = find.text('+ SIMPAN & CETAK STRUK');
      await tester.ensureVisible(payBtn);
      await tester.tap(payBtn);
      await tester.pumpAndSettle();

      // Isi nominal bayar Rp 20.000
      await tester.enterText(find.byType(TextField).first, '20000');
      await tester.pump();

      final doneBtn = find.text('DONE');
      expect(doneBtn, findsOneWidget);

      // Tap pertama -> masuk state loading MENYIMPAN...
      await tester.tap(doneBtn);
      await tester.pump();

      expect(submitCallCount, equals(1));
      expect(find.text('MENYIMPAN...'), findsOneWidget);

      // Tap kedua saat masih loading tidak boleh memicu kirim ulang
      await tester.tap(find.text('MENYIMPAN...'), warnIfMissed: false);
      await tester.pump();
      expect(submitCallCount, equals(1));

      submitCompleter.complete({
        'success': true,
        'data': {'id': 'TRX-TEST-001'},
      });
      await tester.pumpAndSettle();

      expect(find.text('Pesanan Berhasil Disimpan!'), findsOneWidget);
      expect(submitCallCount, equals(1));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TransaksiPage renders without RenderFlex overflow on narrow 320px screen',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const longMenu = MenuItemData(
        id: '301',
        title: 'Paket Ayam Geprek Mozzarella Bakar Super Pedas + Es Teh Jumbo',
        category: 'Paket Menu',
        price: 28250,
        imageUrl: '',
        description: 'Menu dengan judul sangat panjang untuk pengujian layar kecil',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Budi Santoso Pratama',
            currentShift: 'Shift Malam',
            initialMenuItems: const [longMenu],
            initialItemCounts: const {'301': 2},
            fetchStoreSettings: ({bool forceRefresh = false}) async =>
                const StoreSettingsConfig(),
            fetchOperationalStatus: ({bool forceRefresh = false}) async =>
                const OperationalSettingsStatus(autoCloseCashier: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pilih Takeaway agar baris Biaya Bungkus & Pembulatan Tunai ikut tampil
      final takeawayBtn = find.text('Takeaway');
      await tester.ensureVisible(takeawayBtn);
      await tester.pumpAndSettle();
      await tester.tap(takeawayBtn);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
