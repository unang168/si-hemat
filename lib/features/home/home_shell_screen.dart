import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:si_hemat/app/providers.dart';
import 'package:si_hemat/app/theme/app_theme.dart';
import 'package:si_hemat/core/constants/sync_constants.dart';
import 'package:si_hemat/features/budgets/budgets_bills_tab.dart';
import 'package:si_hemat/features/dashboard/dashboard_tab.dart';
import 'package:si_hemat/features/reports/reports_tab.dart';
import 'package:si_hemat/features/transactions/transactions_tab.dart';

class HomeShellScreen extends ConsumerStatefulWidget {
  const HomeShellScreen({super.key});

  @override
  ConsumerState<HomeShellScreen> createState() => _HomeShellScreenState();
}

class _HomeShellScreenState extends ConsumerState<HomeShellScreen> {
  int _selectedIndex = 0;

  void _openQuickAddSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    'Catat Transaksi Cepat',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: CircleAvatar(
                    backgroundColor:
                        AppTheme.expenseColor.withValues(alpha: 0.14),
                    foregroundColor: AppTheme.expenseColor,
                    child: const Icon(Icons.edit_note_rounded),
                  ),
                  title: const Text('Catat Pengeluaran / Pemasukan'),
                  subtitle:
                      const Text('Input cepat manual dengan shortcut nominal'),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push(
                      '/transaction/new?type=${TransactionType.expense}',
                    );
                  },
                ),
                ListTile(
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: CircleAvatar(
                    backgroundColor:
                        AppTheme.transferColor.withValues(alpha: 0.14),
                    foregroundColor: AppTheme.transferColor,
                    child: const Icon(Icons.swap_horiz_rounded),
                  ),
                  title: const Text('Transfer Antar Dompet'),
                  subtitle: const Text(
                    'Tarik tunai atau top-up e-wallet tanpa terhitung dobel',
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push(
                      '/transaction/new?type=${TransactionType.transfer}',
                    );
                  },
                ),
                const Divider(height: 14),
                ListTile(
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(sheetCtx).colorScheme.primaryContainer,
                    foregroundColor:
                        Theme.of(sheetCtx).colorScheme.onPrimaryContainer,
                    child: const Icon(Icons.chat_bubble_outline_rounded),
                  ),
                  title: const Text('Catat via Chat AI (Teks / Suara)'),
                  subtitle: const Text(
                    'Ketik atau ucapkan santai, otomatis pecah jadi draft transaksi',
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/ai-chat-input');
                  },
                ),
                ListTile(
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(sheetCtx).colorScheme.secondaryContainer,
                    foregroundColor:
                        Theme.of(sheetCtx).colorScheme.onSecondaryContainer,
                    child: const Icon(Icons.document_scanner_outlined),
                  ),
                  title: const Text('Scan Struk / Screenshot QRIS'),
                  subtitle: const Text(
                    'Foto 1 struk belanja atau bukti transfer cepat',
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/ai-receipt-scan');
                  },
                ),
                ListTile(
                  visualDensity: VisualDensity.compact,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: CircleAvatar(
                    backgroundColor:
                        Theme.of(sheetCtx).colorScheme.tertiaryContainer,
                    foregroundColor:
                        Theme.of(sheetCtx).colorScheme.onTertiaryContainer,
                    child: const Icon(Icons.upload_file_outlined),
                  ),
                  title: const Text('Import Mutasi Rekening (PDF / Gambar)'),
                  subtitle: const Text(
                    'Rekap mutasi PDF 1 bulan atau multi-screenshot m-banking',
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    context.push('/ai-statement-import');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final txSelecting = ref.watch(transactionSelectionActiveProvider);
    final hideFab = _selectedIndex == 1 && txSelecting;
    final pages = [
      DashboardTab(
        onSeeAllTransactions: () => setState(() => _selectedIndex = 1),
        onOpenBudgetsBills: () => setState(() => _selectedIndex = 2),
        onOpenWalletTransactions: (walletId) {
          ref.read(transactionFilterProvider.notifier).setWallet(walletId);
          setState(() => _selectedIndex = 1);
        },
      ),
      const TransactionsTab(),
      const BudgetsBillsTab(),
      const ReportsTab(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: pages,
      ),
      floatingActionButton: hideFab
          ? null
          : FloatingActionButton.extended(
              onPressed: _openQuickAddSheet,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Catat'),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) =>
            setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Beranda',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Transaksi',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded),
            label: 'Anggaran',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights_outlined),
            selectedIcon: Icon(Icons.insights_rounded),
            label: 'Laporan',
          ),
        ],
      ),
    );
  }
}
