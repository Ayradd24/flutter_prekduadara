import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prekduadara/pages/beranda.dart';
import 'package:prekduadara/pages/login.dart';
import 'package:prekduadara/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final activeCashiers = [
    KasirModel(
      id: '#KSR-001',
      name: 'Rian',
      shift: 'Shift Pagi (00:00 - 23:59)',
      statusLive: 'Standby / Rehat',
      isActive: true,
    ),
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'LoginPage passkey dialog toggles eye visibility, blocks wrong passkey, and navigates on valid 6-digit passkey',
    (WidgetTester tester) async {
      String? capturedCashier;
      String? capturedId;
      String? capturedPasskey;
      bool savedSession = false;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginPage(
            fetchCashiers: () async => activeCashiers,
            onVerifyPasskey: (cashier, cashierId, passkey) async {
              capturedCashier = cashier;
              capturedId = cashierId;
              capturedPasskey = passkey;
              if (passkey == '654321') {
                return {'success': true, 'message': 'Login kasir berhasil.'};
              }
              return {
                'success': false,
                'message': 'Passkey kasir salah.',
              };
            },
            onSaveSession: (kasir, shift) async {
              savedSession = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap MULAI SHIFT opens passkey dialog without leaving LoginPage
      await tester.tap(find.text('MULAI SHIFT'));
      await tester.pumpAndSettle();

      expect(find.text('Masukkan Passkey Kasir'), findsOneWidget);
      expect(find.byType(BerandaPage), findsNothing);

      // Default state hides passkey characters
      TextField passkeyField() => tester.widget<TextField>(
            find.byKey(const Key('passkey_input_field')),
          );
      expect(passkeyField().obscureText, isTrue);

      // Tapping eye button reveals then hides passkey
      await tester.tap(find.byKey(const Key('passkey_visibility_toggle')));
      await tester.pump();
      expect(passkeyField().obscureText, isFalse);

      await tester.tap(find.byKey(const Key('passkey_visibility_toggle')));
      await tester.pump();
      expect(passkeyField().obscureText, isTrue);

      // Submitting < 6 digits validates locally
      await tester.enterText(
        find.byKey(const Key('passkey_input_field')),
        '123',
      );
      await tester.tap(find.byKey(const Key('passkey_submit_button')));
      await tester.pump();

      expect(find.text('Passkey kasir wajib 6 digit angka.'), findsOneWidget);
      expect(capturedPasskey, isNull);

      // Submitting wrong 6-digit passkey shows server error and blocks navigation
      await tester.enterText(
        find.byKey(const Key('passkey_input_field')),
        '999999',
      );
      await tester.tap(find.byKey(const Key('passkey_submit_button')));
      await tester.pumpAndSettle();

      expect(capturedPasskey, equals('999999'));
      expect(find.text('Passkey kasir salah.'), findsOneWidget);
      expect(savedSession, isFalse);
      expect(find.byType(BerandaPage), findsNothing);

      // Submitting valid 6-digit passkey saves session and navigates to BerandaPage
      await tester.enterText(
        find.byKey(const Key('passkey_input_field')),
        '654321',
      );
      await tester.tap(find.byKey(const Key('passkey_submit_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(capturedCashier, equals('Rian'));
      expect(capturedId, equals('#KSR-001'));
      expect(capturedPasskey, equals('654321'));
      expect(savedSession, isTrue);
      expect(find.byType(BerandaPage), findsOneWidget);
      expect(find.byType(LoginPage), findsNothing);

      // Unmount BerandaPage so its periodic sync timer disposes cleanly
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
