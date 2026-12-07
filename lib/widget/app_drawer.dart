import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/order_state_service.dart';
import '../services/secure_storage_service.dart';
import '../pages/beranda.dart';
import '../pages/catatan_kas.dart';
import '../pages/log_transaksi.dart';
import '../pages/login.dart';

// Palette warna Drawer selaras dengan identitas web PrekDuaDara
const Color drawerBgDarkGreen = Color(0xFF153B2B);
const Color drawerWarmCream = Color(0xFFF7F5EE);
const Color drawerTerracotta = Color(0xFFD96B27);
const Color drawerGoldAccent = Color(0xFFE69138);
const Color drawerLogoutRed = Color(0xFFB91C1C);

class AppDrawer extends StatelessWidget {
  final String currentPage;
  final String? currentKasir;
  final String? currentShift;

  const AppDrawer({
    super.key,
    required this.currentPage,
    this.currentKasir,
    this.currentShift,
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    // Drawer width disesuaikan agar tidak full halaman (sekitar 68% - 72% layar atau maks 290px)
    final drawerWidth = (screenWidth * 0.72).clamp(245.0, 290.0);

    final isBeranda = currentPage == 'beranda';
    final isLogTransaksi = currentPage == 'log_transaksi';
    final isCatatanKas = currentPage == 'catatan_kas';

    return Drawer(
      width: drawerWidth,
      backgroundColor: drawerBgDarkGreen,
      elevation: 16,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          left: Radius.circular(20),
        ),
      ),
      child: SafeArea(
        child: Stack(
          children: [
            // 1. Garis vertikal oranye/emas di sisi kiri drawer
            Positioned(
              left: 10,
              top: 18,
              bottom: 18,
              child: Container(
                width: 5,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      drawerGoldAccent,
                      drawerTerracotta,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),

            // 2. Konten Menu Drawer
            Padding(
              padding: const EdgeInsets.only(
                left: 28,
                right: 18,
                top: 28,
                bottom: 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Kartu Profil Kasir yang sedang bertugas
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: drawerWarmCream.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: drawerBgDarkGreen,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: drawerTerracotta,
                              width: 2.0,
                            ),
                          ),
                          child: const Icon(
                            Icons.person_outline_rounded,
                            color: drawerWarmCream,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentKasir ?? 'Kasir',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: drawerWarmCream,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                currentShift ?? 'Shift Pagi',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: drawerWarmCream.withValues(alpha: 0.78),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  Divider(
                    height: 1,
                    color: drawerWarmCream.withValues(alpha: 0.14),
                  ),

                  const SizedBox(height: 20),

                  // Tombol BERANDA
                  _buildDrawerButton(
                    context: context,
                    text: 'BERANDA',
                    icon: Icons.storefront_rounded,
                    isActive: isBeranda,
                    onTap: () {
                      Navigator.pop(context);
                      if (currentPage != 'beranda') {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (context) => BerandaPage(
                              currentKasir: currentKasir,
                              currentShift: currentShift,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  // Tombol LOG TRANSAKSI
                  _buildDrawerButton(
                    context: context,
                    text: 'LOG TRANSAKSI',
                    icon: Icons.receipt_long_rounded,
                    isActive: isLogTransaksi,
                    onTap: () {
                      Navigator.pop(context);
                      if (currentPage != 'log_transaksi') {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (context) => LogTransaksiPage(
                              currentKasir: currentKasir,
                              currentShift: currentShift,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 12),

                  // Tombol CATATAN KAS
                  _buildDrawerButton(
                    context: context,
                    text: 'CATATAN KAS',
                    icon: Icons.account_balance_wallet_rounded,
                    isActive: isCatatanKas,
                    onTap: () {
                      Navigator.pop(context);
                      if (currentPage != 'catatan_kas') {
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (context) => CatatanKasPage(
                              currentKasir: currentKasir,
                              currentShift: currentShift,
                            ),
                          ),
                        );
                      }
                    },
                  ),

                  const Spacer(),

                  Divider(
                    height: 1,
                    color: drawerWarmCream.withValues(alpha: 0.14),
                  ),
                  const SizedBox(height: 16),

                  // Tombol TUTUP SHIFT
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        _showConfirmCloseShiftDialog(context);
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: drawerLogoutRed,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.logout_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'TUTUP SHIFT',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showConfirmCloseShiftDialog(BuildContext context) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    bool isClosing = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFEAE6DF)),
          ),
          title: const Text(
            'Konfirmasi Tutup Shift',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: drawerBgDarkGreen,
            ),
          ),
          content: const Text(
            'Apakah Anda yakin ingin menutup shift saat ini? Total omset dan transaksi akan direkap secara otomatis.',
            style: TextStyle(fontSize: 13, color: Color(0xFF57534E)),
          ),
          actions: [
            TextButton(
              onPressed: isClosing ? null : () => Navigator.pop(ctx),
              child: const Text(
                'Batal',
                style: TextStyle(
                  color: Color(0xFF78716C),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: drawerLogoutRed,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: isClosing
                  ? null
                  : () async {
                      setDialogState(() => isClosing = true);
                      OrderStateService.clearOrder();
                      // Sinkronkan status kasir menjadi Standby di backend MariaDB
                      final synced = await ApiService.logoutKasir(currentKasir);
                      // Hapus sesi kasir aktif secara aman
                      await SecureStorageService().deleteAuthToken();

                      navigator.pushAndRemoveUntil(
                        MaterialPageRoute(
                          builder: (_) => const LoginPage(),
                        ),
                        (route) => false,
                      );
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            synced
                                ? 'Shift berhasil ditutup!'
                                : 'Shift ditutup (gagal sinkron ke server, cek koneksi)',
                          ),
                          duration: const Duration(seconds: 2),
                          backgroundColor: synced
                              ? drawerBgDarkGreen
                              : drawerTerracotta,
                        ),
                      );
                    },
              child: isClosing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Tutup Shift',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerButton({
    required BuildContext context,
    required String text,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final bgColor = isActive
        ? drawerWarmCream
        : Colors.white.withValues(alpha: 0.08);
    final fgColor = isActive ? drawerBgDarkGreen : drawerWarmCream;
    final borderColor = isActive
        ? drawerWarmCream
        : drawerWarmCream.withValues(alpha: 0.22);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor, width: 1.0),
          ),
          child: Row(
            children: [
              Icon(icon, color: fgColor, size: 19),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              if (isActive)
                Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: drawerTerracotta,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// Widget reusable untuk tombol 3 garis Deep Forest Green (Hamburger) di header kanan atas
class HamburgerMenuButton extends StatelessWidget {
  final VoidCallback? onTap;

  const HamburgerMenuButton({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (ctx) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (onTap != null) {
              onTap!();
            } else {
              Scaffold.of(ctx).openEndDrawer();
            }
          },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  width: 24,
                  height: 2.6,
                  decoration: BoxDecoration(
                    color: drawerBgDarkGreen,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  width: 24,
                  height: 2.6,
                  decoration: BoxDecoration(
                    color: drawerBgDarkGreen,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  width: 18,
                  height: 2.6,
                  decoration: BoxDecoration(
                    color: drawerBgDarkGreen,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

