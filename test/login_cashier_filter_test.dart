import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/login.dart';
import 'package:prekduadara/services/api_service.dart';

void main() {
  testWidgets(
    'LoginPage Ganti Kasir hides inactive cashiers and leaves only active ones',
    (WidgetTester tester) async {
      final mockCashiers = [
        KasirModel(
          id: '#KSR-001',
          name: 'Rian',
          shift: 'Shift Pagi (08:00 - 12:00)',
          statusLive: 'Standby / Rehat',
          isActive: true,
        ),
        KasirModel(
          id: '#KSR-002',
          name: 'Siti',
          shift: 'Shift Siang (12:00 - 17:00)',
          statusLive: 'Standby / Rehat',
          isActive: true,
        ),
        KasirModel(
          id: '#KSR-003',
          name: 'Orang',
          shift: 'Shift Malam (00:00 - 23:59)',
          statusLive: 'Selesai Shift / Off',
          isActive: false,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: LoginPage(
            fetchCashiers: () async => mockCashiers,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inactive cashier must not be auto-selected even if shift matches current hour
      expect(find.text('Orang'), findsNothing);

      // Open Ganti Kasir modal
      await tester.tap(find.text('GANTI KASIR'));
      await tester.pumpAndSettle();

      expect(find.text('Pilih Kasir Bertugas'), findsOneWidget);
      expect(find.text('Rian'), findsWidgets);
      expect(find.text('Siti'), findsWidgets);
      expect(find.text('#KSR-001'), findsOneWidget);
      expect(find.text('#KSR-002'), findsOneWidget);
      expect(find.text('Orang'), findsNothing);
      expect(find.text('#KSR-003'), findsNothing);
    },
  );
}
