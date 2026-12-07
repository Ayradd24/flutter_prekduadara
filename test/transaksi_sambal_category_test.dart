import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/transaksi.dart';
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

  test('OrderItem enables sambal only for Paket Menu category', () {
    const paket = MenuItemData(
      id: '1',
      title: 'Ayam Geprek Bakar + Es Teh',
      category: 'Paket Menu',
      price: 18000,
      imageUrl: '',
      description: 'Paket geprek',
    );
    const tambahanGeprek = MenuItemData(
      id: '4',
      title: 'Ayam Geprek (Tanpa Nasi)',
      category: 'Tambahan',
      price: 13000,
      imageUrl: '',
      description: 'Tambahan ayam geprek',
    );
    const minuman = MenuItemData(
      id: '6',
      title: 'Es Teh Manis',
      category: 'Minuman',
      price: 5000,
      imageUrl: '',
      description: 'Minuman',
    );

    final paketOrder = OrderItem(
      menuItem: paket,
      quantity: 2,
      defaultSambal: 'Sambal Bawang',
    );
    final tambahanOrder = OrderItem(
      menuItem: tambahanGeprek,
      quantity: 2,
      sambalPerPortion: ['Sambal Bawang', 'Sambal Ijo'],
      defaultSambal: 'Sambal Bawang',
    );
    final minumanOrder = OrderItem(
      menuItem: minuman,
      quantity: 1,
      defaultSambal: 'Sambal Bawang',
    );

    expect(paketOrder.supportsSambal, isTrue);
    expect(paketOrder.sambalPerPortion, equals(['Sambal Bawang', 'Sambal Bawang']));

    expect(tambahanOrder.supportsSambal, isFalse);
    expect(tambahanOrder.sambalPerPortion, equals([null, null]));

    expect(minumanOrder.supportsSambal, isFalse);
    expect(minumanOrder.sambalPerPortion, equals([null]));
  });

  testWidgets(
    'TransaksiPage hides sambal picker for Tambahan and Minuman and shows it only for Paket Menu',
    (WidgetTester tester) async {
      const paket = MenuItemData(
        id: '1',
        title: 'Ayam Geprek Biasa + Es Teh',
        category: 'Paket Menu',
        price: 17000,
        imageUrl: '',
        description: 'Paket menu',
      );
      const tambahanGeprek = MenuItemData(
        id: '4',
        title: 'Ayam Geprek (Tanpa Nasi)',
        category: 'Tambahan',
        price: 13000,
        imageUrl: '',
        description: 'Tambahan dengan kata geprek',
      );
      const minuman = MenuItemData(
        id: '7',
        title: 'Es Jeruk Peras',
        category: 'Minuman',
        price: 8000,
        imageUrl: '',
        description: 'Minuman segar',
      );

      // Uji dulu hanya Tambahan + Minuman -> tidak ada pilihan sambal sama sekali
      await tester.pumpWidget(
        const MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: [paket, tambahanGeprek, minuman],
            initialItemCounts: {
              'Ayam Geprek (Tanpa Nasi)': 2,
              'Es Jeruk Peras': 1,
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Ayam Geprek (Tanpa Nasi)'), findsOneWidget);
      expect(find.text('Es Jeruk Peras'), findsOneWidget);
      expect(find.text('Sambal: '), findsNothing);
      expect(find.textContaining('Pilih Sambal'), findsNothing);
      expect(find.textContaining('Sambal Bawang'), findsNothing);

      // Uji campuran Paket Menu + Tambahan + Minuman -> pilihan sambal hanya muncul 1x untuk Paket Menu
      OrderStateService.clearOrder();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        const MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
            initialMenuItems: [paket, tambahanGeprek, minuman],
            initialItemCounts: {
              'Ayam Geprek Biasa + Es Teh': 1,
              'Ayam Geprek (Tanpa Nasi)': 2,
              'Es Jeruk Peras': 1,
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Ayam Geprek Biasa + Es Teh'), findsOneWidget);
      expect(find.text('Sambal: '), findsOneWidget);
      expect(find.text('🌶️ Sambal Bawang'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
