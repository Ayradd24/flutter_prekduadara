import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/transaksi.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/services/order_state_service.dart';

void main() {
  tearDown(() {
    OrderStateService.clearOrder();
    OrderStateService.resetMenuCatalog();
  });

  test('ApiService.resolveImageUrl keeps data URI intact', () {
    const dataUri = 'data:image/webp;base64,UklGRh4AAABXRUJQVlA4';
    expect(ApiService.resolveImageUrl(dataUri), equals(dataUri));
    expect(
      ApiService.resolveImageUrl('/uploads/products/menu.jpg', 'https://example.com/api'),
      equals('https://example.com/uploads/products/menu.jpg'),
    );
  });

  test('ApiService defaults to production URL and avoids double slashes', () {
    expect(ApiService.baseUrl, equals('https://prekduadara.ayradtermux.my.id/api'));
    expect(
      ApiService.resolveImageUrl('//uploads/products/menu.jpg', 'https://prekduadara.ayradtermux.my.id/api/'),
      equals('https://prekduadara.ayradtermux.my.id/uploads/products/menu.jpg'),
    );
  });

  test('OrderStateService maps web-added API product fields accurately', () {
    final mapped = OrderStateService.mapApiProductToMenuItem({
      'id': 12,
      'name': 'Es Jeruk Peras',
      'description': 'Jeruk peras segar dengan es batu',
      'price': '8000.00',
      'category': 'Minuman',
      'image_url': '/uploads/products/es_jeruk.jpg',
    }, activeBaseUrl: 'https://prekduadara.ayradtermux.my.id/api');

    expect(mapped.id, equals('12'));
    expect(mapped.title, equals('Es Jeruk Peras'));
    expect(mapped.name, equals('Es Jeruk Peras'));
    expect(mapped.price, equals(8000));
    expect(mapped.category, equals('Minuman'));
    expect(
      mapped.imageUrl,
      equals('https://prekduadara.ayradtermux.my.id/uploads/products/es_jeruk.jpg'),
    );
  });

  test('OrderStateService.sortMenuCatalog sorts by sortOrder ascending', () {
    final sorted = OrderStateService.sortMenuCatalog([
      OrderStateService.mapApiProductToMenuItem({
        'id': 1,
        'name': 'Menu Ketiga',
        'price': 10000,
        'category': 'Paket Menu',
        'sort_order': 3,
      }),
      OrderStateService.mapApiProductToMenuItem({
        'id': 2,
        'name': 'Menu Pertama',
        'price': 12000,
        'category': 'Paket Menu',
        'sort_order': 1,
      }),
      OrderStateService.mapApiProductToMenuItem({
        'id': 3,
        'name': 'Menu Kedua',
        'price': 11000,
        'category': 'Tambahan',
        'sort_order': 2,
      }),
    ]);

    expect(
      sorted.map((item) => item.title).toList(),
      equals(['Menu Pertama', 'Menu Kedua', 'Menu Ketiga']),
    );
  });

  testWidgets('TransaksiPage carries over web-added menu via initialMenuItems', (
    WidgetTester tester,
  ) async {
    const webMenu = MenuItemData(
      id: '99',
      title: 'Ayam Geprek Sambal Ijo Spesial',
      category: 'Paket Menu',
      price: 21000,
      imageUrl: '',
      description: 'Menu baru dari web',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: TransaksiPage(
          initialItemCounts: {'Ayam Geprek Sambal Ijo Spesial': 2},
          initialMenuItems: [webMenu],
          currentKasir: 'Rian',
          currentShift: 'Shift Pagi',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Belum ada menu yang dipilih'), findsNothing);
    expect(find.text('PESANAN (1 Jenis)'), findsOneWidget);
    expect(find.text('Ayam Geprek Sambal Ijo Spesial'), findsOneWidget);
    expect(find.text('2x'), findsOneWidget);
    expect(find.text('Rp 42.000'), findsWidgets);
  });

  testWidgets(
    'TransaksiPage carries over web-added menu stored in OrderStateService catalog',
    (WidgetTester tester) async {
      const webMain = MenuItemData(
        id: '101',
        title: 'Ayam Geprek Sambal Korek',
        category: 'Paket Menu',
        price: 19000,
        imageUrl: '',
        description: 'Paket geprek dari backend',
      );
      const webDrink = MenuItemData(
        id: '100',
        title: 'Es Teh Tarik Jumbo',
        category: 'Minuman',
        price: 7500,
        imageUrl: '',
        description: 'Minuman baru dari web',
      );
      OrderStateService.setMenuCatalog([webMain, webDrink]);
      OrderStateService.addItem('Es Teh Tarik Jumbo');
      OrderStateService.addItem('Ayam Geprek Sambal Korek');

      await tester.pumpWidget(
        const MaterialApp(
          home: TransaksiPage(
            currentKasir: 'Rian',
            currentShift: 'Shift Pagi',
          ),
        ),
      );
      await tester.pump();

      expect(find.text('PESANAN (2 Jenis)'), findsOneWidget);
      expect(find.text('Es Teh Tarik Jumbo'), findsOneWidget);
      expect(find.text('Ayam Geprek Sambal Korek'), findsOneWidget);
      expect(find.text('@ Rp 7.500'), findsOneWidget);
      expect(find.text('Subtotal (2 porsi)'), findsOneWidget);
    },
  );
}
