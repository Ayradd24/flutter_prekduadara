import 'package:flutter/material.dart';
import '../pages/beranda.dart';
import '../pages/catatan_kas.dart';
import '../pages/log_transaksi.dart';

/// Bottom Navigation Bar utama PrekDuaDara POS Mobile (3 tab):
/// 0 = Beranda, 1 = Log Transaksi, 2 = Catatan Kas
class AppBottomNavBar extends StatelessWidget {
  static const Color _bgWhite = Color(0xFFFFFFFF);
  static const Color _warmBorder = Color(0xFFEAE6DF);
  static const Color _deepForestGreen = Color(0xFF153B2B);
  static const Color _activePillBg = Color(0xFFEBF3EE);
  static const Color _inactiveStone = Color(0xFF78716C);

  final int currentIndex;
  final String? currentKasir;
  final String? currentShift;
  final ValueChanged<int>? onTabSelected;

  const AppBottomNavBar({
    super.key,
    required this.currentIndex,
    this.currentKasir,
    this.currentShift,
    this.onTabSelected,
  });

  void _navigateToTab(BuildContext context, int index) {
    if (index == currentIndex) return;
    if (onTabSelected != null) {
      onTabSelected!(index);
      return;
    }

    Widget targetPage;
    switch (index) {
      case 0:
        targetPage = BerandaPage(
          currentKasir: currentKasir,
          currentShift: currentShift,
        );
        break;
      case 1:
        targetPage = LogTransaksiPage(
          currentKasir: currentKasir,
          currentShift: currentShift,
        );
        break;
      case 2:
      default:
        targetPage = CatatanKasPage(
          currentKasir: currentKasir,
          currentShift: currentShift,
        );
        break;
    }

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => targetPage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: _bgWhite,
        border: Border(
          top: BorderSide(color: _warmBorder, width: 1),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              _buildNavItem(
                context: context,
                index: 0,
                label: 'Beranda',
                icon: Icons.storefront_outlined,
                activeIcon: Icons.storefront_rounded,
              ),
              _buildNavItem(
                context: context,
                index: 1,
                label: 'Log Transaksi',
                icon: Icons.receipt_long_outlined,
                activeIcon: Icons.receipt_long_rounded,
              ),
              _buildNavItem(
                context: context,
                index: 2,
                label: 'Catatan Kas',
                icon: Icons.account_balance_wallet_outlined,
                activeIcon: Icons.account_balance_wallet_rounded,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required BuildContext context,
    required int index,
    required String label,
    required IconData icon,
    required IconData activeIcon,
  }) {
    final bool isActive = currentIndex == index;
    final Color fgColor = isActive ? _deepForestGreen : _inactiveStone;

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _navigateToTab(context, index),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isActive ? _activePillBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Icon(
                    isActive ? activeIcon : icon,
                    size: 21,
                    color: fgColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                    color: fgColor,
                    letterSpacing: 0.1,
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
