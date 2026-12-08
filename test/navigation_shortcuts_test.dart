import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/pages/catatan_kas.dart';
import 'package:prekduadara/pages/transaksi.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:prekduadara/widget/app_drawer.dart';

void main() {
  testWidgets(
    'BerandaPage renders Catatan Kas and Log Transaksi shortcuts and opens CatatanKasPage',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: BerandaPage(
            currentKasir: 'Budi',
            currentShift: 'Shift Malam',
            checkSessionActive: (_, _) async => true,
            sessionCheckInterval: const Duration(hours: 1),
            operationalCheckInterval: const Duration(hours: 1),
            fetchOperationalStatus: ({bool forceRefresh = false}) async =>
                const OperationalSettingsStatus(autoCloseCashier: false),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final catatanKasButton = find.text('Catatan Kas');
      final logTransaksiButton = find.text('Log Transaksi');

      expect(catatanKasButton, findsOneWidget);
      expect(logTransaksiButton, findsOneWidget);
      expect(
        tester.getTopLeft(catatanKasButton).dy,
        greaterThan(tester.getTopLeft(logTransaksiButton).dy),
      );

      await tester.ensureVisible(catatanKasButton);
      await tester.tap(catatanKasButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(CatatanKasPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'TransaksiPage uses AppBar back button matching other pages and pops result on tap',
    (WidgetTester tester) async {
      bool? returnedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  returnedResult = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute<bool>(
                      builder: (_) => TransaksiPage(
                        currentKasir: 'Budi',
                        currentShift: 'Shift Malam',
                        checkSessionActive: (_, _) async => true,
                        sessionCheckInterval: const Duration(hours: 1),
                        fetchStoreSettings: ({bool forceRefresh = false}) async =>
                            const StoreSettingsConfig(),
                      ),
                    ),
                  );
                },
                child: const Text('Open Transaksi'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Transaksi'));
      await tester.pumpAndSettle();

      // AppBar matches LogTransaksiPage & CatatanKasPage
      expect(find.byType(AppBar), findsOneWidget);
      final appBarBackButton = find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Kembali ke Beranda'),
      );
      expect(appBarBackButton, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Transaksi'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(HamburgerMenuButton),
        ),
        findsOneWidget,
      );

      // Old subheader 'Kembali ke Beranda' text button is removed while badge stays
      expect(find.text('Kembali ke Beranda'), findsNothing);
      expect(find.text('PESANAN BARU'), findsOneWidget);

      await tester.tap(appBarBackButton);
      await tester.pumpAndSettle();

      expect(find.byType(TransaksiPage), findsNothing);
      expect(returnedResult, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
